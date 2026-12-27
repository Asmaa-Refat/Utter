import Foundation
import WhisperKit

/// Whisper running on Core ML / the Apple Neural Engine via WhisperKit.
public actor WhisperKitTranscriber: LiveCapableTranscriber {
    /// Folder name in the `argmaxinc/whisperkit-coreml` Hugging Face repo.
    public nonisolated let variant: String
    public nonisolated let id: String
    public nonisolated let displayName: String

    private let downloadBase: URL
    private var pipeline: WhisperKit?

    public init(variant: String, downloadBase: URL = UtterPaths.modelsDirectory) {
        self.variant = variant
        self.id = "whisper:\(variant)"
        self.displayName = "Whisper (\(variant))"
        self.downloadBase = downloadBase
    }

    public func prepare(progress: (@Sendable (Double) -> Void)?) async throws {
        if pipeline != nil { return }
        try UtterPaths.ensureDirectory(downloadBase)

        // Downloads only missing files; a second call is a quick local check.
        let modelFolder = try await WhisperKit.download(
            variant: variant,
            downloadBase: downloadBase,
            from: "argmaxinc/whisperkit-coreml",
            progressCallback: { p in progress?(p.fractionCompleted) }
        )

        let config = WhisperKitConfig(
            downloadBase: downloadBase,
            modelFolder: modelFolder.path,
            verbose: false,
            prewarm: true,
            load: true,
            download: false
        )
        pipeline = try await WhisperKit(config)
    }

    public func transcribe(samples: [Float], language: String?) async throws -> TranscriptionResult {
        guard let pipeline else { throw TranscriberError.notPrepared }
        guard !samples.isEmpty else { throw TranscriberError.emptyAudio }

        let options = DecodingOptions(
            task: .transcribe,
            language: language,
            temperature: 0,
            usePrefillPrompt: language != nil,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            // Whisper's window is 30 s. Shorter clips (nearly every dictation) go through in one
            // pass; splitting at silences is only needed for longer recordings.
            chunkingStrategy: samples.count > Int(utterSampleRate * 29) ? .vad : nil
        )

        let clock = ContinuousClock()
        let start = clock.now
        let results = try await pipeline.transcribe(audioArray: samples, decodeOptions: options)
        let elapsed = start.duration(to: clock.now)

        let text = results
            .map(\.text)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return TranscriptionResult(
            text: text,
            language: results.first?.language ?? language,
            audioSeconds: Double(samples.count) / utterSampleRate,
            processingSeconds: elapsed.seconds
        )
    }
}

// MARK: - Live transcription

extension WhisperKitTranscriber {
    public nonisolated func makeLiveSession(
        language: String?,
        onPreview: @escaping @Sendable (LivePreview) -> Void
    ) async throws -> any LiveTranscriptionSession {
        WindowedLiveSession(
            language: language,
            transcribe: { [self] samples, language, shouldStop in
                try await self.transcribeSegments(samples: samples, language: language, shouldStop: shouldStop)
            },
            onPreview: onPreview
        )
    }

    /// One pass with segment timestamps, used by live transcription to know where text ends.
    public func transcribeSegments(
        samples: [Float],
        language: String?,
        shouldStop: @escaping @Sendable () -> Bool = { false }
    ) async throws -> SegmentPass {
        guard let pipeline else { throw TranscriberError.notPrepared }
        guard !samples.isEmpty else { throw TranscriberError.emptyAudio }
        let options = DecodingOptions(
            task: .transcribe,
            language: language,
            temperature: 0,
            usePrefillPrompt: language != nil,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            withoutTimestamps: false
        )
        // Returning false from the progress callback stops decoding early.
        let results = try await pipeline.transcribe(audioArray: samples, decodeOptions: options) { _ in
            shouldStop() ? false : nil
        }
        let segments = results.flatMap(\.segments).map {
            TimedSegment(text: $0.text, start: Double($0.start), end: Double($0.end))
        }
        return SegmentPass(segments: segments, language: results.first?.language ?? language)
    }
}

extension Duration {
    /// This duration as fractional seconds.
    var seconds: Double {
        let (secs, attos) = components
        return Double(secs) + Double(attos) / 1e18
    }
}
