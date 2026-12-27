import Foundation

/// The sample rate every engine receives: 16 kHz mono Float32 in [-1, 1].
public let utterSampleRate: Double = 16_000

/// Result of transcribing one utterance.
public struct TranscriptionResult: Sendable, Equatable {
    public var text: String
    /// Language code reported or used by the engine (for example "en", "ar"), if known.
    public var language: String?
    /// Length of the input audio in seconds.
    public var audioSeconds: Double
    /// Wall-clock time spent inside the engine's transcribe call, in seconds.
    public var processingSeconds: Double

    public init(text: String, language: String?, audioSeconds: Double, processingSeconds: Double) {
        self.text = text
        self.language = language
        self.audioSeconds = audioSeconds
        self.processingSeconds = processingSeconds
    }

    /// Real-time factor: processing time divided by audio length (lower is faster).
    public var realTimeFactor: Double {
        audioSeconds > 0 ? processingSeconds / audioSeconds : 0
    }
}

/// A speech-to-text engine. Implementations run entirely on-device.
public protocol Transcriber: Sendable {
    /// Stable identifier, for example "whisper:openai_whisper-small".
    var id: String { get }
    /// Human-readable name for menus.
    var displayName: String { get }
    /// Download (if needed) and load the model so the first transcription is fast.
    /// `progress` reports download progress in [0, 1] when a download happens.
    func prepare(progress: (@Sendable (Double) -> Void)?) async throws
    /// Transcribe 16 kHz mono samples. `language` is a code like "en" / "ar", or nil to auto-detect.
    func transcribe(samples: [Float], language: String?) async throws -> TranscriptionResult
}

public enum TranscriberError: LocalizedError {
    case notPrepared
    case engineUnavailable(String)
    case unsupportedLanguage(String)
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case .notPrepared: "The speech engine has not been loaded yet."
        case let .engineUnavailable(reason): "Speech engine unavailable: \(reason)"
        case let .unsupportedLanguage(code): "This engine does not support the language “\(code)”."
        case .emptyAudio: "No audio was recorded."
        }
    }
}

/// The engines Utter ships with. The app and the benchmark both build engines from this list.
public enum EngineChoice: String, CaseIterable, Sendable, Identifiable {
    case whisperLargeTurbo = "whisper-large-v3-turbo"
    case whisperSmall = "whisper-small"
    case appleSpeech = "apple-speech"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .whisperLargeTurbo: "Whisper large-v3 turbo (≈630 MB, best accuracy)"
        case .whisperSmall: "Whisper small (≈480 MB, faster, less accurate)"
        case .appleSpeech: "Apple on-device speech (built in)"
        }
    }

    /// Creates the engine. Whisper models are stored under `UtterPaths.modelsDirectory`.
    public func makeTranscriber(appleLocale: Locale = Locale(identifier: "en_US")) -> any Transcriber {
        switch self {
        case .whisperLargeTurbo:
            WhisperKitTranscriber(variant: "openai_whisper-large-v3-v20240930_turbo_632MB")
        case .whisperSmall:
            WhisperKitTranscriber(variant: "openai_whisper-small")
        case .appleSpeech:
            AppleSpeechTranscriber(defaultLocale: appleLocale)
        }
    }
}
