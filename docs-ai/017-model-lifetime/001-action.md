# 017 — Local model lifetime: Action Log

The idle clock starts when the model was last used, not when a setting changed. Shortening the delay can free an already idle model immediately. Extending it does not reload a released model. After each use also disables startup preloading; otherwise the app would spend time loading a model just to discard it.

A recording or History retry reserves the current model generation before reading audio or verifying weights. Changing mode retires that generation. An older request can finish but cannot put its decoder back into the cache. The same rule prevents an obsolete preload from replacing the new model.

On macOS a normal Quit with a resident Metal model aborted before Rust dropped the engine. AppKit now triggers synchronous `Engine::shutdown` before Metal teardown, including during a preload. Quitting the isolated app with **Unload** visible then exited normally. Offline CPU tests also exercised release and reload.

## Open issues

The model list is broader than the hardware checks. Only SenseVoice Small was run with real weights. Suspend timing and Windows backends need device checks.
