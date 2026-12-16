# The model catalogue and where models are stored

The catalogue was extended in ADR-0020.

**Question.** Which speech models to offer, and where to keep the downloaded ones?

**Decision.** Three options, v3 by default:
- **Parakeet v3** (470 MB): the balanced default.
- **Parakeet Ultra** (613 MB): a fine-tuned v3, more accurate in every language at the same speed.
- **Parakeet Redux** (213 MB): saves disk space, but bypasses the Neural Engine and holds ~2.6 GB of memory. The UI
  says so.

A model is downloaded from Hugging Face when it is first chosen; recognition uses the network for nothing else. Models
live in `~/Library/Application Support/Earshot/Models/`. Settings show the size of each one and can download it, delete
it, or open the folder in Finder.

**Why Application Support and not `~/Library/Caches`.** macOS may clear Caches when space runs low. The model would
vanish silently, and without a network recognition would stop. The system leaves Application Support alone.
