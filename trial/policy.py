"""Network identity and guard policy shared by all turns of one deployment."""
from __future__ import annotations

import ipaddress
import logging
import math
import re
import time
from collections import deque
from functools import lru_cache
from threading import Lock

log = logging.getLogger("sayit.guard")
_DEVICE = re.compile(r"sayit-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}")
_VERSION = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")


def section(value) -> dict:
    return value if isinstance(value, dict) else {}


def number(value) -> float:
    if type(value) in (float, int) and 0 < value < math.inf:
        return value
    return 0


def _strings(value):
    if isinstance(value, (list, tuple)):
        for item in value:
            if isinstance(item, str) and item.strip():
                yield item.strip()


@lru_cache(maxsize=32)
def _networks(entries: tuple[str, ...]):
    networks = []
    for entry in entries:
        try:
            networks.append(ipaddress.ip_network(entry, strict=False))
        except ValueError:
            log.warning("Invalid IP network in guard configuration; ignoring entry")
    return tuple(networks)


def _address(entry: str):
    if len(entry) > 64:
        return None
    if entry.startswith("[") or entry.count(":") == 1:
        parts = re.fullmatch(r"(?:\[([^\]]+)\]|([0-9.]+))(?::[0-9]{1,5})?", entry)
        if not parts:
            return None
        entry = parts[1] or parts[2]
    try:
        addr = ipaddress.ip_address(entry)
    except ValueError:
        return None
    if isinstance(addr, ipaddress.IPv6Address):
        if addr.ipv4_mapped:
            return addr.ipv4_mapped
        if addr.scope_id:
            return ipaddress.IPv6Address(int(addr))
    return addr


def _resolve(scope: dict, proxies: tuple) -> str:
    peer = (scope.get("client") or ("unknown",))[0]
    current = _address(peer)
    if current is None:
        return peer or "unknown"
    if proxies and any(current in net for net in proxies):
        # Multiple XFF fields form one chain in wire order. Stop at the first
        # malformed or untrusted hop; entries to its left are not authoritative.
        hops = 0
        for name, value in reversed(scope.get("headers", ())):
            if name.lower() != b"x-forwarded-for":
                continue
            for entry in reversed(re.split(rb"[,\s]+", value)):
                if not entry:
                    continue
                candidate = _address(entry.decode("latin1"))
                if candidate is None:
                    return str(current)
                current = candidate
                hops += 1
                if hops == 32 or not any(current in net for net in proxies):
                    return str(current)
    return str(current)


def client_ip(scope: dict, cfg: dict) -> str:
    """Use the socket peer unless trusted XFF resolution was explicitly enabled."""
    guard = section(cfg.get("guard"))
    networks = _networks(tuple(_strings(guard.get("trusted_proxies")))) if guard.get("use_real_ip") is True else ()
    return _resolve(scope, networks)


class Refusal(Exception):
    def __init__(self, message: str, status: str, code: str = ""):
        super().__init__(message)
        self.status = status
        self.code = code

    @classmethod
    def quota(cls, retry_ms: int, *, demo: bool, global_demo: bool, rate: bool):
        minutes = max(1, math.ceil(retry_ms / 60_000))
        wait = f"{minutes} 分钟" if minutes <= 60 else f"{round(retry_ms / 3_600_000)} 小时"
        if global_demo:
            message = "网页体验人数较多（quota），请稍后再试，或下载 SayIt 客户端"
        elif demo:
            message = f"网页体验次数已用完（quota），约 {wait}后恢复，可下载 SayIt 客户端继续使用"
        elif rate:
            message = f"请求过于频繁（rate limit），约 {wait}后恢复"
        else:
            message = f"服务器识别额度已用完（quota），约 {wait}后恢复"
        return cls(message, "rejected_quota", "quota")


class Guard:
    def __init__(self, cfg: dict):
        settings = section(cfg.get("guard"))
        self.proxies = _networks(tuple(_strings(settings.get("trusted_proxies"))))
        self.resolve_proxy = settings.get("use_real_ip") is True and bool(self.proxies)
        # Direct deployments have a usable peer without proxy headers. A
        # configured proxy in observation mode must not pool its users' quotas.
        self.ip_limits = not self.proxies or self.resolve_proxy
        self.allowed = _networks(tuple(_strings(settings.get("allow_ips"))))
        self.netid_log = settings.get("netid_log") is True
        self.modes = {}
        for area in ("admission", "pace", "quota", "ai_budget", "web_demo"):
            mode = str(section(settings.get(area)).get("mode")).strip().lower()
            self.modes[area] = mode if mode in ("log", "enforce") else "off"
        pace = section(settings.get("pace"))
        self.ratio = number(pace.get("max_ratio")) if self.modes["pace"] != "off" else 0
        self.grace = number(pace.get("grace_sec"))
        self.quota = section(settings.get("quota")) if self.modes["quota"] != "off" else {}
        self.ai = section(settings.get("ai_budget")) if self.modes["ai_budget"] != "off" else {}
        origins = section(settings.get("web_demo")).get("allowed_origins")
        self.origins = {s.lower().rstrip("/") for s in _strings(origins)}
        alerts = section(settings.get("alert"))
        self.thresholds = {
            "audio": number(alerts.get("audio_minutes_per_hour")) * 60_000,
            "tokens": number(alerts.get("ai_tokens_per_hour")),
            "hits": number(alerts.get("hits_per_hour")),
        }
        self._counts = {name: deque() for name, limit in self.thresholds.items() if limit}
        self._last_log = {}
        self._lock = Lock()

    def identity(self, scope: dict) -> tuple[str, bool]:
        # The allow-list always checks the verified chain, even in observation mode.
        ip = _resolve(scope, self.proxies)
        addr = _address(ip)
        internal = addr is not None and any(addr in net for net in self.allowed)
        if self.netid_log and self._due(("netid", ip), 600):
            log.info("guard netid ip=%s trusted_proxy_resolution=%s", addr, self.resolve_proxy)
        return ip, internal

    def _due(self, key, interval: int) -> bool:
        now = time.monotonic()
        with self._lock:
            if now - self._last_log.get(key, -math.inf) < interval:
                return False
            if len(self._last_log) >= 10_000:
                self._last_log.clear()
            self._last_log[key] = now
            return True

    def count(self, metric: str, units: int):
        if metric not in self._counts or not units:
            return
        minute = int(time.monotonic() // 60)
        with self._lock:
            buckets = self._counts[metric]
            while buckets and buckets[0][0] <= minute - 60:
                buckets.popleft()
            if not buckets or buckets[-1][0] != minute:
                buckets.append([minute, 0])
            buckets[-1][1] += units
            total = sum(bucket[1] for bucket in buckets)
        if total >= self.thresholds[metric] and self._due(("alert", metric), 3600):
            log.warning("guard alert metric=%s last_hour=%d", metric, total)

    def hit(self, area: str, rule: str, *, per_ip: bool = False) -> bool:
        mode = self.modes[area]
        if mode == "off":
            return False
        enforce = mode == "enforce" and (not per_ip or self.ip_limits)
        action = ("degrade" if area == "ai_budget" else "reject") if enforce else "violation"
        if self._due((action, area, rule), 60):
            log.info("guard %s dim=%s.%s", action, area, rule)
        self.count("hits", 1)
        return enforce

    def reject(self, area: str, reason: str):
        if self.hit(area, reason):
            status = "rejected_pace" if area == "pace" else "rejected_admission"
            raise Refusal("连接异常，请使用最新版 SayIt 客户端", status, "rejected")

    def check_origin(self, origins: list[str]):
        if self.origins and (len(origins) != 1 or origins[0].strip().lower().rstrip("/") not in self.origins):
            self.reject("web_demo", "origin")

    def check_start(self, demo: bool, implicit: bool, device: str, version: str, source: str):
        if self.modes["admission"] == "off":
            return
        if implicit:
            self.reject("admission", "no_start")
        elif not demo and not _DEVICE.fullmatch(device):
            self.reject("admission", "device_id")
        elif not demo and (len(version) > 128 or not _VERSION.fullmatch(version)):
            self.reject("admission", "client_version")
        elif source != "live" and (demo or source != "history_reprocess"):
            self.reject("admission", "source")
