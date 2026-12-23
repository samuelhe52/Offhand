# 026 — Startup: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Related** | [Model lifetime](../017-model-lifetime/000-plan.md) |

Repeated transcriptions finish quickly but the first one after launch is slow. Try starting local model verification and warmup once the single-instance check has passed, while the native window and menus are still being created, and letting microphone discovery run alongside the other startup requests.

Keep the same weight checks, idle policy and decoder. Compare time to usable controls and to the first correct History result. A shorter wait in the window alone is not an improvement if it delays the transcript.
