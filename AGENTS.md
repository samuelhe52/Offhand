# AGENTS.md

## Commands

- `make dev`: run "Offhand Dev" on its own profile
- `make check` and `make test`: what CI runs on the Mac, apart from the debug build
- One Rust test: `cargo test --locked -p offhand-app <name>`
- One Flutter test: `cd app && flutter test test/flow_test.dart --plain-name "<name>"`
- `make samples`: after changing settings, models or core commands, because the Flutter tests use this data
- `make licenses`: after changing Rust dependencies
- `make bench` spends real credit. Start with `--dry-run`, state the cost and check the balance before a real run.

## Architecture

- `crates/app` is the whole app without an interface. The other crates serve it: `input` (microphone), `keys` (shortcuts), `platform` (reading and pasting at the cursor), `speech` (local models), `routes` (cloud services).
- `crates/bridge` is its C interface, and holds the interface texts in both languages.
- `app/lib` has the Flutter pages. `app/macos` and `app/windows` have the native windows, menus and recording panels.
- Interfaces send named JSON requests to `App::call` (`crates/app/src/commands.rs`).

## Rules

- Rust owns decisions, credentials and defaults. Never send a saved key to the interface.
- Name setting defaults only in `crates/app/src/preferences.rs`.
- Errors people meet leave Rust as codes, worded by `error.<code>` in both files in `crates/bridge/strings`.
- The recording panel shows untrusted text. It may only use the commands in `panel_may`.
- Mark code that only serves older versions `UNTIL <version>`.
- Work around `prism_ui` bugs in the app instead of forking it, and name the version in a comment, as in `prism_ui 0.2.0`. When upgrading, search for that and try to remove each workaround.

## Interface

- Show what is needed often on the page and hide the rest. Most rows need no explanation; cut text that does not help.
- Details and forms open as panels from the right. Edit small things in place, and avoid nested panels for them.
- Open pages through `Desktop.open`; never set `Desktop.page`.
- Use the same motion everywhere, and respect Reduce Motion.

## Working here

- Work directly on main unless 1) user explicitly asks for a branch, 2) the change is large or experimental, or 3) you are working on a PR that is not yet ready to merge.
- Prefer a few large, coherent pull requests, because each review is costly.
- When Mac quality and Windows support conflict, favour the Mac.
- `docs-ai` records why things work as they do. Read the relevant entry before changing a design. For substantial changes, write the plan first and the action log after.
