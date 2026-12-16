# GigaAM and Cohere next to Parakeet

Extends ADR-0001 and ADR-0002.

**Question.** Parakeet often writes nonsense for real Russian conversations in a room. Which newer local models are worth
offering, and how do they run?

**Decision.** Three more models in the catalogue.
- **GigaAM Multilingual v2** (794 MB, MIT): the new default, the best choice for Russian mixed with English. A model
  already chosen in settings stays.
- **GigaAM v4** (484 MB, MIT): Russian and English, lighter and twice as fast, but misses quiet speech more often.
- **Cohere Transcribe 2.0 Nano** (586 MB, Apache 2.0): English and 13 more languages, no Russian; the UI says so. On
  Russian speech it writes words that look Polish. It runs through FluidAudio.

**Measurements.** M4 Max, 54 microphone phrases of one day (24 minutes, several people in a room, mostly Russian). There
is no reference text, so this is not a word error rate. "Unconfirmed" words were heard by no model of the two other
families; "agreed" words are those the two other families have in common. The third family is Whisper large-v3-turbo.

| Model | Unconfirmed words | Agreed words found | 30 s phrase | CPU time for all phrases | Load, first / later | Memory |
|---|---|---|---|---|---|---|
| Parakeet Ultra | 20% | 92% | 0.23 s | 25 s | 14 s / 0.1 s | ~100 MB |
| GigaAM Multilingual v2 | 11% | 90% | 0.33 s | 32 s | 5.6 s / 0.3 s | ~130 MB |
| GigaAM v4 | 10% | 89% | 0.15 s | 13 s | 2.9 s / 0.2 s | ~70 MB |

GigaAM's own evaluation points the same way for Russian: 5.6% and 6.0% average word error rate against 12.8% for
Parakeet Ultra. In English Ultra is slightly better: 6.0% against 7.4% and 7.3%.

**How GigaAM runs.** FluidAudio has no GigaAM, so `GigaAM.swift` has the mel features, the encoder call and a greedy RNN-T
decoder on Accelerate. Both models use one documented package format by `ilsvls` on Hugging Face. The revision is pinned
and every file is checked against its SHA-256. The encoder is compiled on the Mac, then its source package is deleted.

**Why the CPU and not the Neural Engine.** On the Neural Engine Multilingual v2 silently loses words: 2696 instead of
3025, although the port already keeps its most sensitive part on the CPU. Every part moved there loses some. v4 loses
nothing on an M4 Max, but the same port is reported to drop words on an M1. The GPU is accurate and takes 1.3 GB of
memory. The CPU gives the same text on every chip, and its cost is close to Parakeet's.

**Why one 30 s window.** The packages also have 5, 10 and 20 s windows, which are faster for short phrases. With all four
loaded, macOS recompiled them on every launch (about 30 s) and its Core ML cache grew to 5.8 GB in a few runs. With one
window the cache stays at 1.4 GB for Multilingual v2 and 0.45 GB for v4.

**Rejected.**
- *The full Cohere Transcribe 2.0.* A 4 GB download and about 4 GB of memory, too much for a background app.
- *Whisper large-v3-turbo.* Found 77% of the agreed words and invented subtitle credits on noise.
- *Qwen3-ASR.* Not measured here; in GigaAM's evaluation it is behind Parakeet Ultra in Russian.

**Language setting.** Settings list the languages of the chosen model, with "Automatic" first and by default. A language
chosen for one model and unknown to another is used as automatic, and comes back with the first model.

**Known limits.** The Core ML cache is kept by macOS in `~/Library/Caches/`, is not part of the size shown in settings,
and stays after the model is deleted until the system clears it.
