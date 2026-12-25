# 029.003 — Mac app

## Context

Stage 2 of the plan. The Flutter app dictates for real and has the Home, General, Appearance and About pages. It is called "Offhand Next" and lives in `app`. The Tauri app is unchanged.

## Decision

| Choice | Reason |
| --- | --- |
| `crates/bridge` offers the core as a small C library, linked into the app and used by both Swift and Dart. | The panel gets its frames straight from Rust and works while Flutter is not running. An app that starts in the menu bar loads Flutter only when its window first opens. |
| Swift opens the core as soon as the window object exists. | Dart calls the core on its first line. If Swift opened it later, the first page would ask a core that is not there. |
| The first launch copies Offhand's profile and turns off scheduled backups in the copy. | The pages for speech and AI services come in stage 3, so without the copy nobody could dictate yet. Two apps backing up to one folder would each delete the other's backups. |
| Home warns when Offhand is also open. | Both answer the same shortcuts, so the text would be typed twice. |
| Both halves read `ui/strings/*.json`, built into the bridge. | One place for every translation until the switch. |
| The panel keeps one window size and draws nothing outside its content. | Resizing the window for each state made the old panel flicker. Relying on transparency to pass clicks through is [superseded for the pill](../030-interface/008-pill-input.md). |
| The panel hides before the text is typed. Superseded by [030.006](../030-interface/006-paste-transition.md). | It could otherwise cover the field or catch the paste. |
| The Fn key and double clicks on the title bar are handled in the native window. | Flutter reports neither reliably. |
| The core itself keeps trying to start the shortcuts until macOS allows them. | An app that starts at login has no page running, so nothing else would notice the permission. |
| A dictation that could not be saved is shown on Home until it is dismissed. | Most dictations happen while the window is closed, and `prism_ui`'s banners go away after six seconds. |
| `make next` signs with the installer's certificate. | Without it, macOS forgets Microphone and Accessibility after every build. |

## Surprises

- `FlutterAppDelegate` answers "cancel" to every request to quit and quits a moment later. macOS takes that for a refusal, so a logout would stop. `applicationShouldTerminate` now answers "now"; the core stops the speech engine by itself.
- A SwiftUI frame with only a maximum width measures the height of its text before wrapping it. Live captions showed one line, cut in half. `LastLines` measures the wrapped text.
- On macOS 27, an icon that does not fit in the menu bar is folded behind « and invisible to accessibility tools until that is open.

## Evidence

Widget tests open every page in both languages, in light and dark, at the default and the smallest window size; text that does not fit fails them. A throwaway program drew every panel state in both languages with the real panel code. In an isolated copy of the app, the menus, closing, reopening, a second launch and quitting all worked, and starting a dictation from the menu bar brought up the panel.

## Open issues

- Dictating by voice, and starting at login, need permissions that only the maintainer can give. The maintainer has since tried the app and says it works; [001](001-action.md) lists what is still untried.
- Resolved in [005](005-switch.md): Offhand's old login item, and stopping the speech engine on Windows.
