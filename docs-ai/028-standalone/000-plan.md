# 028 — Standalone app: Plan

| | |
| --- | --- |
| **Status** | In progress |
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
| Keep the AGPL-3.0 license, Git history and one line of credit. | The license requires it, and the history explains the code. |

Six of the seven model files are byte-identical at the new source. Fun-ASR Nano Q8_0 has the same tensors and four extra capability flags in its header, so its size and hash differ. An installed copy of the earlier file stays valid and is checked against its own hash; nobody downloads 891 MB again for the same weights.

## Acceptance

Open a 0.3.0 profile that used server mode, and one that did not. Restore a 0.3.0 backup, and refuse a 0.2.7 one without changing any data. Install each model from its new source. Nothing in the app contacts the original project's hosts.
