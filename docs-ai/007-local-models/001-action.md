# 007 — Local recognition and model memory: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-08-06 | Replaced the local engine, added GPU acceleration and five model choices. | `4c7605e` |
| 2026-08-07 | Stopped status requests from blocking the UI during model load. | `b833d9f` |
| 2026-08-12 | Added Parakeet and Nemotron. | `900ffd7` |
| 2026-10-19 | Split long audio near pauses and switched to CPU after GPU errors. | `97bf4e1` |

Long inference could exceed the graphics watchdog deadline and disable subsequent local recognition. Chunk boundaries protect the device; they are not a measure of voiced time. `v0.2.7` offers Never or 10, 30 and 60 minutes of idle time. [Model lifetime](../017-model-lifetime/000-plan.md) changes the timer, not the download or fallback policy.
