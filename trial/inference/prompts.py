from html import escape
from pathlib import Path


_BUILTIN = Path(__file__).resolve().parents[1] / 'prompts'


def prompt_dir(cfg: dict) -> Path:
    return Path((cfg.get('paths') or {}).get('prompt_dir') or (cfg.get('llm') or {}).get('prompt_dir') or _BUILTIN)


def hotwords(cfg: dict) -> list[str]:
    path = prompt_dir(cfg) / 'hotwords.txt'
    if not path.is_file():
        return []
    return [line for raw in path.read_text(encoding='utf-8-sig').splitlines()
            if (line := raw.strip()) and not line.startswith('#')]


def _read(folder: Path, name: str) -> str:
    source = folder / name
    if not source.is_file():
        source = _BUILTIN / name
    return source.read_text(encoding='utf-8-sig').strip()


def messages(folder: Path, text: str, demo: bool, prompt: str, context: dict | None) -> list[dict]:
    spoken = escape(text)
    if demo:
        system = _read(folder, 'system.txt')
        prefix = _read(folder, 'user.txt')
        user = prefix + spoken
        if '<asr_text>' in prefix:
            user += '\n</asr_text>'
    else:
        ctx = context or {}
        selected = ctx.get('selected_text') or ''
        # An edit replaces the entire selection. A partial edit could delete text.
        if ctx.get('selection_truncated') or len(selected) > 6000 or '\0' in selected:
            raise ValueError('Incomplete selection')
        system = prompt or _read(folder, 'selection.txt' if selected else 'system.txt')
        before = (ctx.get('text_before') or '')[-500:]
        after = (ctx.get('text_after') or '')[:300]
        user = f'<asr_text>\n{spoken}\n</asr_text>'
        if before or after or selected:
            source = escape((ctx.get('source') or '')[:64])
            user = (
                f'<text_context source="{source}">\n'
                f'<text_before>{escape(before)}</text_before>\n'
                f'<selected_text>{escape(selected)}</selected_text>\n'
                f'<text_after>{escape(after)}</text_after>\n'
                f'</text_context>\n{user}'
            )
    return [{'role': 'system', 'content': system}, {'role': 'user', 'content': user}]
