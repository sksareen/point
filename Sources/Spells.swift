// Spells: a short word you say after the trigger word ("mantra five on the deck") that Point
// expands into what it stands for. Without the trigger word nothing here runs, so a spell
// never goes off in ordinary dictation, and anything said after the trigger word is never pasted.
//
// The spells live in a plain text file, one per line:   ink = open Obsidian; focus on journal for 5 minutes
// A {blank} in the name is filled from what you said:   five on {task} = focus on {task} for 5 minutes
// Each step is something Point already understands when spoken (a timer, a focus session, "open X",
// "left half", "take notes"); a step it doesn't understand goes to Ask Point as a request.
//
// Said after the trigger word, these change the list: "new ink means …", "change ink to …",
// "forget ink", "spells" (the dot lists them), "edit spells" (opens the file).

import Cocoa

enum Spells {
    static let wordKey = "spellWord"
    /// The trigger word. "mantra" unless changed with `defaults write com.sksareen.point spellWord <word>`.
    static var word: String {
        let w = UserDefaults.standard.string(forKey: wordKey).map(VoiceCommand.normalize) ?? ""
        return w.isEmpty ? "mantra" : w
    }
    /// What dictation tends to make of the trigger word. Only the default word gets these.
    private static var heardAs: Set<String> {
        word == "mantra" ? ["mantra", "mantras", "montra", "mantra s", "mantr", "mantraa", "mentra"] : [word]
    }

    static let file = POINT_DIR.appendingPathComponent("spells.txt")

    static let starter = """
    # Point's spells. Say the trigger word first (mantra), then the spell.
    # One per line:  name = step; step
    # {blank} in a name is filled from what you said and can be used in the steps.
    # A step is anything Point does when spoken: "focus on X for 5 minutes", "set a timer for 2 minutes",
    # "open Figma", "left half", "take notes". Anything else is asked of Point.

    five on {task} = focus on {task} for 5 minutes
    lock in = focus on this for 25 minutes
    ink = open Obsidian; focus on journal for 5 minutes
    pulse = what's going on
    room = take notes
    room out = stop notes
    """

    struct Spell {
        let name: String      // as written, e.g. "five on {task}"
        let steps: [String]
    }

    // ─── Reading what was said ──────────────────────────────────────────────

    /// What follows the trigger word, or nil when it wasn't said first.
    static func afterTrigger(_ text: String) -> String? {
        let words = key(text).split(separator: " ").map(String.init)
        guard let first = words.first else { return nil }
        // "mantra s" style splits: try the first two words joined too.
        if heardAs.contains(first) { return words.dropFirst().joined(separator: " ") }
        if words.count > 1, heardAs.contains(words[0] + " " + words[1]) { return words.dropFirst(2).joined(separator: " ") }
        return nil
    }

    /// Lowercase words, number words as digits, so "five" and "5" read the same.
    static func key(_ text: String) -> String {
        let numbers = ["one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7",
                       "eight": "8", "nine": "9", "ten": "10", "fifteen": "15", "twenty": "20", "thirty": "30"]
        return VoiceCommand.normalize(text).split(separator: " ").map { numbers[String($0)] ?? String($0) }
            .joined(separator: " ")
    }

    // ─── The file ───────────────────────────────────────────────────────────

    static func load() -> [Spell] {
        if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
            try? starter.write(to: file, atomically: true, encoding: .utf8)
        }
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? starter
        return parse(text)
    }

    static func parse(_ text: String) -> [Spell] {
        text.split(separator: "\n").compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { return nil }
            let name = line[..<eq].trimmingCharacters(in: .whitespaces)
            let steps = line[line.index(after: eq)...].split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !name.isEmpty, !steps.isEmpty else { return nil }
            return Spell(name: name, steps: steps)
        }
    }

    private static func save(_ change: (inout [String]) -> Void) {
        _ = load()   // writes the starter file the first time
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? starter)
            .components(separatedBy: "\n")
        change(&lines)
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// Index of the line that defines `name`, compared as spoken.
    private static func lineIndex(_ lines: [String], _ name: String) -> Int? {
        lines.firstIndex { line in
            guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("#"), let eq = line.firstIndex(of: "=") else { return false }
            return key(String(line[..<eq])) == key(name)
        }
    }

    // ─── Matching ───────────────────────────────────────────────────────────

    /// The spell `said` names and the steps with its blanks filled in.
    static func match(_ said: String, in spells: [Spell]) -> (spell: Spell, steps: [String])? {
        let s = key(said)
        // Longer names first, so "room out" wins over "room".
        for spell in spells.sorted(by: { $0.name.count > $1.name.count }) {
            var blanks: [String] = []
            var pattern = "^"
            var rest = spell.name[...]
            while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
                let lit = key(String(rest[..<open]))
                if !lit.isEmpty { pattern += NSRegularExpression.escapedPattern(for: lit) + " " }
                blanks.append(String(rest[rest.index(after: open)..<close]))
                pattern += "(.+?) ?"
                rest = rest[rest.index(after: close)...]
            }
            let tail = key(String(rest))
            if !tail.isEmpty { pattern += NSRegularExpression.escapedPattern(for: tail) }
            pattern = pattern.trimmingCharacters(in: .whitespaces)
            if pattern.hasSuffix(" ?") { pattern = String(pattern.dropLast(2)) }
            pattern += "$"
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { continue }
            var steps = spell.steps
            for (i, blank) in blanks.enumerated() {
                guard let r = Range(m.range(at: i + 1), in: s) else { continue }
                let value = s[r].trimmingCharacters(in: .whitespaces)
                steps = steps.map { $0.replacingOccurrences(of: "{\(blank)}", with: value) }
            }
            return (spell, steps)
        }
        return nil
    }

    // ─── Running ────────────────────────────────────────────────────────────

    /// True when `text` started with the trigger word: it was handled here and must not be pasted.
    @discardableResult
    static func run(_ text: String, target: NSRunningApplication?) -> Bool {
        guard let said = afterTrigger(text) else { return false }
        let dot = CompanionDot.shared
        if said.isEmpty { dot.say("Say a spell after \(word)", seconds: 3); return true }

        // Changing the list.
        if let g = firstGroups(said, #"^(?:new|teach|add|make)(?: spell)? (.+?) (?:means|is|does|equals) (.+)$"#)
            ?? firstGroups(said, #"^(.+?) means (.+)$"#) {
            define(g[0], steps: steps(fromSpoken: g[1]))
            dot.say("New spell · \(g[0])", seconds: 3)
            return true
        }
        if let g = firstGroups(said, #"^change (.+?) to (.+)$"#) {
            define(g[0], steps: steps(fromSpoken: g[1]))
            dot.say("Changed · \(g[0])", seconds: 3)
            return true
        }
        if let g = firstGroups(said, #"^(?:forget|delete|remove|drop)(?: spell)? (.+)$"#) {
            var found = false
            save { lines in if let i = lineIndex(lines, g[0]) { lines.remove(at: i); found = true } }
            dot.say(found ? "Forgot · \(g[0])" : "No spell called \(g[0])", seconds: 3)
            return true
        }
        if said == "spells" || said == "list" || said == "list spells" || said == "my spells" || said == "what are my spells" {
            let names = load().map { $0.name.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "…") }
            dot.say(names.isEmpty ? "No spells yet" : names.joined(separator: " · "), seconds: 6)
            return true
        }
        if said == "edit spells" || said == "open spells" || said == "spell book" || said == "spellbook" {
            openFile()
            return true
        }

        guard let (spell, steps) = match(said, in: load()) else {
            dot.say("No spell called \(said) · say “\(word) new \(said) means …”", seconds: 4)
            return true
        }
        perform(steps, target: target)
        let shown = spell.name.contains("{") ? said : spell.name
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { dot.say("\(word) · \(shown)", seconds: 2.5) }
        Spells.log(said: said, spell: spell.name)
        return true
    }

    /// Runs steps in order, a beat apart so an app that opens is in front for the next step.
    static func perform(_ steps: [String], target: NSRunningApplication?) {
        var delay = 0.0
        for step in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { runStep(step, target: target) }
            delay += step.lowercased().hasPrefix("open ") ? 0.8 : 0.15
        }
    }

    private static func runStep(_ step: String, target: NSRunningApplication?) {
        if let item = CommandRegistry.shared.match(step) {
            CommandRegistry.shared.run(item)
            return
        }
        if VoiceCommand.parse(step, timerRunning: Countdown.shared.running, focusActive: FocusSession.shared.active,
                              meetingRecording: MeetingsModel.shared.recording) != nil {
            _ = VoiceCommands.run(step, target: target)
            return
        }
        guard Ask.available else {
            CompanionDot.shared.say("Point can't do “\(step)” without Ask Point", seconds: 3)
            return
        }
        AskController.shared.ask(step, about: target)
    }

    /// "open Obsidian and then focus on journal for 5 minutes" → two steps. Splits on "then", and
    /// on "and" only when every piece is something Point runs by itself.
    static func steps(fromSpoken text: String) -> [String] {
        let parts = text.components(separatedBy: " then ").flatMap { $0.components(separatedBy: ", then ") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.hasSuffix(" and") ? String($0.dropLast(4)) : $0 }
            .filter { !$0.isEmpty }
        return parts.flatMap { part -> [String] in
            let pieces = part.components(separatedBy: " and ").map { $0.trimmingCharacters(in: .whitespaces) }
            guard pieces.count > 1, pieces.allSatisfy(understood) else { return [part] }
            return pieces
        }
    }

    private static func understood(_ step: String) -> Bool {
        CommandRegistry.shared.match(step) != nil
            || VoiceCommand.parse(step, timerRunning: true, focusActive: true, meetingRecording: false) != nil
    }

    private static func define(_ name: String, steps: [String]) {
        let line = "\(name) = \(steps.joined(separator: "; "))"
        save { lines in
            if let i = lineIndex(lines, name) { lines[i] = line }
            else {
                while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
                lines.append(line)
                lines.append("")
            }
        }
    }

    static func openFile() {
        _ = load()
        NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    private static func firstGroups(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }

    /// One line per cast, so Reflect can later see which spells get used.
    private static func log(said: String, spell: String) {
        let url = POINT_DIR.appendingPathComponent("spells-cast.jsonl")
        let obj: [String: Any] = ["at": Date().timeIntervalSince1970, "said": said, "spell": spell]
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
