# 028 — Standalone app: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-24 |
| **Related** | [Backups](../020-backup-restore/000-plan.md) · [Model lifetime](../017-model-lifetime/000-plan.md) |

This app began as a rewrite of SayIt by crosswk and carried everything needed to stay compatible with it: a private server, its update feed, its backup format, its website and its name. None of that is used, and each part constrained unrelated changes. From here it is a separate product with its own identity.

## Decisions

| Choice | Reason |
| --- | --- |
| Remove server mode, corrections, feedback and notices. | All four needed a private server. Local recognition and the user's own cloud keys cover dictation. A profile that used server mode opens in local mode with its History intact. AI cleanup turns off if the server did it, so the text never moves to a saved provider unasked. Archived corrections and feedback from the original app are deleted, because nothing can send or show them. |
| Remove the updater. | It needs a signing key, a published feed and a build for both platforms. There are no published builds. Releases are downloaded by hand until that changes. |
| Refuse backups from the original app (0.2.x). Keep opening this app's own. | Both used one envelope with different settings, so every import carried a second set of rules. The refusal has its own message, so the file does not look damaged. |
| Download models from the repositories of transcribe.cpp's authors, pinned to a revision. | The previous source was the original author's own copy. A pinned revision and hash cannot change under an installed app. |
| Keep Windows, marked untested. | It builds from the same code, but nobody runs it on Windows. |
| Rename the app to Offhand, with its own identifier, data folder, icon and version line starting at 0.4.0. | The old name and icon belong to the original app. The two can also be installed side by side. |
| Copy the SayIt Local profile at first launch and never write to it. | The old app keeps working until its owner removes it, so a bad first release costs nothing. The profile arrives last, so an interrupted copy starts again. Opening at login is not carried over, because both apps would answer the same shortcut. |
| Replace the cleanup presets with four styles: Light, Clean, Organized and For coding agents. | The old set overlapped, and its default translated some Chinese dictations. A person choosing a style decides how much may change, so the styles are ordered by that. A built-in prompt that was edited becomes the person's own style and stays selected. |
| Name this app in its backups. | 0.3.0 backups cannot be told from the original's by format alone, only by version number. |
| Keep the AGPL-3.0 license, Git history and one line of credit. | The license requires it, and the history explains the code. |

Six of the seven model files are byte-identical at the new source. Fun-ASR Nano Q8_0 has the same tensors and four extra capability flags in its header, so its size and hash differ. An installed copy of the earlier file stays valid and is checked against its own hash; nobody downloads 891 MB again for the same weights.

## Acceptance

Open a 0.3.0 profile that used server mode, and one that did not. Restore a 0.3.0 backup, and refuse a 0.2.7 one without changing any data. Install each model from its new source. Nothing in the app contacts the original project's hosts.

## Amendments

- Updated 2026-12-24: a repeatable test of the cleanup prompts, with its first results — see [002-cleanup-benchmark.md](002-cleanup-benchmark.md)
- Updated 2026-12-25: instructions for every style, a clearer layout for coding agents and numbers in digits — see [003-instructions-layout-numbers.md](003-instructions-layout-numbers.md)
