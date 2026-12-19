from contextlib import asynccontextmanager
import os
from pathlib import Path

from dotenv import load_dotenv
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
import yaml

from . import api, stream
from .gateway import Gateway
from .engines import Polisher, engine_for

ROOT = Path(__file__).resolve().parent.parent


def config():
    load_dotenv(ROOT / '.env')
    path = Path(os.environ.get('SAYIT_CONFIG', ROOT / 'trial/config.yaml'))
    if not path.exists() and 'SAYIT_CONFIG' not in os.environ:
        path = ROOT / 'trial/config.example.yaml'
    with path.open(encoding='utf-8') as source:
        return yaml.safe_load(source)


def create_app(cfg=None, engine=None, polisher=None):
    cfg = dict(config() if cfg is None else cfg)
    cfg.setdefault('data_dir', 'runtime/private')
    if 'SAYIT_WEB_DEMO_ENABLED' in os.environ:
        flag = os.environ['SAYIT_WEB_DEMO_ENABLED'].strip().lower()
        cfg['web_demo'] = {**(cfg.get('web_demo') or {}), 'enabled': flag in {'true','1','yes','on'}}
    paths = cfg['paths'] = dict(cfg.get('paths') or {})
    paths.setdefault('releases_dir', 'runtime/releases')
    site = ROOT / 'site/dist'
    if any(Path(path).resolve().is_relative_to(site.resolve()) for path in (cfg['data_dir'], paths['releases_dir'])):
        raise ValueError('Keep service storage outside the public website')
    if engine is None:
        engine = engine_for(cfg)
    if polisher is None:
        polisher = Polisher(cfg)

    @asynccontextmanager
    async def lifespan(app):
        try:
            yield
        finally:
            await polisher.close()

    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)
    app.state.config, app.state.engine, app.state.polisher = cfg, engine, polisher

    @app.get('/healthz')
    def health():
        return {'status':'ok', 'ok': True, 'asr': engine is not None, 'llm': polisher.available(demo=False)}

    api.install(app, cfg)
    stream.install(app, cfg, engine, polisher)
    allowed = (cfg.get('server') or {}).get('cors_origins', list(stream.desktop_origins(cfg)))
    if allowed:
        app.add_middleware(CORSMiddleware, allow_origins=allowed, allow_methods=['GET', 'POST'],
                           allow_headers=['Content-Type', 'Authorization'])
    app.add_middleware(Gateway, site=site)
    return app
