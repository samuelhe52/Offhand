# 030 — Interface: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-24 |
| **Related** | [029-flutter](../029-flutter/000-plan.md), [019-desktop](../019-desktop/000-plan.md) |

## Background

029 moved SayIt's pages to Flutter as they were. In use, the result feels crowded and stiff:

- `prism_ui` is drawn for a phone. Reducing only its text to 0.8 left switches, fields and rows too large for it.
- Twelve places in the sidebar, most of them settings that are rarely opened.
- Most settings explain themselves in one to three sentences, always visible.
- Results, warnings and explanations push the page down without motion. Pages change without motion too.
- Common actions sit behind a menu or a dialog, and some controls switch off without saying why.

## Goals

A person who uses the app should never have to stop and ask why. What is needed often is on the page and one click away. What is rarely needed stays out of sight until it matters.

Non-goals: new features, the recording panel, other languages.

## Design / Approach

### Scale

> Superseded by [002](002-panels.md): the size is a setting, and since [003](003-dashboard.md) 0.9 is the default.

The whole interface is drawn at 0.8, as macOS draws iPad apps at 0.77. Text, controls, spacing and glyphs keep the proportions the kit was designed with, and one number changes them all. No text is smaller than 11 points on screen, the size of macOS's own small text.

### Places

| Place | Holds |
| --- | --- |
| Home | How to start, what the next dictation will use (microphone, speech service, AI cleanup), the figures, recent dictations. The figures open Usage. |
| History | As before, with search and filter in the title bar. |
| Words | Hotwords, and the replacements that used to be under AI cleanup. |
| Speech | Microphone, where speech is recognized, services or models, language, a test. |
| AI | Services, cleanup, styles, app rules, selected text, Voice translate and Ask anything. |
| Settings | At the foot of the sidebar. Shortcuts, sounds, insertion and startup on the page itself; Appearance, History and storage, Backup, Troubleshooting and About behind it. Since [003](003-dashboard.md), four tabs. |

A page behind another opens inside its place, with a back button. Each place keeps its own. Superseded by [002](002-panels.md): it opens as a panel from the right.

### Rows

- A line under a title shows the value or state of the setting, never what the title already says. It is one line.
- An explanation that is still needed is in a tooltip on the title, not on the page.
- A setting that has no effect at the moment is not shown.
- What can be done with a row is a visible button or a click on the row. A menu repeats it and adds only what is rare.
- A result replaces what it is about: the time of a test in its badge, the reason for a failure in the row's own line.
- A control that cannot be used says why when it is tried.

### Motion

| What | How |
| --- | --- |
| Another place | The new page fades in and rises a little, always the same way. |
| A page behind another | The kit's push, as in FlClash. Since [002](002-panels.md), a panel that slides in. |
| A row or section that comes or goes | Grows or shrinks while the rest makes room. |
| A value or badge | Cross-fades in place. |
| Copying | The button turns into a check mark. |
| Typing, scrolling, search results, hovering | None. |

The system's Reduce Motion setting turns all of it off.

### Messages

A message stands where its cause is. Only what has no place on the page, such as a dictation that could not be saved, appears in a small capsule at the bottom. Errors stay there until they are closed.

### Forms

All forms use one frame, with one rule: Esc and the close button ask before typed text is lost. Long texts, such as the prompt of a style, open as a page and not as a dialog. Superseded by [002](002-panels.md): forms are panels too.

### Shortcuts

All shortcuts are on one list, including the one that switches AI cleanup. A shortcut that is taken names what uses it and offers to move it.

## Alternatives & decisions

| Choice | Reason |
| --- | --- |
| Scale the interface instead of changing each control. | The kit's controls have fixed sizes, and its spacing and glyphs were measured to fit them. A copy of the kit with other sizes would have to be kept up by hand. |
| Pages behind Settings instead of one long page. | FlClash keeps everything behind one Tools page. Offhand keeps what is changed often on the page itself, so that a shortcut or a sound is not two clicks away. |
| Fade between places, which FlClash does on phones but not on desktops. | The person asked for motion between native desktop and iOS. A fade of under 200 ms does not delay anyone. |
| Explanations in tooltips instead of rows that open. | A row that opens moves everything below it for a sentence most people read once. |

## Validation and acceptance criteria

- Tests hold the rules: the scale, one line under a title, the same transition for every place, rows that animate, reduced motion.
- Pictures of every page in both languages, both themes and two sizes, checked for alignment and cut-off text.
- The real Mac window, unseen: pointer, Chinese input, menus and dragging at the new scale.

## Amendments

- Updated 2026-12-25: interface size as a setting, panels instead of pages and dialogs, the AI cleanup switch back in the title bar — see [002-panels.md](002-panels.md)
- Updated 2026-12-25: Home as a dashboard, tabs in Settings, words on the page, a different calculation of time saved — see [003-dashboard.md](003-dashboard.md)
- Updated 2026-12-25: no fade of the whole window while the sidebar moves, panels that stay — see [004-one-motion.md](004-one-motion.md)
- Updated 2026-12-25: the Mac pill opens into a result card — see [005-result-card.md](005-result-card.md)
- Updated 2026-12-25: keep the pill visible through paste and the card dark — see [006-paste-transition.md](006-paste-transition.md)
- Updated 2026-12-25: what needs a panel and what can stay on the page — see [007-small-decisions.md](007-small-decisions.md)
- Updated 2026-12-25: dragging behind the Mac pill and captions — see [008-pill-input.md](008-pill-input.md)
