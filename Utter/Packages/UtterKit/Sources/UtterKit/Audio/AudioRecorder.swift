import AVFoundation
import Foundation

public enum AudioRecorderError: LocalizedError {
    case noInputDevice
    case alreadyRecording

    public var errorDescription: String? {
        switch self {
        case .noInputDevice: "No microphone is available."
        case .alreadyRecording: "Already recording."
        }
    }
}

/// Records the default microphone into memory as 16 kHz mono Float32 samples.
///
/// The audio tap runs on a real-time audio thread; samples are appended under a lock and the
/// level callback is invoked on that thread, so callers must hop to the main actor for UI.
public final class AudioRecorder: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private var isRecording = false

    /// Called roughly every 20–100 ms with the RMS level (0…1) of the latest audio.
    public var onLevel: (@Sendable (Float) -> Void)?
    /// Called on the audio thread with each newly recorded chunk of 16 kHz samples
    /// (used to feed live transcription). Set it before `start()`.
    public var onSamples: (@Sendable ([Float]) -> Void)?

    public init() {}

    /// Allocates the audio graph ahead of time so `start()` begins capturing sooner.
    /// Does not turn the microphone on. Call when microphone access is already granted.
    public func prewarm() {
        lock.lock()
        defer { lock.unlock() }
        guard !isRecording else { return }
        _ = engine.inputNode
        engine.prepare()
    }

    public func start() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isRecording else { throw AudioRecorderError.alreadyRecording }

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioRecorderError.noInputDevice
        }
        converter = AVAudioConverter(from: inputFormat, to: AudioConversion.utterFormat)
        samples.removeAll(keepingCapacity: true)

        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.process(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRecording = true
    }

    /// Stops recording and returns everything captured since `start()`.
    @discardableResult
    public func stop() -> [Float] {
        lock.lock()
        let wasRecording = isRecording
        isRecording = false
        lock.unlock()

        if wasRecording {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.prepare()   // stay warm for the next recording
        }
        lock.lock()
        defer { lock.unlock() }
        let captured = samples
        samples.removeAll(keepingCapacity: false)
        converter = nil
        return captured
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let converter = self.converter
        lock.unlock()
        guard let converter else { return }

        let ratio = utterSampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: AudioConversion.utterFormat, frameCapacity: capacity) else { return }

        // Streaming conversion: feed this buffer, then say "no more data for now" so the
        // converter keeps its resampler state between taps instead of flushing.
        var delivered = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if delivered {
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = output.floatChannelData else { return }

        let count = Int(output.frameLength)
        let chunk = UnsafeBufferPointer(start: channel[0], count: count)
        var sumOfSquares: Float = 0
        for sample in chunk { sumOfSquares += sample * sample }
        let rms = count > 0 ? (sumOfSquares / Float(count)).squareRoot() : 0

        lock.lock()
        let recording = isRecording
        if recording { samples.append(contentsOf: chunk) }
        lock.unlock()
        onLevel?(rms)
        if recording, let onSamples { onSamples(Array(chunk)) }
    }
}
