# 027 — Paste at the cursor: Action Log

On macOS the recorder drops the original focus after it prepares the AI request. The overlay [now stays visible but ignores clicks](../030-interface/006-paste-transition.md) during delivery. macOS routes each key, so a focus change during long typing can split the text across apps. Remote typing sends real keys, including Return. No method retries after it starts.

Standard and AppleScript use a promised pasteboard string. Its first read after the shortcut is evidence of consumption, not proof that an editor inserted the text. A clipboard manager can read first. A read before the shortcut gives no notice and does not authorize restoration. After a timeout, a late read can dismiss only that turn’s card.

Both platforms copy before testing whether they can paste. Only a complete snapshot can replace the transcript, and only if the clipboard still belongs to that turn. Direct and remote typing have no receipt: sending all keys without substitutions counts as completion. The full transcript stays available if the keyboard layout omits or changes characters.

`Permit` gives dispatch, cancellation and the 15-second deadline one shared decision. If the deadline wins, a worker that finishes preparing the clipboard later cannot send the key event. If dispatch already won, a timeout means “not confirmed,” not “safe to try again.” Windows once retried a failed paste, and the retry could overwrite something copied after the first attempt.

A failed paste always shows the card. There was a setting for a system bell instead, but many apps already beep at a Command-V they cannot use, so a miss could sound twice and still not say where the text was. The card leaves after five seconds, because the clipboard has the text, and waits while the pointer is over it. If copying failed too, the card stays until it is closed: with History off, nothing else has the text. We do not watch for a later manual paste.

On macOS 27.3, `AXIsProcessTrusted()` alone can report a limited grant. Settings and dispatch use the all-apps query. AppleScript also needs Automation access to System Events.
