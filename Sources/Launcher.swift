// Launcher.swift — a ⌘Space-style launcher: apps, files, window commands, web search.
//
// Off by default (menu bar → Launcher). While Raycast still owns ⌘Space it lives on ⌥Space.
// Everything it can run is a LaunchItem from CommandRegistry, which voice will use too:
// `CommandRegistry.shared.match("left half")` returns the command a spoken sentence names.

import Cocoa
import SwiftUI
import Carbon.HIToolbox

// ─── Registry ────────────────────────────────────────────────────────────────

struct LaunchItem: Identifiable {
    enum Kind { case app, file, command, web }
    let id: String          // stable key for frecency: "app:/Applications/Figma.app", "cmd:leftHalf"
    let title: String
    let subtitle: String
    let kind: Kind
    let url: URL?           // apps and files
    let run: () -> Void
}

final class CommandRegistry {
    static let shared = CommandRegistry()

    private var apps: [LaunchItem] = []
    private var appsScannedAt = Date.distantPast
    private var frecency: [String: Double] = [:]   // id → score, decays by half every 14 days
    private var frecencyStamp: [String: Double] = [:]
    private let frecencyURL = POINT_DIR.appendingPathComponent("launcher-frecency.json")

    init() { loadFrecency() }

    // Apps

    func refreshAppsIfStale() {
        guard Date().timeIntervalSince(appsScannedAt) > 60 else { return }
        appsScannedAt = Date()
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications",
                     "/System/Applications/Utilities", "\(home)/Applications"]
        var seen = Set<String>(), found: [LaunchItem] = []
        for root in roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in names where name.hasSuffix(".app") {
                let url = URL(fileURLWithPath: root).appendingPathComponent(name).standardizedFileURL
                let title = (name as NSString).deletingPathExtension
                guard !seen.contains(title) else { continue }
                seen.insert(title)
                found.append(LaunchItem(id: "app:\(url.path)", title: title, subtitle: "Application",
                                        kind: .app, url: url, run: { NSWorkspace.shared.open(url) }))
            }
        }
        let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        found.append(LaunchItem(id: "app:\(finder.path)", title: "Finder", subtitle: "Application",
                                kind: .app, url: finder, run: { NSWorkspace.shared.open(finder) }))
        apps = found
    }

    // Window commands (Snap.swift)

    lazy var commands: [LaunchItem] = SnapLayout.allCases.map { layout in
        LaunchItem(id: "cmd:\(layout.rawValue)", title: layout.title, subtitle: "Window",
                   kind: .command, url: nil, run: { WindowSnap.shared.perform(layout) })
    } + pointCommands

    /// Point's own things that used to sit in the menu bar menu.
    private var pointCommands: [LaunchItem] {
        let all: [(String, String, () -> Void)] = [
            ("captures", "Captures", { PointWindowController.shared.show(.captures) }),
            ("chats", "What’s going on", { CodeChatsController.shared.show() }),
            ("seen", "What do you see?", { StayLog.tell() }),
            ("reflect", "Reflect", { ReflectController.shared.show() }),
            ("words", "Fix misheard words", { WordsController.shared.show() }),
            ("print", "Print to-do list", { ListPrint.now { CompanionDot.shared.say($0) } }),
            ("welcome", "Welcome to Point", { OnboardingController.shared.show() }),
            ("feedback", "Send feedback", { FeedbackController.shared.show() }),
            ("spells", "Spells", { Spells.openFile() }),
        ]
        return all.map { id, title, run in
            LaunchItem(id: "point:\(id)", title: title, subtitle: "Point", kind: .command, url: nil, run: run)
        }
    }

    // Search

    /// Apps and commands, ranked. Files arrive separately (FileSearch), web search goes last.
    func search(_ query: String) -> [LaunchItem] {
        refreshAppsIfStale()
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let pool = apps + commands
        if q.isEmpty {
            // Most used first.
            return pool.filter { score($0.id) > 0 }.sorted { score($0.id) > score($1.id) }.prefix(8).map { $0 }
        }
        let ranked = pool.compactMap { item -> (LaunchItem, Double)? in
            guard let m = CommandRegistry.matchScore(q, item.title.lowercased()) else { return nil }
            return (item, m + min(score(item.id), 20) * 2)
        }
        return ranked.sorted { $0.1 > $1.1 }.prefix(8).map { $0.0 }
    }

    func webSearch(_ query: String) -> LaunchItem {
        let q = query.trimmingCharacters(in: .whitespaces)
        return LaunchItem(id: "web", title: "Search Google for “\(q)”", subtitle: "Web", kind: .web, url: nil) {
            var c = URLComponents(string: "https://www.google.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: q)]
            if let url = c.url { NSWorkspace.shared.open(url) }
        }
    }

    /// For voice: the one command a short sentence names, or nil (then act mode takes it).
    /// "left half", "maximize", "open Figma", "Figma".
    func match(_ sentence: String) -> LaunchItem? {
        refreshAppsIfStale()
        var s = sentence.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for suffix in [" please", " thanks", " for me", " now"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
        }
        for prefix in ["please ", "can you ", "make it ", "make this ", "put this on the ", "put it on the ", "put this ", "put it ", "snap it to the ", "snap this to the ", "snap to the ", "snap to ", "snap it ", "snap this ", "snap ", "move to the ", "move it to the ", "move this to the ", "move it ", "move this "] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        for suffix in [" this", " it", " side", " the window", " window"] where s.hasSuffix(suffix) && s.count > suffix.count {
            s = String(s.dropLast(suffix.count))
        }
        if let c = commands.first(where: { $0.title.lowercased() == s }) { return c }
        if s == "left" { return commands.first { $0.id == "cmd:leftHalf" } }
        if s == "right" { return commands.first { $0.id == "cmd:rightHalf" } }
        if s == "full screen" || s == "fullscreen" || s == "make it big" || s == "maximize" || s == "maximise" || s == "max" {
            return commands.first { $0.id == "cmd:maximize" }
        }
        for verb in ["open ", "launch ", "start ", "switch to ", "go to "] where s.hasPrefix(verb) {
            let name = String(s.dropFirst(verb.count))
            if let a = apps.first(where: { $0.title.lowercased() == name }) { return a }
            let close = apps.compactMap { a in CommandRegistry.matchScore(name, a.title.lowercased()).map { (a, $0) } }
                .filter { $0.1 >= 80 }.max { $0.1 < $1.1 }
            return close?.0
        }
        return apps.first { $0.title.lowercased() == s }
    }

    func run(_ item: LaunchItem) {
        bump(item.id)
        item.run()
    }

    // Matching: exact 100, prefix 90, word prefix 80, initials 70, in order 40 (minus gaps).

    static func matchScore(_ q: String, _ title: String) -> Double? {
        if title == q { return 100 }
        if title.hasPrefix(q) { return 90 - Double(title.count - q.count) * 0.1 }
        let words = title.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." }).map(String.init)
        if words.contains(where: { $0.hasPrefix(q) }) { return 80 }
        let initials = String(words.compactMap { $0.first })
        if initials.hasPrefix(q), q.count > 1 { return 70 }
        var gaps = 0, ti = title.startIndex
        for ch in q {
            guard let found = title[ti...].firstIndex(of: ch) else { return nil }
            gaps += title.distance(from: ti, to: found)
            ti = title.index(after: found)
        }
        return max(10, 40 - Double(gaps))
    }

    // Frecency

    private func score(_ id: String) -> Double {
        guard let s = frecency[id], let t = frecencyStamp[id] else { return 0 }
        let days = (Date().timeIntervalSince1970 - t) / 86400
        return s * pow(0.5, days / 14)
    }

    private func bump(_ id: String) {
        frecency[id] = score(id) + 1
        frecencyStamp[id] = Date().timeIntervalSince1970
        saveFrecency()
    }

    private func loadFrecency() {
        guard let data = try? Data(contentsOf: frecencyURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [Double]] else { return }
        for (k, v) in obj where v.count == 2 { frecency[k] = v[0]; frecencyStamp[k] = v[1] }
    }

    private func saveFrecency() {
        var obj: [String: [Double]] = [:]
        for (k, s) in frecency { obj[k] = [s, frecencyStamp[k] ?? 0] }
        if let data = try? JSONSerialization.data(withJSONObject: obj) {
            try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
            try? data.write(to: frecencyURL, options: .atomic)
        }
    }
}

// ─── File search (Spotlight) ─────────────────────────────────────────────────

final class FileSearch: NSObject {
    private var query: NSMetadataQuery?
    var onResults: ([LaunchItem]) -> Void = { _ in }

    func search(_ text: String) {
        query?.stop()
        query = nil
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { onResults([]); return }
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "%K CONTAINS[cd] %@ AND %K != 'com.apple.application-bundle'",
                                  NSMetadataItemFSNameKey, t, "kMDItemContentType")
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        q.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        NotificationCenter.default.addObserver(self, selector: #selector(done(_:)), name: .NSMetadataQueryDidFinishGathering, object: q)
        query = q
        q.start()
    }

    @objc private func done(_ note: Notification) {
        guard let q = note.object as? NSMetadataQuery, q === query else { return }
        q.disableUpdates()
        var items: [LaunchItem] = []
        for i in 0..<min(q.resultCount, 40) {
            guard let r = q.result(at: i) as? NSMetadataItem,
                  let path = r.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if path.contains("/Library/") || path.contains("/.") || path.contains("/node_modules/")
                || path.contains("/site-packages/") || path.contains("/__pycache__/") { continue }
            let url = URL(fileURLWithPath: path)
            let parent = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            items.append(LaunchItem(id: "file:\(path)", title: url.lastPathComponent, subtitle: parent,
                                    kind: .file, url: url, run: { NSWorkspace.shared.open(url) }))
            if items.count == 6 { break }
        }
        q.stop()
        NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: q)
        onResults(items)
    }
}

// ─── Model and view ──────────────────────────────────────────────────────────

final class LauncherModel: ObservableObject {
    @Published var query = "" { didSet { update() } }
    @Published var results: [LaunchItem] = []
    @Published var selected = 0
    /// Bumped on every show so the field takes focus again (onAppear only fires the first time).
    @Published var focusToken = 0
    private var fileResults: [LaunchItem] = []
    private let files = FileSearch()
    var close: () -> Void = {}

    init() {
        files.onResults = { [weak self] items in
            DispatchQueue.main.async { self?.fileResults = items; self?.compose() }
        }
    }

    func reset() { query = ""; fileResults = []; compose(); focusToken += 1 }

    private func update() {
        fileResults = []
        compose()
        files.search(query)
    }

    private func compose() {
        var list = CommandRegistry.shared.search(query)
        list += fileResults
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { list.append(CommandRegistry.shared.webSearch(query)) }
        results = list
        selected = min(selected, max(0, list.count - 1))
        if query.isEmpty { selected = 0 }
    }

    func move(_ d: Int) {
        guard !results.isEmpty else { return }
        selected = (selected + d + results.count) % results.count
    }

    func runSelected(reveal: Bool = false) {
        guard results.indices.contains(selected) else { return }
        let item = results[selected]
        close()
        // Let the panel go away and the app you were in come back first, so window commands act on it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if reveal, let url = item.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            else { CommandRegistry.shared.run(item) }
        }
    }
}

struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            box
            Spacer(minLength: 0)
        }
        .frame(width: 640, height: LauncherView.height, alignment: .top)
        .onAppear { focused = true }
        .onChange(of: model.focusToken) { _ in DispatchQueue.main.async { focused = true } }
    }

    static let height: CGFloat = 440

    private var box: some View {
        VStack(spacing: 0) {
            TextField("Search apps, files and commands", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .padding(.horizontal, 16).padding(.vertical, 12)
                .focused($focused)
                .onSubmit { model.runSelected(reveal: NSEvent.modifierFlags.contains(.command)) }
                .onKeyPress(.downArrow) { model.move(1); return .handled }
                .onKeyPress(.upArrow) { model.move(-1); return .handled }
                .onKeyPress(.escape) { model.close(); return .handled }
            if !model.results.isEmpty {
                Divider()
                VStack(spacing: 2) {
                    ForEach(Array(model.results.enumerated()), id: \.offset) { i, item in
                        LauncherRow(item: item, selected: i == model.selected)
                            .onTapGesture { model.selected = i; model.runSelected() }
                    }
                }
                .padding(6)
            }
        }
        .frame(width: 640)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: HubLook.Corner.window))
    }
}

struct LauncherRow: View {
    let item: LaunchItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 24, height: 24)
            Text(item.title).font(.system(size: 14)).lineLimit(1)
            Spacer()
            Text(item.subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(selected ? Color.accentColor.opacity(0.25) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: HubLook.radius))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch item.kind {
        case .app, .file:
            if let url = item.url { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable() }
            else { Image(systemName: "doc") }
        case .command: Image(systemName: "rectangle.split.2x1").font(.system(size: 16))
        case .web: Image(systemName: "magnifyingglass").font(.system(size: 16))
        }
    }
}

// ─── Panel and hotkey ────────────────────────────────────────────────────────

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class Launcher: NSObject, NSWindowDelegate {
    static let shared = Launcher()
    static let defaultsKey = "launcherEnabled"
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey); shared.apply() }
    }
    /// ⌥Space while Raycast has ⌘Space; set "launcherUseCommandSpace" to move it at cutover.
    static var useCommandSpace: Bool { UserDefaults.standard.bool(forKey: "launcherUseCommandSpace") }

    private let model = LauncherModel()
    private var panel: LauncherPanel?
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let menuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    static let signature: OSType = 0x506E_4C61  // "PnLa"

    func install(in menu: NSMenu?) {
        if let menu, menuItem.menu == nil {
            menuItem.action = #selector(toggleEnabled)
            menuItem.target = self
            let at = menu.items.firstIndex { $0.title.hasPrefix("Window snapping") }
                ?? menu.items.firstIndex { $0.title.hasPrefix("Settings") } ?? menu.numberOfItems
            menu.insertItem(menuItem, at: at)
        }
        model.close = { [weak self] in self?.hide(returnFocus: true) }
        apply()
    }

    func apply() {
        menuItem.title = "Launcher  (\(Launcher.useCommandSpace ? "⌘" : "⌥")Space)"
        menuItem.state = Launcher.enabled ? .on : .off
        if let hotkey { UnregisterEventHotKey(hotkey); self.hotkey = nil }
        guard Launcher.enabled else { hide(); return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                // Other handlers (window snapping) share this event; only claim our own key.
                guard id.signature == Launcher.signature else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async { Launcher.shared.toggle() }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let mods = Launcher.useCommandSpace ? cmdKey : optionKey
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(mods), EventHotKeyID(signature: Launcher.signature, id: 1),
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr { hotkey = ref } else { NSLog("Point: launcher hotkey not registered (%d)", status) }
    }

    @objc func toggleEnabled() { Launcher.enabled.toggle() }

    func toggle() { (panel?.isVisible ?? false) ? hide(returnFocus: true) : show() }

    func show() {
        let started = Date()
        if panel == nil {
            let p = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: LauncherView.height),
                                  styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .modalPanel
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false  // the panel is mostly transparent; the box draws its own edge
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.delegate = self
            p.contentView = NSHostingView(rootView: LauncherView(model: model))
            panel = p
        }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        model.reset()
        guard let p = panel else { return }
        // Upper third of the screen with the mouse, like Spotlight.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            p.setFrameTopLeftPoint(NSPoint(x: f.midX - 320, y: f.maxY - f.height * 0.22))
        }
        // Take keyboard focus for real; a non-activating panel alone left typing in the app behind.
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        NSLog("Point: launcher shown in %.0f ms", Date().timeIntervalSince(started) * 1000)
    }

    private var previousApp: NSRunningApplication?

    /// Esc and running an item give focus back to the app you were in; clicking elsewhere doesn't need to.
    func hide(returnFocus: Bool = false) {
        guard panel?.isVisible == true else { return }
        // Hand focus back before the panel goes, or macOS gives it to whatever window is underneath.
        if returnFocus, let prev = previousApp, !prev.isTerminated {
            if #available(macOS 14.0, *) { prev.activate(from: .current, options: []) } else { prev.activate() }
        }
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) { hide() }
}
