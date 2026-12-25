# 030.002 — Panels, and the size as a setting

## Context

The maintainer used the first version and found that it had gone too far in places, and not far enough in others:

- At 0.8 everything was too small to be the default.
- The switch for AI cleanup had moved from the title bar into a row on Home and AI.
- Usage opened a page deeper on Home while "Recent" jumped to History, which looked the same and behaved differently.
- Prompts of Voice translate and Ask anything were a dialog on a page on a page.
- The form of an AI service had two fields called Model, one of them for adding several services at once.

## Decision

| Choice | Reason |
| --- | --- |
| Everything with details opens as a panel from the right: the pages behind a place, and every form. Settings became tabs in [003](003-dashboard.md). Superseded for small decisions by [007](007-small-decisions.md). | One movement for all of it. The page behind stays in sight, so the person knows where they are, and a click on it goes back. FlClash uses the same side sheets on desktops. Rows that expand were the alternative, but some details are too long for that, and mixing both on one page looks arbitrary. |
| `PanelRoute` is not a `PopupRoute`. | The window closes menus and other `PopupRoute`s when the person goes to another place, and a half-written prompt would be lost with them. A panel stays with its place, and the sidebar works beside it. |
| Everything that leads to a page calls `Desktop.open`, and never sets `Desktop.page` itself. | A page can be replaced while a panel over it holds text that is not saved. The window then shows that panel and asks. |
| Choosing a local model loads it. There are no buttons for loading and unloading. | How long a model stays in memory is a setting. |
| The interface size is a setting from 0.8 to 1.4, at 1.0 by default ([003](003-dashboard.md): 0.9). It applies when the slider is let go. | The size changes the slider too, which would move away under the pointer. The same mechanism scales controls and text together, unlike a text size alone. |
| The size and the folded sidebar are left out of backups. | They belong to the screen in front of the person. |
| The AI cleanup switch is in the title bar of every place, and nowhere else. | It is the one setting that changes from one dictation to the next. |
| An AI service has one model, typed or picked from a menu. | Adding several services at once is rare, and its second field was not understood. |
| A prompt of ours is edited in place and saves by itself. | It needs neither a form nor a button. Leaving it empty brings ours back, so nothing can be broken. |
| The sidebar folds into icons, by a button or by itself in a window that is too narrow for the names. | At 1.4, the smallest window has only 571 units. |
| The Mac icon has a soft glow behind the wave. `release/icons.sh` makes it as a mask, and `icon.json` colors it for each appearance. | Icon Composer has no blur for a shape. |
| New profiles have no replacements. | The four from SayIt were examples, and one of them wrote a made-up address. A profile that never changed its replacements loses them too. |

## Evidence

- `app/test/flow_test.dart` holds the rules for panels, and for work that goes on while its page is closed.
- An earlier run at several sizes found rows whose controls did not fit at 1.4. [033](../033-flutter-tests/000-plan.md) keeps the page sweep at 1.4 in English in the smallest window, and checks the switch to Chinese on Home.

## Open issues

- Not tried on a Windows PC.
- `prism_ui` 0.2.0 fails an assertion when a press disables its own button. The buttons concerned get a new key.
