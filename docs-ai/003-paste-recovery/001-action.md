# 003 — Paste recovery and the clipboard: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-07-08 | Addressed console and editor insertion failures and duplicate instances. | `ff03577` |
| 2026-07-12 | Added optional clipboard restoration, on by default. | `7aedf66` |
| 2026-07-18 | Excluded dictated text from Windows clipboard history and sync. | `e9f0859` |
| 2026-10-19 | Added exclusion markers for third-party clipboard managers. | `c813028` |

`v0.2.7` uses a transcript card when it cannot confirm insertion. Clipboard restoration must also preserve images and files, not just text. The user may copy something else while insertion is in progress, so restoration must respect a newer clipboard value. [Optional feedback](../015-paste-feedback/000-plan.md) changes the notification, not who owns the clipboard.
