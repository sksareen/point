// Point — hold a key to talk to your computer about what's on screen.
//
//   hold trigger + talk              → dictation, pasted at your text cursor
//   hold trigger + talk + draw loop  → + path to a screenshot with your loop on it
//   double-tap trigger (or ⌃⇧N)      → Point's window: chat, list, notes, status
// The trigger defaults to Left ⌃ and can be changed from the menu (TriggerKey.swift).
//
// Install: ./install.sh   (builds, signs, copies to /Applications, launches)
// (This file must be main.swift: it holds the top-level app entry point.)

import Cocoa

// ─── Paths ───────────────────────────────────────────────────────────────────

let POINT_DIR = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Point")
/// Each gesture saves point_<id>.png (if you drew), .wav (what the model heard), .json (transcript + timings).
/// Defaults to Point/captures; the user can pick another folder in Settings.
var CAPTURES_DIR: URL { CapturesFolder.current }

enum CapturesFolder {
    static let defaultsKey = "capturesFolderPath"

    static var current: URL {
        if let path = UserDefaults.standard.string(forKey: defaultsKey), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return POINT_DIR.appendingPathComponent("captures")
    }

    static var isCustom: Bool {
        !(UserDefaults.standard.string(forKey: defaultsKey) ?? "").isEmpty
    }

    static func set(_ url: URL?) {
        UserDefaults.standard.set(url?.path ?? "", forKey: defaultsKey)
    }
}

// ─── Entry point ─────────────────────────────────────────────────────────────

// Agents launch `Point --mcp` as a tool server (MCP.swift); no app, no UI.
if CommandLine.arguments.contains("--mcp") { PointMCP.run() }
// Claude Code hooks run `Point --nudge` when a session is waiting on you (Control.swift).
if let i = CommandLine.arguments.firstIndex(of: "--nudge") {
    AgentControl.nudgeCLI(Array(CommandLine.arguments[(i + 1)...]))
}
if let i = CommandLine.arguments.firstIndex(of: "--agents") {
    Agents.cli(Array(CommandLine.arguments[(i + 1)...]))
}

// For testing the word-finding step without the window: prints what it would ask about.
if CommandLine.arguments.contains("--words-dry") {
    do {
        let r = try WordReview.find { _ in }
        print("read \(r.read) captures, \(r.items.count) words")
        for w in r.items { print("- \(w.heard) => \(w.right)  [\(w.times)x\(w.ordinary ? ", ordinary" : "")\(w.audio == nil ? ", no audio" : "")]  \(w.before)[\(w.found)]\(w.after)") }
        exit(0)
    } catch {
        print("error: \(error.localizedDescription)")
        exit(1)
    }
}

// For testing the Reflect reading step without the window: prints what it would propose.
if CommandLine.arguments.contains("--reflect-dry") {
    do {
        let r = try Reflection.read { _ in }
        print("read \(r.read) captures")
        for p in r.proposals { print("- \(p.text) (\(p.count) times, \(p.from) to \(p.to)) \"\(p.quote)\" ids=\(p.captureIDs.count)") }
        print("misheard: \(r.misheard.joined(separator: ", "))")
        for line in Reflection.load().traits { print("saved: \(Reflection.plain(line)) → \(Reflection.statLine(line))") }
        exit(0)
    } catch {
        print("error: \(error.localizedDescription)")
        exit(1)
    }
}

// For testing save and forget: only runs when there is no traits.md, and removes what it wrote.
if CommandLine.arguments.contains("--reflect-selftest") {
    guard !FileManager.default.fileExists(atPath: Reflection.traitsURL.path) else { print("traits.md exists; not testing"); exit(2) }
    let a = TraitProposal(text: "TEST keeps this", keep: true, count: 4, from: "Nov 19", to: "Dec 2", quote: "q", captureIDs: ["1", "2", "3", "4"])
    let b = TraitProposal(text: "TEST declines this", keep: false, count: 3, from: "Nov 22", to: "Nov 22", quote: "", captureIDs: [])
    let kept = (try? Reflection.apply([a, b])) ?? -1
    print("kept \(kept); agents see: \(PointMCP.approvedTraits())")
    print((try? String(contentsOf: Reflection.traitsURL, encoding: .utf8)) ?? "(no file)")
    if let line = Reflection.load().traits.first { Reflection.forget(line) }
    let after = Reflection.load()
    print("after forget: traits=\(after.traits) declined=\(after.declined) agents see: \(PointMCP.approvedTraits())")
    try? FileManager.default.removeItem(at: Reflection.traitsURL)
    exit(0)
}

// For checking what the Today and Week views would show, from the real files, without the window.
if CommandLine.arguments.contains("--hub-data") {
    print(HubModel.dump())
    exit(0)
}

// Your Claude Code and other agents' chats as Chat's Earlier lists them, without the app.
if CommandLine.arguments.contains("--code-chats-dry") {
    let held = CodeSessions.held()
    for s in CodeSessions.list(limit: 40) {
        let h = CodeSessions.history(s)
        let mark = held.contains(s.id) ? "held" : (s.canReply ? "reply" : "read")
        print("\(ChatHistoryList.ago(s.updated))\t\(mark)\t\(s.sourceName)\t\(s.project)\t\(s.title.prefix(50))\t\(h.count) entries, you: \(h.filter { $0.who == .you }.count)")
    }
    exit(0)
}

// For looking at the Today and Week panels without the app: draws each from made-up data into a folder.
if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--render-panels=") }) {
    PanelPreview.render(to: String(arg.dropFirst("--render-panels=".count)))
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let appDelegate = PointAppDelegate()
app.delegate = appDelegate
app.run()

// ─── Dock and ⌘-Tab presence ──────────────────────────────────────────────────

/// Point is a menu bar app, and macOS leaves those out of the Dock and ⌘-Tab. While one of its
/// real windows is open (Captures/Settings, the welcome, feedback) it becomes a regular app so
/// you can switch back to it; when the last one closes it goes back to the menu bar only.
/// Point's own window (Today, Week, Notes) and the drawing overlay are panels and don't count.
enum AppPresence {
    static func windowWillShow() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }

    static func windowWillClose(_ closing: NSWindow?) {
        let stillOpen = NSApp.windows.contains { w in
            w !== closing && w.isVisible && !(w is NSPanel) && w.styleMask.contains(.titled)
        }
        if !stillOpen && NSApp.activationPolicy() != .accessory { NSApp.setActivationPolicy(.accessory) }
    }

    /// A minimal menu bar for when Point is the active app: ⌘W closes, ⌘Q quits, and the Edit
    /// shortcuts (⌘C, ⌘V, ⌘A, undo) work in Point's text fields.
    static func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Hide Point", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Point", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }
}

// ─── App delegate ────────────────────────────────────────────────────────────

final class PointAppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    let gesture = CircleTalkController()
    private var keyMonitors: [Any] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AudioMute.restore()  // in case Point died mid-recording
        TriggerKey.keepKeyForExistingInstall()
        Retention.sweepNow()
        OnboardingController.noteLaunch()   // before anything below creates Point's folder
        AgentControl.startServer()
        AskMemory.atLaunch()
        WarmClaude.prepare()   // a Claude Code waiting, so the first spoken answer skips its start-up
        Judge.prewarm()   // the Mac's own model, loaded now so the first line into the box is quick
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in Retention.sweepNow() }
        StayLog.shared.apply()
        Offers.shared.apply()
        Reachout.shared.apply()
        Reps.start()   // watches the list for ticks, wherever they are made
        Phone.start()  // the list on your phone, only if turned on in Settings
        DispatchQueue.global(qos: .utility).async { Ask.forgetSaved(chat: nil) }
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--sticky-list-shot=") }) {
            let move = CommandLine.arguments.first { $0.hasPrefix("--move=") }.map { String($0.dropFirst("--move=".count)) }
            StickyNoteController.shared.selfTest(savingTo: String(arg.dropFirst("--sticky-list-shot=".count)), move: move)
        }
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--plan-today-shot=") }) {
            PlanTodayController.shared.selfTest(savingTo: String(arg.dropFirst("--plan-today-shot=".count)))
        }
        AppPresence.installMainMenu()
        CompanionDot.shared.apply()
        // DiskWatch.shared.start()   // disk space now lives in Shakti's menu bar panel
        DispatchQueue.global(qos: .utility).async { Agents.refreshMovedEntries() }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil,
                                               queue: .main) { note in
            AppPresence.windowWillClose(note.object as? NSWindow)
        }
        setupMenuBar()
        NotificationCenter.default.addObserver(forName: TriggerKey.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshTriggerLabels()
        }
        NotificationCenter.default.addObserver(forName: MarkStyle.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshTriggerLabels()
        }
        NotificationCenter.default.addObserver(forName: RECORDING_CHANGED, object: nil, queue: .main) { [weak self] note in
            let recording = (note.object as? Bool) ?? false
            self?.statusItem.button?.contentTintColor = recording ? LOOP_COLOR : nil
        }
        let onboarding = OnboardingController.needed || CommandLine.arguments.contains("--onboarding")
        requireAccessibility(prompt: !onboarding)
        if onboarding { OnboardingController.shared.show() }
        if CommandLine.arguments.contains("--feedback") { FeedbackController.shared.show() }
        NSLog("Point %@ launched from %@", APP_VERSION, Bundle.main.bundlePath)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AudioMute.restore()
        MeetingsModel.shared.quitting()
        StayLog.shared.flush()
        FocusSession.shared.flush()
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let image = NSImage(systemSymbolName: "hand.point.up.left.fill", accessibilityDescription: "Point") {
            image.isTemplate = true
            statusItem.button?.image = image
        } else {
            statusItem.button?.title = "☝︎"
        }

        // Top to bottom: how to use it, the things you open, the things you run, what Point has
        // noticed about you, then settings and help. Trigger key and mark style live in Settings.
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "", to target: NSMenu? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            (target ?? menu).addItem(item)
        }
        // What Point is doing now and which build this is (StatusLine.swift).
        menu.delegate = statusLine
        menu.addItem(statusLine.lineItem)
        menu.addItem(statusLine.versionItem)
        menu.addItem(.separator())
        add("Open Point…", #selector(openWindow), key: "o")
        stickyItem.action = #selector(toggleSticky)
        stickyItem.target = self
        menu.addItem(stickyItem)
        meetingItem.action = #selector(toggleMeeting)
        meetingItem.target = self
        menu.addItem(meetingItem)
        refreshMeetingItem()
        NotificationCenter.default.addObserver(forName: MeetingsModel.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshMeetingItem()
        }
        menu.addItem(.separator())

        menu.addItem(timerMenuItem())
        menu.addItem(FocusMenu.shared.item())
        dotItem.submenu = dotMenu()
        dotItem.state = CompanionDot.enabled ? .on : .off
        menu.addItem(dotItem)
        NotificationCenter.default.addObserver(forName: CompanionDot.changed, object: nil, queue: .main) { [weak self] _ in
            self?.dotItem.state = CompanionDot.enabled ? .on : .off
            self?.refreshTimerLabels()
        }
        menu.addItem(.separator())

        add("Print to-do list", #selector(printList))
        add("What’s going on…", #selector(openChats))
        add("What do you see?", #selector(whatDoYouSee))
        add("Reflect…", #selector(openReflect))
        add("Fix misheard words…", #selector(openWords))
        menu.addItem(.separator())

        add("Settings…", #selector(openSettings), key: ",")
        let help = NSMenu()
        add("Welcome to Point…", #selector(openWelcome), to: help)
        add("Send feedback…", #selector(openFeedback), to: help)
        let helpItem = NSMenuItem(title: "Help", action: nil, keyEquivalent: "")
        helpItem.submenu = help
        menu.addItem(helpItem)
        refreshTriggerLabels()
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Point", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private let statusLine = StatusLineMenu()

    @objc func toggleSticky() { StickyNoteController.shared.toggle() }

    // ─── Meeting notes (Meetings.swift) ──────────────────────────────────────

    private let meetingItem = NSMenuItem(title: "Take meeting notes", action: nil, keyEquivalent: "")

    @objc func toggleMeeting() {
        let model = MeetingsModel.shared
        model.toggle()
        StickyNoteController.shared.show(.meetings)
    }

    private func refreshMeetingItem() {
        let on = MeetingsModel.shared.recording
        meetingItem.title = on ? "Stop meeting notes" : "Take meeting notes"
        statusItem.button?.contentTintColor = on ? .systemRed : nil
    }
    @objc func printList() {
        ListPrint.now { CompanionDot.shared.say($0) }
    }
    @objc func openWindow() { PointWindowController.shared.show(.captures) }
    @objc func openSettings() { PointWindowController.shared.show(.settings) }
    @objc func openWelcome() { OnboardingController.shared.show() }
    @objc func openFeedback() { FeedbackController.shared.show() }
    @objc func openWords() { WordsController.shared.show() }
    @objc func openChats() { CodeChatsController.shared.show() }
    @objc func openReflect() { ReflectController.shared.show() }
    private let dotItem = NSMenuItem(title: "Companion dot", action: nil, keyEquivalent: "")
    @objc func toggleDot() { CompanionDot.enabled.toggle() }

    // ─── Dot quick switches ──────────────────────────────────────────────────

    /// How the dot trails the pointer: CompanionDot.follow (low = floaty, 1 = glued).
    private static let movements: [(String, Double)] = [("Floaty", 0.2), ("Steady", 0.5), ("Stuck to the pointer", 1.0)]
    private static let textSizes: [(String, Double)] = [("Small", 12), ("Medium", 15), ("Large", 18), ("Extra large", 22)]

    /// Ticks are read when the menu opens, so changes made in Settings show here too.
    private final class DotMenuDelegate: NSObject, NSMenuDelegate {
        func menuNeedsUpdate(_ menu: NSMenu) {
            for item in menu.items {
                switch item.identifier?.rawValue {
                case "show": item.state = CompanionDot.enabled ? .on : .off
                case "move":
                    let now = CompanionDot.follow.value
                    let nearest = PointAppDelegate.movements.min { abs($0.1 - now) < abs($1.1 - now) }?.1
                    item.state = item.representedObject as? Double == nearest ? .on : .off
                case "text":
                    let now = CompanionDot.textSize.value
                    let nearest = PointAppDelegate.textSizes.min { abs($0.1 - now) < abs($1.1 - now) }?.1
                    item.state = item.representedObject as? Double == nearest ? .on : .off
                case "float": item.state = Ask.floats ? .on : .off; item.isEnabled = Ask.enabled
                case "drift": item.state = CompanionDot.drifts ? .on : .off
                case "reach": item.state = Reachout.enabled ? .on : .off
                case "offers": item.state = Offers.enabled ? .on : .off
                default: break
                }
            }
        }
    }
    private let dotMenuDelegate = DotMenuDelegate()

    private func dotMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.delegate = dotMenuDelegate
        func add(_ title: String, _ id: String, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.identifier = NSUserInterfaceItemIdentifier(id)
            m.addItem(item)
            return item
        }
        _ = add("Show the dot", "show", #selector(toggleDot))
        m.addItem(.separator())
        let head = NSMenuItem(title: "Movement", action: nil, keyEquivalent: "")
        head.isEnabled = false
        m.addItem(head)
        for (title, value) in Self.movements {
            let item = add(title, "move", #selector(setMovement(_:)))
            item.representedObject = value
            item.indentationLevel = 1
        }
        _ = add("Drift and breathe on its own", "drift", #selector(toggleDrift))
        m.addItem(.separator())
        let sizeHead = NSMenuItem(title: "Text size", action: nil, keyEquivalent: "")
        sizeHead.isEnabled = false
        m.addItem(sizeHead)
        for (title, value) in Self.textSizes {
            let item = add(title, "text", #selector(setTextSize(_:)))
            item.representedObject = value
            item.indentationLevel = 1
        }
        m.addItem(.separator())
        _ = add("Point’s window floats above other windows", "float", #selector(toggleAskFloat))
        _ = add("Let Point start a conversation now and then", "reach", #selector(toggleReachOut))
        _ = add("Let the dot suggest a to-do", "offers", #selector(toggleOffers))
        m.addItem(.separator())
        _ = add("Fine-tune the dot…", "tune", #selector(openSettings))
        return m
    }

    @objc func setTextSize(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        CompanionDot.textSize.value = v
        CompanionDot.shared.say("This is how my words look.", seconds: 3)
    }
    @objc func setMovement(_ sender: NSMenuItem) {
        if let v = sender.representedObject as? Double { CompanionDot.follow.value = v }
    }
    @objc func toggleAskFloat() { Ask.floats.toggle() }
    @objc func toggleDrift() { CompanionDot.drifts.toggle() }
    @objc func toggleReachOut() { Reachout.enabled.toggle() }
    @objc func toggleOffers() { Offers.enabled.toggle() }

    // ─── Timer ───────────────────────────────────────────────────────────────

    private let timerItem = NSMenuItem(title: "Timer", action: nil, keyEquivalent: "")
    private let cancelTimerItem = NSMenuItem(title: "Cancel timer", action: nil, keyEquivalent: "")
    private let stopwatchItem = NSMenuItem(title: "Start stopwatch", action: nil, keyEquivalent: "")

    private func timerMenuItem() -> NSMenuItem {
        buildTimerMenu()
        NotificationCenter.default.addObserver(forName: Countdown.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshTimerLabels()
        }
        NotificationCenter.default.addObserver(forName: Countdown.presetsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.buildTimerMenu()
        }
        return timerItem
    }

    /// Rebuilt when the presets change in Settings.
    private func buildTimerMenu() {
        // These two items are kept across rebuilds; an item can't join a new menu while it's still
        // in the old one (AppKit throws), so take them out first.
        for item in [stopwatchItem, cancelTimerItem] { item.menu?.removeItem(item) }
        let menu = NSMenu()
        menu.autoenablesItems = false  // so Cancel can be greyed out while nothing runs
        for minutes in Countdown.presets {
            let item = NSMenuItem(title: Countdown.menuTitle(minutes: minutes), action: #selector(startTimer(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            menu.addItem(item)
        }
        let custom = NSMenuItem(title: "Custom…", action: #selector(customTimer), keyEquivalent: "")
        custom.target = self
        menu.addItem(custom)
        menu.addItem(.separator())
        stopwatchItem.action = #selector(toggleStopwatch)
        stopwatchItem.target = self
        menu.addItem(stopwatchItem)
        menu.addItem(.separator())
        cancelTimerItem.action = #selector(cancelTimer)
        cancelTimerItem.target = self
        menu.addItem(cancelTimerItem)
        timerItem.submenu = menu
        refreshTimerLabels()
    }

    @objc func toggleStopwatch() {
        let c = Countdown.shared
        if c.isStopwatch { c.stopStopwatch() } else { c.startStopwatch() }
    }

    @objc func startTimer(_ sender: NSMenuItem) { Countdown.shared.start(minutes: sender.tag) }
    @objc func cancelTimer() { Countdown.shared.cancel() }
    @objc func whatDoYouSee() { StayLog.tell() }
    // Let the menu finish closing before the alert takes over.
    @objc func customTimer() { DispatchQueue.main.async { Countdown.askCustom() } }

    /// Runs every tick, so the titles stay current even while the menu is open.
    private func refreshTimerLabels() {
        let c = Countdown.shared
        let left = c.running ? c.displayText : nil
        timerItem.title = left.map { c.isStopwatch ? "Stopwatch — \($0)" : "Timer — \($0) left" } ?? "Timer"
        stopwatchItem.title = c.isStopwatch ? "Stop stopwatch (\(c.displayText))" : "Start stopwatch"
        cancelTimerItem.isEnabled = c.running && !c.isStopwatch
        // With the dot off, the menu bar is the only place the countdown can show.
        guard let button = statusItem?.button, button.image != nil else { return }
        if let left, !CompanionDot.enabled {
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
            button.title = " " + left
        } else {
            button.title = ""
        }
    }

    // ─── Trigger key setting ─────────────────────────────────────────────────

    private let howItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let stickyItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    private func refreshTriggerLabels() {
        let key = TriggerKey.current
        howItem.title = "Hold \(key.symbol): talk → dictate · \(MarkStyle.current == .loop ? "draw" : "drag") → + screenshot"
        stickyItem.title = "Point window  (double-tap \(key.symbol) · ⌃⇧N)"
    }

    // Global key monitoring needs Accessibility. Prompt once, then poll until granted.
    /// During onboarding the window's own Allow button raises the system prompt, so don't raise it here.
    private func requireAccessibility(prompt: Bool) {
        if AXIsProcessTrusted() {
            start()
            return
        }
        if prompt {
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        }
        NSLog("Point: ⚠️ Accessibility not granted. Waiting...")
        Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            NSLog("Point: ✅ Accessibility granted")
            self?.start()
        }
    }

    private func start() {
        gesture.install()
        installStickyHotkey()
        WindowSnap.shared.install(in: statusItem.menu)
        MeetingWatch.shared.start()
        Launcher.shared.install(in: statusItem.menu)
    }

    /// ⌃⇧N — alternative to double-tapping the trigger key.
    private func installStickyHotkey() {
        func isHotkey(_ e: NSEvent) -> Bool {
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            return e.keyCode == 45 && flags == [.control, .shift]
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { e in
            if isHotkey(e) { DispatchQueue.main.async { StickyNoteController.shared.toggle() } }
        }) { keyMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in
            guard isHotkey(e) else { return e }
            DispatchQueue.main.async { StickyNoteController.shared.toggle() }
            return nil
        }) { keyMonitors.append(m) }
    }
}
