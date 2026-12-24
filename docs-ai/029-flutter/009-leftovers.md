# 029.009 — What the maintainability review left for later

## Context

The review before the switch found four things that could wait until the interface had settled.

## Decision

| Choice | Reason |
| --- | --- |
| Rust sends a code for an error that people meet, and `worded` in `crates/bridge/src/lib.rs` turns it into the text `error.<code>`. A name can follow after a colon, as in `model_missing:Whisper`. | The texts were English only, or both languages in one sentence. Everything leaves Rust there, so the pages and both recording panels get the same words. Errors that point to a fault in the app, and the words of a service, stay as they are. |
| History keeps the code, and `Desktop.worded` reads it. | The interface language can change later. |
| The recorder uses the app directly. The trait `Host` is gone. | It was there to keep Tauri out. Its only other user was a test, which now checks what reaches the clipboard. |
| Code that only serves profiles, backups and the login item of earlier versions is marked `UNTIL 0.6.0`. | It was not known when it could go. Search for `UNTIL` before that release and delete what is marked, with its tests. Someone who skips 0.4 and 0.5 loses their old settings. |
| A service being edited is an `AiDraft` or a `SpeechDraft`. `service_editor.dart` only shows it. | One class held both forms, and asked in some twenty places which one it was. One of them was wrong: a speech server was offered a chat model. |

The warm theme of the Svelte interface has no end date. It is a value that profiles still hold, and nothing rewrites it.
