# 017.002 — Load the model when recording starts

## Context

A released model reloaded only after the person stopped speaking, so the wait landed exactly where it is felt. In local History, clips under 5 seconds took 220 ms on average with a loaded model and 1,135 ms after a pause of 1 to 10 minutes.

## Decision

Start loading when a recording starts. The load belongs to that recording's lease, so recognition that arrives early waits for the same load instead of starting another. The idle policy still decides when memory is released, and After each use may now load early, because a live recording justifies it. A failed load stays silent until recognition repeats it and reports the error.

Update transcribe-cpp from 0.1.3 to 0.6.0 for loading, not for decoding. The new version maps the model file instead of copying it.

## Evidence

Fun-ASR Nano Q8_0 on an M1 Pro, on AC power with other work running. Medians of five runs, from stopping to recognized text.

| Recording | Model already loaded | Load when stopping | Load when starting |
| --- | ---: | ---: | ---: |
| 1 s | 121 ms | 252 ms | 121 ms |
| 5 s | 267 ms | 433 ms | 264 ms |
| 5 s, model file not in the disk cache | | 1,018 ms | 262 ms |

Between the two engine versions, decoding takes the same time and 173 public clips gave identical text. Loading and warmup fell from about 430 to 140 ms.

## Consequences of mapping the file

- Losing the file while the model is loaded ends the app. Weights on another drive are therefore copied into memory (`detachable`), which gives up the faster load there.
- The process appears to use about 360 MiB instead of 1,500 MiB, because the system counts mapped weights as disk cache.
- The new engine stops with an error when one phrase repeats about eight times, as both versions do when the text outgrows its limit. The app now keeps the words from before the stop, because a retry would stop at the same place. Anything said after it in the same 30-second section is lost, though the recording stays in History.

## Open issues

- Two of 25 decodes on the new engine took 2 to 3 seconds, back to back in one round. The cause is unknown. If it recurs, try `no_mmap`.
- Parakeet drops a final full stop on one test clip. Both Qwen3-ASR 1.7B models are untested on this version.
