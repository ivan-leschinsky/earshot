# Answers and summaries: any OpenAI-compatible endpoint

Since ADR-0021 a built-in assistant is the default, and it speaks the same API.

**Question.** Which API to use for the model that answers questions about the text, if users choose the endpoint and the
model themselves?

**Decision.** Only OpenAI-compatible Chat Completions: `GET {base}/models` for the list of models and
`POST {base}/chat/completions` with `stream: true` (SSE). The default is `http://localhost:11434/v1` (Ollama). Ollama,
LM Studio (`http://localhost:1234/v1`), llama.cpp server, vLLM, OpenRouter and OpenAI work unchanged. The API key, if
any, is in the Keychain, not in UserDefaults. `<think>...</think>` blocks of reasoning models (Qwen3, DeepSeek-R1) are
cut out of the answer.

**Privacy.** The text of conversations goes wherever the endpoint points. If the host is not `localhost`, `127.0.0.1`
or `*.local`, settings show a warning that conversations will leave the Mac.

**Rejected.**
- *Ollama's native API (`/api/chat`).* It can set `num_ctx`, but ties us to one server. **Revised in ADR-0013:** Earshot
  does use it for Ollama, because the default 256K context takes all wired memory and breaks sound.
- *Apple Foundation Models (on-device, macOS 26).* A context of ~4K tokens and no official Russian.
