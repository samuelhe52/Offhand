# 037 — Vocabulary during local recognition: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-31 |
| **Related** | [017 Lifetime](../017-model-lifetime/000-plan.md), [018 Routes](../018-recognition-routes/000-plan.md) |

## Decision

Restoring spelling cannot recover a name the model heard as a different word. Send enabled vocabulary with each local inference, not as part of model identity. Prioritize user additions, including additions to built-in groups. Preserve the full active spelling list, cloud behavior and the cleanup prompt setting. Never carry hints between turns or into preload.

Follow the [SayIt 0.3.1 model policy](https://github.com/crosswk/SayIt/commit/17cceb649e49fe495148390eacaa12adf29645b3): up to 50 terms for both sizes of Qwen3-ASR (including both 1.7B quantizations) and Fun-ASR Nano; up to 50 ASCII terms for Parakeet Unified EN. No hints for SenseVoice, Nemotron or unknown models. SenseVoice lacks support; for Nemotron the upstream concern is displacement of Chinese words. A short list reduces but cannot eliminate list recitation; guard the affected chunk with one unhinted retry in the companion change.

## Local comparison before implementation

Read-only replay on this Mac with Fun-ASR Nano Q8, Metal, 27 active terms after pruning the defaults. Of 89 sampled recordings (17 split-letter cases, 30 with vocabulary matches in raw or final text, 30 controls, 12 no-text), Silero excluded 12. Alternating order after warmup, the same 99 chunks took 151 ms median without hints and 171 ms with them. Distinct normalized term matches summed per chunk rose from 36 to 40. The four additions across two chunks agreed with saved final text, not independent ground truth. Of 34 chunks with changes beyond case, spacing and punctuation, some had other substitutions or dropped words. Split-capital runs fell from 21 to 7. No list recitation appeared. This enriched sample is not an overall accuracy estimate; no other weights were installed.

## Acceptance

Check the catalog, priority, filter-before-cap, a change of vocabulary on a warm session, the no-hints path and full spelling restoration. Exercise the real decoder with local weights. Do not publish any recording, transcript or user term.
