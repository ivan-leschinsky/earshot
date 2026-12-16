# System audio: a Core Audio process tap

**Question.** How to hear the other side of a call (Zoom, Meet in a browser, Telegram), that is, the sound the Mac
sends to its speakers or headphones?

**Decision.** A global Core Audio process tap (`CATapDescription(stereoGlobalTapButExcludeProcesses:)`, macOS 14.2+), a
private aggregate device with this tap, and an IOProc on its own queue. It has its own permission, "System Audio
Recording Only" (`NSAudioCaptureUsageDescription`).

**Rejected.**
- *ScreenCaptureKit with `capturesAudio`.* Needs the "Screen Recording" permission, which is wider than necessary and
  looks like watching the screen.
- *A virtual driver (BlackHole and the like).* Installing a driver and rerouting the output is too much to ask.

**Consequence.** No public API tells whether this permission is granted: without it the tap silently delivers silence.
The status comes from a private TCC call, see ADR-0012.
