"""The TLS entry point and loopback HTTP share exactly the same route boundary."""
import re
from pathlib import Path
from starlette.concurrency import run_in_threadpool
from urllib.parse import unquote_to_bytes

from starlette.responses import PlainTextResponse, RedirectResponse
from starlette.staticfiles import StaticFiles


def _missing_page(root: Path, path: str) -> bool:
    if not re.fullmatch(r'/[\w/-]+', path) or path.split('/', 2)[1] in {'api', 'assets', 'img', 'fonts'}:
        return False
    candidate = root / path.lstrip('/')
    return candidate.resolve().is_relative_to(root.resolve()) and not candidate.exists()


class Gateway:
    def __init__(self, app, *, site):
        self.app = app
        self.site = StaticFiles(directory=site, html=True) if site.is_dir() else None

    async def __call__(self, scope, receive, send):
        if scope['type'] == 'lifespan':
            return await self.app(scope, receive, send)
        path = scope['path']
        raw = scope.get('raw_path', b'')
        if scope['type'] == 'websocket':
            if path == '/ws/transcribe':
                return await self.app(scope, receive, send)
            return await send({'type': 'websocket.close', 'code': 1008})
        try:
            unquote_to_bytes(raw).decode('utf-8')
            malformed = re.search(rb'%(?![0-9a-fA-F]{2})', raw) or '\0' in path
        except UnicodeDecodeError:
            malformed = True
        if malformed:
            response = PlainTextResponse('Bad Request', status_code=400)
        elif ('\\' in path or path.startswith('//') or any(p.startswith('.') for p in path.split('/'))
              or path.split('/', 2)[1] in {'admin', 'docs', 'openapi.json', 'redoc', 'ws'}):
            response = PlainTextResponse('Not Found', status_code=404)
        elif path == '/healthz' or path.startswith('/api/'):
            return await self.app(scope, receive, send)
        elif self.site is None or scope['method'] not in ('GET', 'HEAD'):
            response = PlainTextResponse('Not Found', status_code=404)
        elif path == '/zh':
            query = scope['query_string'].decode('latin-1')
            response = RedirectResponse('/zh/' + ('?' + query if query else ''), status_code=301)
        else:
            # StaticFiles resolves the real path (including the directory index).
            # Static requests bypass the API's per-address upload bucket.
            from starlette.exceptions import HTTPException
            try:
                response = await self.site.get_response(self.site.get_path(scope), scope)
                response.headers['Cache-Control'] = 'no-cache'
            except HTTPException as error:
                if error.status_code != 404:
                    raise
                response = PlainTextResponse('Not Found', status_code=404)
                if await run_in_threadpool(_missing_page, self.site.directory, path):
                    try:
                        response = await self.site.get_response('index.html', scope)
                        response.headers['Cache-Control'] = 'no-cache'
                    except HTTPException as fallback:
                        if fallback.status_code != 404:
                            raise
        await response(scope, receive, send)
