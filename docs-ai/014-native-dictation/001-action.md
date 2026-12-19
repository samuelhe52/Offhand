# 014 — Native dictation: Action Log

The shortcut listener and the microphone run outside the WebView. A turn owns its input stream and output-mute guard. The first PCM packet starts the ready indicator. Closing the main window hides it; neither it nor a JavaScript timer has to wake up to process a shortcut.

The five-minute limit is a safety stop, not a silence detector. Short-turn rejection uses captured samples, not how long the shortcut was held. The selected device must still exist. Unplugging it cannot silently switch to another input.

A completed recording and its History entry commit together before recognition. Audio is a separate SQLite blob so listing transcripts does not read recordings, and deleting a record also deletes its clip. A crash can leave an interrupted entry, not an orphan WAV. Expiring the audio while recognition is in progress must not recreate the player when text arrives.

A late result can still update History after the user has abandoned the paste. Judge it by when the worker finished, not when a busy recorder thread read its message. If History was disabled in the meantime, discard the pending row and audio. The renderer never decides whether an old turn can insert.

The overlay uses one frame calculation for all sizes, in the active screen’s logical coordinates. It does not use the old private WebKit settings.

## Open issues

Windows hardware, physical unplug and sleep transitions need separate device checks. The paired audio fixtures establish offline decoding, not a speed comparison with the release.
