# 029.004 — The remaining pages

## Context

Stage 3 of the plan. The Flutter app gets History, Usage, Voice engine, AI providers, AI cleanup, Hotwords, Backup and Diagnostics, and the guide for a first launch. It now does everything the Svelte app does on a Mac.

## Decision

Where the new app deliberately behaves differently:

| Choice | Reason |
| --- | --- |
| Hotwords, styles, app rules and replacements are edited in a card with Save and Cancel, and closing one with unsaved text asks. The text of a dictation is edited the same way. | The Svelte editors saved when the focus moved, or dropped the text without a word. |
| "Restore default" only fills in the editor. | In Svelte it saved at once, and for an app rule it also turned the rule off. |
| Copying by a click on the text works only on closed History rows. | The text of an open row can be selected, and a click would do both. |
| A page shows the state the core uses, not the one last chosen. | After "The style I normally use" for a built-in app rule, the Svelte page kept showing the built-in style. |
| Changes to one list wait for each other. | Each save sends the whole list, so the second of two quick changes would undo the first. |
| Files are chosen and recordings played by small Swift classes, not by plugins. | Each needs a few dozen lines. A plugin would be one more dependency to keep up to date. |

`make samples` (then `make types`) writes `app/test/samples.json`, the real defaults, catalog and model list. The widget tests use it, so a renamed setting fails them.

## Surprises

- In `prism_ui` 0.2.0 a button that is disabled by its own click breaks an assertion in debug builds. Buttons that start work stay enabled and ignore further clicks.
- `PopupAnchor` opens when the mouse goes down and never calls the button's own `onPressed`.
- Flutter offers a key to the focused button before a page sees it, so Space or Return pressed a button instead of being recorded as a shortcut. `ShortcutCapture` uses `addEarlyKeyEventHandler`.
- Every page stays alive behind the one on screen. One that listens to the keyboard has to stop when it is hidden: `TickerMode` tells it.
- A menu in `prism_ui` also reports a click on the choice that is already ticked, which a web `<select>` does not. The service form reset itself on that and lost the saved key. `ChoiceRow` now ignores it.
- A sheet closes when someone clicks beside it, also with the click that brings the app back to the front. Forms with typed text set `SheetDismissScope` to do nothing.
