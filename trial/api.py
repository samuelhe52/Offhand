from fastapi import FastAPI, Request
from starlette.concurrency import run_in_threadpool
from starlette.responses import JSONResponse

from .http_api import corrections, diagnostics, feedback, public
from .http_api.requests import RequestGuard, json_object, upload
from .http_api.storage import Rejection, Store


def install(app: FastAPI, cfg: dict) -> None:
    store = Store(cfg["data_dir"])
    admission = diagnostics.Admission()
    app.state.issue_upload_token = admission.issue
    app.add_middleware(RequestGuard, cfg=cfg)
    public.install(app, cfg)

    @app.exception_handler(Rejection)
    async def reject(request: Request, error: Rejection):
        return JSONResponse(error.body, error.status, headers={"Cache-Control": "no-store"})

    @app.post("/api/feedback")
    async def send_feedback(request: Request):
        body = await json_object(request)
        return await run_in_threadpool(feedback.save, store, request.state.request_ip, body)

    @app.post("/api/asr-corrections")
    async def correction(request: Request):
        async with upload(request, "audio") as (fields, file):
            return await run_in_threadpool(corrections.submit, store, request.state.request_ip, fields, file)

    @app.post("/api/asr-corrections/{correction_id}/withdraw")
    async def withdraw(correction_id: str, request: Request):
        body = await json_object(request)
        return await run_in_threadpool(corrections.withdraw, store, correction_id, body)

    @app.post("/api/diagnostics")
    async def report(request: Request):
        admission.check(request.state.request_ip, request.headers.get("authorization", ""))
        async with upload(request, "diagnostics") as (_, file):
            return await run_in_threadpool(diagnostics.submit, store, file)

    @app.get("/api/diagnostics/{ticket_id}")
    def ticket(ticket_id: str):
        return JSONResponse(diagnostics.status(store, ticket_id), headers={"Cache-Control": "no-store"})
