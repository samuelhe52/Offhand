# 019 — Desktop settings, overlay and History: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 3 · [Desktop](../README.md#new-implementation) |

Users need to change settings while dictating from a different app. Closing the main window cannot disable recording, scheduled backups or updates. The indicator must never steal the editor’s focus.

## Decision

Use Svelte 5 with TypeScript and Vite for the Tauri views. Keep first run, permissions, tray, shortcuts, appearance, captions, history, favorites, replay, corrections, statistics, diagnostics, notices and feedback. UI language and recognition language are independent. Use the system language or an explicit English or Simplified Chinese choice.

Explain the [speech threshold](../016-speech-time/000-plan.md) in seconds of speech. Put [model lifetime](../017-model-lifetime/000-plan.md) under local recognition and [paste feedback](../015-paste-feedback/000-plan.md) under insertion. Persist each setting. The visible value must reflect the effective state, not an initial default before storage loads.

## Acceptance

Test both languages, keyboard navigation, reduced motion, first launch, permissions, restart and settings restore. Exercise overlay transitions, the [Dock case](../011-macos/002-background-and-dock.md), shortcut conflicts, manual edits, canceled edits, re-transcription, expiry and deletion.

## Amendments

- 2026-12-20 · [Keep the original interface and copy](002-original-interface.md).
