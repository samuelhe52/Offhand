# 036 — One range for Home and Usage: Action

2026-12-31 · [Plan](000-plan.md) · Supersedes the fixed range in [030.003](../030-interface/003-dashboard.md).

The range belongs to this device. Changing it in Usage updates Home and survives a restart. Importing someone else's settings does not change it. There is no separate Home setting or second copy of the selection.

Today groups words by local clock hour. Seven and thirty days use calendar days, including today. All time keeps lifetime totals even on Home, where only the past year's activity fits. The preview names that shorter period; Usage shows the calendar years with the newest first. Each day has a date and word count for hover and accessibility. Empty days stay visible; days outside the interval have no cell.

Use the same snapshot for totals and app and style shares. The cutoff is a local date, not an instant. If a restored recording is dated tomorrow, it counts only toward lifetime figures. If its clock time is later today, it counts today, in the hour shown in History. A system time-zone change invalidates the snapshot even when two zones have the same offset today: their rules for earlier dates can differ.

Reopened a temporary profile to check persistence. Checked synthetic History at midnight, leap day and year boundaries, including a narrow window, an empty year and multiple years. Inspected the English and Chinese Home and Usage renders, including dark mode and reduced motion.
