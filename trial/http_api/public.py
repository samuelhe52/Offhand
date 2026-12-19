import json
import re
from pathlib import Path
from urllib.parse import quote

import yaml
from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse, JSONResponse

_DOWNLOAD = "/api/public/downloads/windows/latest"
_UPDATES = "/api/desktop-updates/{platform}/{arch}"
_DEFAULTS = {
    "app_name": "SayIt",
    "headline": "随口说，出色写",
    "subheadline": "用说话代替打字，AI 实时把口语变成可以直接用的书面表达。",
    "download_label": "下载 Windows 客户端",
}


def _local(name) -> bool:
    return (isinstance(name, str) and not re.search(r"[\\:\x00-\x1f\x7f]", name)
            and all(part and not part.startswith(".") for part in name.split("/")))


def _locate(root: Path, platform: str, arch: str, name: str) -> Path:
    for field, value in (("platform", platform), ("arch", arch)):
        if not re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9._-]*", value):
            raise HTTPException(400, f"invalid {field}")
    if _local(name):
        candidate = root / platform / arch / name
        try:
            # No aliases into another platform tree or outside the publication root.
            if candidate.resolve(strict=True) == candidate and candidate.is_file():
                return candidate
        except (OSError, RuntimeError):
            pass
    raise HTTPException(404, "release file not found")


def _manifest(root: Path, platform: str, arch: str) -> dict:
    source = _locate(root, platform, arch, "latest.yml")
    try:
        data = yaml.safe_load(source.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, yaml.YAMLError, ValueError, RecursionError):
        data = None
    if not isinstance(data, dict):
        raise HTTPException(404, "release manifest unavailable")
    prefix = _UPDATES.format(platform=platform, arch=arch) + "/"
    result = {key: data.get(key) for key in (
        "version", "releaseDate", "releaseName", "releaseNotes", "sha512", "stagingPercentage",
    )}
    result.update(platform=platform, arch=arch, path=None, files=[])
    if _local(name := data.get("path")):
        result.update(path=name, download_path=prefix + quote(name))
    if isinstance(data.get("files"), list):
        for item in data["files"]:
            if not isinstance(item, dict):
                continue
            name = item.get("url") or item.get("name")
            if _local(name):
                entry = {k: v for k, v in item.items() if isinstance(k, str)}
                entry["download_path"] = prefix + quote(name)
                result["files"].append(entry)
    return result


def install(app: FastAPI, cfg: dict):
    paths = cfg["paths"]
    releases = Path(paths["releases_dir"]).resolve()
    if Path(cfg["data_dir"]).resolve().is_relative_to(releases):
        raise ValueError("Private data must be outside the directory published for updates")
    notices = Path(paths.get("notices_dir") or Path(cfg["data_dir"]) / "notices")
    site = cfg.get("public_site", {})
    demo = cfg.get("web_demo", {})

    def available_download():
        platform, arch = site.get("download_platform", "win32"), site.get("download_arch", "x64")
        try:
            manifest = _manifest(releases, platform, arch)
            path = _locate(releases, platform, arch, manifest["path"])
        except HTTPException:
            return None
        return path, manifest["version"]

    @app.get("/api/notice")
    def notice():
        source = notices / "notice.json"
        if not source.is_symlink() and source.is_file():
            try:
                value = json.loads(source.read_text(encoding="utf-8"))
                if isinstance(value, dict):
                    return JSONResponse(value, headers={"Cache-Control": "no-store"})
            except (OSError, ValueError, RecursionError):
                pass
        return JSONResponse({}, headers={"Cache-Control": "no-store"})

    @app.get(_UPDATES + "/manifest")
    def manifest(platform: str, arch: str):
        return _manifest(releases, platform, arch)

    @app.get(_UPDATES + "/{filename:path}")
    def release(platform: str, arch: str, filename: str):
        file = _locate(releases, platform, arch, filename or "latest.yml")
        cache = "no-store" if file.suffix.lower() in (".yaml", ".yml") else "public, max-age=31536000, immutable"
        return FileResponse(file, headers={"Cache-Control": cache})

    @app.get("/api/public/config")
    def config():
        current = available_download()
        ready = bool(demo.get("enabled", True) and app.state.engine is not None)
        cleaner = app.state.polisher
        return {
            **{key: site.get(key, value) for key, value in _DEFAULTS.items()},
            "download_url": _DOWNLOAD if current else None,
            "download_version": current[1] if current else None,
            "web_demo": {
                "enabled": ready,
                "max_duration_sec": demo.get("max_duration_sec", 300),
                "max_concurrency_per_ip": demo.get("max_concurrency_per_ip", 3),
                "llm_enabled": ready and cleaner is not None and cleaner.available(demo=True),
                "ws_url": "/ws/transcribe?client=web_demo",
            },
        }

    @app.get(_DOWNLOAD)
    def download():
        current = available_download()
        if not current:
            return JSONResponse({"error": "download unavailable"}, status_code=404)
        path, _ = current
        return FileResponse(path, filename=path.name, media_type="application/octet-stream",
                            headers={"Cache-Control": "no-cache"})
