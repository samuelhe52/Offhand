# 029.002 — Core crate

## Context

Stage 1 of the plan. Eleven files in `desktop/src` used Tauri, mostly for four things: checking which window asked, reaching shared state, sending events and opening files.

## Decision

`crates/app` holds everything but the interface. `desktop` keeps the windows, menus, tray and panel placement.

| Choice | Reason |
| --- | --- |
| The interface implements one trait, `Shell`: send an event, show a panel frame, copy, open, and the login item. | It is the whole list of what a new interface has to provide. |
| `App::call` answers quick commands before it returns, and slow ones later from another thread. | Tauri ran the quick ones in order on the main thread. As background tasks, "pause shortcuts" and "resume shortcuts" could change places. |
| Recordings and problem reports stay outside `App::call`. | They carry audio and screenshots, which do not belong in JSON. |
| The list of commands open to the recording panel is in the core (`panel_may`). | The panel shows text from web search. Every interface needs the same limit, and now one test covers it. |
| The save dialog for a problem report stays in the interface. | The core checks the report first, so a broken one never asks for a file name. |
| The app and the core share one version number, set in the workspace. | Backups, reports and the About page name the version, and they now come from different crates. |

## Evidence

All 241 earlier tests still run. A throwaway program called almost every command on an empty profile, including a backup, its preview and its restore. The current app opened a new profile on this core and quit cleanly.

## Open issues

- Dictation by voice was not tried on this build, because a trial copy has no microphone or Accessibility permission.
