# 028 — Standalone app: Action Log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-24 | Private server, updater, website and original-app support removed | [PR 1](https://github.com/samuelhe52/Offhand/pull/1) |
| 2026-12-24 | Model loading at recording start, Windows behavior matched to v0.2.7 | [PR 2](https://github.com/samuelhe52/Offhand/pull/2), [017.002](../017-model-lifetime/002-load-at-recording.md), [027.002](../027-cursor-paste/002-windows-editors.md) |
| 2026-12-24 | Offhand name, icon, styles, interface text and README | [PR 3](https://github.com/samuelhe52/Offhand/pull/3) |
| 2026-12-24 | GitHub repository renamed; the original's tags v0.0.3–v0.2.7 removed from it | |
| 2026-12-24 | Repeatable test of the cleanup prompts; the results below corrected; Organized rewritten to make lists reliably | [002](002-cleanup-benchmark.md) |

## Cleanup prompts

The most common failure was translation: the prompt was in one language, the dictation in another, and the model answered in the prompt's language. The English prompts ran repeatedly, normally 5 times, on 24 Chinese or mixed texts: 18 dictations and 6 written cases. The models were `deepseek-flash` from DeepSeek and `deepseek/deepseek-v4.1-flash` through OpenRouter.

| English prompt | DeepSeek, runs translated | Texts | OpenRouter, runs translated | Texts |
| --- | ---: | ---: | ---: | ---: |
| Old default (Intent) | 5 of 120 | 1 of 24 | 14 of 120 | 4 of 24 |
| The maintainer's own edited prompt | 1 of 120 | 1 of 24 | 2 of 120 | 1 of 24 |
| Light | not repeated | | 0 of 120 | 0 of 24 |
| Clean | 0 of 120 | 0 of 24 | 0 of 120 | 0 of 24 |
| Organized | 0 of 240 | 0 of 24 | 0 of 72 | 0 of 24 |
| For coding agents | 0 of 120 | 0 of 24 | 0 of 120 | 0 of 24 |

An earlier version of this table called the runs dictations, which made one bad text look like five. The new prompts were also tuned on the same texts they are scored on here, the Chinese prompts did not get this test, and the final wording did not run on Qwen. [002](002-cleanup-benchmark.md) is a later test with both languages, Qwen and texts kept aside from tuning.

Two things fixed the translation. The rule names what to keep ("Chinese stays Chinese") instead of only forbidding translation, and the examples inside a prompt use both languages. With English-only examples, Organized still translated 7 of 144 runs, from 2 texts. Keep both when editing a prompt. A text that fails usually fails again, so more texts show more than more repeats.

OpenRouter took about twice as long as DeepSeek directly for the same text (medians of 1.2–1.5 s against 0.6–0.7 s).

## MLX

Not adopted. The bar was at least 30% faster on short and long recordings without a large rise in memory. Fun-ASR Nano in 8-bit, medians of five alternated runs on an M1 Pro:

| Recording | transcribe-cpp 0.6.0 | MLX | Faster |
| --- | ---: | ---: | ---: |
| 3 s | 131 ms | 115 ms | 12% |
| 11 s | 443 ms | 314 ms | 29% |
| 43 s | 1,999 ms | 1,355 ms | 32% |
| 59 s | 2,065 ms | 1,394 ms | 32% |

Most dictations are short, and there the difference is 16 ms. MLX peaked at 1,750 MiB, against about 1,220 MiB for the current engine with its weights copied into memory. It would also add a second engine that only runs on Macs. MLX ran through Python; a Swift build was not measured. Loading at recording start removes a far larger wait ([017.002](../017-model-lifetime/002-load-at-recording.md)).

## Moving from SayIt Local

A trial on a copy of a real 0.3.0 profile (512 History entries, one 891 MB model) took about 3 seconds and left the old folder unchanged. Saved locations that name the old app are changed during the copy, so scheduled WebDAV backups continue in a new folder on the same server. Earlier backups stay in the old folder and are not listed; download one and open it instead.

macOS treats Offhand as a new app, so its permissions start empty. Home shows what is missing, and on macOS also warns while SayIt Local is open, because both apps would insert the same dictation. Both notices can go once nobody upgrades from 0.3.0, together with `adopt.rs`.

Anyone who used the "Chinese to English" preset now gets Clean, which never translates. Voice translate replaces it, but needs its own shortcut.

## Open issues

- The rewritten Organized prompts were not run on Qwen, and only partly on DeepSeek ([002](002-cleanup-benchmark.md)).
- The app compiles, passes its tests and packages an installer on Windows in CI. Nobody has used it on a real PC, including the first launch after the rename.
- If the first launch cannot copy the profile, for example with a full disk, the app quits without a message. Nothing is lost, and the next launch tries again.
