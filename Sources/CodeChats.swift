// "What's going on?": your Claude Code chats from the last day, on a sheet of Point's window, and
// which are working, which are waiting for you, and which are idle. Read from the chat files Claude Code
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

    /// The chat files `list` would read, by when each was last written. Only the folders are
    /// read, so it is cheap: it tells whether anything moved since the last `list`.
    static func files(hours: Double = 24, now: Date = Date()) -> [String: Date] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [:] }
        var out: [String: Date] = [:]
        for dir in dirs where !dir.lastPathComponent.hasSuffix("point-ask") {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                if let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   now.timeIntervalSince(m) < hours * 3600 { out[f.path] = m }
            }
        }
        return out
    }

    /// The first moment after `now` that a chat written at one of these times may change state
    /// with no new line: 20 seconds (working to waiting), 10 minutes (silent mid-turn to idle)
    /// and an hour (waiting to idle) after its last write. See `parse`.
    static func nextTurn(_ files: [String: Date], after now: Date) -> Date {
        files.values.flatMap { m in [20.0, 600, 3600].map { m.addingTimeInterval($0) } }
            .filter { $0 > now }.min() ?? .distantFuture
    }

    /// The project of the chat that last wrote something, if that was within `seconds`.
    static func recentProject(within seconds: Double = 120, now: Date = Date()) -> String? {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
        var fresh: [(file: URL, modified: Date)] = []
        for dir in dirs where !dir.lastPathComponent.hasSuffix("point-ask") {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                if let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   now.timeIntervalSince(m) < seconds { fresh.append((f, m)) }
            }
        }
        for (f, m) in fresh.sorted(by: { $0.modified > $1.modified }) {
            if let chat = read(f, modified: m, now: now), !chat.project.isEmpty { return chat.project }
        }
        return nil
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

    /// The last thing a chat said, as one plain line: no table bars or rules, no markdown marks.
    static func oneLine(_ s: String) -> String {
        let flat = s.replacingOccurrences(of: #"\|+|-{3,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`#>]+"#, with: "", options: .regularExpression)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return flat.count > 140 ? String(flat.prefix(139)) + "…" : flat
    }
}

// ─── The window ──────────────────────────────────────────────────────────────

final class CodeChatsModel: ObservableObject {
    @Published var chats: [CodeChat] = []
    @Published var loaded = false
    private var timer: Timer?

    func start() {
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.reload() }
    }
    func stop() { timer?.invalidate(); timer = nil }

    private func reload() {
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
    @ObservedObject private var look = HubLook.shared

    private func color(_ s: CodeChat.State) -> Color {
        switch s {
        case .working: return .green
        case .waiting: return look.accent      // the one that needs you: the colour that stands out on any tint
        case .idle: return look.faint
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
        if s < 3600 { return "\(s / 60) min" }
        return "\(s / 3600) h"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.loaded && model.chats.isEmpty {
                Text("No Claude Code chats in the last day.").font(.system(size: 13 * scale)).foregroundStyle(look.soft)
                    .padding(.horizontal, HubLook.margin).padding(.top, 6)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // What needs you first, then what's running, then the rest.
                    let order: [CodeChat.State] = [.waiting, .working, .idle]
                    let top = order.first { s in model.chats.contains { $0.state == s } }
                    ForEach(order, id: \.rawValue) { state in
                        let all = model.chats.filter { $0.state == state }
                        let rows = state == .idle && !showAllIdle ? Array(all.prefix(6)) : all
                        if !all.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(heading(state).uppercased()).kerning(1.0).foregroundStyle(look.head)
                                Text("\(all.count)").foregroundStyle(look.soft)
                            }
                            .font(.system(size: 11.5 * scale, weight: .bold))
                            .padding(.horizontal, HubLook.margin).padding(.top, state == top ? 4 : 14).padding(.bottom, 4)
                            ForEach(rows) { chat in
                                HStack(alignment: .top, spacing: 9) {
                                    Circle().fill(color(chat.state)).frame(width: 8 * scale, height: 8 * scale).padding(.top, 5 * scale)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(alignment: .firstTextBaseline) {
                                            Text(chat.title).font(.system(size: 13 * scale, weight: .medium)).lineLimit(1)
                                            Spacer(minLength: 8)
                                            Text([chat.project, ago(chat.updated)].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
                                                .font(.system(size: 10.5 * scale)).foregroundStyle(look.soft).lineLimit(1).layoutPriority(1)
                                        }
                                        if chat.state != .idle, !chat.lastLine.isEmpty {
                                            Text(chat.lastLine).font(.system(size: 11 * scale)).foregroundStyle(look.soft).lineLimit(1)
                                        }
                                    }
                                }
                                .padding(.horizontal, HubLook.margin).padding(.vertical, 6)
                                // A new row when the state changes: kept as the same row, a chat
                                // that went idle went on showing its dot and its last line.
                                .id("\(chat.id)-\(chat.state.rawValue)")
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
                                    .buttonStyle(.plain).font(.system(size: 10.5 * scale, weight: .medium)).foregroundStyle(look.soft)
                                    .padding(.leading, HubLook.margin + 8 * scale + 9).padding(.vertical, 4)
                            }
                        }
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .foregroundStyle(look.ink)
    }
}

/// The chats sheet: the chats and nothing else. Today's time and a running timer are on the
/// strip above the sheet and on Today.
struct StatusView: View {
    @ObservedObject var model: CodeChatsModel

    var body: some View {
        CodeChatsView(model: model)
            .fontDesign(HubLook.shared.design)
            .preferredColorScheme(.dark)
    }
}

/// "What's going on": the chats sheet of Point's window.
final class CodeChatsController {
    static let shared = CodeChatsController()
    let model = CodeChatsModel()
    var isOpen: Bool { StickyNoteController.shared.isVisible && StickyNoteController.shared.tab == .status }

    func show() { StickyNoteController.shared.show(.status) }
    func close() { if isOpen { StickyNoteController.shared.hide() } }
}
