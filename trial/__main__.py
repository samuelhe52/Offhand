import logging
import os
import uvicorn

from .main import config, create_app


def serve():
    cfg = config()
    logging.basicConfig(level=logging.WARNING)
    logging.getLogger('sayit.guard').setLevel(logging.INFO)
    cert = os.getenv('TLS_CERT_FILE')
    key = os.getenv('TLS_KEY_FILE')
    if bool(cert) != bool(key):
        raise SystemExit('Set both TLS_CERT_FILE and TLS_KEY_FILE for HTTPS')
    port = int(os.getenv('HTTPS_PORT', '8443') if key else os.getenv('PORT', '8000'))
    uvicorn.run(create_app(cfg), host=os.getenv('SAYIT_BIND', '127.0.0.1'), port=port,
                proxy_headers=False, server_header=False, access_log=False,
                ssl_certfile=cert, ssl_keyfile=key, ws_max_size=10 * 1024 * 1024,
                ws_max_queue=4, ws_per_message_deflate=False)


if __name__ == '__main__':
    serve()
