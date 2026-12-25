# 033 — Flutter tests: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-26 |
| **Related** | [Interface](../030-interface/000-plan.md), [CI time](../032-ci/000-plan.md) |

The 92 remaining tests still took about 89 CPU seconds locally. Many opened Home, navigated to a setting and waited for transitions just to check one operation.

Exercise navigation in one cramped English layout and in journeys that depend on changing pages. Start other widget tests at the page they need. Test calculations and saved state without a window where possible. Keep a Chinese smoke test and check Reduce Motion on a representative transition rather than sampling every frame of every page.

Keep the cases where a mistake could leak a key, overwrite an edit, lose a dictation or leave shortcuts paused. Compare local CPU time for the same Flutter command and check the remaining cases with the analyzer. No app changes or coverage quota.
