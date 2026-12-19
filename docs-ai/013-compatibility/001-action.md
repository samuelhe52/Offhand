# 013 — Compatibility baseline: Action Log

The [comparison cases](002-validation.md) separate release behavior from intended changes. The reference is `905125d`, not a running instance of the user’s app. In particular, the release counts all captured samples for cleanup; the replacement counts only voiced samples. The local macOS patch is separate evidence for window behavior, not part of the tag.

The WAV inputs come from the release’s `client/src-tauri/resources` test set. The JSON files are synthetic examples of the legacy backup formats and cleanup decisions. They contain no credentials. The backup example describes a ZIP member, not a settings file for import by itself.

## Open issues

The old GUI has no isolated live timing baseline. Do not infer a speedup from fixture performance. Hardware, permissions and external service checks must be reported separately from local tests.
