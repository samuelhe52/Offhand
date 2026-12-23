# 027 — Paste at the cursor: Action Log

On macOS the recorder drops the original focus after it prepares the AI request. The overlay hides before delivery. macOS routes each key, so a focus change during long typing can split the text across apps. Remote typing sends real keys, including Return. No method retries after it starts.

Standard and AppleScript use a promised pasteboard string. Its first read after the shortcut is evidence of consumption, not proof that an editor inserted the text. A clipboard manager can read first. A read before the shortcut gives no notice and does not authorize restoration. After a timeout, a late read can dismiss only that turn’s card.

Both platforms copy before testing whether they can paste. Only a complete snapshot can replace the transcript, and only if the clipboard still belongs to that turn. Direct and remote typing have no receipt: sending all keys without substitutions counts as completion. The full transcript stays available if the keyboard layout omits or changes characters.

`Permit` gives dispatch, cancellation and the 15-second deadline one shared decision. If the deadline wins, a worker that finishes preparing the clipboard later cannot send the key event. If dispatch already won, a timeout means “not confirmed,” not “safe to try again.” Windows once retried a failed paste, and the retry could overwrite something copied after the first attempt.

With **Show transcript when paste fails** off, a miss sounds one system bell instead of showing the card. If History is off too, the result may be unrecoverable. The setting says so rather than keeping an undisclosed copy.

On macOS 27.3, `AXIsProcessTrusted()` alone can report a limited grant. Settings and dispatch use the all-apps query. AppleScript also needs Automation access to System Events.
