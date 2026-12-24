# 030 — Interface: Action Log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-24 | Dark, tinted and clear versions of the Mac icon | 2dc129c |
| 2026-12-24 | The interface at 0.8, and every page rebuilt | ef8d9ed |

## Outcome & current state (as of 2026-12-24)

- `app/lib/scale.dart` draws the whole interface at 0.8 and converts what passes between Flutter and the system: pointer events and the place of the text cursor.
- `app/lib/app_page.dart` lists the six places and the pages behind them. `app/lib/shell/` has the window, the motion between pages and the messages.
- `app/lib/rows.dart`, `app/lib/forms.dart` and `app/lib/editor.dart` are the only rows, form fields and dialog. A page puts them together and draws nothing of its own.
- A row has no description. Its second line shows a value, a state or a problem.

Removed, because nobody would miss them or because the page now shows the same thing:

| Removed | Instead |
| --- | --- |
| Most descriptions. 1096 texts became 703. | Clearer titles |
| The separate speech test with its own clip | "Test" on the microphone, and the test in each service's row |
| The common questions under Troubleshooting | The warnings on Home and Troubleshooting name the cause when it occurs |
| Hours, minutes and seconds for freeing memory | A list of times. A time saved earlier stays in the list. |
| The question about the microphone when importing a backup | None. An import never changed the microphone. |

Changed behavior beyond the look:

- A new word group is on as soon as it has words. It used to be off until someone found its switch.
- In Settings, a shortcut that something else uses can be moved with one click. It used to be refused. The editor of a style still refuses one that is not another style's.
- Going back to the sidebar place that is already open returns to its first page.

## Deviations from plan

- Long texts open in the same dialog as everything else, whose field grows with the text. A page of its own would have needed a second way to save and to ask about unsaved text.
- Hardly any explanation moved to a tooltip. Most were deleted, after the maintainer pointed out that FlClash describes hardly any of its settings.
- The speech page has no test of its own, for the reason above.

## Evidence

- `app/test/motion_test.dart` compares every page frame by frame: all places arrive alike, and so do all pages behind them.
- `app/test/alignment_test.dart` measures on rendered pages where each row's title starts and where the last thing in it ends. It found most of the misaligned controls. The kit places an icon by its box, but people see the shape inside it.
- A build with its own profile and an invisible window received real mouse and key events. The controls in the title bar react over their whole height, a double click in the empty space beside the title still zooms the window, and the input window for Chinese opens at the text cursor.

## Open issues

- Not tried on a Windows PC. The tests there cover the pages, but not how the scale looks on its displays.
- Dragging rows and the system's color panel were tried in tests only, not in the real window.
- New profiles start with four replacements from SayIt, one of which turns 我的邮箱 into `test@example.com`. Whether to drop them is the maintainer's decision, because it changes dictated text.
