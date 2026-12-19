# 026 — Startup: Action Log

Keep the existing warmup order. Starting verification before the window event loop and discovering microphones in parallel moved the median time to the first saved transcript from 2,888 to 3,353 ms. The original app measured 1,531 and 1,556 ms in those runs. The experiment did not justify the extra startup paths, so we removed it.

A separate startup fix remains. A second manual launch during profile loading now opens the window once it is ready, even with Start Hidden. A login item does not request a window. Both cases were exercised with a locked test profile on macOS.

## Retained build

Same [release protocol](../024-release-comparison/001-action.md), four paired restarts. All 44 replays returned matching text. These are small local samples, not microphone-to-paste timings.

| Measurement | v0.2.7 | Fork at 08450df |
| --- | ---: | ---: |
| Launch to History control | 1,045 ms | 1,714 ms |
| Launch to first saved transcript | 1,259 ms | 2,314 ms |
| First replay | 116 ms | 585 ms |
| Warm Chinese, 3.05 s audio | 87 ms | 69 ms |
| Warm English, 10.84 s audio | 176 ms | 161 ms |
| Idle native host footprint | 366.9 MiB | 367.4 MiB |

Fresh profiles were noisy: the original took between 1.5 and 18.1 seconds to reach the first saved result in the first two comparisons. The driver allows 60 seconds for the History control so a slow first launch does not invalidate a run.
