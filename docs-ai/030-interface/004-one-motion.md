# 030.004 — One Motion at a Time

## Context

Folding the sidebar showed the old and the new window on top of each other while everything moved.

## Decision

`PrismApp` compares its `ThemeData` by identity. When it gets another one, `ThemeCrossFade` takes a picture of the window and fades it out on top. `Look.theme` made a new one after every saved setting, so every switch set off that fade. It was only visible when something moved, as the sidebar does. `Look.theme` now keeps its result until the color, its style or the brightness changes. The fade is still wanted then.

A panel that stays after a click beside it now also stays after a click on its place in the sidebar. That holds for a backup under review and for a chosen word list, which both took effort to get. A question was not added, because closing them with Close or Escape is deliberate. [007](007-small-decisions.md) keeps that protection for word lists in a dialog.
