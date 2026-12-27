import Foundation

/// Word error rate between a reference transcript and a hypothesis, after normalization
/// (case-folding, punctuation removal, whitespace collapsing). Used by the benchmark and tests.
public enum WordErrorRate {
    /// Returns (substitutions + deletions + insertions) / reference word count.
    /// An empty reference yields 0 for an empty hypothesis and 1 otherwise.
    public static func compute(reference: String, hypothesis: String) -> Double {
        let ref = normalizedWords(reference)
        let hyp = normalizedWords(hypothesis)
        if ref.isEmpty { return hyp.isEmpty ? 0 : 1 }
        return Double(editDistance(ref, hyp)) / Double(ref.count)
    }

    /// Lowercases, strips punctuation/symbols (keeps letters and digits of any script) and splits on whitespace.
    public static func normalizedWords(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        let cleaned = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
                ? Character(scalar) : " "
        }
        return String(cleaned).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Levenshtein distance over words.
    static func editDistance(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
