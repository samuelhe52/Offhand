# 029.007 — One place for the default of every setting

## Context

A setting that was never saved is missing from the profile, and every reader filled the gap itself: 34 only in the Dart pages, others in Rust, some in both with different values. A page could show one value while a dictation used another, and nothing noticed a misspelled name.

## Decision

`crates/app/src/preferences.rs` is the only place that names a default: the fields of `Preferences`, and the table `DEFAULTS` for everything else.

| Choice | Reason |
| --- | --- |
| Defaults in the table are filled in when settings are read or shown, and never saved. | One that is improved later still reaches everyone who left it alone. That does not hold for the fields of `Preferences`, which are all saved with the first change to any setting, nor for the parts of a setting such as `textPostProcess` once one part was changed. |
| The core sends the interface every setting. A page that reads an unknown one fails its test, and the core refuses to save one. | Both used to pass in silence. |
| In the table, an empty text, or a value of another type, counts as not saved. | The pages already worked that way, Rust did not. |
| Replies and service rows use another type, `Fields`, that allows gaps. | They really do leave fields out. |
| Backups check themselves against the table instead of searching the Dart code for names. | The search missed settings that were saved in an unusual way. |

`text::finish` still asks whether the text replacements were saved. Ours are matched with more care than a person's own, until the person saves the list.
