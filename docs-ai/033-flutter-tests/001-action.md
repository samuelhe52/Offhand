# 033 — Flutter tests: Action Log

`Desktop.open` can choose the first page before the window is built. That lets a test start at a form without also building Home and walking the sidebar. The English layout sweep still follows the visible links, as do tests where leaving and returning matters.

Key drafts, edit ordering and time saved are checked without a window. The credential tests check what Flutter sends to Rust rather than implementing a second key store. The prompt field runs on its own for autosave and inside the app for imports while editing.

The tradeoff is less visual coverage. The suite no longer compares animation curves, simulates a drag, checks scroll anchoring as History grows, or walks every editor in both languages. A change to those interactions needs a manual check.

Locally, `flutter test` took 48.7 CPU seconds for 67 tests, down from about 89 for 92. These are separate runs on a shared machine, not hosted CI times.
