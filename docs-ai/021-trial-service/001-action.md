# 021 — Private trial and server compatibility: Action Log

The trial listens locally unless explicitly configured otherwise. The example starts with recognition and cleanup off. A private host can use the command recognizer without a GPU service. The bundled command requires readable model weights as well as an executable. Desktop and browser cleanup are separate choices.

The old and new servers both rejected a desktop live turn with audio but no hold duration under enforced admission. They accepted toggle and push-to-talk frames with the duration, and History replay without it. These checks used the original server’s test recognizer and the new server’s real CPU decoder. The new Rust client connected to both; the legacy client side was a protocol replay, not an installed copy of the original app.

Recognition time, hold time and [speech time](../016-speech-time/001-action.md) serve different purposes. Removing silence from the hold duration to save quota would change how the original server admits live turns.

## Open issues

No public deployment or live GPU backend was used. Host HTTP and TLS were exercised locally. Checking rendered Compose configuration does not prove a container deployment.
