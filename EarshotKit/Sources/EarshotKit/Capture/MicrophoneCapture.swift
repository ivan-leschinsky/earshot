@preconcurrency import AVFoundation
import CoreAudio
import os

/// Microphone audio as 16 kHz mono chunks (and the same at 48 kHz for saved phrase audio), via an IOProc on the chosen input device (ADR-0014).
///
/// Not AVAudioEngine: it builds its own aggregate of the default devices in the background, and choosing
/// another input with `setDeviceID` races with that and fails to start ('what', -10877). A plain IOProc
/// on the device is enough and is the same mechanism as `SystemAudioCapture`.
@MainActor
public final class MicrophoneCapture {
    /// `samples` at 16 kHz for speech, `clip` the same audio at `AudioClipStore.sampleRate`.
    public typealias Handler = @Sendable (_ samples: [Float], _ clip: [Float], _ start: Date) -> Void

    /// "" = built-in microphone, "default" = system default input, otherwise a Core Audio device UID (ADR-0005).
    public var deviceSetting: String
    private let onSamples: Handler
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var sampleRate = 0.0
    private var procID: AudioDeviceIOProcID?
    private var listener: AudioObjectPropertyListenerBlock?
    private var watchedDevice: AudioObjectID?
    private let queue = DispatchQueue(label: "one.vano.Earshot.microphone", qos: .userInitiated)
    private let log = Logger(subsystem: "one.vano.Earshot", category: "mic")

    /// Changes after which the setting may resolve to another device, or the device to another sample rate.
    private static let systemChanges = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice]
    private static let deviceChanges = [kAudioDevicePropertyNominalSampleRate]

    public init(deviceSetting: String, onSamples: @escaping Handler) {
        self.deviceSetting = deviceSetting
        self.onSamples = onSamples
    }

    public var isRunning: Bool { procID != nil }

    public func start() throws {
        stop()
        let device = AudioDevices.resolveInput(deviceSetting)
        watch(device)
        guard let device else { throw CaptureError.noInputDevice }
        self.device = device

        var address = AudioDevices.address(kAudioDevicePropertyStreamFormat, kAudioObjectPropertyScopeInput)
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try CoreAudioError.check(
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, &description), "Read microphone format")
        guard let format = AVAudioFormat(streamDescription: &description), let resampler = StreamResampler(from: format),
            let clipResampler = StreamResampler(from: format, sampleRate: AudioClipStore.sampleRate)
        else { throw CaptureError.noInputDevice }
        sampleRate = format.sampleRate

        let onSamples = self.onSamples
        // @Sendable: runs on `queue`; a main-actor closure would trap there under Swift 6.
        try CoreAudioError.check(
            AudioDeviceCreateIOProcIDWithBlock(&procID, device, queue) { @Sendable _, input, _, _, _ in
                // Only the first input stream: its format is the one read above.
                guard input.pointee.mNumberBuffers > 0 else { return }
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: input.pointee.mBuffers)
                let (samples, clip) = withUnsafeMutablePointer(to: &list) { pointer -> ([Float], [Float]) in
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: pointer, deallocator: nil)
                    else { return ([], []) }
                    return (resampler.convert(buffer), clipResampler.convert(buffer))
                }
                guard !samples.isEmpty else { return }
                onSamples(samples, clip, Date().addingTimeInterval(-Double(samples.count) / Phrase.sampleRate))
            }, "Create microphone IO proc")
        do {
            try CoreAudioError.check(AudioDeviceStart(device, procID), "Start microphone")
        } catch {
            stop()
            throw error
        }
        log.info("Microphone started: device \(device), \(format.sampleRate, format: .fixed(precision: 0)) Hz, \(format.channelCount) ch")
    }

    public func stop() {
        if let procID {
            AudioDeviceStop(device, procID)
            AudioDeviceDestroyIOProcID(device, procID)
        }
        procID = nil
        device = AudioObjectID(kAudioObjectUnknown)
        if let listener {
            Self.listen(false, AudioObjectID(kAudioObjectSystemObject), Self.systemChanges, listener)
            if let watchedDevice { Self.listen(false, watchedDevice, Self.deviceChanges, listener) }
        }
        listener = nil
        watchedDevice = nil
    }

    /// Listens for system device changes and, when there is a device, for its sample rate.
    private func watch(_ device: AudioObjectID?) {
        let listener: AudioObjectPropertyListenerBlock = { @Sendable [weak self] _, _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
        Self.listen(true, AudioObjectID(kAudioObjectSystemObject), Self.systemChanges, listener)
        if let device { Self.listen(true, device, Self.deviceChanges, listener) }
        self.listener = listener
        watchedDevice = device
    }

    private static func listen(
        _ add: Bool, _ object: AudioObjectID, _ selectors: [AudioObjectPropertySelector],
        _ listener: @escaping AudioObjectPropertyListenerBlock
    ) {
        for selector in selectors {
            var address = AudioDevices.address(selector)
            if add {
                AudioObjectAddPropertyListenerBlock(object, &address, .main, listener)
            } else {
                AudioObjectRemovePropertyListenerBlock(object, &address, .main, listener)
            }
        }
    }

    private func devicesChanged() {
        let resolved = AudioDevices.resolveInput(deviceSetting)
        let rate: Double? = AudioDevices.scalar(device, kAudioDevicePropertyNominalSampleRate)
        guard resolved != device || rate != sampleRate || procID == nil else { return }
        log.info("Microphone device or format changed, restarting")
        do { try start() } catch { log.error("Microphone restart failed: \(error)") }
    }
}

public enum CaptureError: LocalizedError {
    case noInputDevice

    public var errorDescription: String? { localized("No microphone available") }
}
