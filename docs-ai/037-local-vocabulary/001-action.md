# 037 — Vocabulary during local recognition: Action Log

Local vocabulary now belongs to a decode request, not the cached model. Edits apply without unloading weights. A request that fails with invalid hint arguments can run without them. Preloading, spelling restoration, cloud recognition and the opt-in cleanup prompt keep their own rules.

If not all the active words fit, **Vocabulary → Recognition hints** shows which ones the current model gets. The interface asks Rust for the selection so that it cannot count a non-ASCII entry against Parakeet’s limit or disagree about priority. A user addition inside a built-in group is still a user word.

Select from all enabled words, not just the first 1,000 used for spelling. Skip control tokens and terms over 128 UTF-8 bytes: a pasted paragraph at the front of the list can otherwise crowd out the names after it. Recheck the tokenizer tables when changing the pinned weights. Parakeet cannot encode every ASCII character (`C++` works but `C#` does not). The three Qwen weights also reserve control strings beyond the usual `<|…|>` form. A single such string can invalidate the entire prompt.

A combined export can exceed the 2 MiB file limit. Keep that guard and split the export on whole lines. Selecting the numbered parts together imports them as one group in filename order.

The [paired replay](000-plan.md#local-comparison-before-implementation) informed the policy. An isolated fixture run exercised Fun-ASR on this Mac. For the other models, the checks used the catalog and tokenizer metadata, not inference.

Only Qwen3-ASR and Fun-ASR receive a text prompt. The [echo guard](https://github.com/samuelhe52/Offhand/pull/24) retries a chunk once without hints when it looks like a list of at least three distinct names. A real list of names can trigger the same retry. Fun-ASR’s exact instruction block followed by a matching name is stronger evidence, even for a single hint. Parakeet boosts token scores instead, so it keeps the first result. Cancellation does not interrupt a native pass already in progress, but it prevents a retry or the next chunk from starting.
