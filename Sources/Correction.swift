// Fix a transcript once: the fix is saved as the capture's `reference` (what you really said,
// for scoring accuracy), and the words you changed become replacements for next time.

import Cocoa

enum Correction {
    /// Words with their surrounding punctuation trimmed.
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
            .filter { !$0.isEmpty }
    }

    /// The short runs of words that differ between what was heard and what you meant.
    static func learn(heard: String, corrected: String,
                      isDictionaryWord: (String) -> Bool = isDictionaryWord) -> [(heard: String, right: String)] {
        let a = words(heard), b = words(corrected)
        let changes = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let i, _, _): removed.insert(i)
            case .insert(let i, _, _): inserted.insert(i)
            }
        }
        var out: [(heard: String, right: String)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            var from: [String] = [], to: [String] = []
            while removed.contains(i) || inserted.contains(j) {
                if removed.contains(i) { from.append(a[i]); i += 1 } else { to.append(b[j]); j += 1 }
            }
            // Additions, deletions and long rewrites are edits, not mishearings. Ordinary words
            // ("boss" for a name) are left alone: swapping them would wreck normal sentences.
            if (1...3).contains(from.count), (1...3).contains(to.count),
               !from.allSatisfy(isDictionaryWord) {
                out.append((from.joined(separator: " "), to.joined(separator: " ")))
            }
            if from.isEmpty && to.isEmpty { i += 1; j += 1 }
        }
        return out
    }

    static func isDictionaryWord(_ word: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(of: word.lowercased(), startingAt: 0).location == NSNotFound
    }

    /// Returns the replacements learned, or nil if the capture couldn't be saved.
    static func save(_ corrected: String, metaURL: URL) -> [(heard: String, right: String)]? {
        guard let data = try? Data(contentsOf: metaURL),
              var meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        // `heard` is the engine's own words, present when a replacement changed the transcript.
        let heard = meta["heard"] as? String ?? meta["transcript"] as? String ?? ""
        let fixed = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        // Saving it unchanged confirms it was right, which is also accuracy data.
        meta["reference"] = fixed.isEmpty ? NSNull() : fixed as Any
        guard let out = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]),
              (try? out.write(to: metaURL, options: .atomic)) != nil else { return nil }

        let known = Set(Replacements.load().map { $0.heard.lowercased() })
        let added = learn(heard: heard, corrected: fixed).filter { !known.contains($0.heard.lowercased()) }
        if !added.isEmpty {
            var text = (try? String(contentsOf: Replacements.url, encoding: .utf8)) ?? ""
            if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            text += added.map { "\($0.heard) => \($0.right)\n" }.joined()
            try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
            try? text.write(to: Replacements.url, atomically: true, encoding: .utf8)
        }
        return added
    }
}
