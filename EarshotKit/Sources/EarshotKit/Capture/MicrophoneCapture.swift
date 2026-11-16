@preconcurrency import AVFoundation
import os

/// Microphone audio as 16 kHz mono chunks. Restarts itself when devices change.
@MainActor
public final class MicrophoneCapture {
    public typealias Handler = @Sendable (_ samples: [Float], _ start: Date) -> Void

    /// "" = built-in microphone, "default" = system default input, otherwise a Core Audio device UID (ADR-0005).
    public var deviceSetting: String
    private let onSamples: Handler
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private let log = Logger(subsystem: "one.vano.Earshot", category: "mic")

    public init(deviceSetting: String, onSamples: @escaping Handler) {
        self.deviceSetting = deviceSetting
        self.onSamples = onSamples
    }

    public var isRunning: Bool { engine?.isRunning ?? false }

    public func start() throws {
        stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if let device = AudioDevices.resolveInput(deviceSetting) {
            try input.auAudioUnit.setDeviceID(device)
        }
        let format = input.outputFormat(forBus: 0)
        guard let resampler = StreamResampler(from: format) else { throw CaptureError.noInputDevice }
        let onSamples = self.onSamples
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            let samples = resampler.convert(buffer)
            guard !samples.isEmpty else { return }
            onSamples(samples, Date().addingTimeInterval(-Double(samples.count) / 16_000))
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        // Device plugged/unplugged or format changed: the engine stops itself, start again.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartAfterChange() }
        }
        log.info("Microphone started: \(format.sampleRate, format: .fixed(precision: 0)) Hz, \(format.channelCount) ch")
    }

    public func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func restartAfterChange() {
        log.info("Audio configuration changed, restarting microphone")
        do { try start() } catch { log.error("Microphone restart failed: \(error)") }
    }
}

public enum CaptureError: LocalizedError {
    case noInputDevice

    public var errorDescription: String? { "Нет доступного микрофона" }
}
