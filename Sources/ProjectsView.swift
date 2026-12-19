// The Projects tab: what you and your agents are working on, as Finder-style columns
// (Projects > Threads > Thread detail), a dot on each
// chat (red stopped, yellow working, green ready for your review), and a click that jumps to it.
//
// The work of grouping and judging is attic's (`attic work --json`, see attic's work.rs): it reads
// the chat files, the Claude app's records of its chats, and flags Shakti leaves for it. This tab
// only shows that, refreshes it while it is on screen, and opens the chat: the Claude app's own
// link for its chats, the terminal app for a terminal chat.

import Cocoa
import SwiftUI

struct WorkBoard: Decodable {
    struct Counts: Decodable { var stopped = 0, working = 0, review = 0, done = 0 }
    struct Item: Decodable, Identifiable, Equatable {
        let id: String
        let title: String
        var status: String
        let detail: String
        let age_seconds: Int
        let place: String
        let folder: String?
        let open_url: String?
        let flag: String?
    }
    struct Project: Decodable, Identifiable {
        let name: String
        var counts: Counts
        var items: [Item]
        var id: String { name }
    }
    let now_on: String?
    let counts: Counts
    var projects: [Project]
}

final class ProjectsModel: ObservableObject {
    static let shared = ProjectsModel()
    @Published var board: WorkBoard?
    @Published var problem: String?
    @Published var openDone: Set<String> = []
    /// Projects whose green (for review) rows are shown; folded by default.
    @Published var openReview: Set<String> = []
    @Published var opening: String?
    /// Chats marked done here: id -> when. attic has no "done" for a chat that is still working or
    /// waiting (`work seen` only clears review), so Point remembers it; new activity after the mark
    /// brings the chat back.
    private var doneAt: [String: Double] = UserDefaults.standard.dictionary(forKey: "projectsDoneAt") as? [String: Double] ?? [:]
    private var timer: Timer?
    private var busy = false

    /// attic's command line, where its installers put it.
    static var attic: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.cargo/bin/attic", "\(home)/.local/bin/attic", "/opt/homebrew/bin/attic", "/usr/local/bin/attic"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// While the tab is on screen: now, then every 15 seconds.
    func start() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.refresh() }
    }
    func stop() { timer?.invalidate(); timer = nil }

    func refresh() {
        guard !busy else { return }
        guard let bin = Self.attic else {
            problem = "Projects reads attic, which isn't on this Mac. Install it, then run `attic sync`."
            return
        }
        busy = true
        DispatchQueue.global(qos: .utility).async {
            // Point's own spoken-answer chats are not work.
            let out = Self.run(bin, ["work", "--json", "--hide", "point-ask"])
            let decoded = out.flatMap { try? JSONDecoder().decode(WorkBoard.self, from: $0) }
            DispatchQueue.main.async {
                self.busy = false
                if let decoded {
                    self.board = self.applyDone(decoded)
                    self.problem = nil
                } else if self.board == nil {
                    self.problem = "attic didn't answer `attic work`. It may be an older attic: build it from its work-board branch."
                }
            }
        }
    }

    /// Jump to the chat, and tell attic you've looked so a finished one stops asking for review.
    func open(_ item: WorkBoard.Item) {
        opening = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if self.opening == item.id { self.opening = nil } }
        if let bin = Self.attic {
            DispatchQueue.global(qos: .utility).async {
                _ = Self.run(bin, ["work", "seen", item.id])
                DispatchQueue.main.async { self.refresh() }
            }
        }
        if let link = item.open_url, let url = URL(string: link) {
            NSWorkspace.shared.open(url)
            return
        }
        switch item.place {
        case "Terminal": Self.bringTerminal(folder: item.folder)
        case "Codex": Self.activate(["com.openai.codex"])
        case "Cursor": Self.activate(["com.todesktop.230313mzl4w4u92"])
        default: break
        }
    }

    func move(_ item: WorkBoard.Item, to project: String) {
        guard let bin = Self.attic else { return }
        DispatchQueue.global(qos: .utility).async {
            _ = Self.run(bin, ["work", "move", item.id, project])
            DispatchQueue.main.async { self.refresh() }
        }
    }

    /// "Mark done": remember it here, tell attic you've looked, and move the row to Done now.
    func markDone(_ item: WorkBoard.Item) {
        doneAt[item.id] = Date().timeIntervalSince1970
        UserDefaults.standard.set(doneAt, forKey: "projectsDoneAt")
        if let b = board { board = applyDone(b) }
        markLooked(item)
    }

    private func applyDone(_ b: WorkBoard) -> WorkBoard {
        var b = b
        let now = Date().timeIntervalSince1970
        for pi in b.projects.indices {
            for ii in b.projects[pi].items.indices {
                let it = b.projects[pi].items[ii]
                if it.status != "done", let at = doneAt[it.id], now - Double(it.age_seconds) <= at + 1 { b.projects[pi].items[ii].status = "done" }
            }
            let items = b.projects[pi].items
            var c = WorkBoard.Counts()
            c.working = items.filter { $0.status == "working" }.count
            c.stopped = items.filter { $0.status == "stopped" }.count
            c.review = items.filter { $0.status == "review" }.count
            c.done = items.filter { $0.status == "done" }.count
            b.projects[pi].counts = c
        }
        return b
    }

    func markLooked(_ item: WorkBoard.Item) {
        guard let bin = Self.attic else { return }
        DispatchQueue.global(qos: .utility).async {
            _ = Self.run(bin, ["work", "seen", item.id])
            DispatchQueue.main.async { self.refresh() }
        }
    }

    // ─── Terminal chats ──────────────────────────────────────────────────────

    private static let terminals = ["com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.apple.Terminal"]

    /// The terminal app that has the chat's folder in a window title, else the first one running.
    static func bringTerminal(folder: String?) {
        let running = NSWorkspace.shared.runningApplications.filter { terminals.contains($0.bundleIdentifier ?? "") }
        guard !running.isEmpty else { return }
        let name = folder.map { ($0 as NSString).lastPathComponent } ?? ""
        if !name.isEmpty, AXIsProcessTrusted() {
            for app in running {
                let ax = AXUIElementCreateApplication(app.processIdentifier)
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &value) == .success,
                      let windows = value as? [AXUIElement] else { continue }
                for w in windows {
                    var t: CFTypeRef?
                    AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
                    if let title = t as? String, title.contains(name) {
                        AXUIElementPerformAction(w, kAXRaiseAction as CFString)
                        app.activate()
                        return
                    }
                }
            }
        }
        running.first?.activate()
    }

    static func activate(_ ids: [String]) {
        if let app = NSWorkspace.shared.runningApplications.first(where: { ids.contains($0.bundleIdentifier ?? "") }) {
            app.activate()
        } else if let id = ids.first, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    static func run(_ bin: String, _ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }
}

// ─── The tab: Finder-style columns ───────────────────────────────────────────
//
// Projects > Threads > Thread detail, left to right. Each column folds into a 44-wide rail with
// the arrow in its header; picking a thread tucks the Projects column so the right side gets the
// room. The hub is about 600 wide, so only two columns are open at once: opening a third tucks
// the leftmost. Keys: Left and Right move between columns, Up and Down move within one, Space
// folds the current column.

enum PCol: Int, CaseIterable { case projects, threads, detail }

struct ProjectsView: View {
    @ObservedObject private var model = ProjectsModel.shared
    @ObservedObject private var look = HubLook.shared
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @State private var selProject: String?
    @State private var selThread: String?
    @State private var tucked: Set<PCol> = []
    @State private var cur: PCol = .projects
    @State private var showDone = false
    /// 0 all, 1 live (working + needs you), 2 needs you only. Remembered.
    @AppStorage("projectsThreadFilter") private var threadFilter = 0
    @State private var width: CGFloat = 600
    @FocusState private var focused: Bool
    private func size(_ s: CGFloat) -> CGFloat { s * CGFloat(scale) }

    static let red = Color(red: 1.0, green: 0.42, blue: 0.42)
    static let yellow = Color(red: 1.0, green: 0.74, blue: 0.22)    // amber: working
    static let green = Color(red: 0.37, green: 0.83, blue: 0.55)
    static func color(_ status: String) -> Color {
        switch status {
        case "stopped": return red
        case "working": return yellow
        case "review": return green
        default: return .clear
        }
    }

    private static let railWidth: CGFloat = 44
    private var capacity: Int { width < 760 ? 2 : 3 }

    // What exists, and what is open.
    private var project: WorkBoard.Project? { model.board?.projects.first { $0.name == selProject } }
    private var thread: WorkBoard.Item? { project?.items.first { $0.id == selThread } }
    private var present: [PCol] { [.projects] + (project != nil ? [.threads] : []) + (thread != nil ? [.detail] : []) }
    private func open(_ c: PCol) -> Bool { present.contains(c) && !tucked.contains(c) }

    var body: some View {
        VStack(spacing: 0) {
            crumbs
            Rectangle().fill(look.line).frame(height: 0.5)
            if let b = model.board {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(present, id: \.rawValue) { c in
                            column(c, board: b)
                            if c != present.last { Rectangle().fill(look.line).frame(width: 0.5) }
                        }
                        if present.count == 1 { Spacer(minLength: 0) }
                    }
                    .onAppear { width = geo.size.width }
                    .onChange(of: geo.size.width) { _, w in width = w; settle(keep: nil) }
                }
            } else {
                Text(model.problem ?? "Looking…").font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.soft)
                    .padding(HubLook.Space.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .fontDesign(look.design)
        .foregroundStyle(look.ink)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { go(-1); return .handled }
        .onKeyPress(.rightArrow) { go(1); return .handled }
        .onKeyPress(.upArrow) { step(-1); return .handled }
        .onKeyPress(.downArrow) { step(1); return .handled }
        .onKeyPress(.space) { fold(cur); return .handled }
        .onAppear { model.start(); focused = true }
        .onDisappear { model.stop() }
        .onChange(of: model.board?.projects.count) { _, _ in pickFirst() }
        .task { try? await Task.sleep(nanoseconds: 600_000_000); pickFirst() }
    }

    // ─── Header: the breadcrumb ──────────────────────────────────────────────

    private var crumbs: some View {
        HStack(spacing: HubLook.Space.s) {
            crumb("Projects", on: selProject == nil || cur == .projects) { selThread = nil; selProject = nil; tucked = []; cur = .projects; focused = true }
            if let p = project {
                chevron
                crumb(p.name, on: thread == nil) { selThread = nil; tucked.remove(.threads); tucked.remove(.projects); cur = .threads; settle(keep: .threads); focused = true }
            }
            if let t = thread {
                chevron
                crumb(t.title, on: true) { tucked.remove(.detail); cur = .detail; settle(keep: .detail); focused = true }
            }
            Spacer(minLength: 0)
            if let c = model.board?.counts {
                HStack(spacing: HubLook.Space.s) {
                    dotCount(Self.yellow, c.working); dotCount(Self.red, c.stopped); dotCount(Self.green, c.review)
                }
            }
        }
        .padding(.horizontal, HubLook.Space.l).padding(.vertical, HubLook.Space.s)
        .frame(height: 36)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(look.faint)
    }

    private func crumb(_ text: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(text).font(.hub(size: size(HubLook.Size.secondary), weight: on ? HubLook.Weight.control : .regular)).lineLimit(1)
                .foregroundStyle(on ? look.ink : look.soft)
        }
        .buttonStyle(.plain)
    }

    private func dotCount(_ c: Color, _ n: Int) -> some View {
        HStack(spacing: 3) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text("\(n)").font(.hub(size: size(HubLook.Size.label), weight: HubLook.Weight.control)).foregroundStyle(look.soft)
        }
        .opacity(n == 0 ? 0.45 : 1)
    }

    // ─── Columns ─────────────────────────────────────────────────────────────

    @ViewBuilder
    private func column(_ c: PCol, board b: WorkBoard) -> some View {
        if open(c) {
            let body = VStack(alignment: .leading, spacing: 0) {
                columnHeader(c)
                switch c {
                case .projects: projectList(b)
                case .threads: if let p = project { threadList(p) }
                case .detail: if let t = thread { ThreadDetail(item: t, scale: scale, model: model).id(t.id) }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { cur = c; focused = true }
            switch c {
            case .projects: body.frame(width: present.count == 1 ? nil : 196).frame(maxWidth: present.count == 1 ? .infinity : 196)
            case .threads: body.frame(minWidth: 220, maxWidth: open(.detail) ? 260 : .infinity)
            case .detail: body.frame(maxWidth: .infinity)
            }
        } else {
            rail(c)
        }
    }

    private func columnTitle(_ c: PCol) -> String {
        switch c {
        case .projects: return "Projects"
        case .threads: return project?.name ?? "Threads"
        case .detail: return "Thread"
        }
    }

    private func columnHeader(_ c: PCol) -> some View {
        HStack(spacing: HubLook.Space.s) {
            Text(columnTitle(c)).font(.hubTitle(size: size(HubLook.Size.title - 2))).lineLimit(1)
            Spacer(minLength: 0)
            if c == .threads { filterToggle }
            if cur == c { Circle().fill(look.accent).frame(width: 5, height: 5) }
            Button { fold(c) } label: {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)).foregroundStyle(look.soft)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.hubCapsule)
            .help("Fold this column (Space)")
        }
        .padding(.leading, HubLook.Space.l).padding(.trailing, HubLook.Space.s).padding(.top, HubLook.Space.m).padding(.bottom, HubLook.Space.s)
    }

    private var filterToggle: some View {
        let opts: [(String, String)] = [("line.3.horizontal", "Show everything"),
                                        ("bolt.fill", "Hide idle: only working and needs you"),
                                        ("exclamationmark.circle.fill", "Only what needs you")]
        return HStack(spacing: 1) {
            ForEach(opts.indices, id: \.self) { i in
                Button { threadFilter = i } label: {
                    Image(systemName: opts[i].0).font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(threadFilter == i ? look.ink : look.soft)
                        .frame(width: 20, height: 18)
                        .background(RoundedRectangle(cornerRadius: 5).fill(threadFilter == i ? look.lift : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(opts[i].1)
            }
        }
        .padding(1).background(RoundedRectangle(cornerRadius: 6).fill(look.fill))
    }

    private func rail(_ c: PCol) -> some View {
        Button { expand(c) } label: {
            VStack(spacing: HubLook.Space.m) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(look.soft)
                    .padding(.top, HubLook.Space.l)
                Text(railTitle(c)).font(.hubTitle(size: size(HubLook.Size.body))).lineLimit(1).fixedSize()
                    .rotationEffect(.degrees(-90)).frame(width: 22, height: min(160, CGFloat(railTitle(c).count) * 8 + 14))
                railMarks(c)
                Spacer(minLength: 0)
            }
            .frame(width: Self.railWidth).frame(maxHeight: .infinity)
            .background(look.fill.opacity(0.6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(columnTitle(c))")
    }

    private func railTitle(_ c: PCol) -> String { c == .detail ? (thread?.title ?? "Thread") : columnTitle(c) }

    @ViewBuilder
    private func railMarks(_ c: PCol) -> some View {
        switch c {
        case .projects:
            if let p = project {
                Text(Self.initials(p.name)).font(.hub(size: size(HubLook.Size.label), weight: HubLook.Weight.title)).foregroundStyle(look.ink)
                    .frame(width: 24, height: 24).background(Circle().fill(look.lift))
            }
        case .threads:
            if let p = project {
                VStack(spacing: HubLook.Space.s) {
                    railCount(Self.yellow, p.counts.working); railCount(Self.red, p.counts.stopped); railCount(Self.green, p.counts.review)
                }
            }
        case .detail:
            if let t = thread { Circle().fill(Self.color(t.status)).frame(width: 8, height: 8) }
        }
    }

    private func railCount(_ c: Color, _ n: Int) -> some View {
        VStack(spacing: 2) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text("\(n)").font(.hub(size: size(HubLook.Size.label))).foregroundStyle(look.soft)
        }
        .opacity(n == 0 ? 0.4 : 1)
    }

    static func initials(_ name: String) -> String {
        let parts = name.split(whereSeparator: { " -_".contains($0) })
        if parts.count > 1 { return parts.prefix(2).compactMap { $0.first.map { String($0).uppercased() } }.joined() }
        return String(name.prefix(2)).uppercased()
    }

    // ─── Projects ────────────────────────────────────────────────────────────

    private func projectList(_ b: WorkBoard) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(b.projects) { p in
                    let on = p.name == selProject
                    Button { choose(project: p.name) } label: {
                        HStack(spacing: HubLook.Space.s) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.hub(size: size(HubLook.Size.body), weight: on ? HubLook.Weight.control : .regular)).lineLimit(1)
                                Text(Self.summary(p.counts)).font(.hub(size: size(HubLook.Size.label))).foregroundStyle(look.soft).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            HStack(spacing: 3) {
                                if p.counts.stopped > 0 { Circle().fill(Self.red).frame(width: 7, height: 7) }
                                if p.counts.working > 0 { Circle().fill(Self.yellow).frame(width: 7, height: 7) }
                                if p.counts.review > 0 { Circle().fill(Self.green).frame(width: 7, height: 7) }
                            }
                        }
                        .padding(.horizontal, HubLook.Space.l).padding(.vertical, HubLook.Space.m)
                        .background(on ? look.fill : .clear)
                        .overlay(alignment: .leading) { if on { Rectangle().fill(look.accent).frame(width: 2, height: 16) } }
                        .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 0.5) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if b.projects.isEmpty {
                    Text("Nothing in the last two days.").font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.soft)
                        .padding(HubLook.Space.l).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    static func summary(_ c: WorkBoard.Counts) -> String {
        var parts: [String] = []
        if c.working > 0 { parts.append("\(c.working) working") }
        if c.stopped > 0 { parts.append("\(c.stopped) need you") }
        if c.review > 0 { parts.append("\(c.review) to review") }
        if parts.isEmpty { parts.append("all done") }
        return parts.joined(separator: " · ")
    }

    // ─── Threads: Working, Needs you, For review, then done folded ───────────

    private func threadList(_ p: WorkBoard.Project) -> some View {
        let working = p.items.filter { $0.status == "working" }
        let needs = p.items.filter { $0.status == "stopped" }
        let review = p.items.filter { $0.status == "review" }
        let done = p.items.filter { $0.status == "done" }
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if threadFilter < 2 { group("Working", Self.yellow, working, p) }
                group("Needs you", Self.red, needs, p)
                if threadFilter == 0 { group("For review", Self.green, review, p) }
                if threadFilter == 0, !done.isEmpty {
                    Button { showDone.toggle() } label: {
                        HStack(spacing: HubLook.Space.s) {
                            Image(systemName: showDone ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                            Text("\(done.count) done")
                            Spacer(minLength: 0)
                        }
                        .font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.soft)
                        .padding(.horizontal, HubLook.Space.l).padding(.vertical, HubLook.Space.m).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if showDone { ForEach(done) { threadRow($0, p).opacity(0.7) } }
                }
                if p.items.isEmpty {
                    Text("Nothing here.").font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.soft).padding(HubLook.Space.l)
                }
            }
        }
    }

    @ViewBuilder
    private func group(_ name: String, _ c: Color, _ items: [WorkBoard.Item], _ p: WorkBoard.Project) -> some View {
        if !items.isEmpty {
            HStack(spacing: HubLook.Space.s) {
                Circle().fill(c).frame(width: 7, height: 7)
                HubLabel(name, scale: scale)
                Text("\(items.count)").font(.hub(size: size(HubLook.Size.label))).foregroundStyle(look.soft)
            }
            .padding(.horizontal, HubLook.Space.l).padding(.top, HubLook.Space.m).padding(.bottom, HubLook.Space.xs)
            ForEach(items) { threadRow($0, p) }
        }
    }

    private func threadRow(_ i: WorkBoard.Item, _ p: WorkBoard.Project) -> some View {
        let on = i.id == selThread
        return Button { choose(thread: i.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: HubLook.Space.s) {
                    Text(i.title).font(.hub(size: size(HubLook.Size.body), weight: on ? HubLook.Weight.control : .regular)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(ChatHistoryList.ago(Date().addingTimeInterval(-Double(i.age_seconds))))
                        .font(.hub(size: size(HubLook.Size.label))).foregroundStyle(look.soft)
                }
                if !i.detail.isEmpty {
                    Text(i.detail).font(.hub(size: size(HubLook.Size.secondary))).lineLimit(1)
                        .foregroundStyle(i.status == "stopped" ? Self.red : look.soft)
                }
            }
            .padding(.horizontal, HubLook.Space.l).padding(.vertical, HubLook.Space.s + 2)
            .background(on ? look.fill : .clear)
            .overlay(alignment: .leading) { if on { Rectangle().fill(look.accent).frame(width: 2, height: 16) } }
            .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 0.5).padding(.leading, HubLook.Space.l) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Menu("Move to project") {
                ForEach((model.board?.projects.map(\.name) ?? []).filter { $0 != p.name }, id: \.self) { name in
                    Button(name) { model.move(i, to: name) }
                }
                if p.name != "Other" { Button("Other") { model.move(i, to: "Other") } }
            }
            Button("Mark as looked at") { model.markLooked(i) }
            if let f = i.folder { Button("Show folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: f) } }
        }
    }

    // ─── Moving between columns ──────────────────────────────────────────────

    private func pickFirst() {
        guard selProject == nil, let b = model.board else { return }
        selProject = (b.projects.first { $0.counts.stopped > 0 } ?? b.projects.first)?.name
    }

    private func choose(project name: String) {
        selProject = name; selThread = nil; showDone = false
        tucked.remove(.threads); tucked.remove(.detail)
        cur = .threads; focused = true
        settle(keep: .threads)
    }

    private func choose(thread id: String) {
        selThread = id
        tucked.remove(.detail)
        tucked.insert(.projects)          // the right side gets the room
        cur = .detail; focused = true
        settle(keep: .detail)
    }

    /// Fits the open columns to the room: while too many are open, tuck the leftmost (never `keep`).
    private func settle(keep: PCol?) {
        var openNow = present.filter { !tucked.contains($0) }
        while openNow.count > capacity, let first = openNow.first(where: { $0 != keep }) {
            tucked.insert(first); openNow.removeAll { $0 == first }
        }
    }

    private func fold(_ c: PCol) {
        guard present.contains(c) else { return }
        if tucked.contains(c) { expand(c); return }
        // Always leave one column open.
        guard present.filter({ !tucked.contains($0) }).count > 1 else { return }
        tucked.insert(c)
        if let next = present.first(where: { !tucked.contains($0) }) { cur = next }
    }

    private func expand(_ c: PCol) {
        tucked.remove(c); cur = c; focused = true
        // Not enough room: tuck the open column farthest from this one.
        var openNow = present.filter { !tucked.contains($0) }
        while openNow.count > capacity, let far = openNow.filter({ $0 != c }).max(by: { abs($0.rawValue - c.rawValue) < abs($1.rawValue - c.rawValue) }) {
            tucked.insert(far); openNow.removeAll { $0 == far }
        }
    }

    private func go(_ d: Int) {
        let list = present
        guard let i = list.firstIndex(of: cur) else { return }
        if d > 0, i == list.count - 1 {
            // Deeper: pick the first thing there is.
            if cur == .projects, let p = model.board?.projects.first(where: { $0.name == selProject }) ?? model.board?.projects.first {
                choose(project: p.name)
            } else if cur == .threads, let t = firstThread() { choose(thread: t.id) }
            return
        }
        let to = list[max(0, min(list.count - 1, i + d))]
        if tucked.contains(to) { expand(to) } else { cur = to }
    }

    private func firstThread() -> WorkBoard.Item? {
        guard let p = project else { return nil }
        for s in ["working", "stopped", "review"] { if let t = p.items.first(where: { $0.status == s }) { return t } }
        return nil
    }

    private func step(_ d: Int) {
        guard let b = model.board else { return }
        switch cur {
        case .projects:
            let names = b.projects.map(\.name)
            guard !names.isEmpty else { return }
            let i = (names.firstIndex(of: selProject ?? "") ?? (d > 0 ? -1 : names.count)) + d
            choose(project: names[max(0, min(names.count - 1, i))]); cur = .projects
        case .threads:
            guard let p = project else { return }
            let order = ["working", "stopped", "review"].flatMap { s in p.items.filter { $0.status == s } }
            guard !order.isEmpty else { return }
            let i = (order.firstIndex { $0.id == selThread } ?? (d > 0 ? -1 : order.count)) + d
            selThread = order[max(0, min(order.count - 1, i))].id
            tucked.remove(.detail); settle(keep: .threads); cur = .threads
        case .detail: break
        }
    }
}

// ─── Thread detail ───────────────────────────────────────────────────────────

/// One chat's detail: its record in the vault (for the latest words and the steps) and, when
/// Point may add to it, a way to reply. Loaded off the main thread.
final class ThreadDetailModel: ObservableObject {
    @Published var chat: CodeSessionChat?
    @Published var loaded = false
    init(_ item: WorkBoard.Item) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let s = CodeSessions.list(limit: 300).first { $0.id == item.id }
            DispatchQueue.main.async {
                if let s { self?.chat = CodeSessionChat(s) }
                self?.loaded = true
            }
        }
    }
}

struct ThreadDetail: View {
    let item: WorkBoard.Item
    let scale: Double
    let model: ProjectsModel
    @StateObject private var loader: ThreadDetailModel
    @ObservedObject private var look = HubLook.shared
    private func size(_ s: CGFloat) -> CGFloat { s * CGFloat(scale) }

    init(item: WorkBoard.Item, scale: Double, model: ProjectsModel) {
        self.item = item; self.scale = scale; self.model = model
        _loader = StateObject(wrappedValue: ThreadDetailModel(item))
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: HubLook.Space.l) {
                VStack(alignment: .leading, spacing: HubLook.Space.xs) {
                    HStack(spacing: HubLook.Space.s) {
                        Circle().fill(ProjectsView.color(item.status)).frame(width: 8, height: 8)
                        Text(stateLine).font(.hub(size: size(HubLook.Size.label), weight: HubLook.Weight.title)).foregroundStyle(look.soft)
                    }
                    Text(item.title).font(.hubTitle(size: size(HubLook.Size.title))).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                if let chat = loader.chat {
                    ThreadReply(chat: chat, scale: scale)
                } else {
                    replyStub(loader.loaded ? "Open in Claude to reply" : "Loading…")
                }
                if item.status == "stopped", !item.detail.isEmpty { askBlock }
                if let chat = loader.chat { ThreadLatest(chat: chat, scale: scale, fallback: item.status == "stopped" ? "" : item.detail) }
                else if item.status != "stopped", !item.detail.isEmpty { latest(item.detail) }
                buttons
            }
            .padding(.horizontal, HubLook.Space.l).padding(.vertical, HubLook.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var stateLine: String {
        let word: String
        switch item.status {
        case "stopped": word = "Needs you"
        case "working": word = "Working"
        case "review": word = "For review"
        default: word = "Done"
        }
        let ago = ChatHistoryList.ago(Date().addingTimeInterval(-Double(item.age_seconds)))
        return "\(word.uppercased()) · \(ago == "now" ? "now" : ago + " ago") · \(item.place)"
    }

    private func replyStub(_ text: String) -> some View {
        Text(text).font(.hub(size: size(HubLook.Size.body))).foregroundStyle(look.soft)
            .padding(.horizontal, HubLook.Space.m).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: HubLook.Corner.medium).fill(look.fill))
    }

    private var askBlock: some View {
        VStack(alignment: .leading, spacing: HubLook.Space.xs) {
            HStack(spacing: HubLook.Space.s) {
                Circle().fill(ProjectsView.red).frame(width: 6, height: 6)
                Text("NEEDS YOU").font(.hub(size: size(HubLook.Size.label), weight: HubLook.Weight.title)).kerning(0.6).foregroundStyle(ProjectsView.red)
            }
            Text(item.detail.replacingOccurrences(of: "Needs you: ", with: ""))
                .font(.hub(size: size(HubLook.Size.body))).fixedSize(horizontal: false, vertical: true)
        }
        .padding(HubLook.Space.m).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: HubLook.Corner.medium).fill(ProjectsView.red.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: HubLook.Corner.medium).stroke(ProjectsView.red.opacity(0.4), lineWidth: 0.5))
    }

    private func latest(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: HubLook.Space.s) {
            HubLabel("Latest", scale: scale)
            Text(text).font(.hub(size: size(HubLook.Size.body))).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buttons: some View {
        HStack(spacing: HubLook.Space.s) {
            Button { model.open(item) } label: {
                Text(model.opening == item.id ? "Opening…" : "Open in Claude").font(.hub(size: size(HubLook.Size.secondary), weight: HubLook.Weight.control))
                    .foregroundStyle(look.onButton).padding(.horizontal, HubLook.Space.m).frame(height: HubLook.control)
                    .background(RoundedRectangle(cornerRadius: HubLook.Corner.medium).fill(look.buttonFill))
            }
            .buttonStyle(.hubCapsule)
            Button { model.markDone(item) } label: {
                Text("Mark done").font(.hub(size: size(HubLook.Size.secondary), weight: HubLook.Weight.control))
                    .padding(.horizontal, HubLook.Space.m).frame(height: HubLook.control)
                    .background(RoundedRectangle(cornerRadius: HubLook.Corner.medium).fill(look.lift))
            }
            .buttonStyle(.hubCapsule)
        }
        .padding(.top, HubLook.Space.xs)
    }
}

/// The reply box, at the top of the detail. Point replies only where it safely can (see
/// CodeSession.canReply and the "held" check); otherwise the box says to open the chat.
private struct ThreadReply: View {
    @ObservedObject var chat: CodeSessionChat
    let scale: Double
    @State private var typed = ""
    @ObservedObject private var look = HubLook.shared

    private var can: Bool { chat.session.canReply && !chat.heldElsewhere }

    var body: some View {
        VStack(alignment: .leading, spacing: HubLook.Space.xs) {
            HStack(spacing: HubLook.Space.s) {
                TextField(can ? "Reply to this thread" : "Open in Claude to reply", text: $typed)
                    .textFieldStyle(.plain).disabled(!can || chat.busy)
                    .font(.hub(size: HubLook.Size.body * scale))
                    .onSubmit { let t = typed; typed = ""; chat.send(t) }
                if chat.busy {
                    Button { chat.stop() } label: { Image(systemName: "stop.fill").font(.system(size: 10)) }.buttonStyle(.plain)
                } else if can, !typed.trimmingCharacters(in: .whitespaces).isEmpty {
                    Image(systemName: "return").font(.system(size: 10, weight: .semibold)).foregroundStyle(look.soft)
                }
            }
            .padding(.horizontal, HubLook.Space.m).frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: HubLook.Corner.medium).fill(look.fill))
            if chat.busy {
                Text(chat.status).font(.hub(size: HubLook.Size.label * scale)).foregroundStyle(look.soft)
            } else if let f = chat.failed {
                Text(f).font(.hub(size: HubLook.Size.label * scale)).foregroundStyle(look.soft)
            }
        }
    }
}

/// The last thing the agent said, and the steps it took (from the chat's own file).
private struct ThreadLatest: View {
    @ObservedObject var chat: CodeSessionChat
    let scale: Double
    let fallback: String
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        let said = chat.entries.last { $0.who == .claude }?.text ?? fallback
        let steps = Self.collapse(chat.entries.last { $0.who == .steps }?.steps ?? [])
        VStack(alignment: .leading, spacing: HubLook.Space.l) {
            if !said.isEmpty {
                VStack(alignment: .leading, spacing: HubLook.Space.s) {
                    HubLabel("Latest", scale: scale)
                    Text(Self.clip(said)).font(.hub(size: HubLook.Size.body * scale)).lineSpacing(HubLook.leading(HubLook.Size.body * scale))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HubLabel("Steps", scale: scale).padding(.bottom, HubLook.Space.xs)
                    ForEach(Array(steps.enumerated()), id: \.offset) { n, s in
                        HStack(spacing: HubLook.Space.s) {
                            Text("\(n + 1)").font(.hub(size: HubLook.Size.label * scale)).foregroundStyle(look.soft).frame(width: 16, alignment: .trailing)
                            Text(s).font(.hub(size: HubLook.Size.secondary * scale))
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 5)
                        .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 0.5) }
                    }
                }
            }
        }
    }

    static func clip(_ t: String) -> String { t.count > 700 ? String(t.prefix(700)) + "…" : t }

    /// Runs of the same step become "Edit ×3"; only the last few show.
    static func collapse(_ raw: [String]) -> [String] {
        var out: [(String, Int)] = []
        for s in raw { if let l = out.last, l.0 == s { out[out.count - 1].1 += 1 } else { out.append((s, 1)) } }
        return out.suffix(8).map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }
    }
}
