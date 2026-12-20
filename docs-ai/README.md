# SayIt design records

[Product history](#product-history) · [Six stages](#new-implementation) · [After the rewrite](#after-the-rewrite) · [Stage reviews](#stage-reviews) · [Two local macOS fixes](011-macos/002-background-and-dock.md)

## Product history

Entries 001–012 reconstruct the decisions behind the original releases from their commits, release notes and source. Dates refer to those changes, not the creation of these records. The action logs describe the original app through `v0.2.7`, not the new build.

| Entry | Status | Plan | Action |
| --- | --- | --- | --- |
| 001 · Dictation at the cursor | Implemented | [Plan](001-dictation/000-plan.md) | [Action](001-dictation/001-action.md) |
| 002 · Re-transcription from History | Implemented | [Plan](002-history-routing/000-plan.md) | [Action](002-history-routing/001-action.md) |
| 003 · Paste recovery and the clipboard | Implemented | [Plan](003-paste-recovery/000-plan.md) | [Action](003-paste-recovery/001-action.md) |
| 004 · Updates without interrupted dictation | Implemented | [Plan](004-updates/000-plan.md) | [Action](004-updates/001-action.md) |
| 005 · Settings transfer and full backups | Implemented | [Plan](005-backup-formats/000-plan.md) | [Action](005-backup-formats/001-action.md) |
| 006 · Quiet speech, silence and device faults | Implemented | [Plan](006-microphone-signals/000-plan.md) | [Action](006-microphone-signals/001-action.md) |
| 007 · Local recognition and model memory | Implemented | [Plan](007-local-models/000-plan.md) | [Action](007-local-models/001-action.md) |
| 008 · When and where to run cleanup | Implemented | [Plan](008-cleanup-routing/000-plan.md) | [Action](008-cleanup-routing/001-action.md) |
| 009 · Recording recovery across disconnects | Implemented | [Plan](009-recording-recovery/000-plan.md) | [Action](009-recording-recovery/001-action.md) |
| 010 · Provider profiles and recognition routes | Implemented | [Plan](010-provider-routes/000-plan.md) | [Action](010-provider-routes/001-action.md) |
| 011 · macOS desktop support | Implemented | [Plan](011-macos/000-plan.md) | [Action](011-macos/001-action.md) |
| 012 · Translation, Ask and push-to-talk | Implemented | [Plan](012-voice-actions/000-plan.md) | [Action](012-voice-actions/001-action.md) |

## New implementation

Keep the personal fork and its ancestry. The `rewrite` worktree starts without the old source layout. The separate `main` checkout is a behavioral reference. Compare against the release tag and treat the [two local fixes](011-macos/002-background-and-dock.md) as separate cases.

| Stage | Entry | Status | Plan | Action |
| --- | --- | --- | --- | --- |
| 0 · Baseline | 013 · Compatibility baseline | Implemented | [Plan](013-compatibility/000-plan.md) | [Action](013-compatibility/001-action.md) |
| 1 · Dictation | 014 · Native dictation | Implemented | [Plan](014-native-dictation/000-plan.md) | [Action](014-native-dictation/001-action.md) |
| 1 · Dictation | 015 · Feedback after a failed paste | Superseded by 027 | [Plan](015-paste-feedback/000-plan.md) | [Action](015-paste-feedback/001-action.md) |
| 2 · Engines | 016 · Speech time for AI cleanup | Implemented | [Plan](016-speech-time/000-plan.md) | [Action](016-speech-time/001-action.md) |
| 2 · Engines | 017 · Local model lifetime | Implemented | [Plan](017-model-lifetime/000-plan.md) | [Action](017-model-lifetime/001-action.md) |
| 2 · Engines | 018 · Recognition routes and voice actions | Implemented | [Plan](018-recognition-routes/000-plan.md) | [Action](018-recognition-routes/001-action.md) |
| 3 · Desktop | 019 · Settings, overlay and History | Implemented | [Plan](019-desktop/000-plan.md) | [Action](019-desktop/001-action.md) |
| 3 · Desktop | 020 · Moving to the fork through backups | Implemented | [Plan](020-backup-restore/000-plan.md) | [Action](020-backup-restore/001-action.md) |
| 4 · Service | 021 · Private trial and server compatibility | Implemented | [Plan](021-trial-service/000-plan.md) | [Action](021-trial-service/001-action.md) |
| 4 · Service | 022 · Bilingual site, gateway and demo | Implemented | [Plan](022-site-and-demo/000-plan.md) | [Action](022-site-and-demo/001-action.md) |
| 5 · Release | 023 · Separate installation and signed updates | Implemented | [Plan](023-fork-releases/000-plan.md) | [Action](023-fork-releases/001-action.md) |

## After the rewrite

| Entry | Status | Plan | Action |
| --- | --- | --- | --- |
| 024 · Release comparison | Implemented | [Plan](024-release-comparison/000-plan.md) | [Action](024-release-comparison/001-action.md) |
| 025 · Desktop ownership | Implemented | [Plan](025-desktop-boundary/000-plan.md) | [Action](025-desktop-boundary/001-action.md) |
| 026 · Startup | Implemented | [Plan](026-startup/000-plan.md) | [Action](026-startup/001-action.md) |
| 027 · Paste at the cursor | Implemented | [Plan](027-cursor-paste/000-plan.md) | [Action](027-cursor-paste/001-action.md) |

## Stage reviews

After each stage, a fresh independent reviewer examines the whole stage. Verify each finding, combine duplicates and fix regressions with a failing case first where tests exist. Resolve ambiguous cases without waiting for the maintainer. Explain each decision, including dropped findings and reviewer failures.

Stop when no fixes remain, after four rounds, or when a fix breaks the same area again. In the last case, revisit the design rather than patch it again. Identify fixes made after the last review. Start the next stage with a new four-round limit.

Prioritize local transcription and optional cloud AI cleanup. [Validation scope](013-compatibility/002-validation.md) does not require live cloud ASR or AI services, Windows runtime or a GPU server. Keep support and distinguish untested paths from successful checks.
