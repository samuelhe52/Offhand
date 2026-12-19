# 020 — Moving to the fork through backups: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 3 · [Desktop](../README.md#new-implementation) |

Use the [existing backup tools](../005-backup-formats/000-plan.md) only. The user exports from the old app and explicitly imports into the fork. Do not scan for or copy an installed profile, open its live database or add a first-run transfer wizard.

## Decision

Preview JSON before applying it. Full settings overwrite the included configuration. Selective settings merge: append new words to groups matched by name, update replacements by source text and give conflicting presets distinct names. Skip exact duplicates. Preserve unrelated entries, rule order and existing enablement.

A ZIP has the same meaning locally and over WebDAV. Before activation, show which collections the staged archive preserves, replaces or clears, and whether it includes audio. Require confirmation for that exact restore. If the data or destination changes, repeat the preview. An absent `history` preserves the destination records and their audio. A present array replaces History, even if empty. Never link a missing recording to a same-named file from another profile.

WebDAV can include audio without History. Restore these clips into a separate folder the user can open from the restore result. Keep them unlinked. Do not invent History entries or overwrite an existing clip. Explain that the full local ZIP is the choice for linked playback.

A specific legacy `selectedMic` is a WebView device ID, not a native microphone ID. Keep the fork’s input selection. During restore, show that the user must confirm that input or select another one. Never silently substitute a microphone.

Keep device identity, backend address, update state and local paths out of imports. Never import `asrCorrectionConsentVersion`. Require fresh consent naming the receiving server before the first correction upload, and again if the server or terms change. Do not silently send a restored feedback queue to another server.

Treat the original WebDAV folder as a read-only source. Confirm a separate fork folder before any manual or scheduled writes. Use a distinct filename prefix and prune only fork backups in that folder. The original app counts every `sayit-backup-*.zip` toward its retention limit.

An old History record may carry `asrCorrectionId` without the submitting installation’s `deviceId`. The server requires that identity for withdrawal. Show the submission as imported and direct the user to withdraw from the original installation on the original server. Do not send a withdrawal to the fork’s server or report success based on a missing record there.

Stage imports in the fork’s private directory. Reject unsafe paths and bad archives, validate records and recordings, then activate together. Preserve both the original app and the fork’s previous state on failure. No reverse synchronization. [Model lifetime](../017-model-lifetime/000-plan.md) and [paste feedback](../015-paste-feedback/000-plan.md) define old-setting defaults.

## Acceptance

- Import selected JSON with matching, new and unrelated groups, rules and presets. Compare the preview and result. No unrelated entry may change.
- Restore settings with a legacy microphone ID into a profile with a different active input. Verify the prompt and the device used on the next recording.
- Cancel before confirmation, replace a file after preview, interrupt activation and retry. No unconfirmed data may take effect. Reopen the original and play a restored clip from the fork after isolating its source.
- Restore all four combinations of History and audio locally and via WebDAV into a populated profile. Include explicitly empty History and a recording name collision.
- Restore a submitted correction and a saved consent flag. Neither authorizes a request. Decline the first new submission and confirm that nothing leaves the device.
- Set retention to one and run two fork backups. The original archives and unrelated files must survive.
