// The final transcript, from NVIDIA's Parakeet TDT 0.6B v3 boosted toward your own words.
// Apple's model still shows the live text while you talk; when you let go, the recording goes to
// point-asr (a helper inside Point.app that keeps Parakeet loaded) and its words replace Apple's.
// If the helper isn't ready or takes too long, Apple's words stand.
//
// Your words come from two files in Point's folder, merged into asr-vocab.txt for the helper:
// - vocab.txt: names and jargon, one per line ("Raycast", "Ayesha").
// - replacements.txt: every "heard => right" fix you've made. "right" becomes a term and "heard"
//   a known mishearing of it, so each correction teaches the recognizer, not just a text swap.

import Foundation

enum ParakeetLive {
    static let engineName = "parakeet-tdt-0.6b-v3+vocab"
    static var vocabURL: URL { POINT_DIR.appendingPathComponent("vocab.txt") }
    static var mergedURL: URL { POINT_DIR.appendingPathComponent("asr-vocab.txt") }
    static var logURL: URL { POINT_DIR.appendingPathComponent("asr-log.jsonl") }

    static var helperURL: URL? {
        let u = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/point-asr")
        return FileManager.default.isExecutableFile(atPath: u.path) ? u : nil
    }

    // ─── Helper process ────────────────────────────────────────────────────

    private static let queue = DispatchQueue(label: "point.parakeet")
    private static var process: Process?
    private static var input: FileHandle?
    private static var ready = false
    private static var lineBuffer = Data()
    private static var waiting: [(String?) -> Void] = []   // one per request sent, answered in order
    private static var lastStart = Date.distantPast

    static var isReady: Bool { queue.sync { ready } }

    /// Start the helper if it isn't running. Cheap to call often; restarts at most once a minute.
    static func start() {
        DispatchQueue.global(qos: .utility).async { refreshVocab() }
        queue.async {
            guard process == nil, let exe = helperURL, Date().timeIntervalSince(lastStart) > 60 else { return }
            lastStart = Date()
            let p = Process()
            p.executableURL = exe
            let inPipe = Pipe(), outPipe = Pipe()
            p.standardInput = inPipe
            p.standardOutput = outPipe
            p.standardError = FileHandle.nullDevice
            outPipe.fileHandleForReading.readabilityHandler = { h in
                let data = h.availableData
                queue.async { received(data) }
            }
            p.terminationHandler = { _ in
                queue.async {
                    NSLog("Point: point-asr stopped")
                    process = nil; input = nil; ready = false; lineBuffer = Data()
                    let pending = waiting; waiting = []
                    pending.forEach { $0(nil) }
                }
            }
            do {
                try p.run()
                process = p
                input = inPipe.fileHandleForWriting
                NSLog("Point: point-asr starting (first run downloads Parakeet, ~600 MB)")
            } catch {
                NSLog("Point: point-asr failed to start: \(error)")
            }
        }
    }

    private static func received(_ data: Data) {
        lineBuffer.append(data)
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let line = lineBuffer[lineBuffer.startIndex..<nl]
            lineBuffer = Data(lineBuffer[lineBuffer.index(after: nl)...])
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            if obj["ready"] as? Bool == true {
                ready = true
                NSLog("Point: ✅ Parakeet ready")
                continue
            }
            if !waiting.isEmpty {
                let done = waiting.removeFirst()
                if let e = obj["error"] as? String { NSLog("Point: point-asr: \(e)") }
                done(obj["text"] as? String)
            }
        }
    }

    /// Parakeet's words for a recording, or nil if the helper isn't ready, fails, or misses `timeout`.
    static func transcribe(_ wav: URL, timeout: TimeInterval = 3) async -> String? {
        refreshVocab()
        let text: String? = await withCheckedContinuation { cont in
            var finished = false
            let finish: (String?) -> Void = { t in
                queue.async {
                    guard !finished else { return }
                    finished = true
                    cont.resume(returning: t)
                }
            }
            queue.async {
                guard ready, let input else { start(); finish(nil); return }
                waiting.append(finish)
                var req: [String: Any] = ["wav": wav.path]
                if FileManager.default.fileExists(atPath: mergedURL.path) { req["vocab"] = mergedURL.path }
                guard var line = try? JSONSerialization.data(withJSONObject: req) else { finish(nil); return }
                line.append(0x0A)
                input.write(line)
            }
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
        return text.map(tidy)
    }

    // ─── Your words ────────────────────────────────────────────────────────

    /// Terms from vocab.txt and the right side of replacements, each with the ways it's been misheard.
    static func terms() -> [(term: String, misheard: [String])] {
        var order: [String] = []
        var aliases: [String: [String]] = [:]
        func add(_ term: String, _ alias: String?) {
            let key = term.lowercased()
            if aliases[key] == nil { order.append(term); aliases[key] = [] }
            if let alias, alias.lowercased() != key, !(aliases[key]!.contains { $0.lowercased() == alias.lowercased() }) {
                aliases[key]!.append(alias)
            }
        }
        let vocab = (try? String(contentsOf: vocabURL, encoding: .utf8)) ?? ""
        for line in vocab.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, !t.hasPrefix("#") { add(t, nil) }
        }
        // Only replacements whose right side looks like a name or term. A plain fix ("coffee paste
        // bowl => copy paste") stays a text swap: boosting everyday words makes things worse.
        for r in Replacements.load() where isTerm(r.right) { add(r.right, r.heard) }
        return order.map { ($0, aliases[$0.lowercased()] ?? []) }
    }

    /// Capitalized, has a digit or a dot, or isn't a dictionary word: "Claude Code", "savarsareen.com".
    static func isTerm(_ s: String) -> Bool {
        let words = Correction.words(s)
        guard !words.isEmpty, s.count >= 3 else { return false }
        return words.contains { w in
            w.first?.isUppercase == true || w.contains(where: \.isNumber) || !Correction.isDictionaryWord(w)
        } || s.contains(".")
    }

    /// Rewrites asr-vocab.txt when vocab.txt or replacements.txt is newer.
    static func refreshVocab() {
        let fm = FileManager.default
        func mtime(_ u: URL) -> Date { (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast }
        let newest = max(mtime(vocabURL), mtime(Replacements.url))
        guard newest > mtime(mergedURL) || !fm.fileExists(atPath: mergedURL.path) else { return }
        let lines = terms().map { t in
            // The helper reads "Term: alias, alias"; a colon or comma inside a word would split it.
            let clean = { (s: String) in s.replacingOccurrences(of: ":", with: " ").replacingOccurrences(of: ",", with: " ") }
            return t.misheard.isEmpty ? clean(t.term) : clean(t.term) + ": " + t.misheard.map(clean).joined(separator: ", ")
        }
        let text = "# Made by Point from vocab.txt and replacements.txt. Edit those, not this.\n" + lines.joined(separator: "\n") + "\n"
        try? fm.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
        try? text.write(to: mergedURL, atomically: true, encoding: .utf8)
    }

    /// Drops "uh"/"um" (Apple's model never wrote them) and gives your terms their own capitals.
    static func tidy(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "(?i)(?<![\\w'])(uh|um|uhm|erm)(?![\\w'])[,.]?\\s*", with: "",
                                            options: .regularExpression)
        // Web addresses: "dot com" → ".com", and an ending the vocabulary boost repeated
        // (".com.com.com") is written once.
        out = out.replacingOccurrences(of: "(?i)\\s+dot\\s+(com|ai|io|app|org|net|dev)\\b", with: ".$1", options: .regularExpression)
        out = out.replacingOccurrences(of: "(\\.[A-Za-z]{2,4})(\\1)+\\b", with: "$1", options: .regularExpression)
        let ts = terms()
        // Only names and jargon get their capitals back: "Bolt" in vocab mustn't turn every "bolt" into a name.
        for t in ts where t.term.count >= 3 && !Correction.words(t.term).allSatisfy(Correction.isDictionaryWord) {
            let pattern = "(?<![\\w])" + NSRegularExpression.escapedPattern(for: t.term) + "(?![\\w])"
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: t.term))
        }
        out = out.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // A filler at the start can leave a lowercase first letter.
        if let f = out.first, f.isLowercase, !ts.contains(where: { out.hasPrefix($0.term) }) {
            out = f.uppercased() + out.dropFirst()
        }
        return out
    }

    /// One line per dictation: what each engine heard, for comparing them later.
    static func log(audio: URL, apple: String, parakeet: String?, ms: Int) {
        let entry: [String: Any] = ["audio": audio.lastPathComponent, "apple": apple,
                                    "parakeet": parakeet ?? NSNull(), "ms": ms]
        guard var line = try? JSONSerialization.data(withJSONObject: entry) else { return }
        line.append(0x0A)
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: logURL)
        }
    }
}
