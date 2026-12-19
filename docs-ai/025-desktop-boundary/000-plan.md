# 025 — Desktop ownership: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Related** | [Dictation](../014-native-dictation/000-plan.md) · [Providers](../018-recognition-routes/000-plan.md) · [Transfer](../020-backup-restore/000-plan.md) |

The renderer needs to know which profiles work, not their saved keys. Today the main window gets the keys on every settings refresh, implements its own completeness rules and maintains copies of Rust data shapes. The recording controller also calls the window framework directly.

## Boundaries

Rust owns saved credentials, provider eligibility, test destinations and recording decisions. The editor accepts a replacement secret or explicitly clears a saved one. Keeping a credential while changing models must never authorize a new endpoint. Continue to support the original full backup format; protecting IPC is not encryption of a user-exported file.

Generate the shared desktop contracts from Rust. Keep presentation, draft fields and localized errors in Svelte. Separate native recording orchestration from Tauri window and event delivery, without adding another process or server.

## Acceptance

Exercise saving, editing, clearing, restoring and testing profiles without returning a stored key to a WebView. Check the same endpoint and changed destinations, deleted profiles, optional keys and WebDAV. Preserve cancellation, History, late results, clipboard guards and the existing desktop controls. Use loopback services and isolated test profiles.
