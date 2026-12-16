# The other side's echo in the microphone is removed on reading, not on writing

**Question.** When a call plays through the speakers, the microphone hears the other side again, and the same phrase
gets into the text twice: from system audio and from the microphone. What to do about it?

**Decision.** Store both utterances as they are. On reading (the transcript, the assistant's context) drop a microphone
utterance when a system audio utterance close in time (±3 s) has similar text (at least 0.6 of the words are shared).
The filter is on by default and can be turned off.

**Rejected.**
- *Apple's echo cancellation (Voice Processing IO on the input).* It changes the input format, and on macOS it ducks all
  other sound of the system while it runs. For an app that listens all day this is worse than duplicates.
- *Removing the duplicate on writing.* Utterances of the two sources are recognized at different times, so we would need
  a buffer and would have to rewrite the file. A pure function on reading is simpler, testable and reversible.
