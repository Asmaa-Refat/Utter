import Foundation

/// A piece of transcript with its position in the audio that was transcribed (seconds from its start).
public struct TimedSegment: Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// The output of one transcription pass over a window of audio.
public struct SegmentPass: Sendable, Equatable {
    public var segments: [TimedSegment]
    /// Language the engine used or detected, if known.
    public var language: String?

    public init(segments: [TimedSegment], language: String?) {
        self.segments = segments
        self.language = language
    }
}

/// Decides which parts of a growing transcript are final.
///
/// After each pass over "everything not yet confirmed", all segments except the last few are
/// locked in, and the next pass starts where the last locked segment ended. The newest
/// segments stay tentative because more speech can still change them. (This is the same rule
/// WhisperKit's own streaming transcriber uses.)
public struct LiveTranscriptAccumulator: Sendable, Equatable {
    public private(set) var confirmedSegments: [String] = []
    /// Where the next pass should start, in samples from the beginning of the recording.
    public private(set) var confirmedEndSample = 0
    public private(set) var tentativeSegments: [String] = []

    public init() {}

    /// Applies one pass made over audio that began at `windowStartSample` and was
    /// `windowSampleCount` samples long. The newest `keepTentative` segments stay unconfirmed.
    public mutating func apply(
        _ segments: [TimedSegment],
        windowStartSample: Int,
        windowSampleCount: Int,
        keepTentative: Int = 2,
        sampleRate: Double = utterSampleRate
    ) {
        let usable = segments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let confirmCount = max(0, usable.count - max(keepTentative, 1))
        if confirmCount > 0 {
            let lastEnd = usable[confirmCount - 1].end
            let endSample = windowStartSample + min(windowSampleCount, Int((lastEnd * sampleRate).rounded()))
            // Only lock in if the timestamps make sense (moving forward inside the window).
            if lastEnd > 0, endSample > confirmedEndSample {
                confirmedSegments += usable[..<confirmCount].map(\.text)
                confirmedEndSample = endSample
                tentativeSegments = usable[confirmCount...].map(\.text)
                return
            }
        }
        tentativeSegments = usable.map(\.text)
    }

    public var preview: LivePreview {
        LivePreview(confirmed: joinTranscript(confirmedSegments), tentative: joinTranscript(tentativeSegments))
    }

    /// Confirmed text followed by the latest tentative text.
    public var fullText: String { joinTranscript(confirmedSegments + tentativeSegments) }

    /// Confirmed text followed by `tail`, the result of a final pass from `confirmedEndSample`.
    public func text(withTail tail: [TimedSegment]) -> String {
        joinTranscript(confirmedSegments + tail.map(\.text))
    }
}

/// Live transcription for engines that work on whole clips (Whisper).
///
/// While you speak it repeatedly transcribes the audio that isn't confirmed yet and locks in
/// finished segments. On release:
/// - if the pass that was running already covered all your speech, its result is used directly;
/// - otherwise only the unconfirmed tail (usually a few seconds) is transcribed.
public final class WindowedLiveSession: LiveTranscriptionSession, @unchecked Sendable {
    /// Runs the engine on a window of audio. `shouldStop` turns true when the result is no
    /// longer wanted, so the engine can stop early.
    public typealias PassFunction = @Sendable (
        _ samples: [Float], _ language: String?, _ shouldStop: @escaping @Sendable () -> Bool
    ) async throws -> SegmentPass

    private let core: Core
    private let onPreview: @Sendable (LivePreview) -> Void
    private let lock = NSLock()
    private var samples: [Float] = []
    private var loop: Task<Void, Never>?
    private let stopFlag: StopFlag

    /// - Parameters:
    ///   - language: fixed language code, or nil to auto-detect (then locked after the first
    ///     few seconds so every pass uses the same language).
    ///   - transcribe: runs the engine on a window of audio.
    ///   - minimumNewAudio: how much new audio (seconds) must arrive before another pass.
    public init(
        language: String?,
        minimumNewAudio: Double = 0.5,
        transcribe: @escaping PassFunction,
        onPreview: @escaping @Sendable (LivePreview) -> Void
    ) {
        let flag = StopFlag()
        self.stopFlag = flag
        self.core = Core(language: language, minimumNewSamples: Int(minimumNewAudio * utterSampleRate),
                         transcribe: transcribe, livePassShouldStop: { flag.isSet })
        self.onPreview = onPreview
        startLoop()
    }

    public func append(_ newSamples: [Float]) {
        lock.lock(); defer { lock.unlock() }
        samples.append(contentsOf: newSamples)
    }

    public func finish() async throws -> String {
        let audio = snapshot()
        let loop = takeLoop()
        loop?.cancel()
        // If the pass that's running already covers all the speech, wait for it: its result is
        // the final text. If speech continued after it started, stop it early instead; a pass
        // over the unconfirmed tail is needed anyway.
        if let inFlightEnd = await core.inFlightEndSample,
           inFlightEnd <= audio.count,
           !SpeechGate.containsSpeech(Array(audio[inFlightEnd...])) {
            await loop?.value
        } else {
            stopFlag.set()
            await loop?.value
        }
        return try await core.finish(audio)
    }

    public func cancel() async {
        stopFlag.set()
        takeLoop()?.cancel()
    }

    /// Number of passes run so far (for logging and benchmarks).
    public func passCount() async -> Int { await core.passes }

    private func snapshot() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    private func takeLoop() -> Task<Void, Never>? {
        lock.lock(); defer { lock.unlock() }
        let current = loop
        loop = nil
        return current
    }

    private func startLoop() {
        let core = self.core
        let onPreview = self.onPreview
        let task = Task { [weak self] in
            while !Task.isCancelled {
                guard let audio = self?.snapshot() else { return }
                let preview: LivePreview?
                do {
                    preview = try await core.pass(audio)
                } catch {
                    // A failed pass is not fatal: finish() falls back to a full pass.
                    preview = nil
                }
                if let preview {
                    if !Task.isCancelled { onPreview(preview) }
                } else {
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
        }
        lock.lock()
        loop = task
        lock.unlock()
    }

    final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }

    /// State that is only touched by one pass at a time.
    actor Core {
        private let minimumNewSamples: Int
        private let transcribe: PassFunction
        private let livePassShouldStop: @Sendable () -> Bool
        private var language: String?
        private let languageWasChosen: Bool
        private var accumulator = LiveTranscriptAccumulator()
        /// How far into the recording the latest pass reached (0 = no pass yet).
        private var lastPassEndSample = 0
        private var lastPassSucceeded = false
        private(set) var passes = 0
        /// End of the audio the running live pass is looking at, while one is running.
        private(set) var inFlightEndSample: Int?

        init(language: String?, minimumNewSamples: Int, transcribe: @escaping PassFunction,
             livePassShouldStop: @escaping @Sendable () -> Bool) {
            self.language = language
            self.languageWasChosen = language != nil
            self.minimumNewSamples = minimumNewSamples
            self.transcribe = transcribe
            self.livePassShouldStop = livePassShouldStop
        }

        /// Runs one pass if enough new audio arrived; returns the new preview, or nil if skipped.
        func pass(_ audio: [Float]) async throws -> LivePreview? {
            let start = accumulator.confirmedEndSample
            guard audio.count - start >= Int(utterSampleRate),            // at least 1 s to look at
                  audio.count - lastPassEndSample >= minimumNewSamples   // and something new
            else { return nil }

            let window = Array(audio[start...])
            guard SpeechGate.containsSpeech(window) else {
                lastPassEndSample = audio.count
                return nil
            }
            passes += 1
            lastPassSucceeded = false
            inFlightEndSample = audio.count
            defer { inFlightEndSample = nil }
            let result = try await transcribe(window, language, livePassShouldStop)
            guard !livePassShouldStop() else { return nil }   // stopped early: result is partial
            if !languageWasChosen, language == nil, window.count >= Int(3 * utterSampleRate) {
                language = result.language
            }
            // Whisper sees at most 30 s at a time; confirm more eagerly as the window grows.
            let keep = window.count > Int(20 * utterSampleRate) ? 1 : 2
            accumulator.apply(result.segments, windowStartSample: start, windowSampleCount: window.count, keepTentative: keep)
            lastPassEndSample = audio.count
            lastPassSucceeded = true
            return accumulator.preview
        }

        func finish(_ audio: [Float]) async throws -> String {
            // The last pass already saw all the speech: nothing left to do.
            if lastPassSucceeded, lastPassEndSample > 0, lastPassEndSample <= audio.count {
                let trailing = Array(audio[lastPassEndSample...])
                if !SpeechGate.containsSpeech(trailing) {
                    return accumulator.fullText
                }
            }
            // Otherwise transcribe the unconfirmed tail.
            let start = min(accumulator.confirmedEndSample, audio.count)
            let tail = Array(audio[start...])
            guard SpeechGate.containsSpeech(tail) else {
                return joinTranscript(accumulator.confirmedSegments)
            }
            passes += 1
            let result = try await transcribe(tail, language, { false })
            return accumulator.text(withTail: result.segments)
        }
    }
}
