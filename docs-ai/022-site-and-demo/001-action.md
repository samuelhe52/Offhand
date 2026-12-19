# 022 — Bilingual site, gateway and browser demo: Action Log

English and Chinese pages share the same example controls and demo. Selecting a tool replays that example and then resumes rotation. Reduced motion shows the completed text instead. Browser microphone permission is requested only for the demo, not for the animated example.

A browser cannot gain desktop access by changing a client field. The demo uses its own origin policy, recording limits and cleanup configuration. Explicit demo settings take precedence over inherited desktop settings, including the provider and prompt directory. The gateway serves the site and public API, not an administrator interface. See [private setup](../../README.md#private-trial).

A disposable browser reported denied microphone access, then recorded the Chinese WAV through a simulated microphone and displayed the private CPU recognizer’s transcript. This tests the real browser audio and WebSocket path, not a physical input device.
