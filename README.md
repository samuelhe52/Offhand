<p align="center"><img src="app/assets/icon.png" width="96" alt=""></p>
<h1 align="center">Offhand</h1>
<p align="center">Press a key, say it, and the text appears at your cursor.</p>

<p align="center"><img src="docs/home.png" width="820" alt="Offhand's Home screen with recent dictations"></p>

Offhand is a dictation app for the Mac. It works in any app that accepts text. Speech is recognized on your computer, in more than 30 languages, and works offline. If you like, an AI service of your choice then tidies up what you said.

- **One key.** Press once to start and once to stop, or set a key to hold while you talk.
- **Switch apps while you speak.** The text goes wherever your cursor is when it is ready.
- **Local or cloud recognition.** Seven models run on your Mac. You can also use your own key for OpenAI, Gemini, Doubao, Qwen and others.
- **Four cleanup styles**, from punctuation only to instructions for a coding agent. You can read, edit and replace every prompt.
- **Translate or ask.** Separate shortcuts put a translation at your cursor or answer a question on screen.
- **Searchable history**, with recordings you can play again or run through another model.

The interface is in English and Chinese.

## Install

You need a Mac with Apple silicon and macOS 14 or later. Download the `.dmg` from the [latest release](https://github.com/samuelhe52/Offhand/releases/latest), open it and drag Offhand to Applications. Offhand does not look for updates, so come back to that page for new versions.

### Building it yourself

You need [Xcode](https://developer.apple.com/xcode/) 26 or later, [stable Rust](https://rustup.rs), [Flutter](https://docs.flutter.dev/get-started/install) 3.50 or later, CMake and Node.js.

```sh
git clone https://github.com/samuelhe52/Offhand.git
cd Offhand
make setup
make install
```

`make install` signs the app with your Developer ID Application certificate, puts it in `/Applications` and opens it. macOS ties permissions to that signature, so they survive updates. Without a certificate, `make dev` runs a development build.

## Your first dictation

1. Allow the microphone, and allow Offhand to control your Mac so that it can see your shortcut and type for you. **Home** shows what is missing. On macOS 27.3 and later, choose **Override System Protections** there, not **Choose Apps**.
2. Under **Speech**, download a model.
3. Click into any text field, press the shortcut shown on Home, speak, and press it again.

Press Esc to cancel. If an app refuses the text, it is still on your clipboard.

## Choosing a model

Start with SenseVoice Small. Move to a larger model if it mishears you.

| Model | Download | Languages | Good for |
| --- | --- | --- | --- |
| SenseVoice Small | 253 MB | Chinese, Cantonese, English, Japanese, Korean | Everyday use, very quick |
| Parakeet Unified EN | 477 MB | English | English only, quick and accurate |
| Nemotron 3.5 ASR | 496 MB | 28 | Languages the others lack, such as Ukrainian and Croatian |
| Qwen3-ASR 0.6B | 850 MB | 30 | Many languages in a small model |
| Fun-ASR Nano | 891 MB | Chinese, English, Japanese | Chinese, quick and accurate |
| Qwen3-ASR 1.7B | 1.3 or 1.5 GB | 30 | The best accuracy, but slower |

A model starts loading the moment you start talking. Under **Advanced** you can choose how long it stays in memory afterwards.

## AI cleanup and privacy

Cleanup is optional and needs an AI service. DeepSeek is quick and cheap, and any OpenAI-compatible address works, including one on your own computer. Add it under **AI**, then choose a style there:

| Style | What it does |
| --- | --- |
| Light | Fixes errors and punctuation, and leaves the rest as you said it |
| Clean | Also removes fillers and things you took back, in your own words |
| Organized | Turns separate points into a list or short paragraphs |
| For coding agents | Gets file names and commands exactly right and lists separate requests, in your own words |

Instructions under **For every style** are added to whichever style you use.

What leaves your computer depends on what you turn on:

| | Audio | Text |
| --- | --- | --- |
| Local recognition | Stays here | Stays here |
| Local recognition with AI cleanup | Stays here | Goes to your AI service |
| Cloud recognition | Goes to your speech service | Comes back from it, and goes to your AI service if cleanup is on |
| Translating or asking a question | As above | Always goes to your AI service |

With **Use the text around the cursor** on, a little text around your cursor goes to the AI service too. Offhand has no account, no telemetry and no server of its own.

Your settings, API keys, history and recordings are in `~/Library/Application Support/io.github.samuelhe52.offhand`. They are not encrypted, and neither are full backups, so treat both as private.

## Windows

Offhand builds for Windows and its automatic tests pass there, but nobody has used it on a real PC yet. Expect bugs; reports are welcome. Recording shows in a small floating pill, as on the Mac, and answers, or text that could not be typed, in a small floating card.

To try it, download the Windows `.zip` from the [latest release](https://github.com/samuelhe52/Offhand/releases/latest). There is no installer: unzip it where you want to keep it and start `Offhand.exe`. It isn't signed, so Windows will warn you. It needs 64-bit Windows 10 version 1903 or later. If you installed an earlier version of Offhand, uninstall it first and keep its data, because both would use the same profile.

To build it yourself, install Flutter 3.50.4, Visual Studio with C++ for desktop, and the Vulkan SDK. Then run:

```sh
cargo rustc --locked --release -p offhand-bridge --crate-type cdylib
cd app
flutter build windows --release
```

## Working on Offhand

Rust does the recording, recognition and typing (`crates`). The window is Flutter with [prism_ui](https://github.com/chen08209/prism_ui) (`app/lib`), and the recording panel and menus are native (`app/macos`). Recognition runs on [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp).

| Command | |
| --- | --- |
| `make dev` | Run the app with hot reload, as "Offhand Dev" |
| `make check` | Check the formatting and the Flutter code |
| `make test` | Run the tests that need no speech model |
| `make bench` | Compare the cleanup prompts on your AI service |
| `make samples` | Rewrite the data that the Flutter tests take from Rust, after changing settings or models |
| `make licenses` | Rewrite the licenses that ship with the app, after changing Rust dependencies |
| `make release` | Build and sign without installing |
| `./release/icons.sh` | Rebuild the icons from `app/icons/source` |

Offhand Dev has a profile of its own, so it cannot harm the real one. Only a models folder you chose yourself is shared: deleting a model there deletes it for both. The first time it opens, it copies your settings, API keys, history and models from Offhand, and leaves scheduled backups off. Quit Offhand while you use it, because both answer the same shortcuts.

The recordings in `fixtures` are also the built-in clips of the speech test, so they ship with the app.

GitHub tests the affected parts of each pull request and push to `main`. Markdown-only changes skip CI. Flutter page edits run analysis and widget tests without building the desktop apps. Shared Rust changes build both apps; Windows and shared recording panel changes also run the Windows desktop tests. The full suite runs weekly and on demand under **Actions → CI → Run workflow**.

### Preparing a GitHub release

`make release` and `make install` are local builds. To distribute Offhand, use a Mac with a Developer ID Application certificate, the [npm create-dmg tool](https://github.com/sindresorhus/create-dmg) and an authenticated GitHub CLI. Store notarization credentials once with `xcrun notarytool store-credentials notary-profile`, then `export NOTARY_PROFILE=notary-profile`.

1. Run `make version VERSION=X.Y.Z` if a bump is needed. Choose a commit on `main` with that version and a successful push CI run. If only Markdown changed since then, release from the tested commit.
2. From a clean checkout of that commit, run `make publish DRY_RUN=1`. It starts a Windows release build on GitHub while the Mac signs and notarizes the DMG. It saves both downloads and `SHA256SUMS` under `.local/releases/<commit>/` without creating a draft or tag. For a Mac-only build, use `make dist`.
3. `make publish NOTES=/path/to/notes.md` prepares a **draft**, building the files if necessary. Without `NOTES`, GitHub generates notes. Review the draft and publish it on GitHub. If an upload is interrupted, rerun the command from the same commit without deleting the local files.

The [release skill](.agents/skills/offhand-release/SKILL.md) covers approvals, recovery and checking the published downloads.

[Design records](docs-ai/README.md) explain why things work the way they do.

### Testing the cleanup prompts

`make bench` sends each built-in prompt through the app's own request code and checks the results with fixed rules, for example that nothing was translated, lost or added. The texts are invented cases from `crates/routes/examples/cleanup/cases.json` and a sample of your History. Your dictations go only to the AI service being tested, and the output shows an ID instead of their text.

```sh
make bench ARGS="--help"
make bench ARGS="--services deepseek,openrouter --styles clean --prompt new.txt --dry-run"
```

The second line compares Clean with an edited prompt in `new.txt` on two services. It only counts the requests until you remove `--dry-run`. Real runs use your credit with each service: 900 requests cost about $0.03 through OpenRouter.

- Look at **Texts failed** first. One text that fails in every repeat is one problem, not five.
- Improve a prompt with the tuning texts only. About half of the dictations and some cases are held out, and only their totals are shown. They tell you whether an improvement also works on texts you did not look at.
- `--save` keeps the full results, including your dictations, in `target/cleanup-bench`, which Git ignores. On a Mac only you can read them. Delete them when you are done.
- Add a case for every new kind of failure, but invent the text. Never copy a dictation.

## Where it came from

Offhand began as a rewrite of [SayIt](https://github.com/crosswk/SayIt) by [crosswk](https://github.com/crosswk). **We rewrote it from scratch, just for fun**, and it grew into its own app.

## License

[AGPL-3.0](LICENSE)
