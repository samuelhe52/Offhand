<p align="center"><img src="app/assets/icon.png" width="96" alt=""></p>
<h1 align="center">Offhand</h1>
<p align="center">Press a key, say it, and the text appears at your cursor.</p>

<p align="center"><img src="docs/home.png" width="820" alt="Offhand's Home screen with recent dictations"></p>

Offhand is a dictation app for the Mac. It works in any app that accepts text. Speech is recognized on your computer, in more than 30 languages, and works offline. If you like, an AI service of your choice then tidies up what you said.

- **One key.** Press once to start and once to stop, or hold a key while you talk.
- **Local or cloud recognition.** Seven models run on your Mac, or use your own key for OpenAI, Gemini, Doubao, Qwen and others.
- **Four cleanup styles**, with prompts you can read and edit.
- **Translate or ask** with separate shortcuts.
- **Searchable history**, with recordings you can replay.

The interface is in English and Chinese.

## Install

You need a Mac with Apple silicon and macOS 14 or later. Download the `.dmg` from the [latest release](https://github.com/samuelhe52/Offhand/releases/latest), open it and drag Offhand to Applications. Offhand does not look for updates, so come back to that page for new versions.

To build it yourself, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Your first dictation

1. Allow the microphone, and allow Offhand to control your Mac so that it can see your shortcut and type for you. **Home** shows what is missing. On macOS 27.3 and later, choose **Override System Protections** there, not **Choose Apps**.
2. Under **Speech**, download a model.
3. Click into any text field, press the shortcut shown on Home, speak, and press it again.

Press Esc twice within 1.5 seconds to cancel. The first press shows a reminder while recording or transcription continues. If you cancel by mistake and have History and recording storage turned on, click **Canceled recordings** beside the star in **History**. You can replay the clip or choose **Transcribe and recover**.

If an app refuses the text, it is still on your clipboard.

Click the word count on **Home** to open **Usage**. Home remembers the range you choose there. Choose **All time** to see which days you dictated the most.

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

Add names under **Vocabulary** to help Offhand recognize them. Qwen3-ASR and Fun-ASR Nano take up to 50 hints, with your words first. Parakeet takes up to 50 ASCII hints. If only some words fit, click **Recognition hints** to see which ones the model gets. Offhand can still correct spelling after recognition with any model.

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

Saved transcripts have no expiration date. The recording retention setting applies to audio, including canceled recordings. Expiring a recording does not delete its transcript. Canceled recordings stay out of backups until you recover them.

Your settings, API keys, history and recordings are in `~/Library/Application Support/io.github.samuelhe52.offhand`. They are not encrypted, and neither are full backups, so treat both as private.

## Windows

Windows support is experimental: it passes its automatic tests, but nobody has used it on a real PC yet. Reports are welcome.

Download the Windows `.zip` from the [latest release](https://github.com/samuelhe52/Offhand/releases/latest), unzip it where you want to keep it and start `Offhand.exe`. It needs 64-bit Windows 10 version 1903 or later. It isn't signed, so Windows will warn you. If you installed an earlier version of Offhand, uninstall it first and keep its data, because both would use the same profile.

## Where it came from

Offhand began as a rewrite of [SayIt](https://github.com/crosswk/SayIt) by [crosswk](https://github.com/crosswk). **We rewrote it from scratch, just for fun**, and it grew into its own app.

## License

[AGPL-3.0](LICENSE)
