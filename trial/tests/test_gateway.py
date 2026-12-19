from fastapi.testclient import TestClient
import pytest
from trial import main


@pytest.fixture
def private(tmp_path, monkeypatch):
    monkeypatch.setattr(main, 'ROOT', tmp_path)
    root = tmp_path / 'site/dist'
    (root / 'zh').mkdir(parents=True)
    (root / 'index.html').write_text('English')
    (root / 'zh/index.html').write_text('中文')
    (root / 'admin').write_text('private file')
    (tmp_path / 'private').write_text('private credential')
    (root / 'link').symlink_to(tmp_path / 'private')
    cfg = {'data_dir': str(tmp_path / 'data'), 'llm': {'enabled': False},
           'paths': {'releases_dir': str(tmp_path / 'releases')}}
    with TestClient(main.create_app(cfg), follow_redirects=False) as client:
        yield client


def test_locale_and_disabled_engine(private):
    assert private.get('/').text == 'English'
    assert private.get('/zh?key=2').headers['location'] == '/zh/?key=2'
    assert private.get('/zh/').text == '中文'
    assert private.get('/healthz').json() == {'status':'ok','ok': True, 'asr': False, 'llm': False}
    assert private.get('/api/public/config').json()['web_demo']['enabled'] is False
    with private.websocket_connect('/ws/transcribe') as conn:
        assert not conn.receive_json()['asr']
        conn.send_json({'cmd': 'request_upload_token'})
        assert conn.receive_json()['token']


@pytest.mark.parametrize('path',['/not-exist-page','/a/b/c'])
def test_unknown_page_falls_back_to_english(private,path):
    response=private.get(path)
    assert response.status_code==200 and response.text=='English'
    assert private.get('/assets/missing.js').status_code==404


def test_local_development_origin_is_opt_in(tmp_path):
    origin='http://localhost:1420'
    for value in (False,True):
        cfg={'data_dir':str(tmp_path), 'server':{'allow_desktop_dev':value}}
        with TestClient(main.create_app(cfg)) as client:
            with client.websocket_connect('/ws/transcribe',headers={'Origin':origin}) as ws:
                assert (ws.receive_json()['client']=='desktop') is value
            assert ('access-control-allow-origin' in client.get('/healthz',headers={'Origin':origin}).headers) is value


def test_legacy_desktop_origins_and_html_revalidation(private):
    for origin in ('http://tauri.localhost', 'tauri://localhost', 'https://tauri.localhost'):
        assert private.get('/healthz', headers={'origin': origin}).headers['access-control-allow-origin'] == origin
    assert 'access-control-allow-origin' not in private.get('/healthz', headers={'origin': 'https://unrelated.invalid'}).headers
    for path in ['/', '/zh/']:
        assert 'no-cache' in private.get(path).headers['cache-control']


def test_demo_switch_disables_config_and_admission(tmp_path,monkeypatch):
    monkeypatch.setenv('SAYIT_WEB_DEMO_ENABLED', 'false')
    with TestClient(main.create_app({'data_dir': str(tmp_path),'web_demo':{'enabled':True}}, engine=object())) as client:
        assert not client.get('/api/public/config').json()['web_demo']['enabled']
        with client.websocket_connect('/ws/transcribe?client=web_demo') as ws:
            ws.receive_json()
            ws.send_json({'cmd':'start'})
            assert ws.receive_json()['type']=='error'


@pytest.mark.parametrize('route', ['/admin', '/link', '/%2e%2e/private', '/.%2e%5Cprivate', '/%00', '/docs', '/openapi.json', '/api/admin'])
def test_static_files_never_expose_private_routes(private, route):
    assert private.get(route).status_code in {400, 404}
