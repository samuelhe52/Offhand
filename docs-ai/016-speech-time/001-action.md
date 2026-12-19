# 016 — Speech time for AI cleanup: Action Log

The detector measures frames of speech before the recognizer adds margins. Silence can make a saved recording longer without changing eligibility for cleanup. On the Chinese fixture, adding silence to reach 20 seconds still gave 1.952 seconds of speech. A three-second minimum skipped the request. A one-second minimum sent text, not audio, to the test endpoint. A malformed reply left the recognized text available.

`Plan::skip` keeps automatic cleanup separate from translation, Ask and editing a selection. A missing estimate cannot authorize optional cleanup. A zero minimum removes the extra threshold but still excludes silence. Recognition with an integrated prompt is not a second call and can still change short text.

For managed recognition, the desktop makes the decision before sending `stop`. Waiting for final text would deadlock with a server that waits for `stop` to decode. The stop flag can veto cleanup but cannot undo an earlier veto. The server still receives the real hold duration for admission.
