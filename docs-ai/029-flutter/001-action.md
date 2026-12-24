# 029 — Flutter app: Action Log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-24 | Core without Tauri | [PR 10](https://github.com/samuelhe52/Offhand/pull/10), [002](002-core-crate.md) |
| 2026-12-24 | Mac app with the native panel | [PR 11](https://github.com/samuelhe52/Offhand/pull/11), [003](003-mac-app.md) |
| 2026-12-24 | Remaining pages and first launch | [PR 12](https://github.com/samuelhe52/Offhand/pull/12), [004](004-pages.md) |
| 2026-12-24 | The Flutter app becomes Offhand; Tauri, Svelte and npm removed; Windows app | [PR 13](https://github.com/samuelhe52/Offhand/pull/13), [005](005-switch.md), [006](006-windows.md) |
| 2026-12-24 | One place for the defaults of all settings | [PR 14](https://github.com/samuelhe52/Offhand/pull/14), [007](007-setting-defaults.md) |
| 2026-12-24 | A window of their own for results on Windows | [PR 15](https://github.com/samuelhe52/Offhand/pull/15), [008](008-windows-results.md) |

## Outcome & current state (as of 2026-12-24)

- `crates/app` is the whole app without an interface. `crates/bridge` gives it a C interface and holds the interface's texts.
- `app/lib` has the pages, `app/macos` and `app/windows` the native windows, menus and recording panels.
- The profile did not change, so an older build can still open it.
- Building the Mac app now needs a Mac with Apple silicon.

## Deviations from plan

- Windows was planned without a floating pill. It has one, because the maintainer wanted to keep it.
- The stages were built on top of each other and merged together, not one at a time.

## Evidence

The maintainer used the Mac app of stage 3 with a copy of their own profile and found that it works. A signed build of stage 4 meets the signing requirement of the installed app, which is what macOS ties permissions to.

## Open issues

- Replacing the installed app, and opening at login with the new login item, were not tried before the merge.
- Resolved in [030](../030-interface/000-plan.md): many places were hard to read or badly laid out, and there were four dialog designs.
- Resolved in [007](007-setting-defaults.md): about 34 settings had their default only in the Dart code.
- What [006](006-windows.md) lists for Windows.
