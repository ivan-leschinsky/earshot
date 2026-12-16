# A long day does not fit into the context: map-reduce over a budget

**Question.** Eight hours of talk are tens of thousands of words, and local models often run with a context of 4-32K
tokens. What to do when the text of a period does not fit?

**Decision.** Settings have the model's context in tokens (32K by default since ADR-0013). The budget for text is 2.5
characters per token minus a reserve for the answer. If the utterances fit, they go in one message. If not, the text is
cut into parts at utterance boundaries, each part is condensed into notes with its own request (facts, decisions, tasks,
names, times), and the question is answered from the notes. If the notes don't fit either, the step repeats.

**Why.** Through its OpenAI-compatible API Ollama silently cuts everything beyond `num_ctx`, and the model answers about
the last minutes instead of the day. Slower is better when it covers the whole day.
