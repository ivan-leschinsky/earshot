# Speech recognition: Parakeet TDT v3 through FluidAudio

Since ADR-0020 the default model is GigaAM Multilingual v2; Parakeet stays in the catalogue.

**Question.** Which local engine turns speech into text when the language is Russian or English, it runs in the
background all day, and it must not load the Mac noticeably?

**Decision.** Parakeet TDT 0.6B v3 (NVIDIA, 25 European languages, ru and en among them) in FluidAudio's CoreML build.
The model runs on the Neural Engine, detects the language, and writes punctuation and case by itself.

**Why.** Measured on an M4 Max (a 9 s phrase, `say -v Milena` and `say -v Samantha`):

| Model | First load | Next loads | Process memory | 9 s of speech | Russian quality |
|---|---|---|---|---|---|
| Parakeet v3 | 32 s (470 MB download + compilation) | 0.09 s | 87 MB | 0.08 s | no mistakes |
| Parakeet Ultra | 29 s (613 MB) | 0.10 s | 87 MB | 0.08 s | no mistakes |
| Parakeet Redux | 439 s (213 MB) | 12 s | 2.6 GB | 0.11 s | no mistakes |

Redux does not compile for the Neural Engine (`ANECCompile() FAILED`) and falls back to CPU/GPU, so it is heavier
although smaller on disk. The same package brings Silero VAD (ADR-0003): one dependency covers both VAD and ASR.

**Rejected.**
- *Apple SpeechTranscriber (macOS 26).* Its `supportedLocales` here are de, en, es, fr, it, ja, ko, pt, zh. No Russian.
- *SFSpeechRecognizer.* An old API with limits on request length and weak offline quality for Russian.
- *WhisperKit / whisper.cpp.* They work, but comparable Russian quality needs the small or turbo models (0.5-1.6 GB,
  ten times slower), and on silence Whisper is known to hallucinate subtitle credits, which would need filters.
- *Two engines at once.* Twice the dependencies and code for a choice the measurements already made.

**Consequence.** Apple silicon only. macOS 15 at least (required by Redux and FluidAudio).
