# 028 — Standalone app: Action Log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-24 | Private server, updater, website and original-app support removed | [PR 1](https://github.com/samuelhe52/SayIt/pull/1) |
| 2026-12-24 | Model loading at recording start, Windows behavior matched to v0.2.7 | [PR 2](https://github.com/samuelhe52/SayIt/pull/2), [017.002](../017-model-lifetime/002-load-at-recording.md), [027.002](../027-cursor-paste/002-windows-editors.md) |
| 2026-12-24 | Offhand name, icon, styles, interface text and README | PR 3 |

## Cleanup prompts

Each prompt ran on about 40 real dictations and a set of written cases, in English, Chinese and both mixed, with `deepseek-flash` from DeepSeek and `deepseek/deepseek-v4.1-flash` through OpenRouter. The most common failure was translation: the prompt was in one language, the dictation in another, and the model answered in the prompt's language.

| Style | Dictations translated, DeepSeek directly | Through OpenRouter |
| --- | ---: | ---: |
| Old default (Intent) | 5 of 120 | 14 of 120 |
| Light | not repeated | 0 of 120 |
| Clean | 0 of 120 | 0 of 120 |
| Organized | 0 of 240 | 0 of 72 |
| For coding agents | 0 of 120 | 0 of 120 |

Two things fixed it. The rule names what to keep ("a sentence in Chinese stays Chinese") instead of only forbidding translation, and the examples inside a prompt use both languages. With English-only examples, Organized still translated 7 of 144 Chinese dictations. Keep both when editing a prompt, and repeat the test well over 100 times: a prompt that fails 2% of the time passes a run of 40 almost half the time.

OpenRouter took about twice as long as DeepSeek directly for the same text (medians of 1.2–1.5 s against 0.6–0.7 s).

## MLX

PENDING

## Moving from SayIt Local

A trial on a copy of a real 0.3.0 profile (512 History entries, one 891 MB model) took about 3 seconds and left the old folder unchanged. Backups on a WebDAV server stay in the old app's folder and are not listed; download one and open it instead.

## Open issues

- Organized sometimes writes a list as prose through OpenRouter.
- The rename has not been tried on Windows.
