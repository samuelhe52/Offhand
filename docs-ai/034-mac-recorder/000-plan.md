# 034 — Mac recorder across Spaces: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-28 |
| **Related** | [Native window](../029-flutter/003-mac-app.md), [pill input](../030-interface/008-pill-input.md), [paste transition](../030-interface/006-paste-transition.md) |

## Background

While recording the screen, the maintainer saw the pill slide away with one desktop and stay absent on the next. Returning to the first desktop showed the same recording with a later elapsed time. The clip establishes a visibility problem, not why capture matters. The old panel already requested all Spaces. Replacing it only between dictations cannot repair a switch mid-turn.

## Design

Swift should configure the panel before showing it, without passing a window pointer through Rust. Keep the fixed host, status-bar level, focus and mouse rules. Opt into joining other apps’ sets and prevent hiding with the app. Respond to active Space changes without polling. Keep the display chosen at the start of the turn unless it goes away; refresh placement after wake or display changes.

Give each dictation a fresh panel, including when it interrupts an exit animation. [VoiceInk](https://github.com/Beingpax/VoiceInk/blob/83c3e45cfc01fbdca742efaed2d99020a5b12265/VoiceInk/Features/Recording/Presentation/MiniWindowManager.swift#L35-L58) found that a reused window could report itself visible despite no longer rendering. That is a separate risk, not an established cause of this recording.

## Validation

Exercise native panel presentation, Space changes with screen capture, display and wake notifications, card and insertion exits, and rapid restarts. Check that the panel never takes focus, reappears after dismissal, or changes displays just because the pointer moved.
