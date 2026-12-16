# Earshot

A menu bar app for macOS that listens to conversations near its owner, turns them into text locally, and answers
questions about that text.

## Sound and text

**Source**:
Where the sound came from: the **microphone** (the owner's voice and everything heard in the room) or the **system**
(what the Mac plays, usually the other side of a call).
_Avoid_: channel, input, stream

**Phrase**:
A continuous stretch of speech from one source, found by VAD: from the start of speech to a pause. It lives only in
memory until it is recognized.
_Avoid_: segment, chunk, piece

**Utterance**:
The recognized text of one phrase with its start and end time, source and language. The unit of storage and display. The
interface calls it a **line**.
_Avoid_: record, entry, message

**Transcript**:
All utterances of one day in order.
_Avoid_: history, log, feed

**Echo**:
A microphone utterance that repeats a system one because the microphone heard the speakers. Hidden on reading.
_Avoid_: duplicate

**Call**:
The time while another app holds the microphone open. If the setting says so, system audio is recognized only then;
videos and music outside a call stay out of the transcript.

**Loudness threshold**:
How loud the speech in a microphone phrase must be for it to be recognized: far, quiet speech is recognized wrongly.
_Avoid_: noise suppression, gate

**Voice**:
One person whom Earshot tells apart by sound during a day. Voices in a call are labelled "Speaker 1, 2…", people near the
owner "Nearby 1, 2…", and the owner "Me", once a **voice sample** is recorded.
_Avoid_: cluster, diarization

**Speaker name**:
The name a voice gets for the day: guessed by the assistant from how people address and introduce each other, or typed by
the owner. The typed one wins.

## Models

**Speech model**:
A local model that turns a phrase into text (Parakeet, GigaAM, Cohere Transcribe). Downloaded to and kept on the Mac.
_Avoid_: ASR, engine, voice model

**Assistant**:
The LLM that answers questions about utterances. Either **built-in**, a model Earshot downloads and runs itself, or the
owner's own server, set by an endpoint and a model name.
_Avoid_: LLM model, chat, bot

**Endpoint**:
The base URL of the owner's OpenAI-compatible server, for example `http://localhost:11434/v1`.
_Avoid_: server, API, host

## Questions

**Time window**:
The span of time whose utterances the assistant answers from: "last 30 minutes", "today", "workday". The interface calls
it a **period**.
_Avoid_: range, interval

**Workday**:
Today's time window between the start and end hours from settings.

**Question**:
The text the owner asks the assistant about a time window. Ready questions ("Summary", "What matters") are **templates**.
_Avoid_: request, prompt

**Notes**:
A condensed retelling of some utterances that the assistant writes when a time window does not fit into its context.
_Avoid_: intermediate summary, chunk summary
