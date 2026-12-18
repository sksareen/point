// Ask Point's memory of your Claude Code chats: the rules only (Foundation, testable alone).
// Turning one Claude Code transcript into a short text file, the line it gets in the index, the
// name a project is shown by, and which memory notes fit in the prompt. AskMemory.swift reads
// and writes the files.

import Foundation

enum ChatMemory {
    static let messageCap = 3000       // one message from the user
    static let replyCap = 1500         // one piece of Claude's reply
    static let fileCap = 36_000        // one chat's text; with the header it stays under about 40 KB
    static let headShare = 8000        // of that, how much is kept from the start of a long chat
    static let firstCap = 140          // "how it started" in the index
    static let version = 2             // of these rules: a copy made under another is rebuilt

    struct Chat: Equatable {
        var project = ""
        var folder = ""                // where the chat ran
        var started: Date?
        var ended: Date?
        var first = ""                 // the first thing the user really said
        var userMessages = 0
        var headless = false           // started by a program (claude -p), not typed into
        var id = ""                    // the session's id
        var blocks: [String] = []

        /// A program's single question, or nothing from the user at all: not a chat to remember.
        var worthKeeping: Bool { userMessages > 0 && !(headless && userMessages == 1) }
    }

    // ── Reading a transcript ──────────────────────────────────────────────────

    /// One transcript (.jsonl), whole. Lines that can't be the user's words or Claude's text are
    /// passed over before they are parsed: most of a transcript is tool output.
    static func parse(_ data: Data, home: String, zone: TimeZone = .current) -> Chat {
        var chat = Chat()
        var reply: [String] = []
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var at = 0
            while at < raw.count {
                let rest = raw.count - at
                let end = memchr(base + at, 0x0A, rest).map { base.distance(to: $0) } ?? raw.count
                if end > at {
                    let line = UnsafeRawBufferPointer(start: base + at, count: end - at)
                    if wanted(line) {
                        take(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + at), count: end - at, deallocator: .none),
                             into: &chat, reply: &reply, home: home, zone: zone)
                    }
                }
                at = end + 1
            }
        }
        flush(&reply, into: &chat)
        return chat
    }

    private static let userMark = Array(#""type":"user""#.utf8)
    private static let assistantMark = Array(#""type":"assistant""#.utf8)
    private static let toolMark = Array(#""toolUseResult":"#.utf8)

    /// A user or assistant line that isn't a tool's result. Cheap: no JSON is read here.
    private static func wanted(_ line: UnsafeRawBufferPointer) -> Bool {
        if contains(line, assistantMark) { return true }
        return contains(line, userMark) && !contains(line, toolMark)
    }

    private static func contains(_ hay: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let base = hay.baseAddress, hay.count >= needle.count else { return false }
        return needle.withUnsafeBytes { memmem(base, hay.count, $0.baseAddress, needle.count) != nil }
    }

    /// One line of a transcript, added to the chat if it is something that was said.
    static func take(_ line: Data, into chat: inout Chat, reply: inout [String], home: String, zone: TimeZone = .current) {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = o["type"] as? String, type == "user" || type == "assistant",
              o["isSidechain"] as? Bool != true, o["isMeta"] as? Bool != true,
              o["isCompactSummary"] as? Bool != true, o["isVisibleInTranscriptOnly"] as? Bool != true,
              o["isApiErrorMessage"] as? Bool != true, o["toolUseResult"] == nil,
              let message = o["message"] as? [String: Any] else { return }
        let when = (o["timestamp"] as? String).flatMap(date)

        if type == "assistant" {
            guard let parts = message["content"] as? [[String: Any]] else { return }
            for part in parts where part["type"] as? String == "text" {
                let text = (part["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { reply.append(clip(text, replyCap)) }
            }
            if let when, !reply.isEmpty { chat.ended = when }
            return
        }

        guard let said = userText(message["content"]) else { return }
        flush(&reply, into: &chat)
        if chat.userMessages == 0 {
            chat.first = oneLine(said, firstCap)
            chat.started = when
            chat.id = o["sessionId"] as? String ?? ""
            // Sent by a program rather than typed or spoken: Claude Code marks the turn, and older
            // transcripts only say how the run was started.
            chat.headless = (o["turnOrigin"] as? String).map { $0 == "sdk" } ?? (o["entrypoint"] as? String == "sdk-cli")
            if let cwd = o["cwd"] as? String { chat.folder = cwd; chat.project = projectName(cwd: cwd, home: home) }
        }
        chat.userMessages += 1
        if let when { chat.ended = when }
        chat.blocks.append("[\(when.map { stamp($0, zone: zone) } ?? "?")] User:\n\(clip(said, messageCap))")
    }

    private static func flush(_ reply: inout [String], into chat: inout Chat) {
        // Claude's words before the user's first real message belong to nothing we kept.
        if !reply.isEmpty, chat.userMessages > 0 { chat.blocks.append("Claude:\n" + reply.joined(separator: "\n\n")) }
        reply = []
    }

    /// What the user typed or said, or nil if the line is a tool's result, a system note, a
    /// command's output or anything else Claude Code wrote into the user's turn.
    static func userText(_ content: Any?) -> String? {
        var text: String
        if let s = content as? String { text = s }
        else if let parts = content as? [[String: Any]] {
            if parts.contains(where: { $0["type"] as? String == "tool_result" }) { return nil }
            text = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
        } else { return nil }
        text = text.replacingOccurrences(of: #"<system-reminder>[\s\S]*?</system-reminder>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Claude Code's own notes all open with a tag: <command-name>, <task-notification>, <local-command-stdout>…
        if text.isEmpty || text.range(of: #"^<[A-Za-z][A-Za-z0-9_-]*[ >]"#, options: .regularExpression) != nil { return nil }
        if text.hasPrefix("[Request interrupted") { return nil }
        return text
    }

    // ── Writing it down ───────────────────────────────────────────────────────

    /// The chat as a text file: a short header, then what was said. A long chat keeps its start
    /// and its end, where the decisions usually are.
    static func text(_ chat: Chat, zone: TimeZone = .current) -> String {
        var head = "Project: \(chat.project)\n"
        if !chat.folder.isEmpty { head += "Folder: \(chat.folder)\n" }
        head += "Started: \(chat.started.map { stamp($0, zone: zone) } ?? "?")\n"
        head += "Last message: \(chat.ended.map { stamp($0, zone: zone) } ?? "?")\n"
        head += "Messages from the user: \(chat.userMessages)\n"

        var kept = chat.blocks
        let total = kept.reduce(0) { $0 + $1.count + 2 }
        if total > fileCap {
            var start: [String] = [], size = 0
            for b in kept { if size + b.count > headShare { break }; start.append(b); size += b.count + 2 }
            var end: [String] = []
            size += 0
            var room = fileCap - size
            for b in kept.dropFirst(start.count).reversed() { if b.count + 2 > room { break }; end.insert(b, at: 0); room -= b.count + 2 }
            let dropped = kept.count - start.count - end.count
            kept = start + ["[… \(dropped) messages from the middle of this chat are left out …]"] + end
        }
        return head + "\n" + kept.joined(separator: "\n\n") + "\n"
    }

    /// The file a chat is kept in: the day it started and the start of its id.
    static func fileName(_ chat: Chat, zone: TimeZone = .current) -> String {
        let day = chat.started.map { String(stamp($0, zone: zone).prefix(10)) } ?? "undated"
        let id = chat.id.filter { $0.isLetter || $0.isNumber }.prefix(8)
        return "\(day)-\(id.isEmpty ? "chat" : String(id)).txt"
    }

    static let indexHeader = "Claude Code chats on this Mac, newest first.\ndate of last message | project | how it started | file\n"

    /// One line of the index.
    static func indexLine(_ chat: Chat, file: String, zone: TimeZone = .current) -> String {
        let day = (chat.ended ?? chat.started).map { String(stamp($0, zone: zone).prefix(10)) } ?? "undated"
        return "\(day) | \(chat.project) | \(chat.first.replacingOccurrences(of: "|", with: "/")) | \(file)"
    }

    // ── Names ─────────────────────────────────────────────────────────────────

    /// A project as you'd say it: its folder below your home folder, without the worktree it ran in.
    static func projectName(cwd: String, home: String) -> String {
        var path = cwd
        for cut in ["/.claude/worktrees/", "/.claude-worktrees/"] {
            if let r = path.range(of: cut) { path = String(path[..<r.lowerBound]) }
        }
        if path == home { return "home folder" }
        if path.hasPrefix(home + "/") { return String(path.dropFirst(home.count + 1)) }
        let parts = path.split(separator: "/")
        return parts.suffix(2).joined(separator: "/")
    }

    /// The same from the name of a folder in ~/.claude/projects, where "/" and "." became "-".
    /// Used when no chat in it says where it ran.
    static func projectName(folder: String, home: String) -> String {
        let prefix = String(home.map { $0 == "/" || $0 == "." ? "-" : $0 })
        var name = folder
        if let r = name.range(of: "--claude-worktrees-") { name = String(name[..<r.lowerBound]) }
        if name == prefix { return "home folder" }
        if name.hasPrefix(prefix + "-") { name = String(name.dropFirst(prefix.count + 1)) }
        return name.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    // ── What fits in the prompt ───────────────────────────────────────────────

    struct Note: Equatable {
        var title: String
        var text: String
        var modified: Date
        var pinned = false             // CLAUDE.md: kept whatever its age
    }

    /// The notes that fit in `limit` characters: each cut to `each`, then the oldest dropped
    /// first until the rest fit. Returned newest first, pinned ones ahead of them.
    static func fit(_ notes: [Note], limit: Int, each: Int = 4000) -> [Note] {
        var kept = notes.map { n -> Note in var n = n; n.text = clip(n.text.trimmingCharacters(in: .whitespacesAndNewlines), each); return n }
            .filter { !$0.text.isEmpty }
            .sorted { ($0.pinned ? 1 : 0, $0.modified) > ($1.pinned ? 1 : 0, $1.modified) }
        func size() -> Int { kept.reduce(0) { $0 + $1.title.count + $1.text.count + 4 } }
        while size() > limit, let last = kept.last, !last.pinned || kept.count == 1 {
            if kept.count == 1 { kept[0].text = clip(kept[0].text, max(0, limit - kept[0].title.count - 4)); break }
            kept.removeLast()
        }
        return kept
    }

    // ── Small things ──────────────────────────────────────────────────────────

    static func clip(_ s: String, _ cap: Int) -> String {
        s.count <= cap ? s : String(s.prefix(cap)) + " […]"
    }

    static func oneLine(_ s: String, _ cap: Int) -> String {
        let flat = s.split(whereSeparator: { $0.isNewline || $0 == "\t" }).joined(separator: " ")
            .replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
        return flat.count <= cap ? flat : String(flat.prefix(cap)) + "…"
    }

    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let plain = ISO8601DateFormatter()

    static func date(_ iso: String) -> Date? { withFraction.date(from: iso) ?? plain.date(from: iso) }

    /// "2026-03-09 14:05", in the user's time zone.
    static func stamp(_ date: Date, zone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }
}

// ── Which of these a question needs ───────────────────────────────────────────
// A small, fast run reads the question first and says one word. These are the rules around it:
// what it is asked, how its reply is read, and what the answer's run is then given.

enum AskRoute: String, CaseIterable {
    case plain, document, memory, both

    /// What the answer's run is handed.
    struct Plan: Equatable {
        var document: Bool             // the front document, the selection or the picture
        var memory: Bool               // the memory notes, and the tools to look things up
    }

    /// The router can only change something if there is a document or memory to leave out.
    static func worthAsking(material: Bool, memoryOn: Bool) -> Bool { material || memoryOn }

    /// From the route to what is sent. No route (the router was skipped, failed, took too long
    /// or said something else): what Point did before there was one, the document, and memory
    /// when its switch is on. A route never adds what isn't there or isn't switched on.
    static func plan(_ route: AskRoute?, material: Bool, memoryOn: Bool) -> Plan {
        switch route {
        case nil: return Plan(document: material, memory: memoryOn)
        case .plain?: return Plan(document: false, memory: false)
        case .document?: return Plan(document: material, memory: false)
        case .memory?: return Plan(document: false, memory: memoryOn)
        case .both?: return Plan(document: material, memory: memoryOn)
        }
    }

    /// The router's reply: one of the four words, alone or as the first word, in any case and
    /// with any punctuation around it. Anything else is no route.
    static func parse(_ reply: String) -> AskRoute? {
        let words = reply.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard let first = words.first, words.count <= 12 else { return nil }
        if let r = AskRoute(rawValue: first) { return r }
        // "Route: memory" and the like: exactly one of the words appears.
        let named = Set(words.compactMap(AskRoute.init(rawValue:)))
        return named.count == 1 ? named.first : nil
    }

    static let system = "You sort questions. Reply with exactly one word."

    /// What the router is asked. Small on purpose: the question, the turn before it, and what is in front.
    static func prompt(question: String, lastQuestion: String?, lastAnswer: String?, app: String?,
                       material: Bool, memoryOn: Bool) -> String {
        var p = """
        Someone asked an assistant on their Mac a question out loud. Decide what the assistant needs to answer it. \
        Reply with one word only:
        plain: general knowledge is enough (a fact, a sum, a definition, how something works)

        """
        if material {
            p += "document: it is about what is on their screen right now (\"this\", \"this paper\", \"here\", \"it says\"), or follows up on that\n"
        }
        if memoryOn {
            p += "memory: it is about their own past work, projects, decisions, meetings, journal, the Point app itself, or earlier chats with Claude Code (\"what did we decide\", \"what was I working on\", \"how did I fix\", \"what did Sam say in the meeting\", \"what did I write on Monday\")\n"
        }
        if material && memoryOn { p += "both: it needs what is on screen and their past work\n" }
        if material { p += "If you can't tell whether it is about the screen, say document.\n" }
        p += "\nApp in front: \(app ?? "unknown"). Something readable is in front: \(material ? "yes" : "no")."
        if let q = lastQuestion, let a = lastAnswer {
            p += "\nJust before, they asked: \(ChatMemory.oneLine(q, 300))\nand were told: \(ChatMemory.oneLine(a, 400))"
        }
        p += "\nQuestion: \(ChatMemory.oneLine(question, 600))\n"
        return p
    }
}

// ─── What Claude is doing, in a few words ─────────────────────────────────────

/// Short status lines for Ask Point while an answer is on its way: what Claude Code is doing,
/// said the way a person would ("Searching your chats…"), never a tool name. Rules only.
enum AskStatus {
    /// Before anything comes back: what Point handed over.
    static func opening(document: URL?, hasText: Bool, selection: Bool, picture: Bool, memory: Bool, followUp: Bool) -> String {
        if followUp { return "Thinking…" }
        if hasText {
            let pdf = document.map { $0.pathExtension.lowercased() == "pdf" || $0.path.contains("/pdf/") } ?? true
            return pdf ? "Reading the paper…" : "Reading the page…"
        }
        if selection { return "Reading your selection…" }
        if picture { return "Looking at the window…" }
        return "Thinking…"
    }

    /// A tool Claude Code is about to use, as a status line. Nil for one not worth a word.
    static func step(tool: String, input: [String: Any]) -> String? {
        let path = (input["file_path"] as? String) ?? (input["path"] as? String) ?? ""
        let inChats = path.contains("chat-memory")
        let inNotes = path.contains("/memory") || path.hasSuffix("CLAUDE.md")
        let inMeetings = path.contains("/Point/meetings")
        let inJournal = Journal.folder.map { path.hasPrefix($0.path) } ?? false
        if inMeetings || inJournal {
            let what = inMeetings ? "meeting notes" : "journal"
            switch tool {
            case "Read": return "Reading your \(what)…"
            case "Grep", "Glob": return "Searching your \(what)…"
            default: break
            }
        }
        switch tool {
        case "Read":
            if path.hasSuffix("index.md") && inChats { return "Looking through your chats…" }
            if inChats { return "Reading a past chat…" }
            if inNotes { return "Reading your notes…" }
            if ["png", "jpg", "jpeg"].contains((path as NSString).pathExtension.lowercased()) { return "Looking at the window…" }
            return "Reading a file…"
        case "Grep":
            let what = (input["pattern"] as? String).map { oneWord($0) } ?? nil
            let where_ = inNotes && !inChats ? "your notes" : "your chats"
            return what.map { "Searching \(where_) for “\($0)”…" } ?? "Searching \(where_)…"
        case "Glob":
            return inNotes && !inChats ? "Looking through your notes…" : "Looking through your chats…"
        case "Agent", "Task":
            switch input["subagent_type"] as? String ?? "" {
            case "memory-researcher": return "A helper is searching your chats…"
            case "document-analyst": return "A helper is studying the window…"
            case "quick-researcher": return "A helper is working it out…"
            default: return "Handing it to a helper…"
            }
        case "WebSearch", "WebFetch": return "Looking it up…"
        default: return nil
        }
    }

    /// A search pattern, if it reads as words ("Rust", "notebook mirror"), not a regex.
    static func oneWord(_ pattern: String) -> String? {
        let cleaned = pattern.replacingOccurrences(of: #"\(\?i\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "|", with: " or ").replacingOccurrences(of: ".*", with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, cleaned.count <= 30,
              cleaned.range(of: #"^[\p{L}\p{N} '’.-]+$"#, options: .regularExpression) != nil else { return nil }
        return cleaned
    }
}
