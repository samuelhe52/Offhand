# 009 — Recording recovery across disconnects: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-09-09 · reconstructed from project history |

Saving a clip only when recognition returns loses it precisely when it is most useful: after a timeout or disconnect. If History and audio retention are on, a completed recording must survive recognition failure. A user cancellation is a different outcome.
