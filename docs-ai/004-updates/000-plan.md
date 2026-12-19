# 004 — Updates without interrupted dictation: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-07-15 · reconstructed from project history |

An update can fail in the version already installed. The `0.0.8` updater could restart into another installation attempt, so the next release could not reliably deliver its own fix. Users needed a manual installer. Updates also had to stop closing the app as soon as a download finished.
