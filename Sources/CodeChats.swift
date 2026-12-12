// "What's going on?": a small window listing your Claude Code chats from the last day, and which
// are working, which are waiting for you, and which are idle. Read from the chat files Claude Code
// keeps in ~/.claude/projects (the end of each file only). Nothing is sent anywhere.

import Cocoa
import SwiftUI

struct CodeChat: Identifiable, Equatable {
    enum State: Int { case working = 0, waiting = 1, idle = 2 }
    let id: String
    let title: String
    let project: String
    let state: State
    let updated: Date
    let lastLine: String
    var fromDesktop = false   // started in the Claude app, not a terminal
    var appID: String?        // the Claude app's own id for it ("local_…"), when it has one

    /// Open it in the Claude app: its own chat when the app knows it, otherwise the app's resume
    /// link, which brings a terminal chat in.
    func open() {
        let link = appID.map { "claude://code/continue?session=\($0)" } ?? "claude://resume?session=\(id)"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }
}

enum CodeChats {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)
    static let tailBytes = 400_000

    /// The Claude app's chat records: chat-file id → its "local_…" id. Only the start of each
    /// record is read, where both ids sit.
    static func appIDs() -> [String: String] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [:] }
        let local = try! NSRegularExpression(pattern: #""sessionId"\s*:\s*"(local_[A-Za-z0-9-]+)""#)
        let cli = try! NSRegularExpression(pattern: #""cliSessionId"\s*:\s*"([0-9a-fA-F-]{36})""#)
        var out: [String: String] = [:]
        for case let f as URL in walk where f.lastPathComponent.hasPrefix("local_") && f.pathExtension == "json" {
            guard let h = try? FileHandle(forReadingFrom: f) else { continue }
            let head = String(decoding: (try? h.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
            try? h.close()
            let r = NSRange(head.startIndex..., in: head)
            guard let l = local.firstMatch(in: head, range: r), let c = cli.firstMatch(in: head, range: r),
                  let lr = Range(l.range(at: 1), in: head), let cr = Range(c.range(at: 1), in: head) else { continue }
            out[String(head[cr])] = String(head[lr])
        }
        return out
    }

    /// Chats touched in the last `hours`, working first, then waiting, then idle; newest first in each.
    static func list(hours: Double = 24, now: Date = Date()) -> [CodeChat] {
        let fm = FileManager.default
        let ids = appIDs()
        guard let dirs = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var out: [CodeChat] = []
        for dir in dirs where !dir.lastPathComponent.hasSuffix("point-ask") {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                guard let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                      now.timeIntervalSince(m) < hours * 3600,
                      var chat = read(f, modified: m, now: now) else { continue }
                chat.appID = ids[chat.id]
                out.append(chat)
            }
        }
        return out.sorted { ($0.state.rawValue, -$0.updated.timeIntervalSince1970) < ($1.state.rawValue, -$1.updated.timeIntervalSince1970) }
    }

    static func read(_ url: URL, modified: Date, now: Date) -> CodeChat? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0)
        guard let data = try? h.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        return parse(lines: text.components(separatedBy: "\n"), id: url.deletingPathExtension().lastPathComponent,
                     modified: modified, now: now)
    }

    /// The pure part: a chat file's last lines → what it is and what it's doing.
    static func parse(lines: [String], id: String, modified: Date, now: Date) -> CodeChat? {
        var title: String?, cwd: String?, lastLine: String?
        var ended: Bool?          // nil until the last turn-relevant line is seen
        var headless = false
        var desktop = false
        for raw in lines.reversed() {
            guard raw.hasPrefix("{"), let d = raw.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            if o["isSidechain"] as? Bool == true { continue }
            let type = o["type"] as? String ?? ""
            if title == nil {
                if type == "custom-title" { title = o["customTitle"] as? String }
                else if type == "ai-title" { title = (o["aiTitle"] ?? o["title"]) as? String }
            }
            if cwd == nil { cwd = o["cwd"] as? String }
            if o["entrypoint"] as? String == "sdk-cli" || o["turnOrigin"] as? String == "sdk" { headless = true }
            if o["entrypoint"] as? String == "claude-desktop" { desktop = true }
            let msg = o["message"] as? [String: Any]
            switch type {
            case "assistant":
                let content = msg?["content"] as? [[String: Any]] ?? []
                if lastLine == nil, let t = content.last(where: { $0["type"] as? String == "text" })?["text"] as? String,
                   !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lastLine = t
                }
                if ended == nil {
                    let usesTool = content.contains { $0["type"] as? String == "tool_use" }
                    ended = !usesTool && (msg?["stop_reason"] as? String).map { $0 != "tool_use" } ?? !usesTool
                }
            case "user":
                if ended == nil, !(o["isMeta"] as? Bool ?? false) { ended = false }   // a prompt or a tool's result: Claude's turn
            case "system":
                if ended == nil, ["turn_duration", "stop_hook_summary"].contains(o["subtype"] as? String ?? "") { ended = true }
            default: break
            }
            if title != nil, cwd != nil, lastLine != nil, ended != nil { break }
        }
        guard !headless, ended != nil || lastLine != nil else { return nil }
        let age = now.timeIntervalSince(modified)
        let state: CodeChat.State
        if ended == false { state = age < 600 ? .working : .idle }   // mid-turn but silent 10 min: stuck or closed
        else if age < 20 { state = .working }
        else { state = age < 3600 ? .waiting : .idle }
        return CodeChat(id: id, title: (title?.isEmpty == false ? title! : "Untitled chat"),
                        project: project(cwd), state: state, updated: modified,
                        lastLine: oneLine(lastLine ?? ""), fromDesktop: desktop)
    }

    /// "…/coding/point/.claude/worktrees/x" → "point"; otherwise the folder's name.
    static func project(_ cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "" }
        if let r = cwd.range(of: "/.claude/worktrees/") {
            return (String(cwd[..<r.lowerBound]) as NSString).lastPathComponent
        }
        return (cwd as NSString).lastPathComponent
    }

    static func oneLine(_ s: String) -> String {
        let flat = s.replacingOccurrences(of: #"[*_`#>]+"#, with: "", options: .regularExpression)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return flat.count > 140 ? String(flat.prefix(139)) + "…" : flat
    }
}

// ─── The window ──────────────────────────────────────────────────────────────

final class CodeChatsModel: ObservableObject {
    @Published var chats: [CodeChat] = []
    @Published var loaded = false
    /// The timer or focus session running now, as one line; empty when nothing runs.
    @Published var now = ""
    private var timer: Timer?

    func start() {
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.reload() }
    }
    func stop() { timer?.invalidate(); timer = nil }

    private func reload() {
        let c = Countdown.shared
        let line = !c.running ? "" : FocusSession.shared.active
            ? "Focusing: \(c.label ?? "this") · \(c.displayText) left"
            : c.isStopwatch ? "Stopwatch · \(c.displayText)" : "\(c.label.map { "\($0) · " } ?? "Timer · ")\(c.displayText) left"
        if line != now { now = line }
        DispatchQueue.global(qos: .userInitiated).async {
            let list = CodeChats.list()
            DispatchQueue.main.async {
                if list != self.chats { self.chats = list }
                self.loaded = true
            }
        }
    }
}

struct CodeChatsView: View {
    @ObservedObject var model: CodeChatsModel
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @State private var showAllIdle = false

    private func color(_ s: CodeChat.State) -> Color {
        switch s {
        case .working: return .green
        case .waiting: return Color(nsColor: CompanionDot.attentionColor)
        case .idle: return .secondary.opacity(0.5)
        }
    }
    private func heading(_ s: CodeChat.State) -> String {
        switch s {
        case .working: return "Working"
        case .waiting: return "Waiting for you"
        case .idle: return "Idle"
        }
    }
    private func ago(_ d: Date) -> String {
        let s = Int(-d.timeIntervalSinceNow)
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60) min ago" }
        return "\(s / 3600) h ago"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Your Claude Code chats").font(.system(size: 13 * scale, weight: .semibold))
                Spacer()
                let w = model.chats.filter { $0.state == .working }.count
                let n = model.chats.filter { $0.state == .waiting }.count
                Text("\(w) working · \(n) waiting").font(.system(size: 10.5 * scale)).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 8)
            Divider()
            if model.loaded && model.chats.isEmpty {
                Text("No Claude Code chats in the last day.").font(.system(size: 13 * scale)).foregroundStyle(.secondary).padding(14)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach([CodeChat.State.working, .waiting, .idle], id: \.rawValue) { state in
                        let all = model.chats.filter { $0.state == state }
                        let rows = state == .idle && !showAllIdle ? Array(all.prefix(6)) : all
                        if !all.isEmpty {
                            Text(heading(state).uppercased())
                                .font(.system(size: 10 * scale, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
                            ForEach(rows) { chat in
                                HStack(alignment: .top, spacing: 9) {
                                    Circle().fill(color(chat.state)).frame(width: 8 * scale, height: 8 * scale).padding(.top, 5 * scale)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text(chat.title).font(.system(size: 13 * scale, weight: .medium)).lineLimit(1)
                                            Spacer(minLength: 6)
                                            Text(ago(chat.updated)).font(.system(size: 10.5 * scale)).foregroundStyle(.secondary)
                                        }
                                        if !chat.project.isEmpty {
                                            Text(chat.project).font(.system(size: 10.5 * scale)).foregroundStyle(.secondary)
                                        }
                                        if !chat.lastLine.isEmpty {
                                            Text(chat.lastLine).font(.system(size: 12 * scale)).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }
                                }
                                .padding(.horizontal, 14).padding(.vertical, 6)
                                .contentShape(Rectangle())
                                .onTapGesture { chat.open() }
                                .help("Open this chat in the Claude app")
                                .contextMenu {
                                    Button("Open in the Claude app") { chat.open() }
                                    Button("Copy resume command") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString("claude --resume \(chat.id)", forType: .string)
                                    }
                                }
                            }
                            if state == .idle, all.count > 6 {
                                Button(showAllIdle ? "Show fewer" : "Show \(all.count - 6) more") { showAllIdle.toggle() }
                                    .buttonStyle(.link).font(.system(size: 10.5 * scale)).padding(.horizontal, 31).padding(.vertical, 4)
                            }
                        }
                    }
                }
                .padding(.bottom, 10)
            }
        }
    }
}

/// The Status tab: a running timer or focus session, then the chats.
struct StatusView: View {
    @ObservedObject var model: CodeChatsModel
    @AppStorage(Ask.textScaleKey) private var scale = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.now.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "timer").foregroundStyle(.orange)
                    Text(model.now).font(.system(size: 13 * scale, weight: .medium)).monospacedDigit()
                }
                .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 8)
                Divider()
            }
            CodeChatsView(model: model)
        }
        .preferredColorScheme(.dark)
    }
}

/// "What's going on": the Status tab of Point's window.
final class CodeChatsController {
    static let shared = CodeChatsController()
    let model = CodeChatsModel()
    var isOpen: Bool { StickyNoteController.shared.isVisible && StickyNoteController.shared.tab == .status }

    func show() { StickyNoteController.shared.show(.status) }
    func close() { if isOpen { StickyNoteController.shared.hide() } }
    func toggle() { isOpen ? close() : show() }
}
