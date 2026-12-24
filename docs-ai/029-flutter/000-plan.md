# 029 — Flutter app: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-24 |
| **Related** | [Settings, overlay and History](../019-desktop/000-plan.md) · [Desktop ownership](../025-desktop-boundary/000-plan.md) · [Standalone app](../028-standalone/000-plan.md) |

The maintainer dislikes how a web interface looks and feels on a Mac. The interface moves to Flutter with `prism_ui`, the kit FlClash uses, and the recording panel becomes a native Mac window. The Rust code that records, recognizes, stores and backs up stays.

A throwaway prototype tested the two doubts first. The panel, in SwiftUI and driven directly by Rust, never took focus, let clicks through its empty area, and worked over full-screen apps. The maintainer preferred the `prism_ui` window to the current one.

## Decisions

| Choice | Reason |
| --- | --- |
| Flutter with `prism_ui`, not SwiftUI, for the main window. | The maintainer likes that look, and one interface can still build for Windows. SwiftUI would need a second interface there. |
| A native panel on macOS, with no Flutter in it. | Flutter's support for several windows is experimental. macOS also passes clicks through transparent pixels of a native window, so the page no longer has to report its buttons and poll the pointer. |
| Move everything except windows, menus and the tray into a crate that does not know Tauri. | Both apps then run the same code while the new one is built, and the tests run without a window framework. |
| Commands take a name and JSON, and return JSON, through one entry point in that crate. | The Svelte app already calls them this way, so it exercises the same contract the Flutter app will use. A generated bridge such as flutter_rust_bridge would add a tool to every build. |
| Keep the Tauri app working until the Flutter app does everything it does. | The maintainer dictates with it every day. |
| Give the Flutter app its own identifier until the switch. | Two apps must not open one profile, and macOS ties permissions to the identifier. |
| On Windows, a small native pill for recording, and results in the main window. | The first plan had only the tray and the main window, because nobody uses Offhand on Windows. The maintainer wanted to keep the floating pill, which the Tauri app had there. Cards stay in the main window, so the pill needs no selectable text or scrolling. Superseded for the cards by [008](008-windows-results.md): they have a small window of their own. |
| Pin `prism_ui`, and require Flutter 3.50. | It is at 0.2.0 and serves mainly one app. It declares 3.47 but does not compile there. |

Text scaling is left out on purpose. `prism_ui` is sized for touch, and the maintainer wants to tune that later.

## Stages

Each stage is one pull request that leaves a working app.

| Stage | Result |
| --- | --- |
| 1. Core crate | The current app, unchanged to use, on a core without Tauri. |
| 2. Mac app | Window, menu bar icon, native panel, shortcuts and real dictation, with the Home, Appearance and General pages. |
| 3. Pages | Everything else: speech and AI services, models, customization, History, backups, diagnostics and first launch. |
| 4. Switch | The Flutter app takes over Offhand's identifier, profile and login item. Tauri and Svelte are removed. CI builds macOS and Windows. |

## What could go wrong

- **Permissions.** macOS keeps Accessibility and Microphone grants only for the same identifier and signing certificate. The installer already refuses a changed certificate; the new app has to pass the same check.
- **Login item.** The entry the Tauri app registered has to be replaced. If both stay, Offhand opens twice.
- **Commands from the panel.** The overlay page may call only a few commands. That check moves with the entry point and must not be lost.
- **Quitting.** The speech engine has to stop before the process exits, also when macOS ends the app.

## Acceptance

Stage 1: every existing test still runs, the core crate does not depend on Tauri, and dictation, History, backup and restore work in the current app. Later stages: Escape cancels at every point, the panel never takes focus, Chinese input works in every field, and an existing profile opens in the new app with nothing lost.

## Amendments

- Updated 2026-12-24: stage 1, the core without Tauri — see [002-core-crate.md](002-core-crate.md)
- Updated 2026-12-24: stage 2, the Mac app, and why it starts from a copy of Offhand's profile — see [003-mac-app.md](003-mac-app.md)
- Updated 2026-12-24: stage 3, the remaining pages, and where they differ from the Svelte ones — see [004-pages.md](004-pages.md)
- Updated 2026-12-24: stage 4, the switch, and how the old login item goes away — see [005-switch.md](005-switch.md)
- Updated 2026-12-24: the Windows app and its recording pill — see [006-windows.md](006-windows.md)
- Updated 2026-12-24: one place for the default of every setting — see [007-setting-defaults.md](007-setting-defaults.md)
- Updated 2026-12-24: results on Windows in a window of their own — see [008-windows-results.md](008-windows-results.md)
- Updated 2026-12-25: error codes, an end date for old migrations, and a form per kind of service — see [009-leftovers.md](009-leftovers.md)
