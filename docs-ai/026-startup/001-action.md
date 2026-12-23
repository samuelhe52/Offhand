# 026 — Startup: Action Log

Keep the existing warmup order. Starting verification before the window event loop and discovering microphones in parallel moved the median time to the first saved transcript from 2,888 to 3,353 ms. The experiment did not justify the extra startup paths, so we removed it.

A separate startup fix remains. A second manual launch during profile loading now opens the window once it is ready, even with Start Hidden. A login item does not request a window. Both cases were exercised with a locked test profile on macOS.

## Retained build

Apple M1 Pro, macOS 27.3, SenseVoice Small Q8_0, automatic acceleration, no AI cleanup. Medians over four restarts at 08450df. Each run replayed a recording from History and timed the committed transcript, so the figures exclude the microphone and paste.

| Measurement | Median |
| --- | ---: |
| Launch to History control | 1,714 ms |
| Launch to first saved transcript | 2,314 ms |
| First replay, including any wait for warmup | 585 ms |
| Warm Chinese, 3.05 s audio | 69 ms |
| Warm English, 10.84 s audio | 161 ms |
| Idle native host footprint | 367.4 MiB |

An earlier build could fail the first request while the model warmed up. It now waits for the decoder.
