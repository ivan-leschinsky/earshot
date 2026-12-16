# The status of the system audio permission: a private TCC call

**Question.** The owner wants to see at once whether the app may use the microphone and record system audio, and to ask
for it with one button. The microphone has `AVCaptureDevice.authorizationStatus`. System audio recording has no public
API: without the permission the process tap silently delivers silence (ADR-0004).

**Decision.** The status and the request go through the private functions `TCCAccessPreflight` and `TCCAccessRequest` of
`TCC.framework` (service `kTCCServiceAudioCapture`). They are looked up with `dlopen`/`dlsym` on every call. If they are
gone in a new macOS, the status reads "Could not check" and the tap simply tries to record, as before.

Permissions are in Settings → General → Permissions. If the owner was never asked, "Ask for access" shows the system
prompt; if they refused, the button opens the right pane of System Settings. While the section is on screen the status is
read every 2 seconds: access can be given in System Settings at any moment, and Earshot then restarts the blocked source.

**Why this is acceptable.** The app does not go to the App Store (ADR-0011), and without the status the only sign of a
refusal is a level meter at zero. Known process tap tools do the same (for example insidegui's AudioCap).

**Rejected.**
- *Telling a refusal by silence in the tap.* Silence happens with the permission too: everyone is quiet, or the sound is
  paused.
- *Only an "Open settings" button.* It works, but does not answer "is it already allowed?".
