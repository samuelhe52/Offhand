# 006 — Quiet speech, silence and microphone faults: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-07-29 | Separated a muted default microphone from a weak signal. | `340a980` |
| 2026-08-18 | Extended mute detection to the selected device. | `00b04c8` |

`MicLevelMonitor` distinguishes low amplitude from a stream of zero samples. `v0.2.7` can warn after two seconds before speech or five seconds after it. A confirmed device mute with no signal has a separate stop path. A level meter cannot measure how long a person spoke. [Speech time](../016-speech-time/000-plan.md) removes the proximity prompt and preserves the fault path.
