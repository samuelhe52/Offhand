# 029.005 — The switch

## Context

Stage 4 of the plan. The Flutter app becomes Offhand: same name, identifier, profile and permissions. Tauri, Svelte and everything npm are gone.

## Decision

| Choice | Reason |
| --- | --- |
| The app opens Offhand's profile where it is. | Both apps ran on the same core, so nothing has to be converted, and the previous build can still open it. |
| The launch agent `~/Library/LaunchAgents/Offhand.plist` stays until macOS accepts the login item, and counts as "Open at login" until then. | Removed first, a refusal would silently end opening at login. With both, Offhand would open twice. |
| Restoring a backup goes on when macOS refuses the login item. | The whole restore used to be rolled back. The settings show what macOS reports, so they stay true. |
| Only an agent that opens this very copy of the app is replaced. | A build run from another folder must not take the installed app's login item. |
| Debug builds are "Offhand Dev", with their own identifier and a copy of the profile. | macOS ties permissions to the identifier and the signature. An unsigned build under Offhand's identifier could cost the installed app its permissions. |
| The interface's texts moved to `crates/bridge/strings`, without the 79 that nothing used any more. | They are built into the bridge, and both native shells and Flutter read them from there. |
| The core sorts every phase of a dictation into a `kind`, and says whether it is `busy` and how many seconds are left (`crates/app/src/view.rs`). An interface uses the phase itself only to choose words. | Rust, Swift, Dart and C++ each had their own lists of phases. A new phase missing from one of them would have shown nothing, or a pill where a card belongs. Now Rust does not compile until the phase is sorted. |

"Offhand Next", the trial app of stage 3, is not taken over. Dictations made in it stay in `~/Library/Application Support/io.github.samuelhe52.offhand.next`, beside copies of the API keys and History. Quit it before using Offhand, because both answer the same shortcuts, and delete that folder once nothing in it is needed.

`make install` still refuses to replace an app that was signed with another certificate.

## Surprises

- The old program was named `offhand` and the new one is `Offhand`. The disk does not distinguish them, so the old launch agent starts the new app, with `--background`. The app therefore still understands that argument.
