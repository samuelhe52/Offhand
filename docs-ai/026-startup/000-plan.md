# 026 — Startup: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Related** | [Release comparison](../024-release-comparison/000-plan.md) · [Model lifetime](../017-model-lifetime/000-plan.md) |

The rewrite finishes repeated transcriptions quickly but takes longer to produce the first one after launch. Start local model verification and warmup once the single-instance check has passed, while the native window and menus are still being created. Let microphone discovery run alongside the other startup requests.

Keep the same weight checks, idle policy and decoder. Compare time to usable controls and to the first correct History result. A shorter wait in the window alone is not an improvement if it delays the transcript.
