# 031 — GitHub Releases: Action Log

`make release` still builds for local use. `make dist` is the separate path that contacts Apple. `make publish` prepares a draft; the maintainer decides when to publish it. The [release skill](../../.agents/skills/offhand-release/SKILL.md) covers the handoff.

GitHub already serves the Windows artifact as a ZIP. Keeping those bytes lets us check the download against the Actions digest. Re-signing a Mac build would change its digest, so an interrupted upload resumes from the files saved for that commit. A mismatch stops the upload rather than replacing a draft asset.

In the 0.4.0 rehearsal, Gatekeeper accepted the disk image and the app mounted from it. The Windows ZIP from [main CI](https://github.com/samuelhe52/Offhand/actions/runs/51771236398) matched its digest and contained the app and runtimes. No GitHub release or tag was created. Draft upload and verification of public downloads remain for the first release.

Before merging, the first version was found to accept only the latest commit on `main`, so any push during notarization blocked the release and an unfinished draft. It now runs from a detached worktree at any commit on `main`. An offline simulation with a stand-in for `gh` covered creating and resuming after `main` moved. The built Mac app was checked for the licenses of its native code.
