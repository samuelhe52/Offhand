# 036 — One range for Home and Usage: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-31 |
| **Related** | [030.003 Dashboard](../030-interface/003-dashboard.md) |

## Decision

The seven-day card on Home cannot show someone’s usual view if they care about today or a longer period. Make the existing Usage control select one persisted range. Home names the range and opens Usage at that range; no second picker or pin setting. Looking at another period changes Home too. Keep seven days for new profiles.

Show hourly bars for Today and daily bars for seven and thirty days. For All time, keep lifetime figures and replace the long-range bars with a calendar of daily words, not attempts or streaks. Limit the preview on Home to a labelled trailing year; keep earlier years accessible in Usage. Preserve the local-calendar and word-count conventions of 030.003. A day with no words must look different from a day outside the displayed period.

## Acceptance

Exercise all four ranges, reload, calendar boundaries, empty and multi-year History, Chinese and English, and compact layouts. Check that Home and Usage agree after navigation and changes to History, including when the date changes. Inspect rendered cards and calendar labels.
