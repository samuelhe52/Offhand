# 030.005 — From pill to result on Mac

The theme and hide-before-paste decisions are superseded by [006](006-paste-transition.md).

The recording pill stays dark so it stands out over other apps. The transcript, answer and error cards follow Offhand’s appearance. A menu-bar launch can reach a result before Flutter starts, so the recorder takes the colors from the turn’s settings.

The card grows from the pill’s bottom center. The text already has its final width so it never rewraps during the animation. Keep the [panel hidden during insertion](../029-flutter/003-mac-app.md): a failed paste reopens at the last pill width. Only dismissal can wait for the closing animation.

SwiftUI can still measure the outgoing view after the next turn starts. Reading the live session from that view shrank the departing pill to just its padding and let a disappearing answer index into the next turn’s empty sources. Each view now draws from its own frame.
