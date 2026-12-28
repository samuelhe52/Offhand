# 034 — Mac recorder across Spaces: Action Log

## Outcome

`PanelController` owns display selection, placement and panel lifetime. The `oh_place` bridge and the lookup of an AppKit window by raw pointer are gone. Swift sets the window policy before first presentation, including `canHide = false` and `.canJoinAllApplications` alongside `.canJoinAllSpaces`.

A turn keeps one host from preparation through paste and any result. A new turn retires that host even if the previous exit is still animating. The old completion cannot close the new window. On an active Space change, bring the panel forward without activation, replacing it if AppKit reports it on the wrong Space. Wake and display notifications coalesce before placement, retaining the display by ID where possible. Ending a turn cancels pending placement so an idle recorder cannot reappear.

## Evidence and limits

A native harness drove the actual SwiftUI panel with synthetic meter updates. A continuous ScreenCaptureKit stream limited to the test app showed 5 s on the starting Space, 6 s on the adjacent Space and 7 s back on the original. Frontmost app identity held on presentation. Posting wake and display notifications restored a deliberately displaced panel. An interrupted card exit did not dismiss the next turn, and pending placement did not reopen a dismissed panel.

The old configuration probe did not complete a Space switch. The recording supplied by the maintainer remains the evidence for the original failure. The successful run does not isolate which setting matters or establish behavior under every capture mode. Only one physical display was available; actual sleep and monitor removal remain untested.
