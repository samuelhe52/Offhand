# 028.003 — Instructions for every style, layout and digits

## Context

Three complaints about AI cleanup. An instruction the person always wants had to be copied into every style. The coding style left long dictations as one block. Numbers often stayed in words, such as "forty-two thousand photos".

In the maintainer's History, 342 of 701 dictations were shorter than five seconds and skipped AI cleanup. Every large number, decimal or time in those stayed in words, because the local conversion only knew Chinese. A better prompt alone would not have reached them.

## Decision

| Choice | Reason |
| --- | --- |
| Offer one text for all styles, on AI under the styles. | The core already added `aiPromptAppend` after the style and the rule for the app, but nothing could edit it. Separate instructions with switches of their own can follow if one text proves too little. |
| Use it for dictation only. | Translate, Ask and edits of a selection have prompts of their own, and a rule about cleanup could contradict them. |
| Let the coding style change the layout, but not the wording. | [002](002-cleanup-benchmark.md) removed lists from it because the old prompt rewrote limits and conditions as points. That was a fault in wording. Paragraphs and lists of three or more requests are safe if each point keeps the speaker's doubts, conditions and reasons. |
| Write digits for 10 and above, decimals, percentages, measurements, times and labels such as "question 2". Keep small counts in words. | "2 buttons" and "1 of them" read worse than the words. |
| Convert English numbers locally too, under the same switch as Chinese ones. | Short dictations never reach the prompt. Where words could mean several numbers, as in "two fifty" or "twenty four seven", they stay as they are. |

Light keeps numbers as spoken, because it promises to change as little as possible.

## Evidence

The local conversion ran once over the 702 saved recognitions. It changed 24, and none of the changes was wrong. It missed two, "seven point one point o" and "point six and seven", which it now reads.

The prompts ran against the ones they replace on 2026-12-25, through OpenRouter on `anthropic/claude-haiku-5.5`, twice per text. Failed tuning texts, over 73 written cases and 18 dictations:

| Prompt | Before, English | After | Before, Chinese | After |
| --- | ---: | ---: | ---: | ---: |
| Clean | 3 of 46 | 1 of 50 | 2 of 46 | 0 of 50 |
| Organized | 3 of 55 | 1 of 59 | 8 of 55 | 6 of 59 |
| For coding agents | 7 of 52 | 1 of 56 | 6 of 52 | 2 of 56 |

"After" has four more cases, `mix-7` to `mix-10`. Held-out failures went from 23 to 15 texts over the six prompts. Only the Chinese coding prompt got worse there, from 2 to 4 of 24.

- **Asking for a layout brought translation back.** The first English coding prompt turned a mostly Chinese sentence (`mix-6`) into English in 12 of 25 runs. Naming the language in the opening line, the cure in [002](002-cleanup-benchmark.md), stopped that but translated the Chinese words of an English sentence (`mix-3`) in 16 of 25. Saying in the rule itself that neither direction is allowed left 1 failure in 56 runs of the mixed cases.
- **The same rule made Organized worse**, 12 of 12 on `mix-3` against 4 of 12, so Organized keeps the old one.
- **A list needs its joining words named.** With the stronger rule, `lay-1` stayed prose in 8 of 8 runs until the prompt named "then" and "also".

## Open issues

- Organized still translates `mix-3` in many runs, and its Chinese prompt still misses some lists on this model. Both are older than this change.
- The new prompts have not run on DeepSeek or Qwen.
- A style that the person edited keeps their prompt until they restore ours.
