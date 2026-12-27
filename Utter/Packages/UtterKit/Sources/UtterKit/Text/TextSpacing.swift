import Foundation

/// Small fixes so inserted text joins the existing text naturally.
public enum TextSpacing {
    /// Characters after which no space should be added before new text.
    static let openers: Set<Character> = ["(", "[", "{", "\"", "'", "“", "‘", "/", "-", "@", "#", "«"]

    /// Prepares a transcript for insertion after `textBeforeCursor` (nil when unknown).
    /// - Trims surrounding whitespace.
    /// - Adds one leading space when the cursor follows a word or punctuation.
    public static func prepare(_ transcript: String, textBeforeCursor: String?) -> String {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first, let previous = textBeforeCursor?.last else { return text }
        let startsWithWord = first.isLetter || first.isNumber
        if startsWithWord, !previous.isWhitespace, !openers.contains(previous) {
            return " " + text
        }
        return text
    }
}
