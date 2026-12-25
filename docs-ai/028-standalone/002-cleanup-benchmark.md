# 028.002 — Cleanup benchmark

## Context

The four styles were chosen with throwaway Python scripts that held a copy of the request code. They counted repeats as if each were another dictation, and scored the prompts on the texts they had been tuned on.

## Decision

`make bench` (`crates/routes/examples/cleanup`) replaces them. It is an example of `offhand-routes`, so it calls the app's own `writing::generate`, needs no Tauri build and never ships.

| Choice | Reason |
| --- | --- |
| Count failed texts before failed runs. | Repeats of one text are not independent. |
| Hold out half of the dictations, by a hash of the text, and mark some written cases as held out. Show only totals for them. | A prompt can be fitted to the texts it was tuned on. A hash keeps each dictation on one side as History grows. |
| Take dictations in turn from three lengths, from Chinese, English and mixed ones, and from both sets. | Long, Chinese and mixed dictations then appear even in a small sample. Translation only happened to Chinese and mixed ones. |
| Check with fixed rules, not another model. | A rule gives the same answer every time and sends the text to nobody else. It cannot judge style, so a pass means only that no known failure was found. |

The test leaves out what the app may add to a prompt: the word list, added instructions, rules for single apps and the text around the cursor.

## First run

These results are for the prompts before the change below. One run on 2026-12-24, with 30 dictations (18 for tuning, 12 held out) and 38 invented cases (29 and 9). DeepSeek (`deepseek-flash`) and OpenRouter (`deepseek/deepseek-v4.1-flash`) got every text twice, Qwen (`qwen3.7-flash`) once. All 2,905 requests were answered. Each cell shows failed texts, then failed runs where they differ. "Own" is the maintainer's selected style, an edited older preset, scored like Clean.

| Prompt | DeepSeek, tuning | Held out | OpenRouter, tuning | Held out | Qwen, tuning | Held out |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Light, English | 0 of 41 | 0 of 19 | 0 of 41 | 0 of 19 | 1 of 41 | 0 of 19 |
| Light, Chinese | 0 of 41 | 0 of 19 | 0 of 41 | 0 of 19 | 1 of 41 | 0 of 19 |
| Clean, English | 0 of 45 | 0 of 20 | 1 of 45 (1 of 90) | 0 of 20 | 2 of 45 | 0 of 20 |
| Clean, Chinese | 0 of 45 | 0 of 20 | 1 of 45 (2 of 90) | 0 of 20 | 3 of 45 | 0 of 20 |
| Organized, English | 1 of 45 (2 of 90) | 2 of 20 (4 of 40) | 2 of 45 (2 of 90) | 3 of 20 (6 of 40) | 2 of 45 | 1 of 20 |
| Organized, Chinese | 1 of 45 (1 of 90) | 1 of 20 (1 of 40) | 3 of 45 (5 of 90) | 2 of 20 (3 of 40) | 4 of 45 | 2 of 20 |
| For coding agents, English | 0 of 47 | 0 of 21 | 0 of 47 | 0 of 21 | 2 of 47 | 0 of 21 |
| For coding agents, Chinese | 0 of 47 | 0 of 21 | 0 of 47 | 0 of 21 | 5 of 47 | 1 of 21 |
| Own | 1 of 45 (2 of 90) | 0 of 20 | 2 of 45 (3 of 90) | 0 of 20 | 6 of 45 | 0 of 20 |

- **Dictations.** No prompt failed on any of the 30 with DeepSeek or OpenRouter. On Qwen, the Chinese coding prompt cut one long dictation to about half, and the maintainer's own prompt cut two dictations to about 60%. Every other failure in the table is a written case.
- **Lists.** Every failure of Organized on DeepSeek and OpenRouter is prose where a numbered list was due. The English prompt passes the three list cases it was tuned on and fails most of the five new ones: 3 of 5 on DeepSeek and 5 of 5 on OpenRouter. The Chinese prompt fails 1 and 3 of the new ones, and also some of the old. This is the clearest sign of a prompt fitted to its test.
- **Corrections.** Through OpenRouter, Clean once in two runs (English) and twice in two (Chinese) kept a correction it should have removed: "Send it to Joan, sorry, I mean send it to Joan".
- **Qwen** is weaker with every prompt. It dropped a question mark, left English in lowercase, dropped "this one is not very important" from a list of three points, and translated one mixed sentence under two of the Chinese prompts.
- **The maintainer's own prompt** never passed the case with an amount: it left the number in words or added a dollar sign. On Qwen it also translated twice.
- **Time.** Medians were 0.40–0.47 s on DeepSeek, 0.67–0.91 s through OpenRouter and 0.47–0.56 s on Qwen, with up to 8 requests at once on each.

The case `mix-1`, which passed everywhere, was replaced by `mix-6` after the run, because every built-in prompt quotes its first half as an example.

Three limits. The rule for shortened dictations was tightened after the run, from under half to under two thirds of the length. Tuning results were scored again, but held-out outputs are not kept, so those totals use the old rule. No record remains of which 40 dictations the earlier scripts used, so a few held-out ones may have been seen while tuning. And 30 dictations without a failure do not rule out a prompt that fails on a few in a hundred.

## Organized rewritten

The old wording asked for a list of "three or more separate points" and left the model to notice them. The new one tells it to count the points first, says that short texts count too, and shows one English and one mixed Chinese example. Fifteen invented cases were added: ten lists, and five texts that must stay prose. Six of them are held out.

Failed runs on the tuning texts, old wording against new:

| Prompt | DeepSeek, old | New | OpenRouter, old | New |
| --- | ---: | ---: | ---: | ---: |
| Organized, English | 10 of 108 | 0 of 82, incomplete | 37 of 275 | 0 of 275 |
| Organized, Chinese | 5 of 108 | 0 of 108 | 15 of 108 | 0 of 108 |

- **Translation came back in the first draft.** The longer English prompt translated mixed sentences in 3 of 108 runs on DeepSeek. Naming the language in the opening line, "in the language or mix of languages it was spoken in", stopped it. Moving the "never translate" rule to the top of its section did not.
- **Final check.** All eight prompts ran twice through OpenRouter on 53 cases and 18 dictations, because the mixed-language example changed in every one. Nothing held out failed. The only failure was Clean in Chinese, once in two runs, on the known correction case.
- **Incomplete on DeepSeek.** The account ran out of credit during the test of the final English wording. The held-out texts and the other three styles' new example were not run there.

## The coding style keeps the speaker's wording

The maintainer found that the coding style sometimes changed what they meant. In their own saved dictations it had replaced 2.7 of 100 words and dropped 3.0, and in 6 of 52 texts a hedge or a negation had changed. The prompt itself asked for that: it told the model to write limits and conditions out as separate points, to be exact about details, and what to do with unclear words.

Those lines are gone, and the first line asks for the speaker's own words, order and tone. A list is written only if the speaker dictated one (superseded by [003](003-instructions-layout-numbers.md)). Rules against each fault were the alternative, but a longer prompt gives the model more to act on.

Eight invented cases (`mean-1` to `mean-8`) check that hedges, doubts and unclear words survive. Failed texts, English prompt, through OpenRouter, two runs each on 2026-12-24:

| | Tuning | Held out | What failed |
| --- | ---: | ---: | --- |
| Before | 2 of 44 | 0 of 20 | "I kind of want… don't really know" became certain; unclear words were guessed |
| After | 2 of 44 | 0 of 20 | One correction kept once; a dollar sign added once |

The new prompt has other failures, not fewer. What it no longer does is change the meaning.

## Open issues

- The new prompts were not run on Qwen, and only partly on DeepSeek.
- The written case `code-1` says little, because the coding prompts use `useState` as an example.
- The Chinese coding prompt was changed in the same way, but not tested.
- Nobody has run this on Windows.
