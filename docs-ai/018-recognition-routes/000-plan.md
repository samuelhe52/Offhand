# 018 — Recognition routes and voice actions: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-20 |

A provider name does not describe how a request works. Live captions and file fallback can require different audio, authentication and hotword delivery. Reusing the wrong route can silently change models or send data to the wrong host.

## Decision

Use one typed Rust catalog for model identity, aliases, protocols and capabilities. Generate the UI types from it. Connection tests, live dictation and History must agree about which route ran. Keep all seven local GGUF models, transcribe.cpp and Silero. Preserve live and buffered providers and custom endpoints.

Keep the action separate from recognition. Preserve editable prompts, application rules, ordered replacements, hotwords, context opt-in, optional search and separate profiles. Never read a password field or replace a changed selection. Apply the [speech threshold](../016-speech-time/000-plan.md) to automatic cleanup, not explicit requests.

## Acceptance

Compare redacted requests, destinations, failure messages and History outcomes. Cover an integrated recognizer, a connection lost mid-stream, late finals, selected-language support and fallback without duplicate insertion. Use local protocol fixtures when credentials are unavailable.
