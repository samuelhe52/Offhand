# 008 — When and where to run cleanup: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-08-18 | Added the short-recording threshold and context-aware writing. | `00b04c8` |
| 2026-08-30 | Let the desktop call the selected AI provider while the server handles recognition. | `4015cf8` |
| 2026-10-19 | Allowed a separate AI profile for selection edits. | `def0c6e` |
| 2026-12-01 | Reported unavailable server cleanup and switched to configured client AI when available. | `b946c56` |

With client cleanup, the speech server does not need the AI key, prompt or editor text. In `v0.2.7`, `resolveAiPolicy` compares the minimum to captured audio duration. A zero threshold removes that minimum. [Speech time](../016-speech-time/000-plan.md) changes the measurement for automatic cleanup without changing which service receives it.
