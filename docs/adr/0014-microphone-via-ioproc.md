# The microphone through an IOProc on the device, not AVAudioEngine

**Question.** How to listen to the chosen microphone (the built-in one by default, even while the system input is AirPods
or an iPhone microphone, ADR-0005)?

**Decision.** A Core Audio IOProc directly on the chosen input device (`AudioDeviceCreateIOProcIDWithBlock`), the same
mechanism as for system audio (ADR-0004). The format comes from the device's input stream, then the same resampler
converts it to 16 kHz. Capture restarts when the list of devices or the default input changes so that the setting now
means another device, and when the device's sample rate changes (call apps do that, for example).

**Why not AVAudioEngine.** On macOS, creating `inputNode` makes AVAudioEngine build an aggregate of the default input and
output in the background and switch to it. Choosing another input with `setDeviceID` races with this and sometimes keeps
the engine from starting (`-10877`, then `'what'` on `start()`). Creating the private aggregate for system audio also
causes a `ConfigurationChange` in AVAudioEngine and a needless microphone restart. A plain IOProc does none of this, and
Earshot does not need the engine's graph or effects.
