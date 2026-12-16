# The built-in assistant: llama-server inside the app

Refines ADR-0008 and ADR-0013.

**Question.** Questions and summaries need a language model, and so far that meant installing Ollama. How can Earshot
answer by itself?

**Decision.** The app contains `llama-server` from llama.cpp and starts it as a child process when there is a question.
It speaks the OpenAI-compatible API Earshot already uses, so questions, notes and names work unchanged. Two minutes after
the last request the process is stopped and its memory is free.

- **Models.** Qwen3.5 4B (2.7 GB) by default and Qwen3.5 2B (1.3 GB) on Macs with 8 GB of memory. Both can be chosen on any
  Mac. They are downloaded on request from Hugging Face at a pinned revision and checked against their SHA-256. The weights
  are Alibaba's, the GGUF files are Unsloth's: there are no official ones.
- **Who gets it.** New users start with the built-in assistant. Whoever used Earshot before keeps their server; settings
  switch between the two. On a Mac with 8 GB speakers' names are not guessed by default, as that would load the model
  during every call.
- **Closed to others.** The server listens on 127.0.0.1 at a free port and answers only with a key made up at every start
  and passed in the environment. It runs offline and does not write conversations to its log.
- **No leftovers.** It stops when the app quits. After a crash it unloads the model by itself, and the next launch stops it.
- **Built from source** at a pinned commit (`scripts/build-llama-server.sh`): one static binary of 18 MB without the web UI,
  TLS and downloads. It adds 6.5 MB to the download.

**Thinking is off,** here and in requests to Ollama. With it Qwen3.5 2B once spent 7 minutes on a short summary, and 4B
almost 2.

**Measurements.** M4 Max, 48 GB. A made-up conversation of 40 lines in Russian in which a release is moved, tasks change
hands and the time of a call changes at the last moment. Three answers per model, checked by hand against 10 facts. One
conversation is a small test: it tells 4B from 2B, not close models from each other.

| Model | Facts right | Answer | Typical mistake |
|---|---|---|---|
| Qwen3.5 4B | 26 of 30 | 2-7 s | left out the release and the ads once |
| Qwen3.8-4B-Distill (unofficial) | 25 of 30 | 2-7 s | a wrong person once, the new release date lost twice |
| the same, thinking | 24 of 30 | 11-15 s | a task given to the wrong person twice |
| Qwen3.5 2B | 18 of 30 | 1-3 s | the wrong time of the call and the wrong person every time |

| Model | Context | Process memory | Model file in memory |
|---|---|---|---|
| 4B | 32K | 1.7 GB | 2.7 GB |
| 4B | 16K | 1.2 GB | 2.7 GB |
| 2B | 16K | 0.65 GB | 1.3 GB |

macOS can drop the file's part when memory runs low. The context is 32K for 4B and 16K for 2B and on Macs with 8 GB. Starting
takes 1 to 4 s.

**Rejected.**
- *MLX in the app's process.* A crash of the model would stop the recording, and `swift test` does not work with MLX.
- *llama.cpp as a library.* The same risk, and chat templates and sampling would be ours to write.
- *Apple Foundation Models.* No Russian, a context of 4096 tokens, and Apple Intelligence has to be on.
- *The ready-made llama.cpp build.* 17.6 MB compressed with tools Earshot does not need. Built from source, it is clear what
  goes into the app.

**Consequence.** `earshot-cli ask` still uses only the server from settings. Builds need CMake.
