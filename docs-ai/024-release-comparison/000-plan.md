# 024 — Release comparison: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Related** | [Local model lifetime](../017-model-lifetime/000-plan.md) · [Compatibility baseline](../013-compatibility/000-plan.md) |

## What to compare

Use macOS release packages built from `v0.2.7` and the fork, with the same SenseVoice Small Q8_0 weights, automatic acceleration and both fixture recordings. Launch each in an isolated home. Separate time to the first usable control, the first transcription, repeated transcription and idle memory. Check the resulting words, not just the timer.

Use History replay rather than comparing the two Voice engine timers: the old test measures decoding after a preload and skips speech detection. Measure from the native button press to a committed transcript in both apps. That includes storage and the UI request, not microphone start, paste or a live provider.

Only optimize a repeatable cost. A faster result that skips validation, alters transcripts or delays work until the next user action does not count.
