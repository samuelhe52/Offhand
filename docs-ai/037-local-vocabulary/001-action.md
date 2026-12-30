# 037 — Vocabulary during local recognition: Action Log

Local vocabulary now belongs to a decode request, not the cached model. Edits apply without unloading weights. A request that fails with invalid hint arguments can run without them. Preloading, spelling restoration, cloud recognition and the opt-in cleanup prompt keep their own rules.

If not all the active words fit, **Vocabulary → Recognition hints** shows which ones the current model gets. The interface asks Rust for the selection so that it cannot count a non-ASCII entry against Parakeet’s limit or disagree about priority. A user addition inside a built-in group is still a user word.

Select from all enabled words, not just the first 1,000 used for spelling. Skip control tokens and terms over 128 UTF-8 bytes: a pasted paragraph at the front of the list can otherwise crowd out the names after it. A combined export can exceed the 2 MiB file limit. Keep that guard and split the export on whole lines. Selecting the numbered parts together imports them as one group in filename order.

The [paired replay](000-plan.md#local-comparison-before-implementation) informed the policy. An isolated fixture run exercised Fun-ASR on this Mac. The model matrix and limits were checked without downloading other weights. The [echo guard](https://github.com/samuelhe52/Offhand/pull/24) trades a second decode of a list-like chunk for avoiding a pasted vocabulary list. A real list of names can trigger the same retry. Only Qwen3-ASR and Fun-ASR receive a text prompt. Parakeet boosts token scores instead, so it keeps the first result. Cancellation does not interrupt a native pass already in progress, but it prevents a retry or the next chunk from starting.
