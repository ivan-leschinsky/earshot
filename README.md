<img src="docs/overview/img/icon.png" width="96" alt="">

# Earshot

A menu bar app for macOS. It listens to your microphone and to the other side of your calls, turns speech in 21
languages into text on your Mac, and answers questions about it: "what mattered in the last 30 minutes", "summary of my
workday", "which tasks came up".

**[Download and install: earshot.vano.dev](https://earshot.vano.dev)** · [По-русски](README.ru.md)

![The transcript of a day](docs/overview/img/feed.png)

- **Local.** Speech is recognized on the Mac by GigaAM Multilingual v2, which knows 21 languages.
  Settings offer other models: GigaAM v4 (2 languages), Parakeet (25), and Cohere Transcribe (14). Sound never leaves the Mac, and
  by default it is not saved: only text goes to disk. The network is used to download models from Hugging Face, to
  check for updates, and to reach an assistant on another server, if you choose one.
- **Light.** The speech model runs only on stretches with speech (Silero VAD). Earshot takes about 120 MB of memory, and
  30 seconds of talk are recognized in about 0.3 seconds.
- **An assistant inside.** Qwen3.5 answers on your Mac, with nothing else to install. Or use your own OpenAI-compatible
  server: Ollama, LM Studio, vLLM, OpenRouter, OpenAI. If a period is too long for the model, it is condensed into notes first.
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

To ask questions, press **Download** on the Ask page: Earshot gets Qwen3.5 4B (2.7 GB), or the smaller 2B on a Mac with 8 GB
of memory. You can choose either one in Settings → Assistant. The model takes up to 4.5 GB of memory while it answers and
leaves two minutes later ([ADR-0021](docs/adr/0021-built-in-assistant.md)).

To use your own server instead, choose "Your own server" there. With Ollama, Earshot sets the context size itself: Ollama's
default can take ~40 GB of memory and break sound in the whole system
([ADR-0013](docs/adr/0013-ollama-native-api-with-num-ctx.md)).

## Use

- **Menu.** What is being listened to, levels of both sources, the latest lines, pause, and quick questions.
- **Ask.** Choose a period (the last 30 minutes, an hour, 3 hours, today, the workday, yesterday) and ask, or press a
  ready question. The answer can be copied or shared.
- **Transcript.** Lines by day, search, copy, share, delete, "forget the last 5/30 minutes".
- **Settings.** Language, sources, speech models, thresholds, speakers, the assistant, and how long data is kept.

## Build from source

Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and CMake (`brew install xcodegen cmake`). The first build
also compiles the assistant's server from llama.cpp.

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
| Speech models and the assistant's model | `~/Library/Application Support/Earshot/Models/` |
| Transcripts (JSONL, a file per day) | `~/Library/Application Support/Earshot/Transcripts/` |
| Voices and names of the day | `~/Library/Application Support/Earshot/Speakers/` |
| Audio of phrases, if kept | `~/Library/Application Support/Earshot/Audio/` |
| Settings | `defaults read one.vano.Earshot` |
| The API key of your own server | Keychain, service `one.vano.Earshot` |

In the repository, `EarshotKit/` is a Swift package with all the logic and `Earshot/` is a thin SwiftUI app.
[How it works](docs/overview/index.html) has a diagram, screenshots and measured costs (open it in a browser). Decisions
and their reasons are in [docs/adr](docs/adr/), the vocabulary is in [CONTEXT.md](CONTEXT.md).

## Release

`git tag -a v0.2.0` with the release notes in the body of the message, then `git push --tags`. GitHub Actions builds,
signs and publishes it; installed copies offer the update within a day
([ADR-0019](docs/adr/0019-updates-without-an-apple-account.md)).

## License

[MIT](LICENSE). Earshot uses [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0),
[llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT) and [Sparkle](https://sparkle-project.org) (MIT). Models are downloaded separately and have their own licenses.
