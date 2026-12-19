# 019 — Desktop settings, overlay and History: Action Log

The [original interface](002-original-interface.md) remains the point of reference, including page order, artwork, themes and localized labels. The first-run guide and Settings share the effective shortcut and microphone choices. Voice engine reports the resident model rather than assuming the selected model has loaded.

The overlay has its own window and does not take focus from the editor. Its shape changes between the recording pill and result cards. On macOS, window-local pointer coordinates avoid a false hit when the main display and the display containing the overlay use different scale factors.

History stores recordings separately from the text. Expiry reclaims recording space without removing the transcript. The retention period starts when the clip is saved locally, not at the historical dictation date printed on a restored row.

Usage counts saved attempts, including failures, in History and the activity breakdowns. Only completed transcripts contribute to text metrics. Changing the date range filters both views.

## Open issues

The desktop was exercised on macOS with a disposable profile, not Windows. Screens with different scale factors and physical input changes still need hardware checks.
