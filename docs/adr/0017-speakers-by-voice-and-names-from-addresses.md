# Who speaks: the voice by its embedding, the name by how people are addressed

**Question.** One "Speaker" label stands for everyone in a call. How to tell the people apart and name them?

**Decision.**
- **Voice.** For every phrase Earshot computes a voice embedding (WeSpeaker from FluidAudio, 13 MB, 37 ms per phrase on
  the CPU, about 70 MB of memory) and assigns it to the nearest voice of the day (`SpeakerManager`, cosine distance below
  0.4, adjustable as "Voice similarity"). A new voice is created only from a phrase of 2 seconds or more: on short ones
  the similarity of a voice with itself drops to 0.55-0.68 and mixes with others. Voices in a call are labelled
  "Speaker 1, 2…". The microphone is told apart only after the owner records a voice sample (8 seconds, in settings):
  their voice is then "Me" and the others nearby are "Nearby 1, 2…". Without a sample the whole microphone is "Me". The
  day's voices are in `Speakers/YYYY-MM-DD-<source>.json`, so the labels survive a restart.
- **Name.** The setting "Guess speakers' names automatically". After 6 new labelled phrases (at most once in 3 minutes)
  the assistant gets the latest lines and only **extracts** from each one who is addressed by name and how the speaker
  introduces themselves. Code decides who is who: an introduction gives +5; an address gives +2 to the next voice that
  answers and +1 to the second; whoever says a name in an address does not have that name; the owner's names go to no one
  else; a name left over with a single suitable voice goes to it. The assistant never changes a name the owner typed.
- **Deletion.** A voiceprint identifies a person, so the files in `Speakers/` are deleted with the text: with the day, with
  "delete all", and by the retention period.

**Why extraction and not "tell me who is who".** Asked directly, qwen3:4b steadily mixed up the addressee and the speaker:
"Hi Samantha" said by Daniel became "Daniel = Samantha" five times out of five. With extraction and inference in code the
same dialogue was right three times out of three.

**Verified.** Three `say` voices in a call: labels 1/2/3 without mistakes, the names Samantha, Daniel and Marina guessed.
FluidAudio 0.18.3 ignores `assignSpeaker(newName:)`, so new voices are renamed after they are created.

**Limitations.** Synthetic voices are cleaner than live speech, so the threshold may need adjusting. The embedding uses
the first 10 seconds of a phrase. "Forget the last N minutes" leaves the voices of the day; they go with the day.
