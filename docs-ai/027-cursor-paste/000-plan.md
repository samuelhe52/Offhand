# 027 — Paste at the cursor: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Related** | [Native dictation](../014-native-dictation/000-plan.md) |

Prowl exposes a focused terminal with a selection range but no writable Accessibility text attributes. SayIt rejected it before copying. Users also switch apps while they dictate. Stopping dictation authorizes one delivery to the current keyboard recipient. Escape cancels it. The original selection can inform AI work but must not dictate where the answer goes.

Use [VoiceInk’s macOS approach](https://github.com/Beingpax/VoiceInk/tree/7d458f065bad343a1713500d9242e8583d4f8e14/VoiceInk/Infrastructure/SystemIntegration/Paste): a normal Command-V by default, with AppleScript, Unicode and remote keyboard options. Infer consumption from clipboard reads, not cursor position. An early read is inconclusive and silent. Never retry automatically.

Copy before checking permission, even for typing methods. Keep the full transcript on failure or uncertainty. Restore only on success if the user opted in and no new copy intervened. Keep saved preferences, but default restoration off for new profiles. Windows keeps its existing paste commands.

Exercise focus changes, cancellation, denied access, early and late reads, restoration with rich content, competing copies and the four delivery methods. Check both feedback settings with History off.

## Amendments

- Updated 2026-12-24: which Windows editors accept a paste — see [002-windows-editors.md](002-windows-editors.md)
