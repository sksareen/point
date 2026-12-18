// The Projects tab: what you and your agents are working on, grouped into projects, a dot on each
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
        let status: String
        let detail: String
        let age_seconds: Int
        let place: String
        let folder: String?
        let open_url: String?
        let flag: String?
    }
    struct Project: Decodable, Identifiable {
        let name: String
        let counts: Counts
        let items: [Item]
        var id: String { name }
    }
    let now_on: String?
    let counts: Counts
    let projects: [Project]
}

final class ProjectsModel: ObservableObject {
    static let shared = ProjectsModel()
    @Published var board: WorkBoard?
    @Published var problem: String?
    @Published var openDone: Set<String> = []
    /// Projects whose green (for review) rows are shown; folded by default.
    @Published var openReview: Set<String> = []
    @Published var opening: String?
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
                    self.board = decoded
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

// ─── The tab ─────────────────────────────────────────────────────────────────

struct ProjectsView: View {
    @ObservedObject private var model = ProjectsModel.shared
    @ObservedObject private var look = HubLook.shared
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    private func size(_ s: CGFloat) -> CGFloat { s * CGFloat(scale) }

    static let red = Color(red: 1.0, green: 0.42, blue: 0.42)
    static let yellow = Color(red: 1.0, green: 0.83, blue: 0.30)
    static let green = Color(red: 0.37, green: 0.83, blue: 0.55)
    static func color(_ status: String) -> Color {
        switch status {
        case "stopped": return red
        case "working": return yellow
        case "review": return green
        default: return .clear
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: HubLook.Space.l) {
                if let b = model.board {
                    header(b)
                    ForEach(b.projects) { card($0) }
                    if b.projects.isEmpty {
                        Text("Nothing in the last two days.").font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.soft)
                    }
                } else if let p = model.problem {
                    Text(p).font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.soft)
                } else {
                    Text("Looking…").font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.soft)
                }
            }
            .padding(.horizontal, HubLook.margin)
            .padding(.vertical, HubLook.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fontDesign(look.design)
        .foregroundStyle(look.ink)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    private func header(_ b: WorkBoard) -> some View {
        VStack(alignment: .leading, spacing: HubLook.Space.s) {
            if let on = b.now_on {
                HubLabel("You're on", scale: scale)
                Text(on).font(.hubTitle(size: size(HubLook.Size.display - 2)))
            }
            HStack(spacing: HubLook.Space.l) {
                legend(Self.red, b.counts.stopped, "stopped")
                legend(Self.yellow, b.counts.working, "in progress")
                legend(Self.green, b.counts.review, "for your review")
            }
            .padding(.top, HubLook.Space.xs)
        }
    }

    private func legend(_ c: Color, _ n: Int, _ word: String) -> some View {
        HStack(spacing: HubLook.Space.s) {
            Circle().fill(c).frame(width: 9, height: 9)
            Text("\(n) \(word)").font(.hub(size: size(HubLook.Size.secondary)))
        }
        .opacity(n == 0 ? 0.55 : 1)
    }

    private func card(_ p: WorkBoard.Project) -> some View {
        // Red and yellow show; green (for review) and done fold under a line each, opened by a click.
        let live = p.items.filter { $0.status == "stopped" || $0.status == "working" }
        let review = p.items.filter { $0.status == "review" }
        let done = p.items.filter { $0.status == "done" }
        let showReview = model.openReview.contains(p.name)
        let showDone = model.openDone.contains(p.name)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: HubLook.Space.s) {
                Text(p.name).font(.hub(size: size(17), weight: HubLook.Weight.title))
                Text(summary(p.counts)).font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.softOnFill)
            }
            .padding(.horizontal, HubLook.Space.m).padding(.bottom, HubLook.Space.xs)
            ForEach(live) { row($0, project: p.name) }
            if !review.isEmpty {
                Button {
                    if showReview { model.openReview.remove(p.name) } else { model.openReview.insert(p.name) }
                } label: {
                    HStack(spacing: HubLook.Space.m) {
                        Circle().fill(Self.green).frame(width: 9, height: 9)
                        Text(showReview ? "Hide \(review.count) for review" : "\(review.count) for review")
                            .font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.softOnFill)
                    }
                    .padding(.horizontal, HubLook.Space.m).padding(.vertical, HubLook.Space.xs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showReview { ForEach(review) { row($0, project: p.name) } }
            }
            if !done.isEmpty {
                Button {
                    if showDone { model.openDone.remove(p.name) } else { model.openDone.insert(p.name) }
                } label: {
                    Text(showDone ? "Hide \(done.count) done" : "\(done.count) done")
                        .font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.softOnFill)
                        .padding(.leading, HubLook.Space.m + 9 + HubLook.Space.m).padding(.vertical, HubLook.Space.xs)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showDone { ForEach(done) { row($0, project: p.name).opacity(0.7) } }
            }
        }
        .padding(.vertical, HubLook.Space.m).padding(.horizontal, HubLook.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: HubLook.Corner.large).fill(look.fill))
    }

    private func summary(_ c: WorkBoard.Counts) -> String {
        var parts: [String] = []
        if c.stopped > 0 { parts.append("\(c.stopped) stopped") }
        if c.working > 0 { parts.append("\(c.working) in progress") }
        if c.review > 0 { parts.append("\(c.review) for review") }
        if parts.isEmpty { parts.append("all done") }
        return parts.joined(separator: " · ")
    }

    private func row(_ i: WorkBoard.Item, project: String) -> some View {
        ProjectRow(item: i, scale: scale, opening: model.opening == i.id) { model.open(i) }
            .contextMenu {
                Menu("Move to project") {
                    ForEach((model.board?.projects.map(\.name) ?? []).filter { $0 != project }, id: \.self) { name in
                        Button(name) { model.move(i, to: name) }
                    }
                    if project != "Other" { Button("Other") { model.move(i, to: "Other") } }
                }
                Button("Mark as looked at") { model.markLooked(i) }
                if let f = i.folder { Button("Show folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: f) } }
            }
    }
}

private struct ProjectRow: View {
    let item: WorkBoard.Item
    let scale: Double
    let opening: Bool
    let action: () -> Void
    @ObservedObject private var look = HubLook.shared
    @State private var hover = false
    private func size(_ s: CGFloat) -> CGFloat { s * CGFloat(scale) }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: HubLook.Space.m) {
                Circle()
                    .fill(ProjectsView.color(item.status))
                    .overlay(Circle().stroke(look.faint, lineWidth: item.status == "done" ? 1 : 0))
                    .frame(width: 9, height: 9)
                    .padding(.top, size(6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.hub(size: size(HubLook.Size.body))).lineLimit(1)
                    if opening {
                        Text("Opening in \(item.place == "Claude app" ? "the Claude app" : item.place)…")
                            .font(.hub(size: size(HubLook.Size.secondary))).foregroundStyle(look.softOnFill)
                    } else if !item.detail.isEmpty {
                        Text(item.detail).font(.hub(size: size(HubLook.Size.secondary))).lineLimit(2)
                            .foregroundStyle(item.status == "stopped" ? ProjectsView.red : look.softOnFill)
                    }
                }
                Spacer(minLength: HubLook.Space.s)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(ChatHistoryList.ago(Date().addingTimeInterval(-Double(item.age_seconds))))
                    Text(item.place).font(.hub(size: size(HubLook.Size.label)))
                }
                .font(.hub(size: size(HubLook.Size.secondary)))
                .foregroundStyle(look.softOnFill)
            }
            .padding(.horizontal, HubLook.Space.m).padding(.vertical, HubLook.Space.s)
            .background(RoundedRectangle(cornerRadius: HubLook.Corner.medium).fill(hover ? look.lift : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(item.open_url != nil ? "Open this chat in the Claude app" : item.place == "Terminal" ? "Bring its terminal forward" : "")
    }
}
