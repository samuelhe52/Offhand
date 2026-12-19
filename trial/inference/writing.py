import asyncio
import re
from pathlib import Path

import httpx

from .profiles import Profile, profile
from .prompts import messages, prompt_dir


class CleanupFailed(RuntimeError):
    def __init__(self, tokens: int = 0):
        super().__init__('Text cleanup failed')
        self.tokens = tokens


def _request(p: Profile, chat: list[dict]) -> tuple[dict, dict]:
    if p.provider == 'ollama':
        prompt = '\n\n'.join(item['content'] for item in chat)
        return {}, {'prompt': prompt, 'model': p.model, 'stream': False}
    body = {'messages': chat}
    if p.temperature is not None:
        body['temperature'] = p.temperature
    if p.provider == 'azure':
        body['max_tokens'] = 2048
        return {'api-key': p.key}, body
    body['model'] = p.model
    if p.reasoning:
        body['reasoning_effort'] = p.reasoning
    return {'Authorization': 'Bearer ' + p.key}, body


def _content(data: dict, provider: str) -> str:
    if provider == 'ollama':
        if data.get('done') is False or data.get('done_reason') == 'length':
            raise ValueError('Incomplete result')
        return data['response']
    choice = data['choices'][0]
    if choice.get('finish_reason') not in (None, 'stop') or choice['message'].get('refusal'):
        raise ValueError('Incomplete result')
    value = choice['message']['content']
    if isinstance(value, list):
        return ''.join(part['text'] for part in value if part.get('type') == 'text')
    return value


def _tokens(data: dict) -> int | None:
    usage = data.get('usage') or {}
    try:
        total = int(usage.get('total_tokens') or 0)
        if not total:
            sent = usage.get('prompt_tokens') or usage.get('input_tokens') or data.get('prompt_eval_count')
            received = usage.get('completion_tokens') or usage.get('output_tokens') or data.get('eval_count')
            total = max(0, int(sent or 0)) + max(0, int(received or 0))
    except (AttributeError, ValueError, TypeError, OverflowError):
        return None
    return total if 0 < total < 2**63 else None


def _output(raw: str) -> str:
    clean = re.sub(r'<think>.*?(?:</think>|\Z)', '', raw, flags=re.I | re.S)
    clean = re.sub(r'</?asr_text>', '', clean, flags=re.I)
    return re.sub(r'^\s*最终答案\s*[:：]?\s*', '', clean).strip()


class Polisher:
    def __init__(self, cfg: dict, *, transport: httpx.AsyncBaseTransport | None = None):
        self._profiles = {demo: profile(cfg, demo) for demo in (False, True)}
        shared = prompt_dir(cfg)
        demo = (cfg.get('web_demo') or {}).get('llm') or {}
        self._folders = {False: shared, True: Path(demo['prompt_dir']) if demo.get('prompt_dir') else shared}
        self._client = None
        if any(self._profiles.values()):
            # Load SSL_CERT_FILE / SSL_CERT_DIR separately from proxy discovery.
            if transport is None:
                transport = httpx.AsyncHTTPTransport(verify=httpx.create_ssl_context())
            self._client = httpx.AsyncClient(transport=transport, trust_env=False)

    def available(self, demo: bool) -> bool:
        return self._profiles[demo] is not None and self._client is not None

    async def close(self) -> None:
        if self._client is not None:
            await self._client.aclose()
            self._client = None

    async def clean(self, text: str, *, demo: bool, prompt: str, context: dict | None,
                    words: list[str] | None) -> dict:
        # Hotwords bias local recognition only. Never disclose a user's dictionary
        # to the writing provider or amend the desktop client's system prompt.
        p = self._profiles[demo]
        if p is None or self._client is None or not text.strip():
            raise CleanupFailed()
        tokens = 0
        try:
            chat = messages(self._folders[demo], text, demo, prompt, context)
            tokens = sum(len(item['content']) for item in chat)
            headers, body = _request(p, chat)
            async with asyncio.timeout(p.timeout):
                reply = await self._client.post(p.url, headers=headers, json=body, timeout=p.timeout)
            reply.raise_for_status()
            data = reply.json()
            # Refused and truncated completions can still be billable.
            billed = _tokens(data)
            if billed is not None:
                tokens = billed
            raw = _content(data, p.provider)
            if billed is None:
                tokens += len(raw)
            cleaned = _output(raw)
        except (httpx.HTTPError, TimeoutError, OSError, ValueError, TypeError, KeyError, IndexError, AttributeError):
            # Neither the response body nor the failing URL belongs in a client error.
            raise CleanupFailed(tokens) from None
        if not cleaned:
            raise CleanupFailed(tokens)
        return {'text': cleaned, 'provider': p.provider, 'model': p.model, 'tokens': tokens}
