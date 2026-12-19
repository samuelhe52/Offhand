# 011 — macOS desktop support: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-11-03 · reconstructed from `v0.2.4` |
| **Related** | [Dictation](../001-dictation/000-plan.md) · [Paste recovery](../003-paste-recovery/000-plan.md) |

## Platform contract

The first Mac release targeted Apple silicon on macOS 14 or later. A shortcut must work from the target app, without bringing SayIt forward. The recording indicator must stay visible without taking keyboard focus. Showing a larger result card must not permanently change the position of the next indicator.

## Amendments

- 2026-12-20: [Background microphone access and positioning above the Dock](002-background-and-dock.md) records two local fixes outside the release tag.
