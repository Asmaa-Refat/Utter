import Foundation
import Testing
@testable import UtterKit

private let rate = Int(utterSampleRate)

/// A loud tone (counts as speech) or silence, `seconds` long.
private func audio(_ seconds: Double, speech: Bool) -> [Float] {
    let count = Int(seconds * utterSampleRate)
    guard speech else { return Array(repeating: 0, count: count) }
    return (0..<count).map { 0.3 * sin(Float($0) * 2 * .pi * 220 / Float(utterSampleRate)) }
}

@Suite("Live transcript lock-in")
struct LiveTranscriptAccumulatorTests {
    @Test func keepsNewestSegmentsTentative() {
        var acc = LiveTranscriptAccumulator()
        acc.apply([.init(text: " Hello there.", start: 0, end: 1.5),
                   .init(text: " How are", start: 1.5, end: 2.5)],
                  windowStartSample: 0, windowSampleCount: 3 * rate)
        #expect(acc.confirmedSegments.isEmpty)
        #expect(acc.preview == LivePreview(confirmed: "", tentative: "Hello there. How are"))
    }

    @Test func confirmsOlderSegmentsAndMovesStart() {
        var acc = LiveTranscriptAccumulator()
        acc.apply([.init(text: " One.", start: 0, end: 1),
                   .init(text: " Two.", start: 1, end: 2),
                   .init(text: " Three.", start: 2, end: 3)],
                  windowStartSample: 0, windowSampleCount: 4 * rate)
        #expect(acc.confirmedSegments == [" One."])
        #expect(acc.confirmedEndSample == rate)
        #expect(acc.preview == LivePreview(confirmed: "One.", tentative: "Two. Three."))

        // The next pass starts at 1 s, so its times are relative to that.
        acc.apply([.init(text: " Two.", start: 0, end: 1),
                   .init(text: " Three.", start: 1, end: 2),
                   .init(text: " Four", start: 2, end: 3)],
                  windowStartSample: rate, windowSampleCount: 4 * rate)
        #expect(acc.confirmedEndSample == 2 * rate)
        #expect(acc.text(withTail: [.init(text: " Three. Four.", start: 0, end: 2)]) == "One. Two. Three. Four.")
    }

    @Test func ignoresBrokenTimestamps() {
        var acc = LiveTranscriptAccumulator()
        acc.apply([.init(text: "A", start: 0, end: 0), .init(text: "B", start: 0, end: 0), .init(text: "C", start: 0, end: 0)],
                  windowStartSample: 0, windowSampleCount: rate)
        #expect(acc.confirmedSegments.isEmpty)
        #expect(acc.fullText == "A B C")
    }
}

@Suite("Live sample relay")
struct LiveSampleRelayTests {
    final class Recorder: LiveTranscriptionSession, @unchecked Sendable {
        let lock = NSLock()
        var received: [Float] = []
        func append(_ samples: [Float]) { lock.lock(); received += samples; lock.unlock() }
        func finish() async throws -> String { "" }
        func cancel() async {}
    }

    @Test func buffersUntilAttachedThenForwardsInOrder() {
        let relay = LiveSampleRelay()
        let session = Recorder()
        relay.push([9])                 // before begin(): dropped
        relay.begin()
        relay.push([1, 2])
        relay.attach(session)
        relay.push([3])
        relay.end()
        relay.push([4])                 // after end(): dropped
        #expect(session.received == [1, 2, 3])
    }
}

@Suite("Windowed live session")
struct WindowedLiveSessionTests {
    /// Fake engine: one segment per second of audio it is given.
    actor FakeEngine {
        var calls: [Int] = []
        func pass(_ samples: [Float]) -> SegmentPass {
            calls.append(samples.count)
            let seconds = samples.count / rate
            let segments = (0..<max(seconds, 1)).map { TimedSegment(text: "w\(calls.count)-\($0)", start: Double($0), end: Double($0 + 1)) }
            return SegmentPass(segments: segments, language: "en")
        }
    }

    @Test func finishUsesLastPassWhenOnlySilenceFollowed() async throws {
        let engine = FakeEngine()
        let session = WindowedLiveSession(language: "en", transcribe: { samples, _, _ in await engine.pass(samples) }, onPreview: { _ in })
        session.append(audio(3, speech: true))
        try await Task.sleep(for: .milliseconds(400))   // let a live pass run
        session.append(audio(0.4, speech: false))       // the pause before releasing the key
        let text = try await session.finish()
        let calls = await engine.calls
        #expect(calls.count == 1)                        // no extra pass needed on release
        #expect(text == "w1-0 w1-1 w1-2")
    }

    @Test func finishTranscribesOnlyTheUnconfirmedTail() async throws {
        let engine = FakeEngine()
        let session = WindowedLiveSession(language: "en", transcribe: { samples, _, _ in await engine.pass(samples) }, onPreview: { _ in })
        session.append(audio(4, speech: true))
        try await Task.sleep(for: .milliseconds(400))   // pass 1 confirms seconds 0–1 (keeps 2 tentative)
        session.append(audio(1, speech: true))          // more speech arrives after that pass
        let text = try await session.finish()
        let calls = await engine.calls
        #expect(calls.first == 4 * rate)
        #expect(calls.last == 3 * rate)                  // tail from 2 s → 5 s, not the whole 5 s
        #expect(text.hasPrefix("w1-0 w1-1 "))
    }

    @Test func shortClipFallsBackToOnePass() async throws {
        let engine = FakeEngine()
        let session = WindowedLiveSession(language: nil, transcribe: { samples, _, _ in await engine.pass(samples) }, onPreview: { _ in })
        session.append(audio(0.8, speech: true))        // under 1 s: no live pass
        let text = try await session.finish()
        #expect(await engine.calls == [Int(0.8 * utterSampleRate)])
        #expect(text == "w1-0")
    }
}
