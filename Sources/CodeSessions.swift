// Your other AI chats, in Point's Chat: Claude Code chats from the terminal and the Claude app,
// and (to read only) Codex, T3 Code and Antigravity chats. The list comes from attic, the local
// vault of chat history (~/.attic/vault.db, kept current by `attic sync`); a Claude Code chat's
// own file in ~/.claude/projects gives its full history, and the Claude app's records give its
// title, folder, model and whether it is archived.
//
// A reply from Point continues the same Claude Code chat (`claude -p --resume`, in the chat's
// folder), so it is there in the terminal or the Claude app afterwards. While the Claude app has a
// chat open (its Claude Code process holds it), the app would carry on without Point's reply, so
// Point offers Open in Claude instead. Nothing is sent anywhere but to Claude Code.

import Cocoa
import SQLite3
import SwiftUI

struct CodeSession: Identifiable, Equatable {
    enum Kind: Int { case app = 0, terminal = 1, other = 2 }
    let id: String            // the chat's own id (Claude Code's session id for Claude Code chats)
    let source: String        // attic's source: claude-code, codex, t3-code, antigravity…
    var title: String
    var folder: String?       // where it runs
    var updated: Date
    var kind: Kind
    var appID: String?        // the Claude app's "local_…" id
    var model: String?
    var permissionMode: String?
    var projectThread = false // a project thread the Claude app drives over Remote Control
    var file: URL?            // the Claude Code chat file

    var project: String { folder.map { ($0 as NSString).lastPathComponent } ?? sourceName }
    var sourceName: String {
        switch source {
        case "claude-code": return kind == .app ? "Claude app" : "Claude Code"
        case "codex": return "Codex"
        case "t3-code": return "T3 Code"
        case "antigravity": return "Antigravity"
        default: return source.capitalized
        }
    }
    /// Point can add to it: a Claude Code chat with its file here, not one a project drives.
    var canReply: Bool { source == "claude-code" && file != nil && !projectThread }

    func openInClaude() {
        let link = appID.map { "claude://code/continue?session=\($0)" } ?? "claude://resume?session=\(id)"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }
}

enum CodeSessions {
    static let vault = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".attic/vault.db")
    static var available: Bool { FileManager.default.fileExists(atPath: vault.path) }

    // ─── The list ─────────────────────────────────────────────────────────────

    /// Newest first. Reads files and runs ps; keep it off the main thread.
    static func list(limit: Int = 150) -> [CodeSession] {
        let records = appRecords()
        let files = chatFiles()
        var out: [CodeSession] = []
        for row in atticRows(limit: limit * 2) {
            var s = CodeSession(id: row.external, source: row.source, title: row.title, folder: nil,
                                updated: row.updated, kind: .other)
            if row.source == "claude-code" {
                guard let f = files[row.external] else { continue }   // gone, or not on this Mac
                let dir = f.deletingLastPathComponent().lastPathComponent
                if dir.hasSuffix("point-ask") || dir.contains("scratchpad") || dir.contains("-T-") { continue }   // Point's own and test chats
                s.file = f
                s.kind = .terminal
                if let r = records[row.external] {
                    if r.archived { continue }
                    s.kind = .app
                    s.appID = r.appID
                    if let t = r.title, !t.isEmpty { s.title = t }
                    s.folder = r.cwd
                    s.model = r.model
                    s.permissionMode = r.permissionMode
                    s.projectThread = r.projectThread
                } else {
                    s.folder = folder(of: f)
                }
                if s.title.hasPrefix("You are answering inside Point") { continue }
                if s.title.hasPrefix("<") { s.title = Self.firstWords(of: s.title) }
                // A project thread the app hasn't named: your first words in it say what it is.
                if s.title.hasPrefix("Local session") || s.title.hasPrefix("<") || s.title.isEmpty,
                   let first = firstMessage(in: f) { s.title = first }
            }
            out.append(s)
            if out.count >= limit { break }
        }
        return out
    }

    private struct AtticRow { let source, external, title: String; let updated: Date }

    private static func atticRows(limit: Int) -> [AtticRow] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(vault.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1500)
        var stmt: OpaquePointer?
        let sql = "SELECT source, external_id, title, updated_at FROM conversations ORDER BY updated_at DESC LIMIT ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var out: [AtticRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
            let ms = Double(sqlite3_column_int64(stmt, 3))
            out.append(AtticRow(source: text(0), external: text(1), title: text(2),
                                updated: Date(timeIntervalSince1970: ms > 1e12 ? ms / 1000 : ms)))
        }
        return out
    }

    /// Claude Code chat id → its file, across every project folder.
    static func chatFiles() -> [String: URL] {
        let fm = FileManager.default
        var out: [String: URL] = [:]
        guard let dirs = try? fm.contentsOfDirectory(at: CodeChats.folder, includingPropertiesForKeys: nil) else { return [:] }
        for dir in dirs {
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "jsonl" {
                out[f.deletingPathExtension().lastPathComponent] = f
            }
        }
        return out
    }

    struct AppRecord { let appID: String; let title, cwd, model, permissionMode: String?; let archived, projectThread: Bool }

    /// The Claude app's records of its Claude Code chats, by Claude Code chat id.
    static func appRecords() -> [String: AppRecord] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [:] }
        var out: [String: AppRecord] = [:]
        for case let f as URL in walk where f.lastPathComponent.hasPrefix("local_") && f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let cli = o["cliSessionId"] as? String, let app = o["sessionId"] as? String else { continue }
            out[cli] = AppRecord(appID: app, title: o["title"] as? String, cwd: o["cwd"] as? String,
                                 model: o["model"] as? String, permissionMode: o["permissionMode"] as? String,
                                 archived: o["isArchived"] as? Bool == true,
                                 projectThread: o["remoteControlSpawn"] != nil)
        }
        return out
    }

    /// Your first message in a chat file, cut to a title's length.
    static func firstMessage(in file: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? h.close() }
        let head = String(decoding: (try? h.read(upToCount: 400_000)) ?? Data(), as: UTF8.self)
        for line in head.split(separator: "\n") where line.contains("\"type\":\"user\"") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  o["isMeta"] as? Bool != true, let msg = o["message"] as? [String: Any] else { continue }
            let raw = (msg["content"] as? String)
                ?? (msg["content"] as? [[String: Any]])?.first { $0["type"] as? String == "text" }?["text"] as? String
            if let raw, let w = yourWords(raw) {
                let one = w.replacingOccurrences(of: "\n", with: " ")
                return one.count > 70 ? String(one.prefix(70)) + "…" : one
            }
        }
        return nil
    }

    /// The folder a terminal chat runs in, from the first line of its file that says.
    static func folder(of file: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? h.close() }
        let head = String(decoding: (try? h.read(upToCount: 200_000)) ?? Data(), as: UTF8.self)
        for line in head.split(separator: "\n") where line.contains("\"cwd\"") {
            if let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let cwd = o["cwd"] as? String { return cwd }
        }
        return nil
    }

    /// The Claude Code chats a running Claude Code holds open (the Claude app's, or a terminal's).
    static func held() -> Set<String> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        // -E adds each process's environment: the Claude app now starts Claude Code with
        // --args-from-env, so the chat's id is in CLAUDE_CODE_ARGS_FROM_ENV, not the command line.
        p.arguments = ["-axwwE", "-o", "command="]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        let re = try! NSRegularExpression(pattern: #"--(?:resume|session-id)[=\s",]+([0-9a-f-]{36})"#)
        var ids: Set<String> = []
        for line in text.split(separator: "\n") where line.contains("claude") && !line.contains(" -p ") && !line.contains(" --print ") && !line.contains("\"-p\"") {
            let s = String(line)
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                if let r = Range(m.range(at: 1), in: s) { ids.insert(String(s[r])) }
            }
        }
        return ids
    }

    // ─── One chat's history ───────────────────────────────────────────────────

    struct Entry: Identifiable, Equatable {
        enum Who { case you, claude, steps }
        let id = UUID()
        let who: Who
        var text: String
        var steps: [String] = []    // for .steps: tools used, in order
    }

    /// A chat's turns: your messages, the answers, and the steps between them folded into one line.
    static func history(_ s: CodeSession, last: Int = 400) -> [Entry] {
        if s.source == "claude-code", let f = s.file { return fileHistory(f, last: last) }
        return atticHistory(s.id, source: s.source, last: last)
    }

    private static func fileHistory(_ url: URL, last: Int) -> [Entry] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [Entry] = []
        func step(_ name: String) {
            if out.last?.who == .steps { out[out.count - 1].steps.append(name) } else { out.append(Entry(who: .steps, text: "", steps: [name])) }
        }
        func say(_ who: Entry.Who, _ t: String) {
            let t = t.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            if who == .claude, out.last?.who == .claude { out[out.count - 1].text += "\n\n" + t } else { out.append(Entry(who: who, text: t)) }
        }
        for line in text.split(separator: "\n") {
            guard line.hasPrefix("{"), let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  o["isSidechain"] as? Bool != true, o["isMeta"] as? Bool != true,
                  let type = o["type"] as? String, type == "user" || type == "assistant",
                  let msg = o["message"] as? [String: Any] else { continue }
            if let s = msg["content"] as? String {
                if type == "user" { if let w = yourWords(s) { say(.you, w) } } else { say(.claude, s) }
                continue
            }
            for b in msg["content"] as? [[String: Any]] ?? [] {
                switch b["type"] as? String {
                case "text":
                    let t = b["text"] as? String ?? ""
                    if type == "user" { if let w = yourWords(t) { say(.you, w) } } else { say(.claude, t) }
                case "tool_use":
                    let name = b["name"] as? String ?? "tool"
                    let input = b["input"] as? [String: Any] ?? [:]
                    // A project thread answers you through its reply tool: that is the answer.
                    if name.hasSuffix("__post_message"), let t = input["text"] as? String { say(.claude, t) }
                    else if name.hasSuffix("__request_decision") || name.hasSuffix("__post_widget") { say(.claude, (input["text"] as? String) ?? "") }
                    else if !name.hasPrefix("mcp__hearthbot__") { step(stepName(name)) }
                default: break
                }
            }
        }
        return Array(out.suffix(last))
    }

    private static func atticHistory(_ external: String, source: String, last: Int) -> [Entry] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(vault.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = """
        SELECT m.role, m.text FROM messages m JOIN conversations c ON c.id = m.conversation_id
        WHERE c.external_id = ? AND c.source = ? ORDER BY m.seq
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, external, -1, transient)
        sqlite3_bind_text(stmt, 2, source, -1, transient)
        var out: [Entry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let role = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let t = (sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("[tool: "), t.hasSuffix("]") {
                let name = stepName(String(t.dropFirst(7).dropLast()))
                if out.last?.who == .steps { out[out.count - 1].steps.append(name) } else { out.append(Entry(who: .steps, text: "", steps: [name])) }
            } else if role == "user" {
                if let w = yourWords(t) { out.append(Entry(who: .you, text: w)) }
            } else if !t.isEmpty {
                if out.last?.who == .claude { out[out.count - 1].text += "\n\n" + t } else { out.append(Entry(who: .claude, text: t)) }
            }
        }
        return Array(out.suffix(last))
    }

    static func stepName(_ tool: String) -> String {
        if tool.hasPrefix("mcp__") { return tool.split(separator: "__").last.map(String.init) ?? tool }
        return tool
    }

    /// What you typed, out of what Claude Code stored: tool results and reminders are dropped, and a
    /// message that came wrapped (a project thread's wake, a relay) is unwrapped to its words.
    static func yourWords(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.hasPrefix("<system-reminder>") || t.hasPrefix("<local-command") || t.hasPrefix("<command-")
            || t.hasPrefix("Caveat:") || t.hasPrefix("[Request interrupted") { return nil }
        if t.hasPrefix("<wake") || t.hasPrefix("<coordinator-relay") || t.hasPrefix("<relay") {
            let cited = matches(#"<(?:message|cited)[^>]*author=\"user\"[^>]*>([\s\S]*?)</(?:message|cited)>"#, in: t)
            let msgs = cited.isEmpty ? matches(#"<message[^>]*>([\s\S]*?)</message>"#, in: t) : cited
            if !msgs.isEmpty { return unescape(msgs.joined(separator: "\n\n")) }
            return nil
        }
        if t.hasPrefix("<") { t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression) }
        t = unescape(t).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func unescape(_ s: String) -> String {
        var t = s
        for (a, b) in [("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] { t = t.replacingOccurrences(of: a, with: b) }
        return t
    }

    private static func matches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
            Range($0.range(at: 1), in: s).map { String(s[$0]).trimmingCharacters(in: .whitespacesAndNewlines) }
        }.filter { !$0.isEmpty }
    }

    static func firstWords(of title: String) -> String {
        if let w = yourWords(title) { return String(w.prefix(80)) }
        return title
    }
}

// ─── A chat, open in Point ───────────────────────────────────────────────────

final class CodeSessionChat: ObservableObject {
    @Published var session: CodeSession
    @Published var entries: [CodeSessions.Entry] = []
    @Published var loaded = false
    @Published var busy = false
    @Published var status = ""
    @Published var heldElsewhere = false
    @Published var failed: String?
    var began = Date()
    private var process: Process?
    private let work = DispatchQueue(label: "point.code-session")

    init(_ s: CodeSession) { session = s; reload() }

    func reload() {
        let s = session
        work.async { [weak self] in
            let h = CodeSessions.history(s)
            let held = s.canReply && CodeSessions.held().contains(s.id)
            DispatchQueue.main.async {
                guard let self, !self.busy else { return }
                self.entries = h
                self.heldElsewhere = held
                self.loaded = true
            }
        }
    }

    func stop() { process?.terminate() }

    /// Your words, added to the chat: it carries on where it was, in its own folder.
    func send(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !busy, session.canReply else { return }
        guard let bin = Agents.claudeBinary else { failed = "Claude Code isn't installed."; return }
        let s = session
        busy = true; failed = nil; status = "Starting…"; began = Date()
        entries.append(.init(who: .you, text: words))
        work.async { [weak self] in
            // Last look: if the Claude app (or a terminal) took the chat meanwhile, leave it be.
            if CodeSessions.held().contains(s.id) {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false; self.heldElsewhere = true
                    self.entries.removeLast()
                    self.failed = "It's open in the Claude app now. Open it there to reply."
                }
                return
            }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            var mode = s.permissionMode ?? "acceptEdits"
            if mode == "default" || mode == "manual" { mode = "acceptEdits" }
            var args = ["-p", "--resume", s.id, "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                        "--permission-mode", mode]
            if let m = s.model { args += ["--model", m] }
            p.arguments = args
            if let f = s.folder, FileManager.default.fileExists(atPath: f) { p.currentDirectoryURL = URL(fileURLWithPath: f) }
            var env = ProcessInfo.processInfo.environment
            env.removeValue(forKey: "CLAUDECODE"); env.removeValue(forKey: "CLAUDE_CODE_ENTRYPOINT")
            p.environment = env
            let stdin = Pipe(), stdout = Pipe()
            p.standardInput = stdin; p.standardOutput = stdout; p.standardError = FileHandle.nullDevice
            do { try p.run() } catch {
                DispatchQueue.main.async { self?.busy = false; self?.failed = "Couldn't start Claude Code." }
                return
            }
            DispatchQueue.main.async { self?.process = p; self?.status = "Thinking…" }
            try? stdin.fileHandleForWriting.write(contentsOf: Data(words.utf8))
            try? stdin.fileHandleForWriting.close()
            var buffer = Data()
            var error: String?
            let handle = stdout.fileHandleForReading
            func onMain(_ f: @escaping (CodeSessionChat) -> Void) { DispatchQueue.main.async { if let self { f(self) } } }
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let line = buffer.subdata(in: buffer.startIndex..<nl)
                    buffer.removeSubrange(buffer.startIndex...nl)
                    guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                    switch obj["type"] as? String {
                    case "stream_event":
                        let ev = obj["event"] as? [String: Any]
                        if ev?["type"] as? String == "content_block_delta", obj["parent_tool_use_id"] as? String == nil,
                           let d = ev?["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String {
                            onMain { c in
                                if c.entries.last?.who == .claude { c.entries[c.entries.count - 1].text += t }
                                else { c.entries.append(.init(who: .claude, text: t)) }
                            }
                        }
                    case "assistant":
                        guard obj["parent_tool_use_id"] as? String == nil else { continue }
                        let blocks = (obj["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                        for b in blocks where b["type"] as? String == "tool_use" {
                            let name = CodeSessions.stepName(b["name"] as? String ?? "tool")
                            onMain { c in
                                c.status = "Using \(name)…"
                                if c.entries.last?.who == .steps { c.entries[c.entries.count - 1].steps.append(name) }
                                else { c.entries.append(.init(who: .steps, text: "", steps: [name])) }
                            }
                        }
                    case "result":
                        if obj["is_error"] as? Bool == true { error = (obj["result"] as? String).map { String($0.prefix(300)) } ?? "Claude Code reported an error." }
                    default: break
                    }
                }
            }
            p.waitUntilExit()
            let stopped = p.terminationStatus == 15
            onMain { c in
                c.process = nil; c.busy = false; c.status = ""
                if stopped { c.failed = "Stopped." } else if let error { c.failed = AskSession.explain(error) }
                c.session.updated = Date()
            }
        }
    }
}

// ─── Views ──────────────────────────────────────────────────────────────────

/// One chat, Codex-style: your messages on the right, the answers in full, the steps between
/// them folded into one line, and the reply box at the bottom.
struct CodeSessionView: View {
    @ObservedObject var chat: CodeSessionChat
    @State private var typed = ""
    @FocusState private var fieldFocused: Bool
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetCard(below: 0, plain: true) {
                VStack(alignment: .leading, spacing: 0) {
                    header.frame(maxWidth: HubLook.column(scale)).padding(.horizontal, HubLook.columnMargin).padding(.top, HubLook.Space.s).padding(.bottom, HubLook.Space.m)
                        .frame(maxWidth: .infinity)
                    ScrollViewReader { scroller in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: HubLook.Space.xl * scale) {
                                if chat.loaded, chat.entries.isEmpty {
                                    Text("Nothing to show from this chat yet.").font(.hub(size: HubLook.Size.body * scale)).foregroundStyle(look.soft)
                                }
                                ForEach(chat.entries) { e in ChatEntryView(entry: e, scale: scale).id(e.id) }
                                if chat.busy {
                                    ChatWorking(status: chat.status, began: chat.began, scale: scale)
                                }
                                if let f = chat.failed {
                                    Text(f).font(.hub(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
                                }
                                Color.clear.frame(height: 1).id("end")
                            }
                            .frame(maxWidth: HubLook.column(scale), alignment: .leading)
                            .padding(.horizontal, HubLook.columnMargin).padding(.top, HubLook.Space.s).padding(.bottom, HubLook.Space.l)
                            .frame(maxWidth: .infinity)
                        }
                        .onAppear { scroller.scrollTo("end", anchor: .bottom) }
                        .onChange(of: chat.loaded) { _, _ in scroller.scrollTo("end", anchor: .bottom) }
                        .onChange(of: chat.entries.count) { _, _ in withAnimation(.easeOut(duration: 0.2)) { scroller.scrollTo("end", anchor: .bottom) } }
                    }
                }
            }
            if chat.session.canReply && !chat.heldElsewhere {
                ChatComposer(text: $typed, placeholder: "Reply to this chat", busy: chat.busy, focused: $fieldFocused,
                             chips: chips, submit: { let t = typed; typed = ""; chat.send(t) }, stop: { chat.stop() })
            } else {
                readOnlyBar
            }
        }
        .fontDesign(HubLook.shared.design)
        .foregroundStyle(look.ink)
        .preferredColorScheme(.dark)
        .onAppear { fieldFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: StickyNoteController.focusChat)) { _ in fieldFocused = true }
    }

    private var chips: [String] {
        var c = [chat.session.project]
        if let m = chat.session.model { c.append(Self.shortModel(m)) }
        if let p = chat.session.permissionMode, p != "default" { c.append(p) }
        return c
    }

    static func shortModel(_ m: String) -> String {
        for name in ["opus", "sonnet", "haiku", "fable"] where m.lowercased().contains(name) { return name.capitalized }
        return m
    }

    private var header: some View {
        HStack(alignment: .center, spacing: HubLook.Space.s) {
            Button { AskController.shared.toggleEarlier() } label: {
                Image(systemName: "chevron.left").font(.hub(size: HubLook.icon * scale, weight: HubLook.Weight.control))
                    .frame(width: HubLook.control, height: HubLook.control).contentShape(Rectangle())
            }.buttonStyle(.hubCapsule).foregroundStyle(look.soft).help("Back to your chats")
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.session.title).font(.hub(size: HubLook.Size.body * scale, weight: HubLook.Weight.title)).lineLimit(1)
                Text("\(chat.session.project) · \(chat.session.sourceName)").font(.hub(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft).lineLimit(1)
            }
            Spacer(minLength: 0)
            if chat.session.source == "claude-code" {
                Button("Open in Claude") { chat.session.openInClaude() }.buttonStyle(.hubCapsule)
                    .font(.hub(size: HubLook.Size.secondary * scale, weight: HubLook.Weight.control)).foregroundStyle(look.soft).fixedSize()
            }
        }
    }

    private var readOnlyBar: some View {
        let why: String = chat.session.source != "claude-code" ? "\(chat.session.sourceName) chats are read only here."
            : chat.session.projectThread ? "A project thread. Reply to it in Claude."
            : chat.heldElsewhere ? "Open in the Claude app. Reply to it there."
            : "This chat can't be continued from here."
        return HStack(spacing: HubLook.Space.s) {
            Image(systemName: "lock").font(.hub(size: HubLook.Size.secondary * scale))
            Text(why).font(.hub(size: HubLook.Size.secondary * scale)).lineLimit(2)
            Spacer(minLength: 0)
            if chat.session.source == "claude-code" {
                Button("Open in Claude") { chat.session.openInClaude() }.buttonStyle(.hubCapsule)
                    .font(.hub(size: HubLook.Size.secondary * scale, weight: HubLook.Weight.control)).foregroundStyle(look.ink)
            }
        }
        .foregroundStyle(look.softOnFill)
        .padding(.horizontal, HubLook.Space.l).padding(.vertical, HubLook.Space.m)
        .background(RoundedRectangle(cornerRadius: HubLook.Corner.window, style: .continuous).fill(look.fill))
        .frame(maxWidth: HubLook.column(scale))
        .padding(.horizontal, HubLook.columnMargin).padding(.top, HubLook.Space.s).padding(.bottom, HubLook.Space.l)
        .frame(maxWidth: .infinity)
    }
}

/// One entry in a chat: your message as a bubble on the right, an answer in full, or the steps
/// Claude took folded into one line that opens to list them.
struct ChatEntryView: View {
    let entry: CodeSessions.Entry
    let scale: Double
    @State private var open = false
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        switch entry.who {
        case .you: ChatBubble(text: entry.text, scale: scale)
        case .claude: AskMarkdown(text: entry.text, scale: scale).textSelection(.enabled)
        case .steps:
            VStack(alignment: .leading, spacing: HubLook.Space.xs) {
                Button { open.toggle() } label: {
                    HStack(spacing: HubLook.Space.xs) {
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.hub(size: HubLook.Size.label * scale, weight: HubLook.Weight.control))
                        Text(Self.summary(entry.steps)).font(.hub(size: HubLook.Size.secondary * scale))
                    }
                }.buttonStyle(.hubCapsule).foregroundStyle(look.soft)
                if open {
                    Text(entry.steps.joined(separator: " · ")).font(.hub(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
                        .padding(.leading, HubLook.Space.l)
                }
            }
        }
    }

    static func summary(_ steps: [String]) -> String {
        let n = steps.count
        let cmds = steps.filter { $0 == "Bash" }.count
        let edits = steps.filter { ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains($0) }.count
        var bits: [String] = []
        if cmds > 0 { bits.append("ran \(cmds) command\(cmds == 1 ? "" : "s")") }
        if edits > 0 { bits.append("edited \(edits) file\(edits == 1 ? "" : "s")") }
        let rest = n - cmds - edits
        if rest > 0 { bits.append("\(rest) other step\(rest == 1 ? "" : "s")") }
        return "Worked · " + bits.joined(separator: ", ")
    }
}

/// Your message: a soft bubble on the right, never wider than four fifths of the column.
struct ChatBubble: View {
    let text: String
    let scale: Double
    /// The column's width, when known, so the bubble can stop at four fifths of it.
    var column: CGFloat? = nil
    /// Set for your own dictated messages in Point's chat: select words to correct what was heard
    /// (SpeechFix.swift). Returns a line saying what happened.
    var onCorrect: ((NSRange, String) -> String)? = nil
    @ObservedObject private var look = HubLook.shared

    @ViewBuilder private var words: some View {
        if let onCorrect {
            CorrectableText(text: text, size: HubLook.Size.reading * scale, onCorrect: onCorrect)
        } else {
            Text(text).font(.hub(size: HubLook.Size.reading * scale)).lineSpacing(HubLook.leading(HubLook.Size.reading * scale))
                .textSelection(.enabled)
                .lineLimit(40).truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: column.map { $0 * 0.2 } ?? 48)
            words
                // A large corner, and the medium one where the bubble points at its sender.
                .padding(.horizontal, HubLook.Space.m * (1 + scale) / 2).padding(.vertical, HubLook.Space.s * (1 + scale) / 2)
                .background(UnevenRoundedRectangle(topLeadingRadius: HubLook.Corner.large, bottomLeadingRadius: HubLook.Corner.large,
                                                   bottomTrailingRadius: HubLook.Corner.medium, topTrailingRadius: HubLook.Corner.large,
                                                   style: .continuous).fill(look.fill))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// While a reply is on its way: a breathing amber dot, what is happening, and the seconds so far.
struct ChatWorking: View {
    let status: String
    let began: Date
    let scale: Double
    @ObservedObject private var look = HubLook.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: HubLook.Space.s) {
            PulseDot(size: max(8, 6 * scale))
            Text(status.isEmpty ? "Thinking…" : status).font(.hub(size: HubLook.Size.reading * scale)).foregroundStyle(look.soft)
                .contentTransition(.opacity).animation(still ? nil : .easeInOut(duration: 0.2), value: status)
            TimelineView(.periodic(from: began, by: 1)) { now in
                let s = Int(now.date.timeIntervalSince(began))
                if s >= 3 { Text("\(s)s").font(.hub(size: HubLook.Size.reading * scale)).monospacedDigit().foregroundStyle(look.faint) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The box you write in: a large rounded card, the words on top and a row inside it underneath,
/// what belongs with the chat on the left and the round send (or stop) button on the right.
/// Return sends; Shift-Return starts a new line. It grows to about six lines, then scrolls.
struct ChatComposer: View {
    @Binding var text: String
    let placeholder: String
    var busy = false
    var focused: FocusState<Bool>.Binding
    var chips: [String] = []
    /// New chat and earlier chats, on the left of the row (Point's own chats).
    var chatActions = false
    let submit: () -> Void
    var stop: () -> Void = {}
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @AppStorage(EasyRead.key) private var easyRead = false
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let z = (1 + scale) / 2
        VStack(alignment: .leading, spacing: HubLook.Space.m * z) {
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(look.soft), axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .font(.hub(size: HubLook.Size.reading * scale, weight: .regular))
                .foregroundStyle(look.ink)
                .focused(focused)
                .onSubmit { if !busy { submit() } }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    text += "\n"
                    return .handled
                }
                .accessibilityLabel(placeholder)
            HStack(spacing: HubLook.Space.xs) {
                if chatActions {
                    roundButton("plus", "New chat (\u{2318}N)") { AskController.shared.startFresh() }
                    roundButton("clock.arrow.circlepath", "Earlier chats (\u{2318}[)") { AskController.shared.toggleEarlier() }
                    easyReadToggle
                }
                ForEach(Array(chips.enumerated()), id: \.offset) { i, c in
                    Text(c).font(.hub(size: HubLook.Size.secondary * scale, weight: i == 0 ? HubLook.Weight.control : HubLook.Weight.body))
                        .foregroundStyle(look.softOnFill).lineLimit(1)
                        .padding(.horizontal, HubLook.Space.s).padding(.vertical, HubLook.Space.xs)
                        .background(RoundedRectangle(cornerRadius: HubLook.Corner.small, style: .continuous).fill(i == 0 ? look.fill : .clear))
                }
                Spacer(minLength: 0)
                Button { busy ? stop() : submit() } label: {
                    Image(systemName: busy ? "stop.fill" : "arrow.up")
                        .font(.hub(size: (busy ? HubLook.Size.label : HubLook.icon) * scale, weight: HubLook.Weight.title))
                        .frame(width: HubLook.control * z, height: HubLook.control * z)
                        .background(Circle().fill(busy || !empty ? look.buttonFill : look.lift))
                        .foregroundStyle(busy || !empty ? look.onButton : look.soft)
                }
                .buttonStyle(.hubCircle)
                .focusable(false)
                .disabled(!busy && empty)
                .help(busy ? "Stop the answer" : "Send (Return; Shift-Return for a new line)")
                .accessibilityLabel(busy ? "Stop" : "Send")
            }
        }
        // 16 round the words; 12 under the row, whose 28-point buttons carry their own air.
        .padding(.horizontal, HubLook.Space.l * z).padding(.top, HubLook.Space.l * z).padding(.bottom, HubLook.Space.m * z)
        .background(RoundedRectangle(cornerRadius: HubLook.Corner.window, style: .continuous).fill(look.fill))
        .contentShape(RoundedRectangle(cornerRadius: HubLook.Corner.window, style: .continuous))
        .onTapGesture { focused.wrappedValue = true }
        .frame(maxWidth: HubLook.column(scale))
        .padding(.horizontal, HubLook.columnMargin).padding(.top, HubLook.Space.s).padding(.bottom, HubLook.Space.l)
        .frame(maxWidth: .infinity)
    }

    /// Easy read on or off (EasyRead.swift): short bold answer, a few bullets, the next step.
    private var easyReadToggle: some View {
        let z = (1 + scale) / 2
        return Button { easyRead.toggle(); EasyRead.on = easyRead } label: {
            HStack(spacing: HubLook.Space.xs) {
                Image(systemName: easyRead ? "list.bullet.circle.fill" : "list.bullet.circle")
                    .font(.hub(size: HubLook.Size.secondary * z, weight: HubLook.Weight.control))
                Text("Easy read")
                    .font(.hub(size: HubLook.Size.secondary * scale, weight: HubLook.Weight.control))
            }
            .foregroundStyle(easyRead ? look.onButton : look.soft)
            .padding(.horizontal, HubLook.Space.s).frame(height: HubLook.control * z)
            .background(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous).fill(easyRead ? look.buttonFill : .clear))
            .contentShape(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(easyRead ? "Easy read is on: short bold answer, a few bullets, the next step. Click to turn off."
                       : "Easy read: answers as a short bold line, a few bullets and the next step")
        .accessibilityLabel("Easy read")
        .accessibilityValue(easyRead ? "On" : "Off")
    }

    private func roundButton(_ symbol: String, _ tip: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.hub(size: HubLook.icon * (1 + scale) / 2, weight: HubLook.Weight.control))
                .foregroundStyle(look.soft)
                .frame(width: HubLook.control * (1 + scale) / 2, height: HubLook.control * (1 + scale) / 2)
                .contentShape(Circle())
        }
        .buttonStyle(.hubCircle)
        .focusable(false)   // the cursor goes to the words, never to a button in the row
        .help(tip)
        .accessibilityLabel(String(tip.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces))
    }
}

/// Lays its pieces out in rows, wrapping to a new row when the next one would not fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { y += row + spacing; x = 0; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { y += row + spacing; x = bounds.minX; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}
