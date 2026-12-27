import AVFoundation
import Foundation

public enum AudioConversionError: LocalizedError {
    case cannotCreateFormat
    case cannotCreateConverter
    case cannotAllocateBuffer
    case conversionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cannotCreateFormat: "Could not create the audio format."
        case .cannotCreateConverter: "Could not create an audio converter for this format."
        case .cannotAllocateBuffer: "Could not allocate an audio buffer."
        case let .conversionFailed(reason): "Audio conversion failed: \(reason)"
        }
    }
}

/// Helpers to move audio between arbitrary formats and Utter's 16 kHz mono Float32 samples.
public enum AudioConversion {
    /// 16 kHz, mono, non-interleaved Float32.
    public static let utterFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: utterSampleRate,
        channels: 1,
        interleaved: false
    )!

    /// Reads an audio file (WAV, M4A, MP3, …) and returns 16 kHz mono samples.
    public static func loadSamples(from url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let sourceFormat = file.processingFormat
        guard file.length > 0 else { return [] }
        guard let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw AudioConversionError.cannotAllocateBuffer
        }
        try file.read(into: input)
        return try samples(from: input)
    }

    /// Converts one buffer in any PCM format to 16 kHz mono samples.
    public static func samples(from input: AVAudioPCMBuffer) throws -> [Float] {
        let output = try convert(input, to: utterFormat)
        guard let channel = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }

    /// Wraps 16 kHz mono samples in a buffer of the requested format.
    public static func buffer(fromSamples samples: [Float], sampleRate: Double, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw AudioConversionError.cannotAllocateBuffer }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { ptr in
            buffer.floatChannelData![0].update(from: ptr.baseAddress!, count: samples.count)
        }
        if source == format { return buffer }
        return try convert(buffer, to: format)
    }

    /// Converts a whole buffer to `format` in one pass (sample rate, channel count and sample type).
    public static func convert(_ input: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let converter = AVAudioConverter(from: input.format, to: format) else {
            throw AudioConversionError.cannotCreateConverter
        }
        let ratio = format.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw AudioConversionError.cannotAllocateBuffer
        }
        let feeder = SingleBufferFeeder(input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            feeder.next(outStatus)
        }
        if status == .error {
            throw AudioConversionError.conversionFailed(error?.localizedDescription ?? "unknown error")
        }
        return output
    }
}

/// Hands one buffer to AVAudioConverter, then reports end of stream.
private final class SingleBufferFeeder: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let buffer else {
            status.pointee = .endOfStream
            return nil
        }
        self.buffer = nil
        status.pointee = .haveData
        return buffer
    }
}
