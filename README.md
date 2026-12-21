# SayIt Local

Press a shortcut, speak, and SayIt Local types into the app you’re using on macOS or Windows. With local recognition, audio stays on your computer. Optional AI cleanup sends the transcript to a provider you choose. If you use cloud or self-hosted recognition instead, that service receives the audio.

## About the rewrite

[**crosswk**](https://github.com/crosswk) created the original [SayIt](https://github.com/crosswk/SayIt). We liked the app, but we found the implementation bloated and felt it fell short of good engineering practices. **So we rewrote it from scratch, just for fun.**

We maintain SayIt Local independently. We kept the original dictation workflow, English and Chinese interface, and Git history from SayIt v0.2.7.

The rewrite focuses on local transcription with optional cloud cleanup. Rust handles audio capture, shortcuts, recognition, saved credentials and pasting. The desktop interface was rebuilt in Svelte 5 on Tauri 2. You don’t need to run a server to dictate locally.

We also tuned several defaults and reworked key features with macOS power users in mind. For example, you can switch apps while dictating. SayIt pastes at the current cursor and keeps the transcript on the clipboard by default.

The cleanup threshold now counts speech rather than the full recording, so a long pause won’t trigger an AI request. You can also set exactly how long an idle model stays in memory and choose a bell instead of a transcript window when pasting fails.

SayIt Local has its own data directory and update feed. See [Moving from SayIt](#moving-from-sayit) to bring over settings, History and recordings.

## Run the desktop app

Install [Tauri 2 prerequisites](https://v2.tauri.app/start/prerequisites/), stable Rust, CMake and Node.js 22.12+ with npm. On macOS use macOS 14 or later and Xcode. On Windows use the MSVC toolchain and Vulkan SDK. Run from the repository root:

```sh
npm ci
npm start
```

Grant microphone access. On macOS, follow **Settings → System permissions** for shortcuts and text insertion. On macOS 27.3 or later, **Choose Apps** alone does not grant system-wide keyboard access. Quit the original app or choose different shortcuts if both are installed.

### Local macOS builds

Run `make setup` once after cloning or when npm dependencies change. Use **`make install`** for everyday updates. It builds the optimized app, signs it with Developer ID Application, checks the signature and microphone and Apple Events entitlements, and checks the replacement against the installed app's signing requirement before quitting it. Finish dictation and close any result overlay first. The installer swaps the bundles in `/Applications` and launches the new copy.

With one valid Developer ID Application certificate in Keychain, selection is automatic. If several are available, set `APPLE_SIGNING_IDENTITY` to the full certificate name or SHA-1 fingerprint. An ad hoc build cannot preserve its permission grants across code changes. If the installed copy is ad hoc, quit it and move it out of `/Applications` before the first signed install, then grant permissions again.

Use `make release` to build without installing, `make verify` to check the installed app, and `make clean` to remove Rust and UI build outputs. Run `make help` for all commands. Local builds skip timestamping and notarization. Use the tagged release procedure below for distribution.

### Speech recognition setup

In **Voice engine** choose where the audio goes:

- **Local mode:** download **SenseVoice Small** and run the test clip. After the download, local recognition works offline. Under **Advanced**, keep the model loaded, release it after each use, or set an idle delay from one second to 24 hours.
- **Cloud API mode:** add a speech provider, choose the model, enter its API key and test the profile. Confirm the recognition language and whether to use live captions. For a compatible custom endpoint, enter the provider’s base URL.
- **Server mode:** enter the base address of your [private server](#private-trial) and test the connection before recording.

### Text insertion

Set a shortcut in **Settings**. On macOS you can switch apps while speaking. When the transcript is ready, SayIt sends it wherever keyboard input goes at that moment. Keep focus there until it finishes. Press Escape to cancel before delivery.

**Standard** sends ⌘V. **AppleScript** sends the same shortcut through System Events and requires Automation access. **Direct typing** sends Unicode text. **Remote typing** sends physical keys, so match the keyboard layouts on both machines. It can replace or skip unsupported characters. A line break sends Return, which can submit a command.

SayIt copies the full transcript first, even without permission to paste. **Restore clipboard after inserting** is off for new profiles. Turn it on to restore the previous clipboard after a successful paste or full typing sequence. Failed, uncertain or incomplete attempts leave the transcript available. A newer copy always wins.

If SayIt detects a missed paste, it shows the transcript. Turn **Show transcript when paste fails** off for a single bell instead. If the clipboard write itself fails, the card still appears. Check the field before pasting manually: an app can read the clipboard without inserting the text.

### AI cleanup setup

In **AI providers**, add a service, choose a model, enter the API key and test the connection. Select the profile, enable **AI cleanup** and choose the writing instructions. In server mode, choose between server cleanup and your own profile. Leave context sharing off if only the transcript should go to the provider.

The **AI cleanup** switch sets the default for new dictations. Under **Toggle cleanup during dictation**, assign only the extra key or shortcut. Tap it while holding push-to-talk or recording hands-free. A sparkle in the bubble means cleanup is enabled for this recording. Tap again to switch back. Existing cleanup shortcuts now work only during dictation.

Context sharing uses the setting at recording start. Turning cleanup on later uses the transcript without reading the editor. Turning it off cannot retract context already sent to a managed server. If you enable cleanup mid-recording, the bundled server can receive the prompt at release. With older servers that lack this feature, SayIt may need to resend the recording in real time.

The minimum counts detected speech, not pauses. If cleanup fails, ordinary dictation still returns the recognized text. Setting the minimum to zero does not send silence for cleanup.

Saved keys and WebDAV passwords are not shown again. You can replace them in Settings or the provider editor. If you change a provider address, enter the key again for the new destination.

## Moving from SayIt

The original `v0.2.7` profile stays in place. Export a full ZIP from the original app for History and linked recordings, or a settings JSON for configuration only. In SayIt Local, open the backup controls in Settings, select the file and review the preview. An included History replaces the current History, even when empty. Recordings without a matching entry are saved separately. Recheck the microphone and shortcuts, download local models and configure a separate WebDAV destination before enabling uploads.

The new application ID is `io.github.samuelhe52.sayit`. The profile lives in the app’s own data directory. Protect that directory and exported files: full settings can include provider credentials, and full backups can include transcripts and audio. Keep the old installation if you need to withdraw corrections submitted from it.

## Private trial

The desktop app does not require this service. For a local site, API and browser demo, use Python 3.12, the desktop build tools and a SenseVoice Small Q8_0 GGUF. From the root, after `npm ci`:

```sh
python3.12 -m venv .venv
. .venv/bin/activate
pip install -r trial/requirements.txt
SAYIT_SITE_ORIGIN=http://127.0.0.1:8000 npm run build:site
cargo build --release -p sayit-speech --bin sayit-asr
cp trial/config.example.yaml trial/config.yaml
```

Edit `trial/config.yaml`: change `asr.engine` from `"off"` to `command`. Keep the example host command. Set the path to the downloaded weights and start the service:

```sh
export SAYIT_SENSEVOICE_GGUF=/absolute/path/to/SenseVoiceSmall-Q8_0.gguf
python -m trial
```

Open `http://127.0.0.1:8000/` or `/zh/`. Check `/healthz` before trying the demo. Without ASR the site and API can still run. Cleanup is off by default. To enable it set `llm.enabled: true`, configure `llm.desktop` and set the corresponding provider key, e.g. `SAYIT_OPENAI_API_KEY`. Choose `llm.web_demo` separately. Never put keys in site build variables. Keep `runtime/private` private.

**Compose alternative:** `docker compose up --build` serves on localhost. Set `SAYIT_CONFIG=./trial/config.yaml` in `.env` to use your own config. For command ASR mount a Linux-compatible `sayit-asr` and `SenseVoiceSmall-Q8_0.gguf` in `runtime/recognizer/`, readable by UID 10240; set `asr.command: [/srv/recognizer/sayit-asr]`. The macOS executable does not run in this container.

Use a private, access-controlled reverse proxy to reach the loopback service from other devices. Forward WebSocket upgrades for `/ws/transcribe`. If testing the original desktop app from its development server, set `server.allow_desktop_dev: true` in the YAML on a disposable trial only. This trusts pages served from localhost or 127.0.0.1 on port 1420 as desktop clients. Installed apps do not need it.

For HTTPS, set both `TLS_CERT_FILE` and `TLS_KEY_FILE`. Use host paths when running Python directly, or place the files under `runtime/certs/` and use `/srv/certs/…` paths with Compose. HTTPS replaces HTTP; `HTTPS_PORT` defaults to 8443. Set `SAYIT_SITE_ORIGIN` before building and allow that exact origin in `guard.web_demo.allowed_origins`. Keep the trial private: origin and quota checks are not access control. When providing a modified service, link to its corresponding source using the full `SAYIT_SOURCE_REVISION` at build time.

## Checks and packaging

`npm run build` and `npm run check:site` check the two interfaces. Run `cargo test --workspace` for the Rust checks. Model-backed checks require the paths named by their ignore messages. With the Python environment active, install `pytest` and `pytest-asyncio` and run `python -m pytest trial/tests`. See the [validation scope](docs-ai/013-compatibility/002-validation.md) and [design records](docs-ai/README.md).

On macOS, use `make install` for local updates. Running `npm run bundle` directly bypasses the local signing and install checks. Updates through the GitHub release feed require SayIt Local’s signing key. Do not publish debug packages or private keys. Platform signing and notarization are separate from updater signatures.

1. Use a clean checkout of the matching version tag. The versions in `desktop/Cargo.toml` and `desktop/tauri.conf.json` must match the tag. Set `SAYIT_SOURCE_REVISION` to the full commit ID and `SAYIT_UPDATE_PUBLIC_KEY` to the public key contents. Only signing hosts need `TAURI_SIGNING_PRIVATE_KEY` and `TAURI_SIGNING_PRIVATE_KEY_PASSWORD`. On macOS, set `APPLE_SIGNING_IDENTITY` to your Developer ID Application identity. Ad hoc signing is only for debug builds.
2. Run `npm run release:build -- v0.3.0` on Apple silicon macOS and x64 Windows. Each build produces a directory containing `platform.json`, an updater package and its signature.
3. Set `SAYIT_RELEASE_NOTES_FILE` to a nonempty UTF-8 file containing the release notes. Run `npm run release:merge -- v0.3.0 <mac-directory> <windows-directory>`. Only the verified merge emits the shared `latest.json`. These commands write local files, not a release.

## Contributors

<!-- ALL-CONTRIBUTORS-LIST:START -->
| [crosswk](https://github.com/crosswk) | [Claude (Anthropic)](https://claude.ai) |
|:---:|:---:|
<!-- ALL-CONTRIBUTORS-LIST:END -->

## License

[GNU Affero General Public License v3.0](LICENSE)
