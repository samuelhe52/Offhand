# 032 — CI time: Action Log

The Linux job compares the PR merge tree to its base or the entire push to the old tip. Both names of a moved file count. A missing base, an empty diff or an unclassified input means full coverage. The weekly run also covers mistakes in the path rules.

Windows now compiles the runner once for the app and the test executable. The slow desktop suite still runs for Windows changes and the shared panel contract. Ordinary Rust edits get a Windows debug build instead; Flutter page edits need no native SDK setup. We kept the original animation waits because shortening them could change what the screenshots show.

[031](../031-releases/000-plan.md) required a Windows ZIP from every main push so a later push could not strand a release. The push now proves only that CI passed. `make publish` starts a separate Windows build alongside Mac notarization and records its run ID. GitHub records the dispatch tip, not necessarily the release revision. The workflow checks ancestry and names the artifact after the actual checkout. Both identities matter on a retry.

## Open issues

[CI #86](https://github.com/samuelhe52/Offhand/actions/runs/51814747337) spent 84 seconds building the Windows app and 160 seconds on the recording panel tests. [002](002-widget-hosts.md) covers the separate cost of widget-only jobs. The first live release dispatch remains unmeasured.
