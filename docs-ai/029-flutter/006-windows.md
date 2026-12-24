# 029.006 — Windows

## Context

The Tauri app ran on Windows, with the same floating panel as on the Mac. Nobody uses it there, but the maintainer wants Offhand to stay cross-platform and to keep the floating pill.

## Decision

`app/windows/runner` is a small C++ program around the same Flutter pages and the same Rust core.

| Choice | Reason |
| --- | --- |
| The pill is a native window drawn with Direct2D, without Flutter. | It has to work while the main window was never opened, take no focus and let clicks through its empty parts. That is the Mac panel's reasoning, and a second Flutter window would again be experimental. |
| Answers, and text that could not be typed or translated, are cards in the main window. Errors stay in the pill. | Only cards need selectable text, links and scrolling, which the pill would have had to draw by itself. |
| A result opens the hidden window without taking the keyboard, and closing the result hides it again unless the person used the window. | The person is typing in another app. |
| Whether the person used the window is judged by the foreground window, not by the activation message alone. | Flutter takes the focus for its own fields, and Windows then reports an activation although another app has the keyboard. The window used to stay open for that reason. |
| A folder to unzip, without an installer. | An installer needs its own tool and upkeep, for a version nobody uses yet. |
| The core is a DLL there, built with `cargo rustc --crate-type cdylib`. | Listed in `Cargo.toml`, the type would also be linked on the Mac, where the app links the core statically. |

`runner_test.cpp` shows the pill in every state on GitHub's Windows machines, in both languages and at 150% scaling, saves pictures, and clicks on it and beside it. `smoke.py` starts the built app on an empty profile. Both look at the real desktop, so a change to the pill can be judged from the pictures of a CI run.

## Open issues

- Nobody has used the app on a real PC: no microphone, no dictation, no second display with another scaling.
- The program is not signed, so Windows warns before it starts.
