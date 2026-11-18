@preconcurrency import AVFoundation
import Accelerate

/// Converts live buffers of any format to mono Float at `sampleRate` (16 kHz for speech), keeping filter state
/// between buffers. Used from one audio thread at a time.
final class StreamResampler: @unchecked Sendable {
    private let target: AVAudioFormat
    private let converter: AVAudioConverter
    private let ratio: Double

    init?(from format: AVAudioFormat, sampleRate: Double = Phrase.sampleRate) {
        guard format.sampleRate > 0,
            let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: format, to: target)
        else { return nil }
        converter.downmix = true
        self.target = target
        self.converter = converter
        ratio = sampleRate / format.sampleRate
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard buffer.frameLength > 0, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)
        else { return [] }
        nonisolated(unsafe) var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }
}

public enum AudioLevel {
    /// Root mean square of the samples, 0...1.
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var value: Float = 0
        vDSP_rmsqv(samples, 1, &value, vDSP_Length(samples.count))
        return value
    }
}
