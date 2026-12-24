# 029.008 — Results on Windows

## Context

On Windows, answers and text that could not be typed opened as cards in the main window ([006](006-windows.md)). The last review of the switch found four bugs by reading the code. Three had one cause: a large window that stays on top and takes the keyboard is a poor place for a result. Two rounds of fixes to that window had each brought new bugs, so the card moved out of it.

## Decision

| Choice | Reason |
| --- | --- |
| Results are cards in a small native window, `result_window.cpp`, as on the Mac. The main window has no part in them. | It never takes the keyboard. So a source link opens in front, the next dictation finds the app the person was typing in, and closing the card changes nothing else. |
| The text is a standard Windows edit control, and the rest is drawn with GDI. | Selecting, scrolling and reading aloud come with the control. |
| The control gives the keyboard back after each click. | It asks for the focus whenever it is clicked, and gets it while another window of Offhand is in use. |
| The copy button copies the selection if there is one. | Ctrl+C goes to the app with the keyboard, and the control's own menu cannot be used without it. |
| On Windows the pages tell the core whether a text field has the keyboard (`own_field`). | Flutter keeps a caret in its window with or without a field, and leaves it in place when a field loses the focus. The core took any caret for a text field, and a dictation went nowhere without a card. |

The caret still counts in other apps, also in those made with Flutter. There a dictation can still go nowhere.

The edit control breaks Chinese lines before a comma, which looks a little wrong. A rich edit control would not, but nobody has asked for it.

`runner_test.cpp` shows every card in both languages and at 150% scaling, and clicks, selects and scrolls for real, also with the main window in use.
