import AVFoundation
import Foundation
import Testing
@testable import UtterKit

@Suite("Word error rate")
struct WordErrorRateTests {
    @Test func identicalTextIsZero() {
        #expect(WordErrorRate.compute(reference: "Hello, World!", hypothesis: "hello world") == 0)
    }

    @Test func countsSubstitutionsDeletionsInsertions() {
        // ref: a b c d (4 words); hyp: a x c d e → 1 substitution + 1 insertion = 2/4
        #expect(WordErrorRate.compute(reference: "a b c d", hypothesis: "a x c d e") == 0.5)
        // one deletion
        #expect(WordErrorRate.compute(reference: "one two three", hypothesis: "one three") == 1.0 / 3.0)
    }

    @Test func keepsNonLatinScripts() {
        #expect(WordErrorRate.normalizedWords("مرحبا، كيف حالك؟") == ["مرحبا", "كيف", "حالك"])
    }

    @Test func emptyReference() {
        #expect(WordErrorRate.compute(reference: "", hypothesis: "") == 0)
        #expect(WordErrorRate.compute(reference: "", hypothesis: "noise") == 1)
    }
}

@Suite("Audio conversion")
struct AudioConversionTests {
    /// One second of a 440 Hz sine at 48 kHz stereo should become ~16 000 mono samples.
    @Test func resamples48kStereoTo16kMono() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        for channel in 0..<2 {
            let data = buffer.floatChannelData![channel]
            for i in 0..<48_000 {
                data[i] = 0.5 * sin(2 * .pi * 440 * Float(i) / 48_000)
            }
        }
        let samples = try AudioConversion.samples(from: buffer)
        #expect(abs(samples.count - 16_000) < 200)
        let peak = samples.map(abs).max() ?? 0
        #expect(peak > 0.3 && peak < 0.7)
    }

    @Test func roundTripsThroughFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "utter-test-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = (0..<8_000).map { Float(sin(Double($0) / 10)) * 0.25 }
        let buffer = try AudioConversion.buffer(fromSamples: original, sampleRate: 16_000, to: AudioConversion.utterFormat)
        let file = try AVAudioFile(forWriting: url, settings: AudioConversion.utterFormat.settings)
        try file.write(from: buffer)
        file.close()
        let loaded = try AudioConversion.loadSamples(from: url)
        #expect(loaded.count == original.count)
    }
}

@Suite("Engines")
struct EngineTests {
    @Test func everyEngineHasAStableIdentifier() {
        let ids = EngineChoice.allCases.map { $0.makeTranscriber().id }
        #expect(Set(ids).count == ids.count)
    }

    @Test func realTimeFactor() {
        let result = TranscriptionResult(text: "", language: nil, audioSeconds: 10, processingSeconds: 0.5)
        #expect(result.realTimeFactor == 0.05)
    }
}
