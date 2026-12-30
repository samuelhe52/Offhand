# 035 — Recoverable cancellation: Action Log

## Outcome

The keyboard hook decides whether to pass Escape through before the editor receives it. It passes the first press through and consumes the second distinct press within 1.5 seconds. Another key disarms confirmation. The recorder checks the turn and phase so a queued event cannot cancel the next dictation or dismiss a new result. Explicit cancel controls and dismissal of finished results still take one action.

Cancellation drains captured samples without starting recognition, then applies the same half-second minimum as a normal stop. During recognition it keeps the existing clip and its original age. Explicit cancellation during grace now discards even a queued final; starting a different turn during grace still allows the late History update described in [014](../014-native-dictation/001-action.md).

Both History and audio saving must allow retention. The `dictations` view excludes canceled rows from ordinary History, usage and backups. Restoring History preserves these local clips. A shorter imported retention period can therefore affect existing recordings even with a full History replacement. Expiry removes a canceled row with its audio, unlike an ordinary transcript.

A backup taken during recognition can contain the same ID as a later cancellation. Restore assigns a new ID to the incoming row before linking its audio, so neither copy overwrites the other.

Recovery is occasional, so a toolbar button opens a side panel instead of keeping a tab bar above every search. The panel has its own query and scroll position. **Transcribe and recover** moves the entry into History only on success, without pasting. Failure leaves the clip available for another attempt.
