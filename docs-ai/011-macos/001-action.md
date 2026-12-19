# 011 — macOS desktop support: Action Log

| Date | Change | Ref |
| --- | --- | --- |
| 2026-11-03 | Added the macOS client. | `e190fe7` |
| 2026-11-03 | Replaced the tray webview with a native menu. | `bd47feb` |

The two platforms share the dictation workflow, not the window and audio APIs. `v0.2.7` still starts capture in the main webview. Its presence in the tray does not guarantee that WebKit can open the microphone. The [two local corrections](002-background-and-dock.md) are not part of that tag.
