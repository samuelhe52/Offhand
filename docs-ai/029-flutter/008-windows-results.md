# 029.008 — Results on Windows

## Context

On Windows, answers and text that could not be typed opened as cards in the main window ([006](006-windows.md)). The last review of the switch found four bugs by reading the code. Three had one cause: a large window that stays on top and takes the keyboard is a poor place for a result. Two rounds of fixes to that window had each brought new bugs, so the card moved out of it.

## Decision

| Choice | Reason |
| --- | --- |
| Results are cards in a small native window, `result_window.cpp`, as on the Mac. The main window has no part in them. | It never takes the keyboard. So a source link opens in front, the next dictation finds the app the person was typing in, and closing the card changes nothing else. |
| The text is a standard Windows edit control, and the rest is drawn with GDI. | Selecting, scrolling and reading aloud come with the control. |
| The control gives the keyboard back after each click. | It asks for the focus whenever it is clicked, and gets it while another window of Offhand is in use. |
| The card tells the core what is selected (`select_result`), and the core copies that for the button and for Ctrl+C. | The card never has the keyboard, so Ctrl+C goes to the app in use. The core already takes it there while text that could not be typed is open, and would have copied everything. |
| A click outside the card ends the selection and gives Ctrl+C back to the app in use. | Otherwise Ctrl+C would copy from the card when the person had just selected something in the app. The card asks for presses since it last looked, because a tap on a trackpad is over before a timer can see the button down. |
| On Windows the pages tell the core whether a text field has the keyboard (`own_field`). | Flutter keeps a caret in its window with or without a field, and leaves it in place when a field loses the focus. The core took any caret for a text field, and a dictation went nowhere without a card. |

The caret still counts in other apps, also in those made with Flutter. There a dictation can still go nowhere.

The edit control breaks Chinese lines before a comma, which looks a little wrong. A rich edit control would not, but nobody has asked for it.

## Evidence

`runner_test.cpp` shows every card in both languages, and three of them at 150% scaling. It clicks, selects and scrolls for real over another app, and clicks once with the main window in use. Ctrl+C cannot be pressed there, because the core ignores keys that another program sends. Tests of the core cover what it copies.

## Open issues

- The buttons and links of the card are only drawn. A screen reader does not find them, and they have no tooltips. The pill is the same.
- A click on the card's text takes the focus from Offhand's own window for a moment. If a one-line field was in use there, Flutter then selects all of it, and the next text replaces it. The control does not select anything without the focus.
- After text is selected in the card and then other text with only the keyboard, Ctrl+C still copies from the card.
