# System audio only during calls

**Question.** System audio is there for the other side of calls. But when the owner watches a video or listens to a
podcast, strangers' talk gets into the transcript and the assistant's answers. How to tell a call from a video?

**Decision.** The setting "Only during calls", on by default. Once a second Earshot asks Core Audio whether some other app
holds an input device open (`kAudioHardwarePropertyProcessObjectList` → `kAudioProcessPropertyIsRunningInput`, macOS
14+). Zoom, Meet in a browser, Telegram and FaceTime hold the microphone for the whole call, even when muted. Video and
audio players never open it. While there is no call the tap keeps working (the level meter is live), but the pipeline
gets silence instead of sound, and a phrase in progress ends the usual way.

**Verified.** A phrase through the speakers without a call did not get into the transcript. After a second process opened
the microphone, the log said `System audio on: a call started` and the next phrase was recorded.

**Rejected.**
- *Now Playing (MediaRemote).* A private framework, closed to third-party apps since macOS 15.4.
- *A list of call apps and a tap on those only.* It cannot tell Meet from YouTube in one browser, and the list needs
  upkeep.

**Limitation.** A webinar or call where the owner only listens and the app did not open the microphone is not recognized.
The setting can be turned off for that.
