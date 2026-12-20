# 027 — Paste at the cursor: Action Log

On macOS the recorder drops the original focus after it prepares the AI request. The overlay hides before delivery. macOS routes each key, so a focus change during long typing can split the text across apps. Remote typing sends real keys, including Return. No method retries after it starts.

Standard and AppleScript use a promised pasteboard string. Its first read after the shortcut is evidence of consumption, not proof that an editor inserted the text. A clipboard manager can read first. A read before the shortcut gives no notice and does not authorize restoration. After a timeout, a late read can dismiss only that turn’s card.

Both platforms copy before testing whether they can paste. Only a complete snapshot can replace the transcript, and only if the clipboard still belongs to that turn. Direct and remote typing have no receipt: sending all keys without substitutions counts as completion. The full transcript stays available if the keyboard layout omits or changes characters.

On macOS 27.3, `AXIsProcessTrusted()` alone can report a limited grant. Settings and dispatch use the all-apps query. AppleScript also needs Automation access to System Events.
