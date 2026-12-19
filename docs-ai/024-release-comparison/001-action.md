# 024 — Release comparison: Action Log

The first History request could fail while the model warmed up. It now waits for the decoder. Moving or deleting model files still requires exclusive access. The fork also uses the original release optimization settings; the app bundle went from 28.1 to 22.7 MiB, compared with 19.3 MiB for v0.2.7.

## Before tuning startup

Apple M1 Pro, macOS 27.3, SenseVoice Small Q8_0, automatic acceleration, no AI cleanup. Medians over four alternating pairs of restarts, with eight warm replays per language per app. Both builds returned the same text for all 44 replays, including the two fresh profiles. The first launch in each home was excluded from medians because it also populates caches.

| Measurement | v0.2.7 | Fork at e337bc6 |
| --- | ---: | ---: |
| Launch to History control | 1,237 ms | 2,009 ms |
| Launch to first saved transcript | 1,531 ms | 2,888 ms |
| First replay, including any wait for warmup | 101 ms | 981 ms |
| Warm Chinese, 3.05 s audio | 105 ms | 69 ms |
| Warm English, 10.84 s audio | 200 ms | 172 ms |
| Native host footprint one second after replay | 367.7 MiB | 367.8 MiB |

The repeatable cost was the wait for the first result. See [startup](../026-startup/000-plan.md) for the next comparison.

## Repeat the comparison

With Swift and Accessibility access on macOS, quit both apps and run from the repository root:

```sh
python3 bench/compare.py /path/to/SayIt.app '/path/to/SayIt Local.app' /path/to/SenseVoiceSmall-Q8_0.gguf
```

The original test package had a separate bundle ID to avoid activating the installed copy. The [driver](../../bench/history.swift) presses **Transcribe again**. The [timer](../../bench/compare.py) checks the committed History row every 2 ms and verifies both raw and displayed text. This excludes microphone startup, paste and remote services. Footprint excludes WebKit. Each build gets a temporary home, not a network sandbox: WebKit can still use system networking.
