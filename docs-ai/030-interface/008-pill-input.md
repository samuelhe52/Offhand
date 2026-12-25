# 030.008 — Dragging behind the Mac pill

A nonactivating panel can still take the mouse-down that starts a selection. In a native text view, the editor kept the keyboard but received no drag when the pointer started on the pill or a live caption. On one occasion macOS also reported Offhand’s panel as the mouse target across its entire 470 × 360 frame. We don’t know what triggered that.

Keep the [fixed window](../029-flutter/003-mac-app.md), but let the app behind it receive mouse input except over Cancel and, while recording, Stop. A window that ignores clicks also loses its hover events, so the pill watches pointer movement in Offhand and other apps to reveal the buttons. [Insertion](006-paste-transition.md) still ignores all clicks. Result cards still accept them.
