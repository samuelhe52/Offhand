# Working on Offhand

Rust does the recording, recognition and typing (`crates`). The window is Flutter with [prism_ui](https://github.com/chen08209/prism_ui) (`app/lib`), and the recording panel and menus are native (`app/macos`). Recognition runs on [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp). [Design records](docs-ai/README.md) explain why things work the way they do.

## Building on a Mac

You need [Xcode](https://developer.apple.com/xcode/) 26 or later, [stable Rust](https://rustup.rs), [Flutter](https://docs.flutter.dev/get-started/install) 3.50 or later, CMake and Node.js.

```sh
git clone https://github.com/samuelhe52/Offhand.git
cd Offhand
make setup
make install
```

`make install` signs the app with your Developer ID Application certificate, puts it in `/Applications` and opens it. macOS ties permissions to that signature, so they survive updates. Without a certificate, `make dev` runs a development build.

## Building on Windows

Install Flutter 3.50.4, Visual Studio with C++ for desktop, and the Vulkan SDK. Then run:

```sh
cargo rustc --locked --release -p offhand-bridge --crate-type cdylib
cd app
flutter build windows --release
```

## Commands

`make help` lists them all. The usual ones are `make dev`, `make check` and `make test`.

Offhand Dev has a profile of its own, so it cannot harm the real one. Only a models folder you chose yourself is shared: deleting a model there deletes it for both. The first time it opens, it copies your settings, API keys, history and models from Offhand, and leaves scheduled backups off. Quit Offhand while you use it, because both answer the same shortcuts.

The recordings in `fixtures` are also the built-in clips of the speech test, so they ship with the app.

## Releasing

Releases are signed and notarized, which needs a Developer ID Application certificate, the [npm create-dmg tool](https://github.com/sindresorhus/create-dmg) and an authenticated GitHub CLI. Store notarization credentials once with `xcrun notarytool store-credentials notary-profile`. The [release skill](.agents/skills/offhand-release/SKILL.md) has the steps.

## Testing the cleanup prompts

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
