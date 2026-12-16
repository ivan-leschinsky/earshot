# Recognize speech only, keep no sound

**Question.** How to listen all the time without heating the Mac, and what to do with the sound itself?

**Decision.** Sound goes to Silero VAD in chunks of 256 ms (4096 samples, 16 kHz mono). Our own segmenter builds a
phrase from the speech probabilities: it starts when the probability passes the threshold and ends after ~0.8 s of
silence, includes one chunk before the start (so the first syllable is not lost), is cut at 30 s, and is dropped when
shorter than 0.4 s. Only a finished phrase goes to Parakeet. Sound is not written to disk: the buffer is freed after
recognition and only text is saved. ADR-0016 adds saved audio as an option that is off by default.

**Why our own segmenter and not FluidAudio's `speechStart/speechEnd` events.** The threshold, the pause and the maximum
length are settings, and the logic can be tested on synthetic probabilities without a model.

**Addition: the microphone loudness threshold.** Parakeet mishears far, quiet speech and makes things up. The segmenter
measures how loud the speech in a phrase is (RMS of the chunks VAD took for speech, in dBFS), and microphone phrases
below the threshold are dropped before recognition (-50 dBFS by default; adjustable, can be turned off; settings show
the live level next to the threshold mark). System audio is not gated: a quiet person in a call is still in the call.
