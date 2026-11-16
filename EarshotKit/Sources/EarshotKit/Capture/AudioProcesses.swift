import CoreAudio
import Darwin

/// What other apps do with audio right now (Core Audio process objects).
public enum AudioProcesses {
    /// True while another app records from an input device. Call apps (Zoom, Meet, Telegram, FaceTime) keep
    /// the microphone open for the whole call, video and music players never do (ADR-0015).
    public static func otherAppUsesMicrophone() -> Bool {
        let own = getpid()
        let processes: [AudioObjectID] = AudioDevices.array(
            AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        return processes.contains { process in
            let pid: pid_t? = AudioDevices.scalar(process, kAudioProcessPropertyPID)
            let input: UInt32? = AudioDevices.scalar(process, kAudioProcessPropertyIsRunningInput)
            return pid != own && input == 1
        }
    }
}
