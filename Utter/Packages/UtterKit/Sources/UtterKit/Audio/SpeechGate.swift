import Foundation

/// A cheap energy-based check for "did the user actually say anything?".
///
/// Whisper tends to invent text ("Thank you.", "Thanks for watching!") when given silence,
/// so recordings without enough loud frames are dropped before transcription.
public enum SpeechGate {
    /// Returns true when at least `minimumSpeechSeconds` of 30 ms frames are louder than `thresholdDB`.
    public static func containsSpeech(
        _ samples: [Float],
        sampleRate: Double = utterSampleRate,
        thresholdDB: Float = -42,
        minimumSpeechSeconds: Double = 0.2
    ) -> Bool {
        let frameLength = max(1, Int(sampleRate * 0.03))
        let threshold = powf(10, thresholdDB / 20)
        let neededFrames = Int((minimumSpeechSeconds / 0.03).rounded(.up))
        var loudFrames = 0
        var index = 0
        while index + frameLength <= samples.count {
            var sum: Float = 0
            for i in index..<(index + frameLength) { sum += samples[i] * samples[i] }
            if (sum / Float(frameLength)).squareRoot() > threshold {
                loudFrames += 1
                if loudFrames >= neededFrames { return true }
            }
            index += frameLength
        }
        return false
    }
}
