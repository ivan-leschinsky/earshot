@preconcurrency import AVFoundation
import CoreAudio
import os

/// Everything the Mac plays, as 16 kHz mono chunks, via a global Core Audio process tap (ADR-0004).
@MainActor
public final class SystemAudioCapture {
    /// `samples` at 16 kHz for speech, `clip` the same audio at `AudioClipStore.sampleRate`.
    public typealias Handler = @Sendable (_ samples: [Float], _ clip: [Float], _ start: Date) -> Void

    private let onSamples: Handler
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "one.vano.Earshot.system-audio", qos: .userInitiated)
    private let log = Logger(subsystem: "one.vano.Earshot", category: "system-audio")

    public init(onSamples: @escaping Handler) {
        self.onSamples = onSamples
    }

    public var isRunning: Bool { procID != nil }

    public func start() throws {
        stop()
        do {
            try startTap()
        } catch {
            stop()
            throw error
        }
    }

    private func startTap() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.name = "Earshot"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try CoreAudioError.check(AudioHardwareCreateProcessTap(description, &tapID), "Create process tap")

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Earshot System Audio",
            kAudioAggregateDeviceUIDKey: "one.vano.Earshot.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        try CoreAudioError.check(
            AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "Create aggregate device")

        var address = AudioDevices.address(kAudioTapPropertyFormat)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try CoreAudioError.check(AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &asbd), "Read tap format")
        guard let format = AVAudioFormat(streamDescription: &asbd), let resampler = StreamResampler(from: format),
            let clipResampler = StreamResampler(from: format, sampleRate: AudioClipStore.sampleRate)
        else {
            throw CoreAudioError(status: -1, what: "Unsupported tap format")
        }

        let onSamples = self.onSamples
        // @Sendable: runs on `queue`, not on the main actor (see MicrophoneCapture).
        try CoreAudioError.check(
            AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { @Sendable _, input, _, _, _ in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil)
                else { return }
                let samples = resampler.convert(buffer)
                guard !samples.isEmpty else { return }
                onSamples(samples, clipResampler.convert(buffer), Date().addingTimeInterval(-Double(samples.count) / Phrase.sampleRate))
            }, "Create IO proc")
        try CoreAudioError.check(AudioDeviceStart(aggregateID, procID), "Start aggregate device")
        log.info("System audio tap started: \(format.sampleRate, format: .fixed(precision: 0)) Hz, \(format.channelCount) ch")
    }

    public func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }
}
