# 023 — Separate installation and signed updates: Action Log

The app installs as SayIt Local (`io.github.samuelhe52.sayit`). The original app and its data stay separate. A speech service cannot select the update feed. Builds without a publisher key do not check for automatic updates.

The release tools produce one `platform.json` per build. Only the merge produces `latest.json`. A production merge requires both Apple silicon macOS and x64 Windows: publishing one platform alone at the shared feed would hide available updates from the other one. The source revision and version must match the checkout and tag. See [packaging](../../README.md#checks-and-packaging).

A cached update remains available offline until a newer package passes validation. On macOS this includes the app identity and code signature as well as the updater signature. A tagged build requires a Developer ID Application signature. An ad hoc signature is for local testing only.

Install from About or quit once work has finished. The tray shows when an update is ready. SayIt defers installation during active work and restarts after success. A failed installation leaves recovery details visible.

## Open issues

A disposable key and ad hoc macOS signing are not release credentials. Production needs the fork’s real signing keys, both platform builds and platform distribution checks. No public release, production upgrade, rollback or uninstall was performed.
