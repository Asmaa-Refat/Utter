import Foundation
import Testing
@testable import UtterKit

@Suite("Hotkey state machine")
struct HotkeyStateMachineTests {
    @Test func holdThenReleaseTranscribes() {
        var m = HotkeyStateMachine()
        #expect(m.handle(.press(at: 0)) == [.startRecording])
        #expect(m.handle(.release(at: 1.2)) == [.stopAndTranscribe])
        #expect(m.state == .idle)
    }

    @Test func singleShortTapIsDiscardedAfterWindow() {
        // Binary-exact times (0.125 + 0.375 = 0.5) keep the comparison free of rounding error.
        var m = HotkeyStateMachine(tapThreshold: 0.25, doubleTapWindow: 0.375)
        m.handle(.press(at: 0))
        #expect(m.handle(.release(at: 0.125)) == [.scheduleTimeout(at: 0.5)])
        #expect(m.handle(.timeout(at: 0.25)) == [])         // early timer fire is ignored
        #expect(m.handle(.timeout(at: 0.5)) == [.cancel(.accidentalTap)])
        #expect(m.state == .idle)
    }

    @Test func doubleTapLocksAndNextPressStops() {
        var m = HotkeyStateMachine()
        m.handle(.press(at: 0))
        m.handle(.release(at: 0.1))
        #expect(m.handle(.press(at: 0.3)) == [.lock])
        #expect(m.handle(.release(at: 0.4)) == [])           // releasing the locking press does nothing
        #expect(m.handle(.otherKey(at: 2)) == [])            // typing is allowed while locked
        #expect(m.handle(.timeout(at: 0.45)) == [])          // stale timer is ignored
        #expect(m.handle(.press(at: 10)) == [.stopAndTranscribe])
        #expect(m.handle(.release(at: 10.1)) == [])          // release after stopping is ignored
        #expect(m.state == .idle)
    }

    @Test func lateSecondPressStartsAFreshRecording() {
        var m = HotkeyStateMachine()
        m.handle(.press(at: 0))
        m.handle(.release(at: 0.1))
        #expect(m.handle(.press(at: 1.0)) == [.cancel(.accidentalTap), .startRecording])
        #expect(m.state == .holding(since: 1.0))
    }

    @Test func escapeCancelsInEveryRecordingState() {
        var holding = HotkeyStateMachine()
        holding.handle(.press(at: 0))
        #expect(holding.handle(.escape) == [.cancel(.escape)])

        var locked = HotkeyStateMachine()
        locked.handle(.press(at: 0))
        locked.handle(.release(at: 0.1))
        locked.handle(.press(at: 0.2))
        #expect(locked.handle(.escape) == [.cancel(.escape)])

        var idle = HotkeyStateMachine()
        #expect(idle.handle(.escape) == [])
    }

    @Test func otherKeyWhileHoldingCancels() {
        var m = HotkeyStateMachine()
        m.handle(.press(at: 0))
        #expect(m.handle(.otherKey(at: 0.5)) == [.cancel(.otherKeyPressed)])
        #expect(m.handle(.release(at: 0.8)) == [])
    }

    @Test func tapThresholdBoundaryCountsAsHold() {
        var m = HotkeyStateMachine(tapThreshold: 0.25)
        m.handle(.press(at: 0))
        #expect(m.handle(.release(at: 0.25)) == [.stopAndTranscribe])
    }
}

@Suite("Text spacing")
struct TextSpacingTests {
    @Test func addsSpaceAfterWord() {
        #expect(TextSpacing.prepare("world", textBeforeCursor: "hello") == " world")
        #expect(TextSpacing.prepare("Next sentence.", textBeforeCursor: "Done.") == " Next sentence.")
    }

    @Test func noSpaceWhenNotNeeded() {
        #expect(TextSpacing.prepare("Hello", textBeforeCursor: nil) == "Hello")
        #expect(TextSpacing.prepare("Hello", textBeforeCursor: "") == "Hello")
        #expect(TextSpacing.prepare("world", textBeforeCursor: "hello ") == "world")
        #expect(TextSpacing.prepare("note", textBeforeCursor: "(") == "note")
        #expect(TextSpacing.prepare(", and more", textBeforeCursor: "this") == ", and more")
    }

    @Test func trimsWhitespace() {
        #expect(TextSpacing.prepare("  hi there \n", textBeforeCursor: nil) == "hi there")
    }

    @Test func worksForArabic() {
        #expect(TextSpacing.prepare("مرحبا", textBeforeCursor: "أهلا") == " مرحبا")
    }
}

@Suite("Speech gate")
struct SpeechGateTests {
    @Test func silenceHasNoSpeech() {
        #expect(!SpeechGate.containsSpeech([Float](repeating: 0, count: 16_000)))
        let hiss = (0..<16_000).map { _ in Float.random(in: -0.002...0.002) }
        #expect(!SpeechGate.containsSpeech(hiss))
    }

    @Test func toneCountsAsSpeech() {
        let tone = (0..<16_000).map { Float(sin(Double($0) * 0.2)) * 0.2 }
        #expect(SpeechGate.containsSpeech(tone))
    }

    @Test func tooShortBurstIsIgnored() {
        var samples = [Float](repeating: 0, count: 16_000)
        for i in 0..<1_000 { samples[i] = Float(sin(Double(i) * 0.2)) * 0.3 }   // ~60 ms
        #expect(!SpeechGate.containsSpeech(samples))
    }
}
