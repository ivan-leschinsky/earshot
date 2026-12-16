# Ollama: its native API with a context size, not the OpenAI-compatible one

Refines ADR-0008.

**Question.** On a Mac with 48 GB of memory Ollama gives a model a context of 256K tokens by default (the default depends
on video memory: 4K, 32K or 256K). `qwen3:4b-instruct` then takes 42 GB of wired memory and holds it for 5 minutes after
a question. Wired memory is limited in macOS (~40 GB on this machine), and `coreaudiod` cannot wire even 64 KB for a
buffer: `mlock failed, errno 35`. Sound then fails to start in the whole system, and so does Earshot's microphone
(`'what'`, 2003329396). The OpenAI-compatible API of Ollama cannot set the context size.

**Decision.** When it reads its settings, Earshot checks `GET {server}/api/version`. If the server is Ollama, questions
go to its native `POST /api/chat` with `options.num_ctx` equal to the "Model context" setting (32K by default). Other
servers work as in ADR-0008. The list of models still comes from `/v1/models`.

**Verified.** With `num_ctx` 8192 the same model takes 3.9 GB and runs fully on the GPU (it was 42 GB, 10/90 CPU/GPU),
wired memory fell from 39 to 8 GB, and the microphone starts 5 times out of 5.

**Rejected.**
- *Asking the owner to set `OLLAMA_CONTEXT_LENGTH` or the slider in Ollama's settings.* It has to be remembered, and a
  forgotten setting breaks sound for the whole Mac. It is still sensible as an extra measure.
- *Creating our own model through a Modelfile with `num_ctx`.* One more thing in the owner's Ollama.

**Consequence.** Earshot also survives a failed start of capture: the failed source is retried after 2, 4, 8 … 64 s, and
the working one is left alone.

**Context size measured** (qwen3:4b-instruct, a prompt of ~70% of the context, M-series with 48 GB):

| Context | Model memory | Wired in the system | Full answer | Generation |
|---|---|---|---|---|
| 8K | 3.9 GB | 8.2 GB | 5.5 s (5.6K tokens) | 98 tok/s |
| 16K | 5.1 GB | 10.5 GB | 13 s (10.9K) | 84 tok/s |
| 32K | 7.5 GB | 11.7 GB | 39 s (21.7K) | 68 tok/s |
| 64K | 12 GB | 18.8 GB | 75 s (29.4K) | 30 tok/s |

The default is 32K: 30 minutes of talk (~14K tokens) fit in one request, and memory is far from the limit.
