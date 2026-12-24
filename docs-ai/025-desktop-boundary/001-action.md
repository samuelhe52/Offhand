# 025 — Desktop ownership: Action Log

The recording controller owns the active turn, cancellation and when to paste. A native adapter translates its updates into window state and events. The controller no longer needs a Tauri window to choose the next step.

The main window gets readiness and references to saved credentials. It can submit a replacement, explicitly clear a key or keep it when choosing a different model at the same destination. Testing a saved service takes its ID. The native side resolves it from the current profile, using the same checks as dictation. A WebDAV password stays with its original address and username.

The renderer still handles freshly typed drafts. The local profile and explicit full backups can still contain credentials. Keeping saved keys out of the renderer does not encrypt those files.

The Rust types for settings, overlay frames, model inventory, History and totals generated the TypeScript declarations of the web interface until [029](../029-flutter/005-switch.md) removed it. Dart reads the JSON directly, and `app/test/samples.json` ties its tests to the Rust types.
