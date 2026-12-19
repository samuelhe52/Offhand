# 017 — Local model lifetime: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 2 · [Engines](../README.md#new-implementation) |

The [existing choices](../007-local-models/000-plan.md) leave no way to free memory after a short pause. A minute-long polling interval would also defeat a timeout expressed in seconds.

## Decision

Offer **Never** (default), **After each use**, or **Custom** from 1 second through 24 hours. Allow hours, minutes and seconds. Old zero means Never; keep the 10, 30 and 60 minute values from old backups. Explain that releasing the model trades memory for the next load time. It does not delete the model files.

Use the end of the last preload or use as the idle start. Hold the selected model through a live turn or re-transcription. Cancel obsolete deadlines on reuse or replacement. Re-evaluate a changed delay against the original idle start, not when Settings closes. Do not preload an unused model in After each use mode. A switch out of local mode still releases it when safe.

## Acceptance

Use a controllable clock for one second, 90 seconds, 24 hours, Never and After each use. Exercise reuse just before expiry, concurrent work, a shorter or longer delay, suspend/resume and a model swap. Confirm memory release and offline reload with available weights.
