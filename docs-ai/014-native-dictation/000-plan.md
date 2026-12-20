# 014 — Native dictation: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 1 · [Dictation](../README.md#new-implementation) |

The main window currently starts recording, so a hidden WebKit page can keep a global shortcut waiting for focus. The [local macOS patch](../011-macos/002-background-and-dock.md) identifies the failure, not the new architecture.

## Decision

Let the Rust app own the shortcut, microphone, active turn and permission to insert. Begin with one local model and a real editor. Use CPAL for native capture, preserve device choice and noise suppression, and feed recognition from one normalized audio stream. Tauri 2 delivers state and level events to the UI. The main window need not exist.

Keep the target from the start of the turn. Recheck it before insertion. **On macOS this rule is superseded by [027](../027-cursor-paste/000-plan.md).** An older result cannot insert after a new turn or cancellation. A recognition timeout, the late-result grace period and an insertion timeout have different effects. Honor [recording retention](../009-recording-recovery/000-plan.md) independently of insertion.

## Acceptance

Exercise hold, toggle, Escape, sleep, unplug, denied access and retry. Record twice with the window hidden. Verify one insertion and one History item, subject to retention. Test duplicate and late results, clipboard changes and the two Mac regressions. Compare shortcut-to-first-audio, stop-to-insert and memory against the same reference input.
