# 013 — Compatibility baseline: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |
| **Stage** | 0 · [Baseline](../README.md#new-implementation) |
| **Related** | [Dictation modes](../001-dictation/000-plan.md) · [Release isolation](../023-fork-releases/000-plan.md) |

## Scope and baseline

Match `v0.2.7` (`905125d`) on Windows 10/11 x64 and macOS 14+ on Apple silicon. Keep Tauri 2. Judge compatibility by what users can do, what data leaves the device and what survives a failure. Code size is not a release criterion.

Use the tag, not this checkout, for comparisons. Two local macOS changes are separate regression cases: start dictation with the main window hidden, and keep the overlay above the Dock after a result card closes. For each intentional difference, record the old outcome, the reason and a test for the new outcome.

## Branch and evidence

Keep the personal GitHub fork and its history. `rewrite` starts from the release tag in `SayIt-rewrite`, with the license, contributor credit and design records but no inherited project layout. The adjacent `SayIt` checkout keeps `main` and the [two uncommitted fixes](../011-macos/002-background-and-dock.md). Consult it for behavior, not as a directory template. Preserve published history and tags.

Use test audio and isolated profiles. Running the tag from a separate checkout still opens the signed-in user’s `com.sayit.app/sayit.db`. Restore into the old app only in a disposable OS account or VM. Remove personal information from traces. For each action record the shortcut, target app, data sent, visible result, clipboard and History effects. Include short holds, timeouts, canceled turns, delayed replies, unavailable providers, empty audio and corrupt backups. Compare first audio, stop-to-insert time and memory on the same hardware.

The planned differences include [paste feedback](../015-paste-feedback/000-plan.md), [speech time](../016-speech-time/000-plan.md), [model lifetime](../017-model-lifetime/000-plan.md), [backup-only migration](../020-backup-restore/000-plan.md) and a [private trial](../021-trial-service/000-plan.md).

## Acceptance

Every shipped workflow has an expected result or an explicit reason it differs. Separate observations from untested targets. Use the [stage review rules](../README.md#stage-reviews) after this stage and each subsequent one.

## Amendments

- 2026-12-20: [Local transcription, optional cloud cleanup and comparison cases](002-validation.md).
