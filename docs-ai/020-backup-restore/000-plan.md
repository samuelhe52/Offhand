# 020 — Backups and restore: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Related** | [Standalone app](../028-standalone/000-plan.md) · [Desktop ownership](../025-desktop-boundary/000-plan.md) |

A backup can come from another machine, an older version or a damaged download. Restoring one must never lose data the user did not agree to replace.

## Decision

Preview a file before applying it. Full settings overwrite the included configuration. Selective settings merge: append new words to groups matched by name, update replacements by source text and give conflicting presets distinct names. Skip exact duplicates. Preserve unrelated entries, rule order and existing enablement.

A ZIP has the same meaning locally and over WebDAV. Before activation, show which collections the staged archive preserves, replaces or clears, and whether it includes audio. Require confirmation for that exact restore. If the data or destination changes, repeat the preview. An absent `history` preserves the destination records and their audio. A present array replaces History, even if empty. Never link a missing recording to a same-named file from another profile.

WebDAV can include audio without History. Restore these clips into a separate folder the user can open from the restore result. Do not invent History entries or overwrite an existing clip.

A microphone ID belongs to one machine. During restore, show that the user must confirm the current input or select another one. Never silently substitute a microphone. Keep local paths and WebDAV settings out of imports.

Use a distinct filename prefix on WebDAV and prune only files with that prefix.

Stage imports in a private directory. Reject unsafe paths and bad archives, validate records and recordings, then activate together. Preserve the previous state on failure.

## Acceptance

- Import selected JSON with matching, new and unrelated groups, rules and presets. No unrelated entry may change.
- Restore settings that name another machine's microphone. Verify the prompt and the device used on the next recording.
- Cancel before confirmation, replace a file after preview, interrupt activation and retry. No unconfirmed data may take effect.
- Restore all four combinations of History and audio locally and via WebDAV into a populated profile. Include explicitly empty History and a recording name collision.
- Set retention to one and run two backups. Unrelated files must survive.
