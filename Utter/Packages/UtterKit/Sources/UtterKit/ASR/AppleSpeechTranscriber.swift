import AVFoundation
import Foundation
import Speech

/// Apple's built-in on-device speech recognizer (`SpeechAnalyzer` + `SpeechTranscriber`, macOS 26).
/// No model download beyond the system's own language assets.
public actor AppleSpeechTranscriber: LiveCapableTranscriber {
    public nonisolated let id = "apple-speech"
    public nonisolated let displayName = "Apple on-device speech"

    private let defaultLocale: Locale
    private var installedLocales: Set<String> = []

    public init(defaultLocale: Locale = Locale(identifier: "en_US")) {
        self.defaultLocale = defaultLocale
    }

    public func prepare(progress: (@Sendable (Double) -> Void)?) async throws {
        _ = try await readyTranscriber(for: defaultLocale, progress: progress)
    }

    public func transcribe(samples: [Float], language: String?) async throws -> TranscriptionResult {
        guard !samples.isEmpty else { throw TranscriberError.emptyAudio }
        // SpeechTranscriber has no automatic language detection: it always uses one locale.
        let locale = language.map { Locale(identifier: $0) } ?? defaultLocale
        let transcriber = try await readyTranscriber(for: locale, progress: nil)

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriberError.engineUnavailable("no compatible audio format")
        }
        let buffer = try AudioConversion.buffer(fromSamples: samples, sampleRate: utterSampleRate, to: format)

        let clock = ContinuousClock()
        let start = clock.now

        let collector = Task {
            var text = ""
            for try await result in transcriber.results {
                text += String(result.text.characters)
            }
            return text
        }

        let (inputs, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        continuation.yield(AnalyzerInput(buffer: buffer))
        continuation.finish()
        try await analyzer.start(inputSequence: inputs)
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        let text = try await collector.value

        return TranscriptionResult(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            language: locale.language.languageCode?.identifier,
            audioSeconds: Double(samples.count) / utterSampleRate,
            processingSeconds: start.duration(to: clock.now).seconds
        )
    }

    /// Returns a transcriber for `locale`, installing the system language assets first if needed.
    private func readyTranscriber(
        for locale: Locale,
        progress: (@Sendable (Double) -> Void)?,
        volatileResults: Bool = false
    ) async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable else {
            throw TranscriberError.engineUnavailable("SpeechTranscriber is not available on this Mac")
        }
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw TranscriberError.unsupportedLanguage(locale.identifier)
        }
        let transcriber = SpeechTranscriber(
            locale: supported,
            transcriptionOptions: [],
            reportingOptions: volatileResults ? [.volatileResults] : [],
            attributeOptions: []
        )
        let key = supported.identifier
        if !installedLocales.contains(key) {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                progress?(0)
                try await request.downloadAndInstall()
                progress?(1)
            }
            installedLocales.insert(key)
        }
        return transcriber
    }
}

// MARK: - Live transcription

extension AppleSpeechTranscriber {
    public func makeLiveSession(
        language: String?,
        onPreview: @escaping @Sendable (LivePreview) -> Void
    ) async throws -> any LiveTranscriptionSession {
        let locale = language.map { Locale(identifier: $0) } ?? defaultLocale
        let transcriber = try await readyTranscriber(for: locale, progress: nil, volatileResults: true)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriberError.engineUnavailable("no compatible audio format")
        }
        return try await AppleLiveSession(transcriber: transcriber, format: format, onPreview: onPreview)
    }
}

/// Apple's recognizer is built for streaming: audio is fed in as it's recorded and results
/// arrive continuously, so on release only the last fraction of a second is left to finalize.
final class AppleLiveSession: LiveTranscriptionSession, @unchecked Sendable {
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let collector: Task<String, Error>

    init(transcriber: SpeechTranscriber, format: AVAudioFormat, onPreview: @escaping @Sendable (LivePreview) -> Void) async throws {
        self.format = format
        analyzer = SpeechAnalyzer(modules: [transcriber])
        collector = Task {
            var finalized = ""
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                if result.isFinal {
                    finalized += text
                    onPreview(LivePreview(confirmed: joinTranscript([finalized])))
                } else {
                    onPreview(LivePreview(confirmed: joinTranscript([finalized]), tentative: joinTranscript([text])))
                }
            }
            return finalized
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        try await analyzer.start(inputSequence: stream)
    }

    func append(_ samples: [Float]) {
        guard !samples.isEmpty,
              let buffer = try? AudioConversion.buffer(fromSamples: samples, sampleRate: utterSampleRate, to: format)
        else { return }
        input.yield(AnalyzerInput(buffer: buffer))
    }

    func finish() async throws -> String {
        input.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await collector.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        input.finish()
        await analyzer.cancelAndFinishNow()
        collector.cancel()
    }
}
