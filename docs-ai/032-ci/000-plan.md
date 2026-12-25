# 032 — CI time: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-26 |
| **Related** | [Windows](../029-flutter/006-windows.md) · [Releases](../031-releases/000-plan.md) |

[CI #82](https://github.com/samuelhe52/Offhand/actions/runs/51809541144) spent 8m35s on a README edit. The caches hit. Windows compiled the runner twice, once for the app and again for its UI tests. In [#81](https://github.com/samuelhe52/Offhand/actions/runs/51787134733), the first job started 8m47s after the push, as the preceding run finished.

Use [Prowl’s](https://github.com/onevcat/Prowl/blob/main/scripts/ci_test_scope.py) rule for uncertain changes: run everything. As in [CC Switch](https://github.com/farion1231/cc-switch/blob/main/.github/workflows/ci.yml), apply the same path rules to PRs and main pushes, run the full suite weekly and on demand, and build release packages separately.

Skip Markdown-only changes. Native changes need their platform. Flutter pages originally ran widget tests on both hosts; [002](002-widget-hosts.md) keeps the full widget suite on the Mac and narrows the second run. Shared Rust needs both debug builds but not the Windows screenshot suite. Keep the real desktop tests for Windows and shared panel changes. Combine requirements across all changed paths, including the old path of a rename. Share Windows compilation and overlap independent tests.

Keep successful push CI as a release prerequisite. `make publish` should request a Windows build for the approved commit, not the latest revision. A retry must use the same run and verify its ZIP against GitHub’s digest, even if `main` moved during notarization.

Check mixed and uncertain diffs, skipped and full runs, release identity and interrupted uploads. Compare warm timings on GitHub after rollout.

## Amendments

- Updated 2026-12-26: [When to run widget tests on Windows](002-widget-hosts.md)
