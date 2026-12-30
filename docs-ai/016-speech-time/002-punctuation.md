# 016.002 — Skip cleanup when recognition returns only punctuation

A positive speech estimate does not mean there are words to clean up. Sending only punctuation to a writing service can produce an invented sentence. Skip the separate cleanup request in that case and keep ordinary formatting, for live dictation and History alike. Record `punctuation_only` on the result so History can explain a skipped call. If formatting removes everything, a History retry still fails rather than replacing the previous entry with an empty result.

Do not require a letter or a minimum length. A number, symbol or very short question can be the entire dictation. This does not change an integrated recognizer’s prompt or the meaning of Ask, translation and edits of selected text.
