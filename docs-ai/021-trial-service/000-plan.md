# 021 — Private trial and server compatibility: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 4 · [Service](../README.md#new-implementation) |

A client and a self-hosted service do not necessarily upgrade together. The fork must not depend on access to the upstream trial. Test on a private deployment first, with no assumption of a public host, production keys or a GPU.

## Decision

Keep the FastAPI HTTP and WebSocket contracts, client capability negotiation, 16 kHz mono PCM, usage, quotas, cleanup, telemetry, feedback, diagnostics, correction consent and withdrawal. Support Qwen3 and FireRed. Separate desktop and demo policy. Preserve the one-way cleanup veto at stop: it can turn cleanup off but not back on. See [speech time](../016-speech-time/000-plan.md).

For desktop `/ws/transcribe`, send valid `client_meta.device_id`, `client_meta.client_version` and `source` at `start`. On a live turn with audio, send `usage_meta.ptt_hold_ms` at `stop`, including for hands-free dictation. It measures the turn, not detected speech. Keep it independent of `disable_ai`, the recording duration used for quotas and the new cleanup threshold.

## Acceptance

Compare the four old/new client and server combinations where available. Replay protocol fixtures for missing combinations and label them as such. With admission set to `enforce`, test a non-exempt desktop against the old server. Both shortcut modes must pass. Missing hold time on a nonempty live turn must fail before recognition. History replay does not require a hold time.

Test out-of-quota and disconnect recovery, disabled or unavailable AI and private deployment configuration. Live GPU inference is not a prerequisite.
