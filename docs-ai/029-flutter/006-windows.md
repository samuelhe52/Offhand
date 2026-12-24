# 029.006 — Windows

## Context

The Tauri app ran on Windows, with the same floating panel as on the Mac. Nobody uses it there, but the maintainer wants Offhand to stay cross-platform and to keep the floating pill.

## Decision

`app/windows/runner` is a small C++ program around the same Flutter pages and the same Rust core.

| Choice | Reason |
| --- | --- |
| The pill is a native window drawn with Direct2D, without Flutter. | It has to work while the main window was never opened, take no focus and let clicks through its empty parts. That is the Mac panel's reasoning, and a second Flutter window would again be experimental. |
| Answers, and text that could not be typed or translated, are cards in the main window. Errors stay in the pill. | Only cards need selectable text, links and scrolling, which the pill would have had to draw by itself. |
| A result opens the window without taking the keyboard. Afterwards the window is hidden or minimized again if it was before, and otherwise goes behind the window in use. | The person is typing in another app. |
| Only a click beside the card keeps the window open. | Focus says too little: Flutter takes it for its own fields, and closing the card with the mouse gives it to the window. Judged by focus, the window stayed open in both cases. |
| The window stays on top while a card is open, and closing or minimizing it closes the card. | An open result has Esc, and often Ctrl+C, in every app. With the card out of sight, Ctrl+C would copy the dictation instead of what the person selected. |
| A folder to unzip, without an installer. | An installer needs its own tool and upkeep, for a version nobody uses yet. |
| The core is a DLL there, built with `cargo rustc --crate-type cdylib`. | Listed in `Cargo.toml`, the type would also be linked on the Mac, where the app links the core statically. |

`runner_test.cpp` shows the pill in every state on GitHub's Windows machines, in both languages and at 150% scaling, saves pictures, and clicks on it and beside it. `smoke.py` starts the built app on an empty profile. Both look at the real desktop, so a change to the pill can be judged from the pictures of a CI run.

## Open issues

The last review of the switch found these by reading the code. The maintainer chose to fix them in a pull request of their own. The first three come from showing results in the large main window; a small window that never takes the keyboard, like the Mac's, would remove their cause.

- A source link in an answer opens the browser behind Offhand, because the window stays on top while a card is open.
- After a click in the card, the next dictation takes Offhand for the app to type into, and ends in another card.
- If the window was open before, closing the card with the mouse leaves it in front, with the keyboard.
- Dictating while Offhand is in front, with no text field selected, types into nothing and shows no card. Flutter gives its view a caret whenever it has the focus, and `editable.rs` accepts any control with a caret.

Also open:

- Nobody has used the app on a real PC: no microphone, no dictation, no second display with another scaling.
- The program is not signed, so Windows warns before it starts.
