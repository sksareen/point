// How wrong a transcript is, against what you really said. Word error rate: the fewest word
// substitutions, insertions and deletions that turn one into the other, over the words you said.
// No AppKit here, so it can be tested by itself.

import Foundation

struct Score {
    var words = 0          // in the reference
    var substitutions = 0
    var insertions = 0     // heard, never said
    var deletions = 0      // said, never heard
    var swaps: [(heard: String, right: String)] = []

    var errors: Int { substitutions + insertions + deletions }
    /// Nil with nothing to score against.
    var rate: Double? { words > 0 ? Double(errors) / Double(words) : nil }

    /// Lowercased words with punctuation dropped, so "Okay," and "okay" count as the same word.
    /// Apostrophes and hyphens inside a word stay ("don't", "re-run").
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "-") })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'-")) }
            .filter { !$0.isEmpty }
    }

    init() {}

    init(heard: String, reference: String) {
        let h = Self.words(heard), r = Self.words(reference)
        words = r.count
        // Edit distance, keeping the table so the path can be walked back.
        var d = Array(repeating: Array(repeating: 0, count: h.count + 1), count: r.count + 1)
        for i in 0...r.count { d[i][0] = i }
        for j in 0...h.count { d[0][j] = j }
        if !r.isEmpty && !h.isEmpty {
            for i in 1...r.count {
                for j in 1...h.count {
                    d[i][j] = min(d[i - 1][j - 1] + (r[i - 1] == h[j - 1] ? 0 : 1), d[i - 1][j] + 1, d[i][j - 1] + 1)
                }
            }
        }
        var i = r.count, j = h.count
        while i > 0 || j > 0 {
            if i > 0, j > 0, d[i][j] == d[i - 1][j - 1] + (r[i - 1] == h[j - 1] ? 0 : 1) {
                if r[i - 1] != h[j - 1] { substitutions += 1; swaps.append((h[j - 1], r[i - 1])) }
                i -= 1; j -= 1
            } else if i > 0, d[i][j] == d[i - 1][j] + 1 {
                deletions += 1; i -= 1
            } else {
                insertions += 1; j -= 1
            }
        }
        swaps.reverse()
    }

    static func + (a: Score, b: Score) -> Score {
        var s = Score()
        s.words = a.words + b.words
        s.substitutions = a.substitutions + b.substitutions
        s.insertions = a.insertions + b.insertions
        s.deletions = a.deletions + b.deletions
        s.swaps = a.swaps + b.swaps
        return s
    }

    /// The mishearings that came up most: "cloud => claude", with how often.
    func commonSwaps(_ top: Int = 15) -> [[String: Any]] {
        var counts: [String: Int] = [:]
        for s in swaps { counts["\(s.heard) => \(s.right)", default: 0] += 1 }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(top).map { ["swap": $0.key, "times": $0.value] }
    }

    var json: [String: Any] {
        ["words": words, "errors": errors, "substitutions": substitutions,
         "insertions": insertions, "deletions": deletions,
         "word_error_rate": rate.map { ($0 * 1000).rounded() / 1000 } ?? NSNull()]
    }
}
