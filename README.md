# SayIt Local

Press a shortcut, speak, and SayIt Local types into the app you’re using on macOS or Windows. With local recognition, audio stays on your computer. Optional AI cleanup sends the transcript to a provider you choose. If you use cloud recognition instead, that service receives the audio.

## About the rewrite

[**crosswk**](https://github.com/crosswk) created the original [SayIt](https://github.com/crosswk/SayIt). We liked the app, but we found the implementation bloated and felt it fell short of good engineering practices. **So we rewrote it from scratch, just for fun.**

We maintain SayIt Local independently. We kept the original dictation workflow, English and Chinese interface, and Git history from SayIt v0.2.7.

The rewrite focuses on local transcription with optional cloud cleanup. Rust handles audio capture, shortcuts, recognition, saved credentials and pasting. The desktop interface was rebuilt in Svelte 5 on Tauri 2. You don’t need to run a server to dictate locally.

We also tuned several defaults and reworked key features with macOS power users in mind. For example, you can switch apps while dictating. SayIt pastes at the current cursor and keeps the transcript on the clipboard by default.

The cleanup threshold now counts speech rather than the full recording, so a long pause won’t trigger an AI request. You can also set exactly how long an idle model stays in memory and choose a bell instead of a transcript window when pasting fails.

SayIt Local has its own data directory. It cannot open backups made by the original app.

## Run the desktop app

Install [Tauri 2 prerequisites](https://v2.tauri.app/start/prerequisites/), stable Rust, CMake and Node.js 22.12+ with npm. On macOS use macOS 14 or later and Xcode. On Windows use the MSVC toolchain and Vulkan SDK. Run from the repository root:

```sh
npm ci
npm start
```

Grant microphone access. On macOS, follow **Settings → System permissions** for shortcuts and text insertion. On macOS 27.3 or later, **Choose Apps** alone does not grant system-wide keyboard access.

### Local macOS builds

Run `make setup` once after cloning or when npm dependencies change. Use **`make install`** for everyday updates. It builds the optimized app, signs it with Developer ID Application, checks the signature and microphone and Apple Events entitlements, and checks the replacement against the installed app's signing requirement before quitting it. Finish dictation and close any result overlay first. The installer swaps the bundles in `/Applications` and launches the new copy.

With one valid Developer ID Application certificate in Keychain, selection is automatic. If several are available, set `APPLE_SIGNING_IDENTITY` to the full certificate name or SHA-1 fingerprint. An ad hoc build cannot preserve its permission grants across code changes. If the installed copy is ad hoc, quit it and move it out of `/Applications` before the first signed install, then grant permissions again.

Use `make release` to build without installing, `make verify` to check the installed app, and `make clean` to remove Rust and UI build outputs. Run `make help` for all commands. Local builds skip timestamping and notarization.

### Speech recognition setup

In **Voice engine** choose where the audio goes:

- **Local mode:** download **SenseVoice Small** and run the test clip. After the download, local recognition works offline. Under **Advanced**, keep the model loaded, release it after each use, or set an idle delay from one second to 24 hours.
- **Cloud API mode:** add a speech provider, choose the model, enter its API key and test the profile. Confirm the recognition language and whether to use live captions. For a compatible custom endpoint, enter the provider’s base URL.

### Text insertion

Set a shortcut in **Settings**. On macOS you can switch apps while speaking. When the transcript is ready, SayIt sends it wherever keyboard input goes at that moment. Keep focus there until it finishes. Press Escape to cancel before delivery.

**Standard** sends ⌘V. **AppleScript** sends the same shortcut through System Events and requires Automation access. **Direct typing** sends Unicode text. **Remote typing** sends physical keys, so match the keyboard layouts on both machines. It can replace or skip unsupported characters. A line break sends Return, which can submit a command.

SayIt copies the full transcript first, even without permission to paste. **Restore clipboard after inserting** is off for new profiles. Turn it on to restore the previous clipboard after a successful paste or full typing sequence. Failed, uncertain or incomplete attempts leave the transcript available. A newer copy always wins.

If SayIt detects a missed paste, it shows the transcript. Turn **Show transcript when paste fails** off for a single bell instead. If the clipboard write itself fails, the card still appears. Check the field before pasting manually: an app can read the clipboard without inserting the text.

### AI cleanup setup

In **AI providers**, add a service, choose a model, enter the API key and test the connection. Select the profile, enable **AI cleanup** and choose the writing instructions. Leave context sharing off if only the transcript should go to the provider.

The **AI cleanup** switch sets the default for new dictations. Under **Toggle cleanup during dictation**, assign only the extra key or shortcut. Tap it while holding push-to-talk or recording hands-free. A sparkle in the bubble means cleanup is enabled for this recording. Tap again to switch back. Existing cleanup shortcuts now work only during dictation.

Context sharing uses the setting at recording start. Turning cleanup on later uses the transcript without reading the editor. 

The minimum counts detected speech, not pauses. If cleanup fails, ordinary dictation still returns the recognized text. Setting the minimum to zero does not send silence for cleanup.

Saved keys and WebDAV passwords are not shown again. You can replace them in Settings or the provider editor. If you change a provider address, enter the key again for the new destination.

## Your data

The application ID is `io.github.samuelhe52.sayit`. Settings, History and recordings live in the app’s own data directory. Protect that directory and exported files: full settings can include provider credentials, and full backups can include transcripts and audio.

## Checks

`make check` builds and checks the interface. `make test` runs the packaging and Rust checks. Model-backed checks require the paths named by their ignore messages. See the [design records](docs-ai/README.md).

Windows builds from the same code but has not been tested. Expect bugs.

## License

[GNU Affero General Public License v3.0](LICENSE)
