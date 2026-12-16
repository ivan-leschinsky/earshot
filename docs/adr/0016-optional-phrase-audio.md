# The audio of phrases can be kept, by choice and not for long

Refines ADR-0003 ("keep no sound").

**Question.** Sometimes the owner wants to hear what was really said: recognition makes mistakes, and an answer of the
assistant may need checking. Should sound be kept, and how?

**Decision.** The setting "Keep the audio of phrases", off by default. When it is on, the sound of each utterance's phrase
is saved: AAC 48 kHz mono, 64 kbit/s (about 8 KB per second of speech), in `Audio/YYYY-MM-DD/<utterance id>.m4a`. It is
kept for 1, 7 (the default) or 30 days, or as long as the text. Sound is deleted with its utterance, with the day, with
"forget the last N minutes" and with "delete all", and never outlives the text: without the utterance it can't be found.
Such a line has a ▶ button in the transcript.

**Joining.** Files are named by utterance id, so a conversation can't be found in Finder. In the transcript, lines can be
selected (click, ⇧/⌘-click, ⌘A), and "Save audio…" joins the sound of the selected ones (or of the whole day, from the
toolbar with nothing selected) into one `.m4a` in time order, at a place the owner chooses, and shows it in Finder.
Between phrases the real pause stays, up to 2 s: the rhythm of the conversation is heard, and an hour of silence is not
saved. Lines without sound are skipped; echo is not included, because the transcript already hides it. Joining encodes to
AAC again: simpler than `AVComposition`, and the loss is not audible in speech. So that a click selects a row, text in
the transcript can no longer be selected with the mouse; copying works through selected rows (⌘C and the context menu).

**Why 48 kHz and not the sound used for recognition.** At first the same 16 kHz samples were saved (AAC 32 kbit/s, about
4 KB/s). To the owner this sounded noticeably worse than the MacBook microphone itself: 16 kHz cuts everything above
8 kHz, sibilants become dull, and a higher bitrate does not help. Now capture also delivers the same sound at 48 kHz, and
while phrase audio is kept, the router holds its last minute per source (`RecentAudio`, about 11 MB of memory per source).
A recognized phrase is cut from it by its start and end time; if that sound is already gone (a long recognition queue),
16 kHz is saved as before. The pipeline ties time to every buffer instead of only counting samples, so phrase times don't
drift from the clock the sound is cut by. Old clips stay at 16 kHz; joining brings everything to the highest rate.

**Why phrases and not a continuous recording.** There is no point in listening to silence and noise that VAD dropped. A
continuous recording of two sources takes hundreds of megabytes a day and keeps what the owner did not ask to recognize,
for example phrases below the loudness threshold or videos outside calls (ADR-0015).
