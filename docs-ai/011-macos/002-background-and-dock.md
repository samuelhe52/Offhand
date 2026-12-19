# 011.002 — Hidden-window capture and the Dock

The [original patch](macos-fixes.patch) preserves the four uncommitted files relative to `v0.2.7` (`905125d`), including the changelog and geometry test. It belongs to the reference implementation, not to the new build. Neither fix shipped in that tag.

## Capture after the main window disappears

Minimize or close the main window, leave the editor in front, then start a recording. Repeat after the first recording stops. The shortcut must capture audio without leaving the overlay at “Preparing”, showing the main window or keeping the microphone open between turns.

Disabling background timer throttling was insufficient. WebKit could still wait for focus on `getUserMedia`, including when it reused a previous grant. The local `configure_background_capture` changes two private WebKit preferences each time the main window is prepared. Carry the behavior into [native capture](../014-native-dictation/000-plan.md), not these private selectors. System microphone permission still applies.

## Small indicator after a tall result card

Display a paste-failure card, dismiss it and start another recording. The indicator must return to the same bottom edge above the Dock on the active display. Repeat on an offset second display with a different scale.

Separate move and resize calls could position the smaller indicator using the old card height. The local change computes one frame in logical points from the visible screen area and applies it on the main thread. `macos_card_and_pill_share_a_bottom_edge_above_the_dock` captures the geometry. It does not establish how a live window behaves.
