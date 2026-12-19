"""Resolve backend policy once, before any client text is accepted."""

import math
import os
from dataclasses import dataclass, field
from urllib.parse import quote, urlencode, urlsplit


@dataclass(frozen=True, slots=True)
class Profile:
    provider: str
    model: str
    url: str = field(repr=False)
    key: str = field(repr=False)
    timeout: float
    temperature: float | None
    reasoning: str


def _temperature(raw: object) -> float | None:
    if raw is None or str(raw).strip().lower() in ('none', 'null'):
        return None
    try:
        value = float(raw)
    except (ValueError, TypeError):
        return 0.2
    return value if math.isfinite(value) else 0.2


def _env(name: str, demo: bool, *, inherit: bool = True) -> str:
    if demo:
        override = os.getenv('SAYIT_WEB_DEMO_' + name, '').strip()
        if override or not inherit:
            return override
    return os.getenv('SAYIT_' + name, '').strip()


def profile(cfg: dict, demo: bool) -> Profile | None:
    llm = cfg.get('llm') or {}
    legacy_demo = ((cfg.get('web_demo') or {}).get('llm') or {}) if demo else {}
    split = any(k in llm for k in ('providers', 'desktop', 'web_demo'))
    enabled = llm.get('enabled', True)
    if not split:
        enabled = legacy_demo.get('enabled', enabled)
    if not enabled:
        return None
    if split:
        # In the split format an empty slot is an explicit opt-out, even with keys.
        slot = 'web_demo' if demo else 'desktop'
        selected = _env('LLM_PROVIDER', demo, inherit=False) or llm.get(slot)
        providers = llm.get('providers') or {}
    else:
        selected = (_env('LLM_PROVIDER', demo, inherit=False) or legacy_demo.get('provider')
                    or _env('LLM_PROVIDER', False) or llm.get('provider'))
        providers = llm
        if selected is None:
            for name in ('openai', 'azure', 'groq'):
                if name == 'azure' and not _env('AZURE_ENDPOINT', demo):
                    continue
                if _env(name.upper() + '_API_KEY', demo):
                    selected = name
                    break

    name = str(selected or '').strip().lower()
    if name not in ('openai', 'groq', 'azure', 'ollama'):
        return None
    section = providers.get(name) or {}
    override = (legacy_demo.get(name) or {}) if not split else {}

    def option(key: str, default=''):
        # Split slots share only credentials (including Azure's resource endpoint).
        env = f'{name}_{key}'.upper()
        explicit = _env(env, demo, inherit=False)
        if explicit:
            return explicit
        if key in override:
            return override[key]
        if demo and (not split or env == 'AZURE_ENDPOINT'):
            inherited = _env(env, False)
            if inherited:
                return inherited
        return section.get(key, default)

    key = _env(name.upper() + '_API_KEY', demo)
    if name != 'ollama' and not key:
        return None
    temperature = 0.2
    reasoning = ''
    if name == 'azure':
        endpoint = str(option('endpoint') or '').rstrip('/')
        model = option('deployment', 'gpt-4o')
        query = urlencode({'api-version': option('api_version', '2024-12-01-preview')})
        url = f"{endpoint}/openai/deployments/{quote(str(model), safe='')}/chat/completions?{query}"
    elif name == 'ollama':
        url = option('url', 'http://127.0.0.1:11434/api/generate')
        model = option('model', 'qwen2.5:7b')
    else:
        if name == 'openai':
            default_base, default_model = 'https://api.openai.com', 'gpt-4o-mini'
            temperature = _temperature(option('temperature', 0.2))
            reasoning = str(option('reasoning_effort') or '').strip().lower()
        else:
            default_base, default_model = 'https://api.groq.com/openai', 'qwen/qwen3-32b'
        url = str(option('base_url', default_base) or '').rstrip('/')
        if not url.endswith('/chat/completions'):
            url = url.removesuffix('/v1') + '/v1/chat/completions'
        model = option('model', default_model)

    try:
        endpoint = urlsplit(url)
        timeout = float(option('timeout_sec', 15))
    except (TypeError, ValueError):
        return None
    if not model or not math.isfinite(timeout) or timeout <= 0:
        return None
    if endpoint.scheme not in ('https', 'http') or not endpoint.hostname or endpoint.username:
        return None
    return Profile(name, model, url, key, timeout, temperature, reasoning)
