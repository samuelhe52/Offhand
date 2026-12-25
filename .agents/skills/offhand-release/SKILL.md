---
name: offhand-release
description: Prepare, resume, publish or verify an Offhand GitHub release. Use for release readiness, version bumps, release notes, signed and notarized macOS downloads and the Windows ZIP, including requests like “ship a patch” or “发个新版本”. Not for local make release or make install, which never publish.
---

# Release Offhand

Run from the repository root. Environment variables set in one command may be gone in the next, so pass them inline as below. A readiness check is read-only. A request to prepare a release ends at a verified **draft**. Never infer permission to publish from a version number or a request to build. Resume from verified state; never move a tag, overwrite a published asset or discard unrelated edits.

## Preflight and notes

1. Fetch `origin main` and check the branch, clean tree and `HEAD` against `origin/main`. Stop on divergence. Use `gh release list --exclude-drafts --exclude-pre-releases` for the baseline. Old local SayIt tags are not Offhand releases. Check for a draft, local tag and remote tag for the intended `vX.Y.Z` before bumping anything.
2. Check `gh auth status`, `command -v create-dmg` (the npm tool), and `security find-identity -v -p codesigning`. Set `APPLE_SIGNING_IDENTITY` if there are multiple Developer ID Application identities. The notary profile is `$NOTARY_PROFILE`, or `notary-profile` when it is unset. Check it with `xcrun notarytool history --keychain-profile <profile>` without printing the history. Never copy credentials into the repository.
3. Use the requested version or propose one. Review commits since the last Offhand release, checking the diff for user-visible changes. For the first release, describe the app rather than generating a changelog from inherited history. Write short English notes, omitting internal work and bugs never shipped. Include Apple silicon and macOS 14+, drag to Applications, and the experimental unsigned Windows x64 ZIP (extract it and run `Offhand.exe`). Updates are manual. Save the notes outside the checkout.
4. Show the version, commit range, full notes and proposed actions. Get approval before changing or pushing `main` or creating a remote draft. If a change requires a PR, wait for it to land before preparing assets. Approval for a draft is not approval to publish.

## Prepare

- If the manifests already name the agreed version, skip the bump. Otherwise `make version VERSION=X.Y.Z`; review `Cargo.toml`, `Cargo.lock` and `app/pubspec.yaml`. Only the workspace version, its consumers in the lockfile and the Flutter version should change. Run `node --test release/*.test.mjs`. Commit only the version changes and push as approved.
- Build in a worktree of its own, so that other work on `main` can continue: `git worktree add --detach ../Offhand-release <commit>`, then `make setup` there. Run everything below from it. `main` may move on, but the release stays at this commit.
- Wait for the **push** run of `ci.yml` on `main` at the exact commit. Find it with `gh run list -w ci.yml -b main -e push -c "$(git rev-parse HEAD)" -L 1` and follow it with `gh run watch RUN_ID --exit-status` in the background. Markdown-only pushes skip CI. If no bump is needed and only Markdown changed since the last tested commit, propose that tested commit for approval instead. Never pair an earlier ZIP with a later commit.
- `make dist` builds just the Mac DMG. For both assets run `NOTARY_PROFILE=<profile> make publish DRY_RUN=1` for a rehearsal or `NOTARY_PROFILE=<profile> make publish NOTES=/absolute/path/to/notes.md` for an approved draft. Both start or reuse a `windows.yml` build on GitHub for the approved SHA while the Mac signs and notarizes. Run in the background. Only the latter creates or resumes a draft. Neither pushes a tag. Review the draft's target SHA, body and all three asset digests. A resume preserves the draft's existing notes.

## Recovery

- Signing or notarization failure: inspect `xcrun notarytool log SUBMISSION_ID --keychain-profile <profile>` for a rejection. Fix the cause before retrying. A code change needs fresh review and a new green main run.
- Windows build failure: inspect the run named in `.local/releases/<commit>/windows-run`. For a transient failure before assets were prepared, rerun that same GitHub run, then repeat `make publish`. Do not dispatch a replacement for a prepared ZIP.
- Interrupted upload: keep the worktree and its `.local/releases/<commit>/`. Rerun the same command there, even if `main` has moved on. It reuses the checked files and uploads only missing assets. Stop on any conflict, changed revision, expired artifact or digest mismatch. Never use `--clobber`.
- The release needs another commit, or its local files are lost: the existing draft cannot be reused. With approval, delete it with `gh release delete vX.Y.Z --yes` after checking that it is still a draft, and prepare again.
- If already published, skip straight to verification. If anything is wrong, report it and ask before changing GitHub state.

## Publish and verify

Show the draft URL, notes and target commit. Leave publication to the maintainer unless they explicitly approve publishing this draft. Immediately before publishing, confirm there is still no tag, the draft targets the approved SHA and the notes and asset hashes still match. With approval use `gh release edit vX.Y.Z --draft=false --latest`.

Verify the published release, not the build folder:

1. `gh release view --json tagName,isDraft,isPrerelease,assets,body,url` must show the intended stable release as latest. Fetch the tag and compare `git rev-parse 'vX.Y.Z^{commit}'` with the approved commit.
2. Download with `gh release download vX.Y.Z -D "$dir"` to a fresh temporary directory. Compare `SHA256SUMS` to the approved local copy, then run `shasum -a 256 -c SHA256SUMS` and `unzip -t Offhand-*-windows-x64.zip` there.
3. Validate the DMG with `xcrun stapler validate` and `spctl -a -t open --context context:primary-signature -vv`. Mount it read-only with `hdiutil attach -readonly -nobrowse -mountpoint "$dir/mnt"` and detach on exit. Check the app's `CFBundleShortVersionString`, `codesign --verify --deep --strict`, `xcrun stapler validate` and `spctl -a -t execute -vv`. Do not replace the installed app.
4. Report the release URL, tagged commit and checks, including omissions. On first publication, flag the README installation instructions for an update. Remove the release worktree. Routine releases do not need a design record.
