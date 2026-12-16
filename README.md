<img src="docs/overview/img/icon.png" width="96" alt="">

# Earshot

A menu bar app for macOS. It listens to your microphone and to the other side of your calls, turns Russian and English
speech into text on your Mac, and answers questions about it: "what mattered in the last 30 minutes", "summary of my
workday", "which tasks came up".

**[Download and install: earshot.vano.dev](https://earshot.vano.dev)** · [По-русски](README.ru.md)

![The transcript of a day](docs/overview/img/feed.png)

- **Local.** Speech is recognized on the Mac by GigaAM Multilingual v2, which is strong in Russian mixed with English.
  Settings offer other models: GigaAM v4, Parakeet, and Cohere Transcribe (no Russian). Sound never leaves the Mac, and
  by default it is not saved: only text goes to disk. The network is used to download models from Hugging Face, to
  check for updates, and to reach the assistant at the endpoint you choose. By default that is Ollama on the same Mac.
- **Light.** The speech model runs only on stretches with speech (Silero VAD). Earshot takes about 120 MB of memory, and
  30 seconds of talk are recognized in about 0.3 seconds.
- **Your choice of assistant.** Any OpenAI-compatible server: Ollama, LM Studio, llama.cpp, vLLM, OpenRouter, OpenAI. If
  a period is too long for the model, it is condensed into notes first.
- **Who said it.** Voices in a call are labelled "Speaker 1, 2…", and the assistant names them by how people address each
  other. With a sample of your voice, people near you are told apart too.
- **Calls only, and only clear speech.** System audio is transcribed only during a call (while another app holds the
  microphone). Quiet, far speech is dropped by a loudness threshold.
- **A summary at the end of the workday** comes as a notification.
- **The audio of phrases** can be kept for 1, 7 or 30 days, played from the transcript, and joined into one `.m4a`. Off by
  default.

Other people can end up in your transcript. Tell them, and check the rules on recording conversations where you live.

## Install

You need macOS 15 or later and Apple silicon. [earshot.vano.dev](https://earshot.vano.dev) has the download and the steps.
Earshot is not notarized by Apple, so the first launch needs one confirmation in System Settings. After that it updates
itself.

On first launch Earshot asks for the microphone and system audio recording and downloads the speech model (~800 MB, the
menu shows the progress). Settings → General → Permissions shows what is allowed. Opening Earshot again from Finder or
Spotlight shows the main window.

The default assistant needs [Ollama](https://ollama.com) with any model, for example:

```sh
ollama pull qwen3:4b-instruct
```

Earshot sets the context size in Ollama from its own "Model context" setting (32K by default). Without this, Ollama on a
Mac with 48 GB or more takes a 256K context and ~40 GB of wired memory, which breaks sound in the whole system
([ADR-0013](docs/adr/0013-ollama-native-api-with-num-ctx.md)).

## Use

- **Menu.** What is being listened to, levels of both sources, the latest lines, pause, and quick questions.
- **Ask.** Choose a period (the last 30 minutes, an hour, 3 hours, today, the workday, yesterday) and ask, or press a
  ready question. The answer can be copied or shared.
- **Transcript.** Lines by day, search, copy, share, delete, "forget the last 5/30 minutes".
- **Settings.** Language, sources, speech models, thresholds, speakers, the assistant, and how long data is kept.

## Build from source

Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
make test        # tests of the core
make install     # build Release and put it into /Applications
make run         # the same, then launch it
```

Without an Apple certificate the build is signed ad-hoc, and macOS asks for the permissions again after every build. A
free "Apple Development" certificate avoids that: put it into `Local.mk`, as the [Makefile](Makefile) describes.

`earshot-cli` is the same code without UI and permissions:

```sh
make cli
EarshotKit/.build/release/earshot-cli models
EarshotKit/.build/release/earshot-cli transcribe [--store] meeting.wav
EarshotKit/.build/release/earshot-cli ask --window 30m "Which tasks and deadlines came up?"
```

## Where things are

| What | Where |
|---|---|
| Speech models | `~/Library/Application Support/Earshot/Models/` |
| Transcripts (JSONL, a file per day) | `~/Library/Application Support/Earshot/Transcripts/` |
| Voices and names of the day | `~/Library/Application Support/Earshot/Speakers/` |
| Audio of phrases, if kept | `~/Library/Application Support/Earshot/Audio/` |
| Settings | `defaults read one.vano.Earshot` |
| The assistant's API key | Keychain, service `one.vano.Earshot` |

In the repository, `EarshotKit/` is a Swift package with all the logic and `Earshot/` is a thin SwiftUI app.
[How it works](docs/overview/index.html) has a diagram, screenshots and measured costs (open it in a browser). Decisions
and their reasons are in [docs/adr](docs/adr/), the vocabulary is in [CONTEXT.md](CONTEXT.md).

## Release

`git tag -a v0.2.0` with the release notes in the body of the message, then `git push --tags`. GitHub Actions builds,
signs and publishes it; installed copies offer the update within a day
([ADR-0019](docs/adr/0019-updates-without-an-apple-account.md)).

## License

[MIT](LICENSE). Earshot uses [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) and
[Sparkle](https://sparkle-project.org) (MIT). Speech models are downloaded separately and have their own licenses.
