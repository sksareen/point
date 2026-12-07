// Mishearings you've corrected, swapped after transcription. One "heard => right" per line in
// replacements.txt. Done on the text because SpeechTranscriber ignores word hints.

import Foundation

enum Replacements {
    static var url: URL { POINT_DIR.appendingPathComponent("replacements.txt") }

    static func parse(_ text: String) -> [(heard: String, right: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.components(separatedBy: "=>").map { $0.trimmingCharacters(in: .whitespaces) }
            guard !line.hasPrefix("#"), parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return (parts[0], parts[1])
        }
    }

    static func load() -> [(heard: String, right: String)] {
        parse((try? String(contentsOf: url, encoding: .utf8)) ?? "")
    }

    /// Whole words only, any capitalization, longest phrase first, in one pass so that one
    /// replacement never feeds another.
    static func apply(_ text: String, _ pairs: [(heard: String, right: String)] = load()) -> String {
        var lookup: [String: String] = [:]
        func key(_ s: String) -> String {
            s.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).joined(separator: " ")
        }
        for p in pairs { lookup[key(p.heard)] = p.right }
        let alternatives = lookup.keys.filter { !$0.isEmpty }.sorted { $0.count > $1.count }.map {
            $0.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: "[\\s,]+")
        }
        guard !alternatives.isEmpty, let regex = try? NSRegularExpression(
            pattern: "(?<![\\w])(?:\(alternatives.joined(separator: "|")))(?![\\w])",
            options: .caseInsensitive) else { return text }
        var out = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: out), let right = lookup[key(String(out[range]))] else { continue }
            out.replaceSubrange(range, with: right)
        }
        return out
    }
}
