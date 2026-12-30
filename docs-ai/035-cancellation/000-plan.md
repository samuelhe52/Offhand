# 035 — Recoverable cancellation: Plan

**Status:** Implemented ([action](001-action.md))  
**Anchor date:** 2026-12-30  
**Related:** [Native dictation](../014-native-dictation/000-plan.md), [History](../019-desktop/000-plan.md)

Escape may be meant for the editor. A single key press must not destroy a long dictation. Let the first Escape through and show a brief localized prompt on the pill. Require a second distinct, consecutive press in the same active turn. Explicit cancel controls stay immediate.

Even confirmed cancellation can be accidental. Keep canceled audio from capture or recognition accessible separately from ordinary transcripts, with playback, retry and deletion. Respect History and audio opt-outs and the existing audio expiry policy. Do not insert canceled results or create permanent empty rows after expiry.

Check key repeats, intervening keys, timeout and turn boundaries, cancellation in both phases, privacy, expiry and recovery through the interface.
