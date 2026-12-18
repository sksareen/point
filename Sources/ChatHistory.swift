// Earlier conversations, to read and carry on. With "keep chats" on, each one is a Claude Code
// chat file on this Mac (see Ask.savedChats); Point reads the questions and answers back out of
// them. With it off, nothing outlives the window and there is nothing to list.

import SwiftUI

enum ChatHistory {
    struct Chat: Identifiable {
        let id: String                 // the Claude Code chat id, to resume it
        let when: Date
        let turns: [(question: String, answer: String)]
        var title: String { turns.first?.question ?? "" }
        var last: String { turns.last?.answer ?? "" }
    }

    static var on: Bool { Ask.keepChats }

    /// Newest first. Reads files; keep it off the main thread.
    static func all(limit: Int = 60) -> [Chat] {
        guard on else { return [] }
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Ask.savedChats, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated = files.filter { $0.pathExtension == "jsonl" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        var out: [Chat] = []
        for (url, when) in dated where out.count < limit {
            let turns = read(url)
            if !turns.isEmpty { out.append(Chat(id: url.deletingPathExtension().lastPathComponent, when: when, turns: turns)) }
        }
        return out
    }

    private static func read(_ url: URL) -> [(question: String, answer: String)] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [(question: String, answer: String)] = []
        for line in text.split(separator: "\n") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = o["type"] as? String, o["isSidechain"] as? Bool != true,
                  let message = o["message"] as? [String: Any] else { continue }
            let content: String
            if let s = message["content"] as? String {
                content = s
            } else {
                content = (message["content"] as? [[String: Any]] ?? [])
                    .compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            }
            if type == "user" {
                if let q = question(in: content) { out.append((q, "")) }
            } else if type == "assistant", !content.isEmpty, !out.isEmpty {
                let so = out[out.count - 1].answer
                out[out.count - 1].answer = so.isEmpty ? content : so + "\n\n" + content
            }
        }
        return out.map { ($0.question, clean($0.answer)) }.filter { !$0.1.isEmpty }
    }

    /// The user's own words out of the prompt Point wrote around them (see Ask.prompt).
    static func question(in prompt: String) -> String? {
        var tail: Substring
        if let r = prompt.range(of: "Follow-up question (dictated, so a word may be misheard): ", options: .backwards) {
            tail = prompt[r.upperBound...]
        } else if let r = prompt.range(of: "\nQuestion: ", options: .backwards) {
            tail = prompt[r.upperBound...]
        } else { return nil }
        if let cut = tail.range(of: "\nCurrently selected text:") { tail = tail[..<cut.lowerBound] }
        let q = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? nil : q
    }

    /// Without the lines Point acts on (⟦todo …⟧ and the like).
    private static func clean(_ answer: String) -> String {
        answer.replacingOccurrences(of: #"⟦[^⟧]*⟧"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What you've done to your chats in Point's list: pinned, archived, renamed. Kept by Point; the
/// Claude app's own sidebar is left as it is.
enum ChatMarks {
    private static let pinKey = "chatPinned", archiveKey = "chatArchived", titleKey = "chatTitles"
    private static var d: UserDefaults { .standard }
    static var pinned: Set<String> { Set(d.stringArray(forKey: pinKey) ?? []) }
    static var archived: Set<String> { Set(d.stringArray(forKey: archiveKey) ?? []) }
    static var titles: [String: String] { d.dictionary(forKey: titleKey) as? [String: String] ?? [:] }
    static func setPinned(_ id: String, _ on: Bool) { toggle(pinKey, id, on) }
    static func setArchived(_ id: String, _ on: Bool) { toggle(archiveKey, id, on); if on { setPinned(id, false) } }
    static func rename(_ id: String, _ title: String) {
        var t = titles
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        t[id] = clean.isEmpty ? nil : clean
        d.set(t, forKey: titleKey)
    }
    private static func toggle(_ key: String, _ id: String, _ on: Bool) {
        var all = Set(d.stringArray(forKey: key) ?? [])
        if on { all.insert(id) } else { all.remove(id) }
        d.set(Array(all), forKey: key)
    }
    static let focusSearch = Notification.Name("PointChatListFocusSearch")
}

/// The list in the conversation sheet when no conversation is going, modeled on T3 Code and the
/// Claude app: search, a project filter, Pinned, then Today / Yesterday / This week / Earlier, and
/// an Archived bucket at the bottom. Point's own chats, your Claude Code chats from the terminal
/// and the Claude app, and (read only) other agents' chats, all from this Mac. Hover a row for pin
/// and archive; right-click for the rest. ↑ ↓ and Return from the search box.
struct ChatHistoryList: View {
    fileprivate enum Item: Identifiable {
        case point(ChatHistory.Chat)
        case code(CodeSession)
        var id: String { switch self { case .point(let c): return "p" + c.id; case .code(let s): return s.source + s.id } }
        var rawTitle: String { switch self { case .point(let c): return c.title; case .code(let s): return s.title } }
        var when: Date { switch self { case .point(let c): return c.when; case .code(let s): return s.updated } }
        var project: String {
            switch self {
            case .point: return "Point"
            case .code(let s): return s.source == "claude-code" ? s.project : s.sourceName
            }
        }
        var detail: String {
            switch self {
            case .point: return "Point"
            case .code(let s):
                if s.source != "claude-code" { return "\(s.sourceName) · read only" }
                return s.projectThread ? "\(s.project) · project thread" : "\(s.project) · \(s.sourceName)"
            }
        }
    }

    @State private var items: [Item] = []
    @State private var held: Set<String> = []
    @State private var loaded = false
    @State private var query = ""
    @State private var project: String?        // nil: all projects
    @State private var showArchived = false
    @State private var selected: String?
    @State private var hovered: String?
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var marks = 0               // bumps when a pin, archive or name changes
    @FocusState private var searchFocused: Bool
    @FocusState private var renameFocused: Bool
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @ObservedObject private var look = HubLook.shared

    private struct Section: Identifiable { let id: String; let items: [Item] }

    var body: some View {
        let pad = StickyNoteController.cardPad(scale)
        let sections = self.sections
        let flat = sections.flatMap(\.items)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: HubLook.Space.s) {
                HStack(spacing: HubLook.Space.s) {
                    Image(systemName: "magnifyingglass").font(.system(size: HubLook.Size.secondary * scale))
                    TextField("", text: $query, prompt: Text("Search chats").foregroundStyle(look.soft))
                        .textFieldStyle(.plain).font(.system(size: HubLook.Size.button * scale))
                        .focused($searchFocused)
                        .onKeyPress(.downArrow) { move(1, in: flat); return .handled }
                        .onKeyPress(.upArrow) { move(-1, in: flat); return .handled }
                        .onSubmit { if let s = flat.first(where: { $0.id == selected }) ?? flat.first { open(s) } }
                }
                .foregroundStyle(look.soft)
                .padding(.horizontal, HubLook.Space.m).frame(minHeight: HubLook.field)
                .background(RoundedRectangle(cornerRadius: HubLook.Corner.medium).fill(look.fill))
                Menu {
                    Button("All projects") { project = nil }
                    Divider()
                    ForEach(projects, id: \.self) { p in Button(p) { project = p } }
                } label: {
                    Text(project ?? "All projects").font(.system(size: HubLook.Size.secondary * scale)).lineLimit(1)
                }
                .menuStyle(.borderlessButton).fixedSize().foregroundStyle(look.soft)
                .help("Show one project's chats")
                Button { AskController.shared.startFresh() } label: {
                    Image(systemName: "square.and.pencil").font(.system(size: HubLook.icon * scale))
                        .frame(width: HubLook.control, height: HubLook.control)
                }.buttonStyle(.hubCapsule).foregroundStyle(look.soft).help("New chat (⌘N)")
            }
            .padding(.horizontal, pad).padding(.top, HubLook.Space.s).padding(.bottom, HubLook.Space.xs)
            ScrollViewReader { scroller in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if loaded, flat.isEmpty {
                            Text(showArchived ? "Nothing archived." : query.isEmpty ? "No chats yet." : "No chats match.")
                                .font(.system(size: HubLook.Size.body * scale)).foregroundStyle(look.soft).padding(.top, HubLook.Space.s)
                        }
                        ForEach(sections) { sec in
                            HubLabel(sec.id, scale: scale)
                                .padding(.horizontal, HubLook.Space.s).padding(.top, HubLook.sectionGap).padding(.bottom, HubLook.Space.s)
                            ForEach(sec.items) { item in row(item).id(item.id) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, pad - HubLook.Space.s).padding(.bottom, HubLook.Space.s)
                }
                .onChange(of: selected) { _, id in if let id { withAnimation(.easeOut(duration: 0.12)) { scroller.scrollTo(id) } } }
            }
            Button { showArchived.toggle(); selected = nil } label: {
                HStack(spacing: HubLook.Space.s) {
                    Image(systemName: showArchived ? "chevron.left" : "archivebox").font(.system(size: HubLook.Size.secondary * scale))
                    Text(showArchived ? "Back to chats" : "Archived").font(.system(size: HubLook.Size.button * scale))
                    Spacer(minLength: 0)
                    if !showArchived { Text("\(archivedCount)").font(.system(size: HubLook.Size.secondary * scale)).monospacedDigit() }
                }
                .foregroundStyle(look.soft).contentShape(Rectangle())
            }
            .buttonStyle(.hubCapsule)
            .padding(.horizontal, pad).padding(.vertical, HubLook.Space.s)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, pad - HubLook.Space.s) }
        }
        .onAppear { load(); searchFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: ChatMarks.focusSearch)) { _ in searchFocused = true }
    }

    // ─── What shows ─────────────────────────────────────────────────────────

    private var projects: [String] {
        var seen: [String] = []
        for i in items where !seen.contains(i.project) { seen.append(i.project) }
        return seen
    }

    private var archivedCount: Int {
        _ = marks
        let a = ChatMarks.archived
        return items.filter { a.contains($0.id) }.count
    }

    private func title(_ item: Item) -> String {
        _ = marks
        return (ChatMarks.titles[item.id] ?? item.rawTitle).replacingOccurrences(of: "\n", with: " ")
    }

    private var sections: [Section] {
        _ = marks
        let pinned = ChatMarks.pinned, archived = ChatMarks.archived
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = items.filter { item in
            archived.contains(item.id) == showArchived
                && (project == nil || item.project == project)
                && (q.isEmpty || title(item).lowercased().contains(q) || item.project.lowercased().contains(q))
        }
        if showArchived { return shown.isEmpty ? [] : [Section(id: "Archived", items: shown)] }
        let cal = Calendar.current
        let now = Date()
        var out: [Section] = []
        let pins = shown.filter { pinned.contains($0.id) }
        if !pins.isEmpty { out.append(Section(id: "Pinned", items: pins)) }
        var buckets: [(String, [Item])] = [("Today", []), ("Yesterday", []), ("This week", []), ("Earlier", [])]
        for item in shown where !pinned.contains(item.id) {
            let i = cal.isDateInToday(item.when) ? 0 : cal.isDateInYesterday(item.when) ? 1
                : now.timeIntervalSince(item.when) < 7 * 86400 ? 2 : 3
            buckets[i].1.append(item)
        }
        out += buckets.filter { !$0.1.isEmpty }.map { Section(id: $0.0, items: $0.1) }
        return out
    }

    private func move(_ by: Int, in flat: [Item]) {
        guard !flat.isEmpty else { return }
        let at = flat.firstIndex { $0.id == selected } ?? (by > 0 ? -1 : flat.count)
        selected = flat[max(0, min(flat.count - 1, at + by))].id
    }

    // ─── A row ─────────────────────────────────────────────────────────────

    private func row(_ item: Item) -> some View {
        let isPinned: Bool = { _ = marks; return ChatMarks.pinned.contains(item.id) }()
        let isArchived: Bool = { _ = marks; return ChatMarks.archived.contains(item.id) }()
        let lit = selected == item.id || hovered == item.id
        return HStack(alignment: .center, spacing: HubLook.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                if renaming == item.id {
                    TextField("", text: $renameText).textFieldStyle(.plain).font(.system(size: HubLook.Size.body * scale))
                        .focused($renameFocused)
                        .onSubmit { ChatMarks.rename(item.id, renameText); renaming = nil; marks += 1 }
                        .onExitCommand { renaming = nil }
                } else {
                    Text(title(item)).font(.system(size: HubLook.Size.body * scale)).lineLimit(1)
                }
                HStack(spacing: HubLook.Space.xs) {
                    Text(item.detail).lineLimit(1)
                    if case .code(let s) = item, held.contains(s.id) { Text("· open in Claude").lineLimit(1) }
                }
                .font(.system(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
            }
            Spacer(minLength: 0)
            if hovered == item.id, renaming != item.id {
                Button { ChatMarks.setPinned(item.id, !isPinned); marks += 1 } label: {
                    Image(systemName: isPinned ? "pin.slash" : "pin").font(.system(size: HubLook.icon * scale))
                        .frame(width: HubLook.control, height: HubLook.control)
                }.buttonStyle(.hubCapsule).help(isPinned ? "Unpin" : "Pin")
                Button { ChatMarks.setArchived(item.id, !isArchived); marks += 1 } label: {
                    Image(systemName: isArchived ? "tray.and.arrow.up" : "archivebox").font(.system(size: HubLook.icon * scale))
                        .frame(width: HubLook.control, height: HubLook.control)
                }.buttonStyle(.hubCapsule).help(isArchived ? "Unarchive" : "Archive")
            } else {
                Text(Self.ago(item.when)).font(.system(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft).fixedSize()
            }
        }
        .foregroundStyle(look.ink)
        .padding(.horizontal, HubLook.Space.s).padding(.vertical, HubLook.rowPad)
        .background(RoundedRectangle(cornerRadius: HubLook.Corner.medium).fill(lit ? look.fill.opacity(selected == item.id ? 1 : 0.5) : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .onTapGesture { if renaming != item.id { open(item) } }
        .contextMenu {
            Button("Open") { open(item) }
            Button("Rename") { renameText = title(item); renaming = item.id; renameFocused = true }
            Button(isPinned ? "Unpin" : "Pin") { ChatMarks.setPinned(item.id, !isPinned); marks += 1 }
            Button(isArchived ? "Unarchive" : "Archive") { ChatMarks.setArchived(item.id, !isArchived); marks += 1 }
            if case .code(let s) = item, s.source == "claude-code" {
                Button("Open in Claude") { s.openInClaude() }
            }
            if ChatMarks.titles[item.id] != nil { Button("Use original name") { ChatMarks.rename(item.id, ""); marks += 1 } }
            Divider()
            if case .point(let c) = item {
                Button("Delete", role: .destructive) { delete(c) }
            }
        }
    }

    // ─── Doing ─────────────────────────────────────────────────────────────

    private func load() {
        DispatchQueue.global(qos: .userInitiated).async {
            let mine = ChatHistory.all(limit: 200)
            let code = CodeSessions.available ? CodeSessions.list(limit: 300) : []
            let holding = CodeSessions.held()
            let all = (mine.map { Item.point($0) } + code.map { Item.code($0) }).sorted { $0.when > $1.when }
            DispatchQueue.main.async { items = all; held = holding; loaded = true }
        }
    }

    private func open(_ item: Item) {
        switch item {
        case .point(let c): AskController.shared.reopen(c)
        case .code(let s):
            var s = s
            if let t = ChatMarks.titles[item.id] { s.title = t }
            AskController.shared.openCode(s)
        }
    }

    /// Point's own chat, gone for good: its Claude Code file and what it saved beside it.
    private func delete(_ c: ChatHistory.Chat) {
        let fm = FileManager.default
        try? fm.removeItem(at: Ask.savedChats.appendingPathComponent("\(c.id).jsonl"))
        try? fm.removeItem(at: Ask.savedChats.appendingPathComponent(c.id, isDirectory: true))
        items.removeAll { $0.id == "p" + c.id }
    }

    /// Codex-style: how long ago, in one short word.
    static func ago(_ d: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(d))
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86400 { return "\(Int(s / 3600))h" }
        if s < 7 * 86400 { return "\(Int(s / 86400))d" }
        return "\(Int(s / (7 * 86400)))w"
    }
}
