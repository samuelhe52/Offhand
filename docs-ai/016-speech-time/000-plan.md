# 016 — Speech time for AI cleanup: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |

## Speech time, not microphone time

Neither recording length nor the level meter can distinguish two seconds of speech in a long pause from a long utterance. The local recognizer also pads speech by 450 ms on each side. Those margins protect consonants; they must not qualify a clip for cleanup.

- For automatic dictation cleanup, sum the time in frames classified as speech, excluding pauses and padding. Use one detection pass per clip. Keep the original audio, recording timer, history duration unchanged. Do not coach the user to move closer to the microphone. Keep actual input failures, confirmed mute warnings and level diagnostics.
- With cleanup on and a nonempty transcript, a positive speech duration at or above the configured minimum qualifies. Zero disables the minimum, not the silence check. For a 3 s minimum, 2 s of speech in 20 s skips cleanup. Two 1.5 s speech segments qualify. If detection fails, skip optional cleanup, keep any transcript and record the reason. Do not substitute elapsed time.
- Use the same rule for local and cloud dictation and for History re-transcription. Recompute from the recording if an old backup lacks speech time.
- The minimum controls a separate cleanup call, not instructions inside recognition. Keep the saved Omni system prompt even below the minimum. Explain in Settings that this model can still rewrite a short clip. Never run a second automatic cleanup on its result. Translation, Ask and selection edits remain separate actions.

## Acceptance

Test silence, quiet speech, a pause between syllables, an incomplete last frame, exact equality and a missing detector. Count each voiced sample once. Compare the same utterance with and without extra silence on both sides. The threshold decision must match, even if the saved duration differs. A pause alone must not cancel recording.

For both live dictation and History, test an Omni clip below the minimum with a saved prompt. Expect the prompt in the recognition request and no separate cleanup request.

Record the speech estimate and the reason for a skipped call separately from total duration. Do not log the audio or transcript. The detector estimates speech; it cannot prove who spoke.

## Amendments

- Updated 2026-12-31: positive speech time alone cannot authorize cleanup of punctuation — see [002](002-punctuation.md).
