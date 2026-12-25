# 031 — GitHub Releases: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-25 |
| **Related** | [Standalone app](../028-standalone/000-plan.md) · [Flutter](../029-flutter/005-switch.md) |

Offhand needs a download that outlives a CI run. The first use of this workflow, 0.5.0, is a separate release. People will still install updates by hand.

| Choice | Reason |
| --- | --- |
| Sign on the maintainer's Mac. Notarize and staple the app, then the disk image, as Tidemark and Kasumi do. | The signing identity and Apple credentials stay in the Keychain. The app keeps its ticket after the user copies it out of the image. Local installs should not wait for Apple. |
| Distribute the unsigned Windows ZIP from the successful main CI run for the same commit. Superseded by [032](../032-ci/001-action.md): build it on demand for the tested commit. | That is the build the smoke test ran. Taking the latest artifact by name could ship a different revision. |
| Prepare a draft, not a published release. | The maintainer can check both downloads and the notes before GitHub creates the tag. A failed upload must not leave a partial release public. |
| Release any tested commit on `main`, not only its latest. [032](../032-ci/000-plan.md) excludes Markdown-only pushes. | CI and notarization take long enough for other work to land. Requiring the latest commit would strand files that Apple has already notarized. |
| Generate the licenses of the Rust and C++ code from the crates, and let Flutter add them to its own. | A public download has to include them, and Flutter only knows the Dart packages. A test fails when dependencies change without `make licenses`. Help shows the result. |

## Acceptance

Check that the version in the packaged app matches the release, Gatekeeper accepts both artifacts on Mac, and the ZIP contains the Windows runtime. Reject conflicting tags, builds and existing assets. Rehearse without publishing. The release skill must distinguish preparing a draft from approving publication and verify the actual downloads afterward.
