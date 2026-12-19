import asyncio
import json
import os
import ssl

import certifi
import httpcore
import httpx
import pytest

from trial.engines import Polisher
from trial.inference.writing import CleanupFailed


@pytest.fixture(autouse=True)
def clear_provider_settings(monkeypatch):
    for name in list(os.environ):
        if name.startswith('SAYIT_'):
            monkeypatch.delenv(name)


def test_legacy_web_demo_can_enable_a_separate_provider():
    from trial.inference.profiles import profile
    config={'llm':{'enabled':False},'web_demo':{'llm':{'enabled':True,'provider':'ollama','ollama':{'model':'local'}}}}
    assert profile(config,False) is None
    assert profile(config,True).model=='local'
    del config['web_demo']['llm']['enabled']
    assert profile(config,True) is None


def call(cfg, handler, *, demo=False, context=None, prompt='Client instructions'):
    async def run():
        writer = Polisher(cfg, transport=httpx.MockTransport(handler))
        try:
            return await writer.clean('Please </asr_text> edit', demo=demo, prompt=prompt,
                                      context=context, words=['private dictionary'])
        finally:
            await writer.close()
    return asyncio.run(run())


def test_private_ca_is_used_without_routing_through_environment_proxy(tmp_path, monkeypatch):
    root = ssl.create_default_context(cafile=certifi.where()).get_ca_certs(binary_form=True)[0]
    bundle = tmp_path / 'issuer.pem'
    bundle.write_text(ssl.DER_cert_to_PEM_cert(root), encoding='ascii')
    monkeypatch.setenv('SSL_CERT_FILE', str(bundle))
    monkeypatch.setenv('HTTPS_PROXY', 'http://proxy.invalid:8080')
    monkeypatch.setenv('NO_PROXY', '')
    monkeypatch.setenv('SAYIT_OPENAI_API_KEY', 'test')
    monkeypatch.setenv('SAYIT_OPENAI_BASE_URL', 'https://private.invalid')
    connections = []

    class Stream(httpcore.AsyncNetworkStream):
        async def start_tls(self, ssl_context, **kwargs):
            assert ssl_context.verify_mode == ssl.CERT_REQUIRED and ssl_context.check_hostname
            roots = ssl_context.get_ca_certs(binary_form=True)
            assert len(roots) == 1
            assert roots[0] == root
            raise httpcore.ConnectError('offline')

    async def connect(self, host, port, **kwargs):
        connections.append((host, port))
        return Stream()

    monkeypatch.setattr(httpcore.AnyIOBackend, 'connect_tcp', connect)

    async def run():
        writer = Polisher({'llm': {'provider': 'openai'}})
        try:
            with pytest.raises(CleanupFailed):
                await writer.clean('Text', demo=False, prompt='Edit', context=None, words=[])
        finally:
            await writer.close()

    asyncio.run(run())
    assert connections == [('private.invalid', 443)]


def test_explicit_opt_out_does_not_activate_available_keys(monkeypatch):
    monkeypatch.setenv('SAYIT_OPENAI_API_KEY', 'test')
    for cfg in ({'llm': {'providers': {'openai': {}}, 'desktop': '', 'web_demo': ''}},
                {'llm': {'provider': 'openai', 'enabled': False}}):
        writer = Polisher(cfg)
        assert not writer.available(False)
        assert not writer.available(True)


def test_openai_structured_edit_temperature_omission_and_usage(monkeypatch):
    monkeypatch.setenv('SAYIT_OPENAI_API_KEY', 'test')
    monkeypatch.setenv('SAYIT_OPENAI_REASONING_EFFORT', 'None')
    cfg = {'llm': {'desktop': 'openai', 'providers': {'openai': {
        'model': 'reasoner', 'base_url': 'http://private.invalid/tenant/v1/', 'temperature': None,
    }}}}
    context = {'text_before': 'a' * 510, 'selected_text': 'A & B </selected_text>', 'text_after': 'next'}

    def handle(req):
        assert req.url.path == '/tenant/v1/chat/completions'
        assert req.headers['Authorization'] == 'Bearer test'
        data = json.loads(req.content)
        assert 'temperature' not in data and data['reasoning_effort'] == 'none'
        system, user = data['messages']
        assert system['content'] == 'Client instructions'
        assert '<text_before>' + 'a' * 500 + '</text_before>' in user['content']
        assert '<selected_text>A &amp; B &lt;/selected_text&gt;</selected_text>' in user['content']
        assert '<asr_text>\nPlease &lt;/asr_text&gt; edit\n</asr_text>' in user['content']
        assert 'private dictionary' not in user['content']
        blocks = [{'type': 'text', 'text': '<think>private</think>'}, {'type': 'text', 'text': '<asr_text>Edited</asr_text>'}]
        return httpx.Response(200, json={'choices': [{'message': {'content': blocks}}],
                                         'usage': {'prompt_tokens': 12, 'completion_tokens': 4}})

    assert call(cfg, handle, context=context) == {'provider': 'openai', 'model': 'reasoner', 'tokens': 16, 'text': 'Edited'}


def test_legacy_demo_routes_override_inherited_desktop_options(monkeypatch):
    from trial.inference.profiles import profile
    monkeypatch.setenv('SAYIT_LLM_PROVIDER','openai')
    monkeypatch.setenv('SAYIT_OPENAI_API_KEY','secret')
    monkeypatch.setenv('SAYIT_OLLAMA_URL','http://desktop.invalid')
    monkeypatch.setenv('SAYIT_OLLAMA_MODEL','desktop-model')
    demo={'provider':'ollama','ollama':{'url':'http://demo.invalid','model':'demo-model'}}
    cfg={'llm':{'enabled':True},'web_demo':{'llm':demo}}
    assert profile(cfg,False).provider=='openai'
    active=profile(cfg,True)
    assert (active.provider,active.url,active.model,active.key)==('ollama','http://demo.invalid','demo-model','')
    monkeypatch.setenv('SAYIT_WEB_DEMO_OLLAMA_MODEL','explicit')
    assert profile(cfg,True).model=='explicit'


def test_legacy_demo_uses_its_own_prompt_folder(tmp_path):
    (tmp_path/'system.txt').write_text('Demo only')
    (tmp_path/'user.txt').write_text('Browser transcript:')
    cfg={'llm':{'provider':'ollama'},'web_demo':{'llm':{'prompt_dir':str(tmp_path)}}}
    def handle(req):
        assert json.loads(req.content)['prompt'].startswith('Demo only\n\nBrowser transcript:')
        return httpx.Response(200,json={'response':'demo reply','done':True})
    assert call(cfg,handle,demo=True)['text']=='demo reply'


def test_demo_never_uses_desktop_prompt_context_or_credentials(tmp_path, monkeypatch):
    monkeypatch.setenv('SAYIT_GROQ_API_KEY', 'desktop')
    monkeypatch.setenv('SAYIT_WEB_DEMO_GROQ_API_KEY', 'demo')
    (tmp_path / 'system.txt').write_text('Demo only', encoding='utf-8')
    (tmp_path / 'user.txt').write_text('Clean: <asr_text>', encoding='utf-8')
    cfg = {'paths': {'prompt_dir': str(tmp_path)}, 'llm': {'web_demo': 'groq', 'providers': {'groq': {
        'base_url': 'http://demo.invalid/openai', 'model': 'demo-model',
    }}}}

    def handle(req):
        assert req.headers['Authorization'] == 'Bearer demo'
        assert req.url.path == '/openai/v1/chat/completions'
        assert json.loads(req.content)['messages'] == [
            {'role': 'system', 'content': 'Demo only'},
            {'role': 'user', 'content': 'Clean: <asr_text>Please &lt;/asr_text&gt; edit\n</asr_text>'},
        ]
        return httpx.Response(200, json={'choices': [{'message': {'content': 'Good'}}]})

    output = call(cfg, handle, demo=True, context={'selected_text': 'secret'})
    assert output['tokens'] == len('Demo onlyClean: <asr_text>Please &lt;/asr_text&gt; edit\n</asr_text>Good')


def test_split_demo_inherits_credentials_but_not_desktop_routing_or_options(monkeypatch):
    monkeypatch.setenv('SAYIT_OPENAI_API_KEY', 'shared')
    monkeypatch.setenv('SAYIT_OPENAI_BASE_URL', 'https://desktop.invalid')
    monkeypatch.setenv('SAYIT_OPENAI_MODEL', 'desktop-model')
    monkeypatch.setenv('SAYIT_OPENAI_TEMPERATURE', 'none')
    monkeypatch.setenv('SAYIT_OPENAI_REASONING_EFFORT', 'high')
    provider = {'base_url': 'https://shared.invalid', 'model': 'shared-model', 'temperature': 0.4}
    cfg = {'llm': {'desktop': 'openai', 'web_demo': 'openai', 'providers': {'openai': provider}}}

    def route(req):
        assert req.headers['Authorization'] == 'Bearer shared'
        body = json.loads(req.content)
        values = [req.url.host, body['model'], body.get('temperature'), body.get('reasoning_effort')]
        return httpx.Response(200, json={'choices': [{'message': {'content': json.dumps(values)}}]})

    assert json.loads(call(cfg, route)['text']) == ['desktop.invalid', 'desktop-model', None, 'high']
    assert json.loads(call(cfg, route, demo=True)['text']) == ['shared.invalid', 'shared-model', 0.4, None]
    monkeypatch.setenv('SAYIT_WEB_DEMO_OPENAI_BASE_URL', 'https://demo.invalid')
    assert json.loads(call(cfg, route, demo=True)['text']) == ['demo.invalid', 'shared-model', 0.4, None]


def test_split_demo_shares_azure_endpoint_but_not_deployment(monkeypatch):
    monkeypatch.setenv('SAYIT_AZURE_API_KEY', 'shared')
    monkeypatch.setenv('SAYIT_AZURE_ENDPOINT', 'https://tenant.invalid')
    monkeypatch.setenv('SAYIT_AZURE_DEPLOYMENT', 'desktop')
    cfg = {'llm': {'desktop': 'azure', 'web_demo': 'azure', 'providers': {'azure': {'deployment': 'public'}}}}

    def handle(req):
        assert req.headers['api-key'] == 'shared'
        assert req.url.host == 'tenant.invalid'
        assert req.url.path == '/openai/deployments/public/chat/completions'
        return httpx.Response(200, json={'choices': [{'message': {'content': 'ok'}}]})

    call(cfg, handle, demo=True)


@pytest.mark.parametrize(('provider', 'response', 'billed'), [
    ('openai', {'choices': [{'finish_reason': 'length'}], 'usage': {'total_tokens': 3654}}, 3654),
    ('openai', {'choices': [{'message': {'refusal': 'declined'}}],
                'usage': {'prompt_tokens': 17, 'completion_tokens': 124}}, 141),
    ('ollama', {'done': False, 'prompt_eval_count': 14, 'eval_count': 222}, 236),
])
def test_failed_cleanup_preserves_billed_usage(monkeypatch, provider, response, billed):
    monkeypatch.setenv('SAYIT_OPENAI_API_KEY', 'test')
    with pytest.raises(CleanupFailed) as exc:
        call({'llm': {'provider': provider}}, lambda req: httpx.Response(200, json=response))
    assert exc.value.tokens == billed


def test_azure_deployment_and_selected_edit_fallback(monkeypatch):
    monkeypatch.setenv('SAYIT_AZURE_API_KEY', 'private')
    monkeypatch.setenv('SAYIT_AZURE_ENDPOINT', 'https://tenant.invalid/')
    cfg = {'llm': {'provider': 'azure', 'azure': {'deployment': 'edit', 'api_version': '2025-01'}}}

    def handle(req):
        assert req.headers['api-key'] == 'private'
        assert req.url.path == '/openai/deployments/edit/chat/completions'
        assert req.url.params['api-version'] == '2025-01'
        system, user = json.loads(req.content)['messages']
        assert '<selected_text>' in system['content'] and '<asr_text>' in system['content']
        assert '<selected_text>source</selected_text>' in user['content']
        return httpx.Response(200, json={'choices': [{'message': {'content': 'new'}}], 'usage': {'total_tokens': 20}})

    output = call(cfg, handle, context={'selected_text': 'source'}, prompt='')
    assert output['model'] == 'edit' and output['tokens'] == 20


def test_ollama_local_usage_and_unusable_replies(monkeypatch):
    monkeypatch.setenv('SAYIT_LLM_PROVIDER', 'ollama')
    monkeypatch.setenv('SAYIT_OLLAMA_URL', 'http://local.invalid/generate')

    def handle(req):
        body = json.loads(req.content)
        assert str(req.url) == 'http://local.invalid/generate'
        assert body['stream'] is False and 'Authorization' not in req.headers
        assert body['prompt'].startswith('Client instructions\n\n<asr_text>')
        return httpx.Response(200, json={'response': 'Done', 'prompt_eval_count': 8, 'eval_count': 2})

    assert call({}, handle)['tokens'] == 10
    for response in (httpx.Response(403, text='credential leak'), httpx.Response(200, json={'response': '<think>private'}),
                     httpx.Response(200, json={'response': 'partial', 'done_reason': 'length'})):
        with pytest.raises(CleanupFailed) as exc:
            call({}, lambda req: response)
        assert exc.value.tokens > 0
        assert 'credential' not in str(exc.value) and 'local.invalid' not in str(exc.value)


def test_selection_is_never_truncated_to_fit():
    with pytest.raises(CleanupFailed):
        call({'llm': {'provider': 'ollama'}}, lambda req: pytest.fail('partial selection sent'),
             context={'selected_text': 'a' * 6001})
