// Point's window. Double-tap the trigger key (or ⌃⇧N, or the menu) opens it; Esc puts it away.
//
// Three tabs. Today is the home view: the missions with today's time and what is running or
// next (TodayTop), the to-do list from list.md, then the chats waiting and the week's reps
// (TodayBottom). Week is the review (WeekView). Notes is one note, saved on every keystroke to
// sticky.txt in Point's folder, at most 1440 characters; hold the trigger key to dictate into it.
// At the bottom of every tab is one box: type a line and it is added to the list or asked.
//
// Two sheets slide up over whichever tab is in front: the conversation with Ask Point, and the
// Claude Code chats. A slim strip above a sheet keeps the day in view (SheetStrip).
//
// The panels and Week draw a HubData (HubData.swift). This file owns the window, the list, the
// note and the box, and says where everything sits.

import Cocoa
import SwiftUI

let STICKY_FILE = POINT_DIR.appendingPathComponent("sticky.txt")
/// The to-do list Today shows. Point edits it, and so may another tool (e.g. a notebook mirror).
/// Markdown: "## " headings and "- [ ]" / "- [x]" / "- [-]" items.
let LIST_FILE = POINT_DIR.appendingPathComponent("list.md")
let NOTE_MAX_CHARS = 1440

// Frosted glass that follows light/dark; one amber dot keeps the "sticky" cue.
private let NOTE_ACCENT = NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.18, alpha: 1.0)
private let NOTE_RADIUS: CGFloat = HubLook.Corner.window

final class StickyNoteController: NSObject, NSTextViewDelegate, NSTextFieldDelegate {
    static let shared = StickyNoteController()

    private static let originKey = "stickyOrigin"
    private static let sizeKey = "stickySize"

    private var panel: StickyPanel?
    private var textView: NSTextView!
    private var counter: NSTextField!
    private var returnTo: NSRunningApplication?
    private var noteScroll: NSScrollView!
    private var listScroll: NSScrollView!
    private var listView: NSTextView!
    private var tabs: TextTabs!
    private var planButton: NSButton!
    private var viewButton: NSButton!
    private var weekButton: NSButton!
    private var meetingsButton: NSButton!
    private var newButton: NSButton!
    private var earlierButton: NSButton!
    private var closeButton: NSButton!
    private var chatButton: NSButton!
    private var recordButton: NSButton!
    private var addField: NSTextField!
    private var addBox: NSView!
    /// The line just above the box that says what a typed line did, and its one button.
    private var boxRow: NSView!
    private var boxNote: InkLine!
    private var boxButton: NSButton!
    private var listTimer: Timer?
    private var listStamp: Date?
    /// Point's one window has three tabs: Today (`list`: the to-do list between its two panels),
    /// Week and Notes. ⇧⇥ goes to the next one. The conversation (`chat`) and the Claude Code
    /// chats (`status`) are sheets that slide up over whichever tab is in front.
    enum Tab: Int, CaseIterable { case chat, list, note, status, week, gita, journal, meetings, projects, captures }
    /// The tabs, in the order the control shows them. Geeta only with its notes file.
    /// Week lives inside Today and Meetings inside Journal: each is a button in the header there.
    /// Notes went when Journal came; without a journal file, Notes and Meetings are tabs again.
    private static var bases: [Tab] {
        let meetings = MeetingsModel.shared.recording || MeetingsModel.any
        return [.list] + (Journal.on ? [.journal] : [.note] + (meetings ? [.meetings] : []))
            + (ProjectsModel.attic != nil ? [.projects] : []) + [.captures] + (Gita.on ? [.gita] : [])
    }
    /// The tab a view is under: Week under Today, Meetings (and the old Notes) under Journal.
    private static func home(_ t: Tab) -> Tab {
        switch t {
        case .week: return .list
        case .meetings, .note: return bases.contains(t) ? t : (Journal.on ? .journal : .list)
        default: return t
        }
    }
    private var chatHost: NSHostingView<AnyView>!
    private var statusHost: NSHostingView<AnyView>!
    private var topHost: NSHostingView<AnyView>!
    private var bottomHost: NSHostingView<AnyView>!
    private var weekHost: NSHostingView<AnyView>!
    private var gitaHost: NSHostingView<AnyView>!
    private var journalHost: NSHostingView<AnyView>!
    private var meetingsHost: NSHostingView<AnyView>!
    /// Projects: what you and your agents are working on (ProjectsView.swift, from attic).
    private var projectsHost: NSHostingView<AnyView>!
    /// Captures: what you said and circled, by day (CapturesView in Window.swift, narrow here).
    private var capturesHost: NSHostingView<AnyView>!
    /// The second row under the tabs: a tab's own views (Today and Week, Journal and Meetings).
    private var subTabs: TextTabs?
    private var stripHost: NSHostingView<AnyView>!
    private var sheetView: NSView!
    /// The tab in front, kept between openings and launches. A saved Chat or Status, from when
    /// those were tabs, opens on Today.
    private(set) var base: Tab = {
        let saved = Tab(rawValue: UserDefaults.standard.integer(forKey: "hubTab")) ?? .list
        return bases.contains(home(saved)) && saved != .note ? saved : .list
    }() {
        didSet { UserDefaults.standard.set(base.rawValue, forKey: "hubTab") }
    }
    /// The sheet over it: `.chat`, `.status`, or none. Kept as "hubSheet" when the window goes away (lastOpen).
    private(set) var sheet: Tab?
    /// What is in front: the sheet if one is open, else the tab.
    var tab: Tab { sheet ?? base }
    private var showingList: Bool { tab == .list }

    var isVisible: Bool { panel?.isVisible == true }
    var isKey: Bool { panel?.isKeyWindow == true }
    var frame: NSRect { panel?.frame ?? .zero }

    /// Double-tap: open on the tab you left it on, or put the window away.
    func toggle() { isVisible ? hide() : show(lastOpen) }

    func show() { show(lastOpen) }

    /// What was in front when the window last went away, sheet included (Chat or the chats),
    /// kept across launches.
    private var lastOpen: Tab {
        if let sheet { return sheet }
        let saved = UserDefaults.standard.object(forKey: "hubSheet") as? Int
        if let saved, let t = Tab(rawValue: saved), t == .chat || t == .status { return t }
        return base
    }

    /// `activate` false: comes forward without taking the keyboard (an answer arriving while you work).
    func show(_ t: Tab, activate: Bool = true) {
        if panel == nil { build() }
        if activate {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.bundleIdentifier != Bundle.main.bundleIdentifier { returnTo = front }
        }
        textView.string = load()
        restyleDone()
        let wasVisible = isVisible && !hiding
        if !wasVisible { HubModel.shared.start() }
        // Chat and the chats come up over the tab that is in front; anything else is a tab.
        if t == .chat || t == .status { go(sheet: t, slide: wasVisible) } else { go(to: t, sheet: nil, slide: wasVisible) }
        applyFloat()
        applyLook()
        hiding = false
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            panel?.makeKeyAndOrderFront(nil)
            focusTab()
        } else {
            panel?.orderFrontRegardless()
        }
        if Self.docked && !wasVisible { slideIn() }
    }

    func applyFloat() { panel?.level = Ask.floats ? .floating : .normal }

    // ─── Look and place ──────────────────────────────────────────────────────

    static let changed = Notification.Name("PointWindowLookChanged")
    private static let opacityKey = "hubOpacity", tintKey = "hubTint", dockKey = "hubDock"

    /// How see-through the whole window is: 0.4 … 1.
    static var opacity: Double {
        get { UserDefaults.standard.object(forKey: opacityKey) == nil ? 1 : min(max(UserDefaults.standard.double(forKey: opacityKey), 0.4), 1) }
        set { UserDefaults.standard.set(newValue, forKey: opacityKey); shared.applyLook() }
    }
    /// A colour washed over the frosted glass; nil keeps the plain glass.
    static var tint: NSColor? {
        get {
            if Ice.on { return Ice.now.ground }
            let parts = (UserDefaults.standard.string(forKey: tintKey) ?? "").split(separator: ",").compactMap { Double($0) }
            return parts.count == 3 ? NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1) : nil
        }
        set {
            Ice.on = false   // any other colour or theme leaves Ice tangerine
            if let c = newValue?.usingColorSpace(.sRGB) {
                UserDefaults.standard.set("\(c.redComponent),\(c.greenComponent),\(c.blueComponent)", forKey: tintKey)
            } else { UserDefaults.standard.removeObject(forKey: tintKey) }
            shared.applyLook()
        }
    }
    /// Slide in from the right edge of the screen, full height, instead of floating where you left it.
    static var docked: Bool {
        get { UserDefaults.standard.bool(forKey: dockKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: dockKey)
            if shared.isVisible { shared.panel?.orderOut(nil); shared.show(shared.tab, activate: shared.isKey) }
        }
    }

    // Text that stays readable on the glass, a tint, or a see-through window: plain white (or
    // near-black on a light tint) at fixed strengths, not the system's faint label greys.
    static var onLight: Bool {
        if Ice.on { return !Ice.isNight }
        guard let t = tint?.usingColorSpace(.sRGB) else { return false }
        return 0.299 * t.redComponent + 0.587 * t.greenComponent + 0.114 * t.blueComponent > 0.62
    }
    static var ink: NSColor { Ice.on ? Ice.now.ink : onLight ? NSColor(white: 0.08, alpha: 1) : .white }
    /// The window's flat ground for a tint: a dark tint as it used to read washed over the dark
    /// glass, a light tint as itself. nil for the plain glass.
    static var ground: NSColor? {
        if Ice.on { return Ice.now.ground }
        guard let t = tint?.usingColorSpace(.sRGB) else { return nil }
        if onLight { return t }
        let glass: CGFloat = 0.12, a: CGFloat = 0.55
        return NSColor(srgbRed: t.redComponent * a + glass * (1 - a), green: t.greenComponent * a + glass * (1 - a),
                       blue: t.blueComponent * a + glass * (1 - a), alpha: 1)
    }
    /// The one accent: the cursor, links, what needs attention. In Ice tangerine it is the main
    /// colour (baby blue at night, navy by day); the tangerine is `spark`, kept for a few marks.
    static var accent: NSColor { Ice.on ? Ice.now.primary : NOTE_ACCENT }
    /// The tangerine spark in Ice tangerine, used sparingly: the selected tab's underline, the
    /// recording dot, a chat waiting on you, one primary action. Other themes keep the amber.
    static var spark: NSColor { Ice.on ? Ice.now.spark : NOTE_ACCENT }
    /// Primary buttons, checked boxes, the caret and selection: baby blue at night, navy by day.
    /// Other themes keep the amber here.
    static var primary: NSColor { Ice.on ? Ice.now.primary : NOTE_ACCENT }
    /// A filled button's fill and its words: primary in Ice tangerine, else ink with the ground's colour.
    static var buttonFill: NSColor { Ice.on ? Ice.now.primary : ink }
    static var onButton: NSColor { Ice.on ? Ice.now.onPrimary : onLight ? .white : NSColor(white: 0.1, alpha: 1) }
    /// Inputs and cards; the hairline between rows and around the window.
    static var field: NSColor { Ice.on ? Ice.now.field : ink.withAlphaComponent(0.12) }
    static var hairline: NSColor { Ice.on ? Ice.now.hairline : ink.withAlphaComponent(HubLook.hairline) }
    static var inkHead: NSColor { ink.withAlphaComponent(0.82) }
    static var inkDone: NSColor { Ice.on ? Ice.now.faint : ink.withAlphaComponent(0.55) }
    static var inkFaint: NSColor { Ice.on ? Ice.now.soft : ink.withAlphaComponent(0.74) }   // the same strength as the panels' soft text
    /// The window's typeface: a cut of the system font. Rounded by default, easier to read at
    /// list sizes over a busy background.
    /// `pair`: Newsreader for titles and Hanken Grotesk for the rest (IceLook.swift), the default.
    enum Typeface: String, CaseIterable {
        case pair, rounded, plain, serif, mono
        var title: String { self == .pair ? "Newsreader" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        var design: NSFontDescriptor.SystemDesign {
            switch self { case .rounded: .rounded; case .plain, .pair: .default; case .serif: .serif; case .mono: .monospaced }
        }
    }
    static var typeface: Typeface {
        get { UserDefaults.standard.string(forKey: "hubFont").flatMap(Typeface.init(rawValue:)) ?? .pair }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "hubFont"); shared.applyLook() }
    }

    /// Named looks: a tint over the glass (none: the plain glass). Picking one sets the tint;
    /// any other colour is Custom.
    static let themes: [(name: String, tint: NSColor?)] = [
        ("Ice tangerine", Ice.night.ground),
        ("Glass", nil),
        ("Ocean", NSColor(srgbRed: 0.2, green: 0.3, blue: 0.55, alpha: 1)),
        ("Midnight", NSColor(srgbRed: 0.09, green: 0.11, blue: 0.2, alpha: 1)),
        ("Forest", NSColor(srgbRed: 0.13, green: 0.29, blue: 0.22, alpha: 1)),
        ("Plum", NSColor(srgbRed: 0.31, green: 0.17, blue: 0.33, alpha: 1)),
        ("Ember", NSColor(srgbRed: 0.42, green: 0.18, blue: 0.12, alpha: 1)),
        ("Saffron", NSColor(srgbRed: 0.85, green: 0.55, blue: 0.2, alpha: 1)),
        ("Sand", NSColor(srgbRed: 0.91, green: 0.86, blue: 0.77, alpha: 1)),
        ("Paper", NSColor(srgbRed: 0.96, green: 0.95, blue: 0.92, alpha: 1)),
    ]
    /// The theme the tint is now, or nil for a custom colour.
    static var theme: String? {
        if Ice.on { return "Ice tangerine" }
        let now = tint.map(LookSettings.hex)
        return themes.first { $0.tint.map(LookSettings.hex) == now }?.name
    }
    static func setTheme(_ name: String) -> Bool {
        guard let t = themes.first(where: { $0.name.lowercased() == name.lowercased().trimmingCharacters(in: .whitespaces) }) else { return false }
        if t.name == "Ice tangerine" {
            Ice.on = true
            shared.applyLook()
            return true
        }
        tint = t.tint
        return true
    }

    /// Titles: Newsreader Light in the pair, else the window's font semibold.
    static func titleFont(_ size: CGFloat) -> NSFont { HubFonts.title(size) ?? font(size, .semibold) }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        if let f = HubFonts.sans(size, HubFonts.number(weight)) { return f }
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(typeface.design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    private var tintView: NSView?
    private var windowBorder: CALayer?
    private var hiding = false

    // Today's list, with missions written: what's next on top, by day or by mission, and all of
    // it or one label. With no missions it is by day.
    enum ListOrder: String, CaseIterable {
        case next, day, mission
        var title: String { self == .next ? "Next up" : self == .day ? "By day" : "By mission" }
    }
    static var listOrder: ListOrder {
        get {
            if let saved = UserDefaults.standard.string(forKey: "listOrder").flatMap(ListOrder.init(rawValue:)) { return saved }
            // Before Next up there were two, kept as a Bool: true was by mission.
            guard UserDefaults.standard.object(forKey: "listByMission") != nil else { return .next }
            return UserDefaults.standard.bool(forKey: "listByMission") ? .mission : .day
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "listOrder"); shared.listChanged() }
    }
    /// In Next up, the rest of the list stays folded under the top few until its line is clicked.
    static var listFolded: Bool {
        get { !UserDefaults.standard.bool(forKey: "listRestShown") }
        set { UserDefaults.standard.set(!newValue, forKey: "listRestShown"); shared.listChanged() }
    }
    static var missionFilter: String? {
        get { UserDefaults.standard.string(forKey: "listMissionFilter") }
        set {
            if let newValue { UserDefaults.standard.set(newValue, forKey: "listMissionFilter") }
            else { UserDefaults.standard.removeObject(forKey: "listMissionFilter") }
            shared.listChanged()
        }
    }

    func applyLook() {
        guard let panel else { return }
        panel.alphaValue = CGFloat(Self.opacity)
        // Ice tangerine by day is drawn for light, so system controls and menus match it.
        panel.appearance = NSAppearance(named: Ice.on && !Ice.isNight ? .aqua : .darkAqua)
        windowBorder?.borderColor = (Ice.on ? Self.hairline : NSColor.white.withAlphaComponent(0.12)).cgColor
        if Self.tint != nil {
            // One flat colour, as the phone page has: nothing behind the window shows through
            // the glass and muddies it. The window's opacity setting still applies on top.
            tintView?.layer?.backgroundColor = Self.ground?.cgColor
            tintView?.isHidden = false
        } else {
            tintView?.isHidden = true
        }
        rescaleText()   // the text colour follows the tint
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// Where the docked window sits: the right edge of the screen the pointer is on.
    private func dockFrame() -> NSRect {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let w = min(max(panel?.frame.width ?? 420, 340), vf.width / 2)
        return NSRect(x: vf.maxX - w - 8, y: vf.minY + 8, width: w, height: vf.height - 16)
    }

    private func slideIn() {
        guard let panel else { return }
        let to = dockFrame()
        var from = to
        from.origin.x = to.maxX + 20
        panel.setFrame(from, display: false)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(to, display: true)
        }
    }

    /// The conversation sheet's content (AskController decides what it shows).
    func setChat(_ view: AnyView) {
        if panel == nil { build() }
        chatHost.rootView = view
        layoutHeader()
    }

    /// A conversation started or ended: the header's Chat and New buttons follow.
    func conversationChanged() { if panel != nil { layoutHeader() } }

    /// The conversation ended (New, or ended from elsewhere) and left nothing to read: no empty
    /// sheet stays up. It goes, and the cursor goes to the box.
    func conversationEnded() {
        guard sheet == .chat, isVisible, !hiding else { return }
        go(sheet: nil)
        panel?.makeFirstResponder(addField)
        // The conversation's own views settle a moment later and may drop the cursor or take it
        // into the sheet going down: it comes back to the box, unless something else has it.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.sheet == nil, let panel = self.panel, !self.boxHasCursor else { return }
            let holder = panel.firstResponder
            if holder === panel || (holder as? NSView)?.isDescendant(of: self.chatHost) == true {
                panel.makeFirstResponder(self.addField)
            }
        }
    }

    /// For testing: the box has the cursor.
    var boxHasCursor: Bool { addField?.currentEditor() != nil }

    func snapshot(to path: String) -> Bool {
        finishSlide()   // the picture shows where things end up, not a sheet half way
        guard let view = panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }

    /// For `--render-panels` only (PanelPreview): the real window on `t`, at `size`, far off any
    /// screen, drawn to `path`. `chat` replaces the conversation sheet's content first.
    func renderOffscreen(_ t: Tab, size: NSSize, chat: AnyView? = nil, to path: String) -> Bool {
        if panel == nil { build() }
        let away = NSRect(x: -20000, y: -20000, width: size.width, height: size.height)
        panel?.setFrame(away, display: false)
        show(t, activate: false)
        if let chat { chatHost.rootView = chat }
        panel?.setFrame(away, display: true)
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        panel?.contentView?.layoutSubtreeIfNeeded()
        return snapshot(to: path)
    }

    static let focusChat = Notification.Name("PointFocusChat")

    private func focusTab() {
        switch tab {
        case .note:
            panel?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        case .list, .week, .gita: panel?.makeFirstResponder(addField)
        case .journal:
            // The editor is made when its view is first laid out: a moment after the tab first shows.
            let put = { [weak self] () -> Bool in
                guard let self, let tv = JournalModel.shared.editor, tv.window === self.panel else { return false }
                self.panel?.makeFirstResponder(tv)
                return true
            }
            if !put() { DispatchQueue.main.async { _ = put() } }
        case .chat:
            panel?.makeFirstResponder(chatHost)
            // The view puts the cursor in its box; told after the switch, so a view already there hears it.
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.focusChat, object: nil) }
        case .status, .meetings, .projects, .captures: panel?.makeFirstResponder(nil)
        }
    }

    // ─── Tabs and sheets ─────────────────────────────────────────────────────

    func nextTab() { switchTab() }

    /// A tab's word in the header.
    static func tabName(_ t: Tab) -> String {
        switch t {
        case .list: return "Today"
        case .journal: return "Journal"
        case .week: return "Week"
        case .note: return "Notes"
        case .meetings: return "Meetings"
        case .projects: return "Projects"
        case .captures: return "Captures"
        case .chat: return "Chat"
        default: return "Geeta"
        }
    }
    /// Your order for the tab words, set by dragging one along the row ("tabOrder", raw values).
    /// With none saved: Today, Chat, then the rest. A tab not in it (Meetings, when it first
    /// shows) goes in at its usual place, after the saved tab that comes before it there.
    private static var savedOrder: [Tab] {
        get { (UserDefaults.standard.array(forKey: "tabOrder") as? [Int] ?? []).compactMap(Tab.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue.map(\.rawValue), forKey: "tabOrder") }
    }
    /// The tabs in the order they show, and Shift-Tab and ⌘1, ⌘2, … go.
    static var jumpOrder: [(tab: Tab, name: String)] {
        let usual = [bases[0], .chat] + bases.dropFirst()
        var order = savedOrder.filter { usual.contains($0) }
        for (i, t) in usual.enumerated() where !order.contains(t) {
            let before = usual[..<i].last { order.contains($0) }
            order.insert(t, at: before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        return order.map { ($0, tabName($0)) }
    }
    /// The tab words in this order, by name (from Chat's ⟦set: tab_order = …⟧). Tabs left out
    /// keep their order after the ones named. False if a name isn't a tab that shows.
    static func setTabOrder(_ names: [String]) -> Bool {
        let showing = jumpOrder
        var picked: [Tab] = []
        for n in names.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) where !n.isEmpty {
            guard let t = showing.first(where: { $0.name.lowercased() == n })?.tab else { return false }
            if !picked.contains(t) { picked.append(t) }
        }
        guard !picked.isEmpty else { return false }
        let order = picked + showing.map(\.tab).filter { !picked.contains($0) }
        savedOrder = order + savedOrder.filter { !order.contains($0) }
        shared.refreshTabs()
        return true
    }
    /// What the tab words' tooltip says: each tab and its key.
    static var keyHint: String {
        jumpOrder.enumerated().map { "\($1.name) \u{2318}\($0 + 1)" }.joined(separator: " \u{00B7} ")
            + " \u{2014} \u{21E7}\u{21E5} for the next one, drag a word to move it"
    }
    /// Where the word for what is in front sits in the row.
    private var selectedTabIndex: Int {
        let t = sheet == .chat ? Tab.chat : Self.home(base)
        return Self.jumpOrder.firstIndex { $0.tab == t } ?? 0
    }
    func jump(to number: Int) -> Bool {
        let order = Self.jumpOrder
        guard number >= 1, number <= order.count else { return false }
        open(order[number - 1].tab)
        focusTab()
        return true
    }
    /// A click on Chat opens your chats as the Chat button did; a key brings Chat back as you left it.
    private func open(_ t: Tab, click: Bool = false) {
        if t == .chat {
            guard sheet != .chat else { return }
            if click { AskController.shared.openChats(); show(.chat) } else { go(sheet: .chat) }
        } else {
            go(to: t, sheet: nil)
        }
    }

    /// ⇧⇥: the next word in the row, round and round. Chat comes back as you left it.
    private func switchTab() {
        let order = Self.jumpOrder
        open(order[(selectedTabIndex + 1) % order.count].tab)
        focusTab()
    }

    /// The tab words again, after one came or went or moved.
    private func refreshTabs() {
        guard let tabs else { return }
        let names = Self.jumpOrder.map(\.name)
        if names != tabs.labels {
            let right = tabs.frame.maxX
            tabs.labels = names
            tabs.sizeToFit()
            tabs.frame.origin.x = right - tabs.frame.width
            layoutHeader()
        }
        tabs.selectedSegment = selectedTabIndex
        tabs.toolTip = Self.keyHint
    }

    /// A word was dragged to a new place: keep the new order (tabs not showing keep their place).
    private func tabsReordered(_ names: [String]) {
        let showing = Self.jumpOrder
        let moved = names.compactMap { n in showing.first { $0.name == n }?.tab }
        guard moved.count == showing.count else { refreshTabs(); return }
        Self.savedOrder = moved + Self.savedOrder.filter { !moved.contains($0) }
        refreshTabs()
    }

    @objc private func tabChanged() {
        let order = Self.jumpOrder
        let at = tabs.selectedSegment
        let t = order.indices.contains(at) ? order[at].tab : .list
        if t == .chat, sheet == .chat { focusTab(); return }
        open(t, click: true)
        if t != .chat { focusTab() }
    }

    /// Esc, Close, or a click on a tab: the sheet goes back down and the tab under it is in front.
    func closeSheet() {
        guard sheet != nil else { return }
        go(sheet: nil)
        focusTab()
    }

    @objc private func closeClicked() { closeSheet() }
    func pressChat() { chatClicked() }

    /// Chat stays put: one press opens your chats, the next closes them.
    @objc private func chatClicked() {
        if sheet == .chat { closeSheet(); return }
        AskController.shared.openChats()
        show(.chat)
    }

    /// Changes what is in front: the tab, the sheet over it, or both. `slide` false when the
    /// window itself is only now appearing.
    private func go(to newBase: Tab? = nil, sheet newSheet: Tab?, slide: Bool = true) {
        if panel == nil { build() }
        finishSlide()
        let before = sheet
        let covered = baseViews.filter { !$0.isHidden }
        if let newBase { base = newBase }
        sheet = newSheet
        tabs.selectedSegment = selectedTabIndex
        applyTab()
        if slide, isVisible, !hiding, (before == nil) != (newSheet == nil) {
            slideSheet(opening: newSheet != nil, was: before, covered: covered)
        }
    }

    private func applyTab() {
        applyHidden()
        listTimer?.invalidate()
        listTimer = nil
        if sheet == .status { CodeChatsController.shared.model.start() } else { CodeChatsController.shared.model.stop() }
        if sheet == .chat { chatHost.rootView = AskController.shared.chatView() }
        if base == .journal, sheet == nil { JournalModel.shared.load() }
        // Under a sheet too, so Today is up to date when the sheet goes.
        if base == .list {
            reloadList(force: true)
            // Cheap check of the file's date while the list is on screen, so updates show up live.
            listTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.reloadList(force: false) }
        }
        styleBox()   // its hint says what the box does on this tab
        layoutHeader()
    }

    /// What a tab shows with no sheet over it.
    private var baseViews: [NSView] {
        ([topHost, listScroll, bottomHost, weekHost, gitaHost, journalHost, meetingsHost, projectsHost, capturesHost, noteScroll, counter, addBox, boxRow] as [NSView?]).compactMap { $0 }
    }

    /// Shows and hides the views for the tab and sheet as they are now.
    private func applyHidden() {
        let open = sheet != nil
        sheetView.isHidden = !open
        chatHost.isHidden = sheet != .chat
        statusHost.isHidden = sheet != .status
        listScroll.isHidden = base != .list || open
        weekHost.isHidden = base != .week || open
        gitaHost.isHidden = base != .gita || open
        Gita.inView = base == .gita
        journalHost.isHidden = base != .journal || open
        meetingsHost.isHidden = base != .meetings || open
        projectsHost.isHidden = base != .projects || open
        if capturesHost.isHidden, base == .captures, !open { CaptureStore.shared.reload() }
        capturesHost.isHidden = base != .captures || open
        noteScroll.isHidden = base != .note || open
        // The journal has its own Save: no box under it.
        addBox.isHidden = open || base == .journal || base == .meetings || base == .projects || base == .captures
        placeBoxNote()
        updateCounter()   // the counter, then the two panels and where everything sits
    }

    // A sheet comes up from the bottom edge in 0.18 s while what it covers fades, and goes back
    // the same way. The views are already where they end up: only what is drawn moves, so a
    // slide can be cut short at any point (`finishSlide`).
    private var slideEnd: (() -> Void)?
    private var slides = 0

    private func finishSlide() {
        let end = slideEnd
        slideEnd = nil
        end?()
    }

    private func slideSheet(opening: Bool, was: Tab?, covered: [NSView]) {
        guard let sheetView, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let under = opening ? covered : baseViews.filter { !$0.isHidden }
        if opening {
            under.forEach { $0.isHidden = false }
        } else {
            sheetView.isHidden = false
            (was == .status ? statusHost : chatHost)?.isHidden = false
        }
        let time = 0.18
        // Which way is down for these layers: the tabs sit in the top half, so ask them.
        let yUp = (tabs.layer?.position.y ?? .greatestFiniteMagnitude) > (tabs.superview?.layer?.bounds.midY ?? 0)
        let drop = (yUp ? -1 : 1) * sheetView.frame.height
        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = opening ? drop : 0
        move.toValue = opening ? 0 : drop
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opening ? 1 : 0
        fade.toValue = opening ? 0 : 1
        for a in [move, fade] {
            a.duration = time
            a.timingFunction = CAMediaTimingFunction(name: opening ? .easeOut : .easeIn)
            a.fillMode = .forwards
            a.isRemovedOnCompletion = false
        }
        sheetView.layer?.add(move, forKey: "sheet")
        under.forEach { $0.layer?.add(fade, forKey: "sheet") }
        slides += 1
        let this = slides
        slideEnd = { [weak self] in
            (under + [sheetView]).forEach { $0.layer?.removeAnimation(forKey: "sheet") }
            self?.applyHidden()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
            if self?.slides == this { self?.finishSlide() }
        }
    }

    // ─── Where everything sits ───────────────────────────────────────────────
    // Under the header row, placed by hand. Today: the top panel, the list, the bottom panel.
    // Week: its view. Notes: the note. Then the box, on all three. A sheet covers all of it, the
    // box too: the strip, then the conversation or the chats. The panels and the strip say how
    // tall they are (HubLive's onHeight) and the list takes what is left.

    private var topHeight: CGFloat = 0
    private var bottomHeight: CGFloat = 0
    private var stripHeight: CGFloat = 0
    private var panelsSized = false

    /// A panel, or the strip, kept up to date with the real data. It says how tall it is from
    /// inside SwiftUI's own layout, so the window moves things a moment later, not during it.
    private func hubHost<V: View>(_ height: ReferenceWritableKeyPath<StickyNoteController, CGFloat>,
                                  @ViewBuilder _ content: @escaping (HubData) -> V) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(HubLive(onHeight: { [weak self] h in
            DispatchQueue.main.async {
                guard let self, abs(self[keyPath: height] - h) > 0.5 else { return }
                self[keyPath: height] = h
                self.layoutContent()
            }
        }, content)))
        host.sizingOptions = []   // the window sizes it, not the other way round
        host.isHidden = true
        return host
    }

    private func layoutContent() {
        guard let box = addBox, let bg = box.superview, let sheetView, let counter else { return }
        let w = bg.bounds.width, h = bg.bounds.height
        let z = CGFloat(Ask.textScale)
        let m = HubLook.margin
        // Where the SwiftUI views start, right under the header row (taller at a large text size).
        let hostTop = h - max(46, ceil(tabs?.frame.height ?? 20) + 26) - subRowRoom

        // The box sits at the top, right under the header row, as tall as the text size asks, on
        // the margin like the cards, its words starting where theirs do (the field's own cell adds 2).
        // A field: 32 tall at the plain text size, its 15-point words inset like a card's.
        let boxHeight = max(HubLook.field, ceil(HubLook.Size.body * z * 1.2 + 14))
        box.frame = NSRect(x: m, y: hostTop - HubLook.Space.s - boxHeight, width: w - 2 * m, height: boxHeight)
        if let add = addField, let font = add.font {
            let line = ceil(font.ascender - font.descender) + 4
            let pad = Self.cardPad(Ask.textScale) - 2
            add.frame = NSRect(x: pad, y: floor((boxHeight - line) / 2), width: box.bounds.width - 2 * pad, height: line)
        }
        // The line that says what the box just did sits just under it, the button right after the
        // words, and takes room only while it shows. Everything else on the tab starts below.
        var contentTop = base == .journal || base == .meetings || base == .projects || base == .captures ? hostTop : box.frame.minY - HubLook.Space.l
        if boxNoteShowing, let row = boxRow, let note = boxNote, let button = boxButton {
            let small = Self.font(HubLook.Size.secondary * z)
            let lineHeight = ceil(small.ascender - small.descender)
            row.frame = NSRect(x: 20, y: box.frame.minY - 4 - (lineHeight + 8), width: w - 40, height: lineHeight + 8)
            let pill = boxPress == nil ? 0 : ceil(button.attributedTitle.size().width + 2 * HubLook.Space.m)
            let words = min(ceil(note.words.size().width) + 2, row.frame.width - (pill > 0 ? pill + 8 : 0))
            note.frame = NSRect(x: 0, y: floor((row.frame.height - lineHeight) / 2), width: max(0, words), height: lineHeight)
            button.frame = NSRect(x: note.frame.maxX + 8, y: 0, width: pill, height: row.frame.height)
            button.layer?.cornerRadius = min(row.frame.height / 2, HubLook.pill)
            contentTop = row.frame.minY - HubLook.Space.m
        }
        // The foot of the window: with the box gone to the top, the tabs run down to here.
        let shelf: CGFloat = 4
        let textTop = contentTop + 2  // the list and the note pad themselves 2 points less
        let open = sheet != nil

        // Today. A panel that says 1 point or less has nothing to show and gets no room. In a
        // window too short for all three, the bottom panel gives way while the list has under
        // three lines, then the top one if the list has not even one.
        // The first time Today is laid out after launch, the panels haven't said how tall they are
        // yet (they say it a moment after SwiftUI lays them out), and the first frame would draw
        // them over the list. Ask them now; what they say next corrects any small difference.
        if !panelsSized, base == .list, let topHost, let bottomHost {
            panelsSized = true
            let sane = { (v: CGFloat) in v.isFinite && v < h * 0.7 ? ceil(v) : 0 }
            if topHeight == 0 { topHeight = sane(topHost.fittingSize.height) }
            if bottomHeight == 0 { bottomHeight = sane(bottomHost.fittingSize.height) }
        }
        var top = topHeight > 1 ? topHeight : 0
        var bottom = bottomHeight > 1 ? bottomHeight : 0
        let line = ceil(HubLook.Size.body * z * 1.5)
        if contentTop - top - (shelf + 2 + bottom) < 3 * line { bottom = 0 }
        if contentTop - top - (shelf + 6) < line { top = 0 }
        var listBottom = bottom > 0 ? shelf + 2 + bottom : shelf + 6
        let listTop = top > 0 ? contentTop - top : textTop
        listScroll.frame = NSRect(x: 12, y: listBottom, width: w - 24, height: max(0, listTop - listBottom))
        // A list shorter than its room is only as tall as what it holds, and the bottom panel sits
        // right under it. One that runs over fills the room, the panel above the box, and fades
        // out at its foot.
        var over = false
        if base == .list {
            let held = listHeight()
            over = held > listScroll.frame.height + 0.5
            if !over {
                listBottom = listTop - held
                listScroll.frame = NSRect(x: 12, y: listBottom, width: w - 24, height: held)
            }
        }
        fadeList(over)
        // An empty panel keeps a sliver at its edge, so it can still say when it has something.
        topHost.frame = NSRect(x: 0, y: contentTop - max(top, 1), width: w, height: max(top, 1))
        let underList = bottom > 0 ? listBottom - bottom : shelf + 2
        bottomHost.frame = NSRect(x: 0, y: max(shelf + 2, underList), width: w, height: max(bottom, 1))
        // (Not while a sheet is sliding: what it covers is still fading under it.)
        if slideEnd == nil {
            let today = base == .list && !open
            topHost.isHidden = !today || (top == 0 && topHeight > 1)
            bottomHost.isHidden = !today || (bottom == 0 && bottomHeight > 1)
        }

        weekHost.frame = NSRect(x: 0, y: shelf + 2, width: w, height: max(0, contentTop - shelf - 2))
        gitaHost.frame = weekHost.frame
        // The journal runs to the bottom: it has no box.
        journalHost.frame = NSRect(x: 0, y: 10, width: w, height: max(0, hostTop - 10))
        meetingsHost.frame = journalHost.frame
        projectsHost.frame = journalHost.frame
        capturesHost.frame = journalHost.frame

        // The note ends above the box, and makes room for its count when that shows.
        counter.frame = NSRect(x: w - 108, y: shelf + 6, width: 90, height: 13)
        let noteBottom = shelf + 6 + (counter.isHidden ? 0 : 16)
        noteScroll.frame = NSRect(x: 12, y: noteBottom, width: w - 24, height: max(0, textTop - noteBottom))

        sheetView.frame = NSRect(x: 0, y: 0, width: w, height: hostTop)
        let strip = stripHeight > 1 ? stripHeight : 0
        stripHost.frame = NSRect(x: 0, y: hostTop - max(strip, 1), width: w, height: max(strip, 1))
        let under = NSRect(x: 0, y: 0, width: w, height: max(0, hostTop - strip))
        chatHost.frame = under
        statusHost.frame = under
    }

    /// Inside a card: as TodayTop pads its cards, so text on a card, in the box and on a sheet
    /// starts on one line.
    static func cardPad(_ scale: Double) -> CGFloat { HubLook.Space.m }

    /// How tall the list's lines are at its width, with the text view's own inset.
    private func listHeight() -> CGFloat {
        guard let lm = listView?.layoutManager, let tc = listView.textContainer else { return 0 }
        lm.ensureLayout(for: tc)
        var foot: CGFloat = 0
        if lm.numberOfGlyphs > 0 {
            lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { rect, _, _, _, _ in
                foot = max(foot, rect.maxY)
            }
        }
        return ceil(foot + 2 * listView.textContainerInset.height)
    }

    /// While the list runs over, its last 16 points fade out, the way the conversation fades its
    /// end, so the line under the edge is never cut through its letters.
    private func fadeList(_ on: Bool) {
        guard let layer = listScroll.layer else { return }
        let height = listScroll.bounds.height
        guard on, height > 48 else { layer.mask = nil; return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = layer.mask as? CAGradientLayer ?? CAGradientLayer()
        mask.frame = listScroll.bounds
        mask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        mask.locations = [0, NSNumber(value: Double(16 / height))]
        // Which way is down for these layers: the tabs sit in the top half, so ask them (as the sheet's slide does).
        let yUp = (tabs?.layer?.position.y ?? .greatestFiniteMagnitude) > (tabs?.superview?.layer?.bounds.midY ?? 0)
        mask.startPoint = CGPoint(x: 0.5, y: yUp ? 0 : 1)
        mask.endPoint = CGPoint(x: 0.5, y: yUp ? 1 : 0)
        layer.mask = mask
        CATransaction.commit()
    }

    // ─── The header row ──────────────────────────────────────────────────────
    // The tabs on the right and, to their left, the buttons for what is in front. Today: how the
    // list is grouped, and Plan today. Any tab: Chat, once a conversation is going, to bring it
    // back up. A sheet: Close, and for the conversation, New. Nothing else lives up there.

    /// What the View button says: the label being shown alone, else how the list is grouped.
    private static var viewTitle: String {
        if Missions.on, let f = missionFilter, Missions.labelNames().contains(f) { return f }
        return listOrder.title
    }

    /// A tab's own views, for the second row: Today and Week, Journal and Meetings. Nil when the
    /// tab in front has only the one (or a sheet is up).
    private var subFamily: [Tab]? {
        guard sheet == nil else { return nil }
        switch base {
        case .list, .week: return [.list, .week]
        case .journal, .meetings:
            return Journal.on && (MeetingsModel.shared.recording || MeetingsModel.any) ? [.journal, .meetings] : nil
        default: return nil
        }
    }
    private static let subNames: [Tab: String] = [.list: "Today", .week: "Week", .journal: "Journal", .meetings: "Meetings"]
    /// Height the second row takes from what is under the header.
    private var subRowRoom: CGFloat {
        guard subFamily != nil, let tabs else { return 0 }
        return (subTabs?.frame.height ?? ceil(tabs.frame.height * 0.85)) + 4
    }

    /// The second row, right under the tabs and ending on the same margin, in smaller words.
    private func placeSubTabs() {
        guard let tabs, let bar = tabs.superview else { return }
        guard let family = subFamily else { subTabs?.isHidden = true; return }
        let row: TextTabs
        if let subTabs { row = subTabs } else {
            row = TextTabs(labels: [], target: self, action: #selector(subTabChanged))
            row.movable = false
            row.font = NSFont.systemFont(ofSize: 9)
            row.toolTip = "This tab’s own views"
            row.autoresizingMask = [.minXMargin, .minYMargin]
            bar.addSubview(row)
            subTabs = row
        }
        let names = family.map { Self.subNames[$0] ?? "" }
        if row.labels != names { row.labels = names }
        row.selectedSegment = family.firstIndex(of: base) ?? 0
        row.sizeToFit()
        row.frame.origin = NSPoint(x: bar.bounds.width - row.frame.width - HubLook.margin, y: tabs.frame.minY - 2 - row.frame.height)
        row.isHidden = false
    }

    @objc private func subTabChanged() {
        guard let family = subFamily, let row = subTabs, family.indices.contains(row.selectedSegment) else { return }
        go(to: family[row.selectedSegment], sheet: nil)
        focusTab()
    }

    private func layoutHeader() {
        guard let tabs, let top = tabs.superview?.bounds.height, let w = tabs.superview?.bounds.width else { return }
        // The tabs end on the margin, like everything under them.
        tabs.frame.origin = NSPoint(x: w - tabs.frame.width - HubLook.margin, y: top - 12 - tabs.frame.height)
        let today = tab == .list
        let talking = AskController.shared.session != nil
        // Nearest the tabs first, each with the title it falls back to in a narrow window.
        let wanted: [(button: NSButton, show: Bool, title: String, short: String)] = [
            (closeButton, sheet != nil && sheet != .chat, "Close", "Close"),
            (newButton, sheet == .chat, "", ""),
            (earlierButton, sheet == .chat, "Earlier", "Earlier"),
            (weekButton, false, "Week", "Week"),   // in the second row now (placeSubTabs)
            (planButton, today, "Plan today", "Plan"),
            (viewButton, today && Missions.on, Self.viewTitle, "View"),
            (meetingsButton, false, "Meetings", "Meetings")]
        weekButton.state = base == .week ? .on : .off
        meetingsButton.state = base == .meetings ? .on : .off
        for b in wanted where !b.show { b.button.isHidden = true }
        let shown = wanted.filter(\.show)
        placeRecordButton(midY: tabs.frame.midY)
        // A narrow window with many tabs: the words get a little smaller (not under 9 points)
        // rather than run under the record button. Room again: back to full size.
        let tabRoom = w - HubLook.margin - (recordButton.frame.maxX + 12)
        var size: CGFloat = 11
        tabs.font = NSFont.systemFont(ofSize: size)
        tabs.sizeToFit()
        while tabs.frame.width > tabRoom, size > 9 {
            size -= 0.5
            tabs.font = NSFont.systemFont(ofSize: size)
            tabs.sizeToFit()
        }
        tabs.frame.origin = NSPoint(x: w - tabs.frame.width - HubLook.margin, y: top - 12 - tabs.frame.height)
        placeSubTabs()
        // The record circle and Chat keep the corner, so neither moves when a sheet comes or goes.
        // Chat is a word in the tabs now; its old button stays hidden.
        chatButton.isHidden = true
        earlierButton.state = AskController.shared.showingEarlier ? .on : .off
        // Room to breathe: 16 points between the buttons and the tabs, 8 between buttons.
        let left = recordButton.frame.maxX + 8
        let room = tabs.frame.minX - 16 - left
        func fits(_ titles: [String]) -> Bool {
            for (b, title) in zip(shown, titles) where b.button.title != title {
                b.button.title = title
                b.button.sizeToFit()
            }
            return shown.map(\.button.frame.width).reduce(0, +) + CGFloat(max(0, shown.count - 1)) * 8 <= room
        }
        // Too narrow for the full titles: Plan today shortens first, then the view's name.
        var short = 0
        while !fits(shown.enumerated().map { $0.offset < short ? $0.element.short : $0.element.title }), short < shown.count { short += 1 }
        var x = tabs.frame.minX - 16
        for b in shown {
            x -= b.button.frame.width
            b.button.frame.origin = NSPoint(x: x, y: round(tabs.frame.midY - b.button.frame.height / 2))
            b.button.isHidden = x < left   // still no room: the tabs stay, the extra goes
            x -= 8
        }
    }

    @objc private func recordClicked() { ScreenRecorder.shared.toggle() }
    @objc private func weekClicked() { go(to: base == .week ? .list : .week, sheet: nil); focusTab() }
    @objc private func meetingsClicked() { go(to: base == .meetings ? .journal : .meetings, sheet: nil); focusTab() }

    /// A circle; while recording, a red stop with the time so far.
    private func placeRecordButton(midY: CGFloat) {
        let recorder = ScreenRecorder.shared
        let on = recorder.state == .recording
        let symbol = NSImage(systemSymbolName: on ? "stop.circle.fill" : "record.circle", accessibilityDescription: "Record")
        recordButton.image = symbol?.withSymbolConfiguration(.init(paletteColors: on ? [.white, .systemRed] : [.systemRed]))
        let seconds = Int(Date().timeIntervalSince(recorder.began))
        recordButton.title = on ? String(format: "%d:%02d", seconds / 60, seconds % 60) : recorder.state == .saving ? "Saving\u{2026}" : ""
        recordButton.imagePosition = recordButton.title.isEmpty ? .imageOnly : .imageLeading
        recordButton.toolTip = on ? "Stop recording" : "Record your screen and voice, to show what\u{2019}s not working"
        recordButton.sizeToFit()
        recordButton.frame.origin = NSPoint(x: HubLook.margin, y: round(midY - recordButton.frame.height / 2))
    }

    /// The header's words follow the text size up to 1.4 times, and its controls go up a size
    /// past 1.3, so the row stays readable at a large text size without crowding out the tabs.
    private func styleHeader() {
        guard let tabs else { return }
        let z = CGFloat(Ask.textScale)
        let font = Self.font(HubLook.Size.secondary * min(z, 1.2))
        let size: NSControl.ControlSize = z > 1.3 ? .regular : .small
        for c in [tabs, planButton, viewButton, weekButton, meetingsButton, newButton, earlierButton, closeButton, chatButton, recordButton] as [NSControl?] {
            guard let c else { continue }
            c.controlSize = size
            c.font = font
            // One ink for every header word and symbol; the record circle keeps its red.
            if let b = c as? NSButton, b !== recordButton { b.contentTintColor = Self.ink }
            c.sizeToFit()
        }
        layoutHeader()
    }

    /// +: a fresh chat, like a new browser tab; the sheet stays up with the cursor in its field.
    /// The one you were in is kept with your earlier chats.
    @objc private func newChat() {
        AskController.shared.startFresh()
        focusTab()
    }

    @objc private func earlierClicked() { AskController.shared.toggleEarlier() }

    @objc private func planToday() { PlanTodayController.shared.show() }

    /// The View button's menu: how the list is grouped, and which label it shows.
    @objc private func viewMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for order in ListOrder.allCases {
            let item = NSMenuItem(title: order.title, action: #selector(pickGrouping(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = order.rawValue
            item.state = Self.listOrder == order ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let names = Missions.labelNames()
        let current = Self.missionFilter.flatMap { f in names.first { $0 == f } }
        for name in [nil] + names.map(Optional.some) {
            let item = NSMenuItem(title: name.map { "Only \($0)" } ?? "Everything", action: #selector(pickFilter(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = name == current ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func pickGrouping(_ sender: NSMenuItem) {
        if let order = (sender.representedObject as? String).flatMap(ListOrder.init(rawValue:)) { Self.listOrder = order }
    }
    @objc private func pickFilter(_ sender: NSMenuItem) { Self.missionFilter = sender.representedObject as? String }

    /// A click on a mission's heading: that label alone, or back to everything.
    private func toggleFilter(_ name: String) { Self.missionFilter = Self.missionFilter == name ? nil : name }

    /// For testing (`--sticky-list-shot=<png path>`): open Today, add one item through the
    /// box, optionally move a line to a section ("line>section"), save a picture, quit.
    func selfTest(savingTo path: String, move: String?) {
        showList()
        boxDid(Judge.Verdict(kind: .add, items: ["Typed in the field"], why: "self test"), line: "Typed in the field")
        if let parts = move?.components(separatedBy: ">"), parts.count == 2, let line = Int(parts[0]) {
            moveItem(line, to: parts[1])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if let view = self?.panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            exit(0)
        }
    }

    // ─── The box ─────────────────────────────────────────────────────────────
    // One line at the bottom of every tab. Return, and the judge (Judge.swift) says what the line
    // is: a change to the to-do list, made at once and named on a line above the box for a few
    // seconds, or something to ask, which opens the conversation. ⌘Return always asks.

    /// What the button on the line above the box does.
    private enum BoxButton {
        /// A line with no "add" in it went on the list: take it back and ask it.
        case askInstead(Judge.Verdict, String)
        /// Items were ticked or dropped: open them again.
        case undo(Judge.Verdict)
        var title: String { if case .undo = self { return "Undo" } else { return "Ask instead" } }
    }
    private var boxPress: BoxButton?
    private var boxSaid = ""             // the words on the line above the box
    private var boxNoteShowing = false
    private var boxNotes = 0             // counts the lines shown, so an old one's timer hides nothing newer
    private var boxWaiting: String?      // the line the judge is reading; the field shows it dimmed
    private var boxLines = 0             // counts the lines sent, so the verdict on a stopped one is dropped
    private var boxWarmed = Date.distantPast
    private var boxThen: (([String: Any]) -> Void)?   // testing: hears what came of the next line

    /// Return in the box (`ask`: ⌘Return).
    private func boxEntered(ask: Bool) {
        let then = boxThen
        boxThen = nil
        let line = addField.stringValue.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        // An empty line does nothing, and nor does a second Return while the first line is being read.
        guard boxWaiting == nil, !line.isEmpty else { then?(boxReport(boxWaiting == nil ? "empty" : "busy")); return }
        if !ask, line.range(of: #"^print( out)?( my| the)?( to-?do)?( list)?[.!]?$"#, options: [.regularExpression, .caseInsensitive]) != nil,
           line.lowercased().contains("list") {
            addField.stringValue = ""
            printList()
            then?(boxReport("print", why: "print"))
            return
        }
        if ask || base == .gita {
            boxAsk(line)
            then?(boxReport("ask", why: base == .gita ? "geeta tab" : "asked for"))
            return
        }
        boxLines += 1
        let mine = boxLines
        boxWaiting = line
        styleBox()
        Judge.routeBox(line) { [weak self] verdict in
            guard let self else { return }
            // Esc stopped it meanwhile: the line is still in the field and nothing is done.
            guard self.boxLines == mine else { then?(self.boxReport("stopped")); return }
            self.boxWaiting = nil
            self.styleBox()
            self.boxDid(verdict, line: line)
            var out = self.boxReport(verdict.kind.rawValue, verdict.items, why: verdict.why)
            out["bare"] = verdict.bare
            then?(out)
        }
    }

    /// The verdict is in: ask the line, or change the list and say so above the box. The field
    /// keeps the cursor, so several things can go in one after another.
    private func boxDid(_ v: Judge.Verdict, line: String) {
        guard v.kind != .ask else { boxAsk(line); return }
        let before = try? String(contentsOf: LIST_FILE, encoding: .utf8)
        let said = Judge.carryOut(v)   // writes the file and redraws the list
        guard (try? String(contentsOf: LIST_FILE, encoding: .utf8)) != before else {
            // Nothing changed. An item that was there already is dealt with; anything else stays
            // in the field to be sent again.
            if v.kind == .add { addField.stringValue = "" }
            showBoxNote(said ?? "Nothing to change", button: nil)
            return
        }
        addField.stringValue = ""
        let what = Self.named(v.items)
        switch v.kind {
        case .add:
            if base == .list { listView.scroll(.zero) }
            showBoxNote("Added to today: \(what)", button: v.bare && Ask.available ? .askInstead(v, line) : nil)
        case .done: showBoxNote("Ticked: \(what)", button: Self.canReopen(v.items) ? .undo(v) : nil)
        case .drop: showBoxNote("Dropped: \(what)", button: Self.canReopen(v.items) ? .undo(v) : nil)
        case .remove: showBoxNote("Removed: \(what)", button: nil)
        case .ask: break
        }
    }

    private static func named(_ items: [String]) -> String {
        items.count <= 2 ? items.joined(separator: ", ") : "\(items.count) items"
    }

    /// Can the items a line just ticked or dropped be opened again? Each has to be on the list
    /// still, closed, and the only one its words name.
    private static func canReopen(_ items: [String]) -> Bool {
        let lines = ((try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        return items.allSatisfy { item in
            guard let i = ListEdit.find(item, in: lines, kind: .undo) else { return false }
            return !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("- [ ] ")
        }
    }

    /// Sends a line to the conversation, which comes up over the tab with the answer arriving.
    private func boxAsk(_ line: String) {
        guard Ask.available else {
            showBoxNote("Ask Point is off. Turn it on in Settings.", button: nil)
            return
        }
        addField.stringValue = ""
        hideBoxNote()
        // About the app that was in front before Point, as a question said out loud would be.
        let front = NSWorkspace.shared.frontmostApplication
        let app = returnTo ?? (front?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : front)
        // The sheet first: with the conversation in front the answer arrives in it, not beside the pointer.
        show(.chat, activate: isKey)
        AskController.shared.ask(line, about: app, typed: true)
    }

    @objc private func boxButtonPressed() {
        guard let press = boxPress else { return }
        switch press {
        case .askInstead(let v, let line):
            // Takes back only the lines that add put in, and only if they are still there as added.
            _ = Judge.undo(v)
            boxAsk(line)
        case .undo(let v):
            let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
            let (out, missed) = ListEdit.apply(v.items.map { ListEdit.Change(kind: .undo, item: $0) }, to: text,
                                               today: ListPlan.heading(for: Date()))
            guard missed.isEmpty, out != text, (try? out.write(to: LIST_FILE, atomically: true, encoding: .utf8)) != nil else {
                showBoxNote("The list changed. Nothing undone.", button: nil)
                return
            }
            listChanged()
            showBoxNote("Open again: \(Self.named(v.items))", button: nil)
        }
    }

    /// Says what the box just did, on the line above it, for five seconds.
    private func showBoxNote(_ text: String, button: BoxButton?) {
        boxPress = button
        boxSaid = text
        boxNoteShowing = true
        boxNotes += 1
        let mine = boxNotes
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if self?.boxNotes == mine { self?.hideBoxNote() }
        }
        placeBoxNote()
        styleBox()
    }

    private func hideBoxNote() {
        guard boxNoteShowing else { return }
        boxNoteShowing = false
        boxPress = nil
        placeBoxNote()
        layoutContent()
    }

    /// The line and its button show only with the box, so not under a sheet.
    private func placeBoxNote() {
        boxRow.isHidden = sheet != nil || !boxNoteShowing
        boxButton.isHidden = boxPress == nil
    }

    // Return and Esc in the box. Not through the field's own action: that ends editing and
    // selects the line, and the box keeps the cursor.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === addField else { return false }
        if selector == #selector(NSResponder.insertNewline(_:)) { boxEntered(ask: false); return true }
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        // Esc stops a line that is being read, else empties the box, else does what it does anywhere.
        if boxWaiting != nil {
            boxWaiting = nil
            boxLines += 1
            styleBox()
        } else if !addField.stringValue.isEmpty {
            addField.stringValue = ""
        } else {
            escape()
        }
        return true
    }

    /// A line being read stays as it was sent.
    func controlTextDidChange(_ obj: Notification) {
        guard let line = boxWaiting, obj.object as? NSTextField === addField, addField.stringValue != line else { return }
        addField.stringValue = line
    }

    private func boxReport(_ kind: String, _ items: [String] = [], why: String = "") -> [String: Any] {
        ["kind": kind, "items": items, "why": why, "note": boxNoteShowing ? boxSaid : "",
         "button": boxNoteShowing ? boxPress?.title ?? "" : "", "text": addField.stringValue,
         "reading": boxWaiting != nil, "has_cursor": addField.currentEditor() != nil]
    }

    /// For testing (the control socket): a line typed into the box and a key pressed, both the
    /// way the keyboard does it, so what is checked is what a person gets. `then` hears what
    /// came of it; for Return, once the judge has answered.
    enum BoxKey { case enter, ask, esc }
    func typeInBox(_ line: String, key: BoxKey, then: @escaping ([String: Any]) -> Void) {
        if !isVisible || hiding { show(base, activate: false) }
        closeSheet()
        panel?.makeFirstResponder(addField)   // the cursor, without taking the keyboard from the app in front
        guard let editor = addField.currentEditor() as? NSTextView else { then(boxReport("no cursor")); return }
        editor.selectAll(nil)
        editor.insertText(line, replacementRange: editor.selectedRange())
        boxThen = then
        switch key {
        case .enter: editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case .esc: editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        case .ask:
            if let press = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                            windowNumber: panel?.windowNumber ?? 0, context: nil, characters: "\r",
                                            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                _ = panel?.performKeyEquivalent(with: press)
            }
        }
        // Still here: the key never reached Return's handler. Esc never does.
        if let left = boxThen {
            boxThen = nil
            left(boxReport(key == .esc ? "esc" : "not handled"))
        }
    }

    /// For testing: a click on the button on the line above the box.
    func pressBoxButton() -> [String: Any] {
        guard boxNoteShowing, let press = boxPress else { return boxReport("none") }
        boxButtonPressed()
        var out = boxReport("button")
        out["pressed"] = press.title
        return out
    }

    /// An item dragged onto another day: its line moves there (and the day is created if it was
    /// only the stand-in "Today" heading).
    private func moveItem(_ index: Int, to section: String) {
        if Missions.on, Self.listOrder == .mission {
            // By mission, the headings are labels: dropping an item on one sorts it there, by hand.
            guard listIfUnchanged() != nil, let words = itemText(index), let label = Missions.resolve(section) else { return }
            Missions.set(words, to: label)
            return
        }
        guard let text = listIfUnchanged() else { return }
        let out = ListPlan.build(text, today: section, carry: [index], new: [])
        guard out != text else { return }
        do { try out.write(to: LIST_FILE, atomically: true, encoding: .utf8) }
        catch { NSLog("Point: list edit failed: \(error)"); return }
        reloadList(force: true)
    }

    /// The list file changed elsewhere (Chat edited it), or how it is shown did: redraw it if
    /// Today is the tab, under a sheet too. On another tab only the panels' numbers follow.
    func listChanged() {
        guard isVisible else { return }
        if base == .list { reloadList(force: true) } else { HubModel.shared.refresh() }
    }

    /// Open the window on Today, freshly read (after Plan today rewrites the file).
    func showList() { show(.list) }

    /// list.md as last drawn. Clicks and menus carry line numbers from this text.
    private var listShown = ""

    /// list.md, but only if it's still what's on screen. Something else may have rewritten it
    /// since (the notebook does), and then a line number points at a different item: redraw instead.
    private func listIfUnchanged() -> String? {
        guard let text = try? String(contentsOf: LIST_FILE, encoding: .utf8) else { return nil }
        guard text == listShown else {
            reloadList(force: true)
            showToast("The list just changed. Try again.")
            return nil
        }
        return text
    }

    private func reloadList(force: Bool) {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: LIST_FILE.path))?[.modificationDate] as? Date
        guard force || stamp != listStamp else { return }
        listStamp = stamp
        let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
        listShown = text
        Missions.catchUp()
        Reps.look()
        layoutHeader()
        drawList()
        HubModel.shared.refresh()   // the panels count what the list holds
    }

    /// What the card above the list offers (TodayTop's Now or Next up): whether one shows, and
    /// the to-do on it. The list leaves that to-do out of its own next few.
    /// `stale`: the to-do that has sat longest, tagged with its days on its own row.
    struct ListCard: Equatable { var shows = false; var task: String?; var stale: String?; var staleDays = 0 }
    private static var listCard: ListCard {
        let d = HubModel.shared.data
        var c: ListCard
        if let now = d.now { c = ListCard(shows: true, task: now.focusing && !now.task.isEmpty ? now.task : nil) }
        else {
            let strip = d.missionsOn && !d.missions.isEmpty
            c = ListCard(shows: strip && d.next != nil, task: strip ? d.next?.task : nil)
        }
        c.stale = d.stale?.task
        c.staleDays = d.stale?.days ?? 0
        return c
    }
    private var listCardDrawn = ListCard()

    /// The list as last read, drawn again, keeping where it was scrolled to.
    private func drawList() {
        listCardDrawn = Self.listCard
        let scrollY = listScroll.contentView.bounds.origin.y
        listView.textStorage?.setAttributedString(Self.render(listShown, card: listCardDrawn))
        layoutContent()   // the list is as tall as what it holds, up to the room there is
        listView.scroll(NSPoint(x: 0, y: scrollY))
    }

    /// The panels' data changed: if the card above the list now offers something else, the list
    /// follows, so the two never show the same to-do.
    private func hubChanged() {
        if panel != nil, base == .list, Self.listCard != listCardDrawn { drawList() } else { layoutContent() }
    }

    /// A day's heading as it's shown: "Today", "Yesterday", "Tue 8 Dec". The file keeps the date.
    static func dayTitle(_ heading: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: heading) else { return heading }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        if cal.isDateInTomorrow(d) { return "Tomorrow" }
        let out = DateFormatter()
        out.dateFormat = cal.isDate(d, equalTo: Date(), toGranularity: .year) ? "EEE d MMM" : "EEE d MMM yyyy"
        return out.string(from: d)
    }

    /// Minimal markdown: headings, and items marked open, done (struck through) or dropped (faded).
    /// With missions written, each item's mark takes its mission's colour, and the list can put
    /// what's next on top, be shown by mission instead of by day, or be narrowed to one label.
    private static func render(_ text: String, card: ListCard) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let today = ListPlan.heading(for: Date())
        var section = ""
        let z = CGFloat(Ask.textScale)
        // The type scale: rows in body, labels 11 semibold spaced 0.06 em in soft ink. A row's
        // lines sit about 1.45 apart and rows 8 apart; a label is 24 under what came before and
        // 8 over what it names.
        let body = font(HubLook.Size.body * z)
        let head = font(HubLook.Size.label * z, .semibold)
        let headKern = HubLook.Size.label * z * 0.06
        let small = font(HubLook.Size.secondary * z)
        let para = NSMutableParagraphStyle(); para.lineSpacing = HubLook.leading(HubLook.Size.body * z); para.paragraphSpacing = HubLook.Space.s * z
        let headPara = NSMutableParagraphStyle(); headPara.paragraphSpacingBefore = HubLook.Space.xl; headPara.paragraphSpacing = HubLook.Space.s
        let heading = { (name: String) -> NSAttributedString in
            NSAttributedString(string: dayTitle(name).uppercased() + "\n", attributes: [
                .font: head, .kern: headKern, .foregroundColor: inkFaint, .paragraphStyle: headPara,
                ListTextView.headKey: name, ListTextView.sectionKey: name])
        }
        let missions = Missions.all()
        let labels = Missions.labelNames(missions)
        let filter = missions.isEmpty ? nil : missionFilter.flatMap { f in labels.first { $0 == f } }
        let order = missions.isEmpty ? ListOrder.day : listOrder
        let lines = text.components(separatedBy: "\n")   // split exactly as the edits do, so a line's number means the same in both

        /// One line of the file as it's drawn; nil for blanks, the title and day headings.
        /// With no section it is one of the next few on top: under no day, and not to be dragged.
        let draw = { (index: Int, section: String?) -> NSAttributedString? in
            let line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("# ") || line.hasPrefix("## ") { return nil }
            var attrs: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: ink, .paragraphStyle: para]
            if let section { attrs[ListTextView.sectionKey] = section } else { attrs[ListTextView.fixedKey] = true }
            var shown = line
            var markColor: NSColor?
            var struck = false
            for (prefix, mark) in [("- [ ] ", "○  "), ("- [x] ", "✓  "), ("- [X] ", "✓  "), ("- [-] ", "–  "), ("- ", "•  ")] where line.hasPrefix(prefix) {
                shown = mark + line.dropFirst(prefix.count)
                if mark != "•  " { attrs[ListTextView.lineKey] = index }
                if !missions.isEmpty, mark == "○  " || mark == "✓  ",
                   let label = Missions.label(for: String(line.dropFirst(prefix.count)), names: labels) {
                    let color = Missions.color(for: label, missions: missions, onLight: onLight)
                    markColor = mark == "○  " ? (color ?? inkFaint.withAlphaComponent(0.45)) : color?.withAlphaComponent(0.8)
                }
                if mark == "✓  " {
                    attrs[.foregroundColor] = inkDone
                    attrs[.font] = font(HubLook.Size.body * z)
                    struck = true
                } else if mark == "–  " {
                    attrs[.foregroundColor] = inkDone.withAlphaComponent(0.45)
                    attrs[.font] = font(HubLook.Size.body * z)
                    struck = true
                }
                break
            }
            if line.hasPrefix("> ") {
                shown = String(line.dropFirst(2))
                attrs[.foregroundColor] = inkHead
                attrs[.font] = NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)
            }
            // The to-do that has sat longest says so on its own row ("5 days"), in place of a card.
            var tag: String?
            if let stale = card.stale, !struck, attrs[ListTextView.lineKey] != nil,
               Missions.key(String(shown.dropFirst(3))) == Missions.key(stale) { tag = "  \(card.staleDays) days" }
            let drawn = NSMutableAttributedString(string: shown + (tag ?? "") + "\n", attributes: attrs)
            if let tag {
                drawn.addAttributes([.font: small, .foregroundColor: inkFaint],
                                    range: NSRange(location: (shown as NSString).length, length: (tag as NSString).length))
            }
            // The line goes through the words only, not through the mark and the gap after it.
            let words = (shown as NSString).length - 3
            if struck, words > 0 {
                drawn.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 3, length: words))
            }
            if let markColor {
                drawn.addAttributes([.foregroundColor: markColor, .font: font(HubLook.Size.body * z, .semibold)], range: NSRange(location: 0, length: 1))
            }
            return drawn
        }

        /// Items still waiting for a label, said quietly under everything. The counts themselves
        /// are on the panel above the list now.
        let sorting = { () -> NSAttributedString? in
            guard !missions.isEmpty else { return nil }
            let waiting = Missions.counts(in: text, missions: missions).unsorted
            guard waiting > 0 else { return nil }
            let notePara = NSMutableParagraphStyle(); notePara.paragraphSpacingBefore = HubLook.Space.m
            return NSAttributedString(string: "Sorting \(waiting) \(waiting == 1 ? "item" : "items")\u{2026}\n", attributes: [
                .font: small, .foregroundColor: inkFaint, .paragraphStyle: notePara])
        }

        // ── By mission: each label a heading with its open count, and only what's still open
        // under it. Click a heading to see it alone, again for everything.
        if order == .mission {
            for group in Missions.groups(in: text, missions: missions) where filter == nil || group.label == filter {
                let name = group.label ?? "Not sorted yet"
                let mission = Missions.color(for: group.label, missions: missions, onLight: onLight)
                let color = mission ?? inkHead
                let items = group.items.filter(\.open)
                if items.isEmpty, mission == nil, filter == nil { continue }   // only a mission is worth showing empty
                let h = NSMutableAttributedString(string: name.uppercased(), attributes: [.font: head, .kern: headKern, .foregroundColor: mission == nil ? inkFaint : color])
                h.append(NSAttributedString(string: "  \(items.count)", attributes: [.font: head, .foregroundColor: inkFaint]))
                h.append(NSAttributedString(string: "\n"))
                var keys: [NSAttributedString.Key: Any] = [.paragraphStyle: headPara, ListTextView.sectionKey: group.label ?? ""]
                if let label = group.label { keys[ListTextView.headKey] = label; keys[ListTextView.filterKey] = label }
                h.addAttributes(keys, range: NSRange(location: 0, length: h.length))
                out.append(h)
                // The card above already shows the next one: each to-do once. An empty mission is its heading alone.
                for item in items where card.task.map({ Missions.key($0) != Missions.key(item.text) }) ?? true {
                    if let drawn = draw(item.line, group.label ?? "") { out.append(drawn) }
                }
            }
            if out.length == 0 { out.append(NSAttributedString(string: "Nothing on the list.", attributes: [.font: body, .foregroundColor: inkHead])) }
            return out
        }

        // ── Next up: what to do next on top (one per mission first), then one line that counts
        // the open items left and folds them away. With one label shown alone this is By day.
        var onTop = Set<Int>()
        if order == .next, filter == nil {
            let next = Missions.nextUp(in: text, missions: missions, today: today)
            // The card above the list already offers one of these: it counts here, but shows once.
            var offered = card.task
            var drewTop = false
            for item in next {
                guard let drawn = draw(item.line, nil) else { continue }
                onTop.insert(item.line)
                if let o = offered, item.text == o { offered = nil; continue }
                if !drewTop {
                    out.append(NSAttributedString(string: (card.shows ? "THEN" : "NEXT") + "\n", attributes: [
                        .font: head, .kern: headKern, .foregroundColor: inkFaint, .paragraphStyle: headPara]))
                    drewTop = true
                }
                out.append(drawn)
            }
            if !onTop.isEmpty {
                let more = Missions.items(in: text).filter { $0.open && !onTop.contains($0.line) }.count
                let rest = more > 0 || lines.indices.contains { !onTop.contains($0) && draw($0, "") != nil }
                if rest {
                    let foldPara = NSMutableParagraphStyle(); foldPara.paragraphSpacingBefore = HubLook.Space.xs; foldPara.paragraphSpacing = HubLook.Space.s
                    let words = (more > 0 ? "\(more) more" : "The rest") + (listFolded ? "  \u{25BE}" : "  \u{25B4}")
                    out.append(NSAttributedString(string: words + "\n", attributes: [
                        .font: font(HubLook.Size.secondary * z, .medium), .foregroundColor: inkFaint, .paragraphStyle: foldPara, ListTextView.foldKey: true]))
                }
                if !rest || listFolded {
                    if let note = sorting() { out.append(note) }
                    return out
                }
            }
        }

        // ── By day, and under Next up the rest of the list, without what is already on top.
        // No section for today yet: a stand-in heading, so there's somewhere to drag things to.
        // Dropping on it (or adding an item) creates the real one.
        if !text.isEmpty, filter == nil, !ListPlan.hasSection(text, today: today) { out.append(heading(today)) }
        var pending: NSAttributedString?   // a day's heading, held back until one of its items is drawn (filtering)
        var drew = false
        for (index, raw) in lines.enumerated() where !onTop.contains(index) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("## ") {
                section = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                if filter == nil { out.append(heading(section)) } else { pending = heading(section) }
                continue
            }
            if let filter {
                guard let r = line.range(of: #"^- \[[ xX-]\] "#, options: .regularExpression),
                      Missions.label(for: String(line[r.upperBound...]), names: labels) == filter else { continue }
            }
            guard let drawn = draw(index, section) else { continue }
            if let h = pending { out.append(h); pending = nil }
            out.append(drawn)
            drew = true
        }
        if let filter, !drew {
            out.append(NSAttributedString(string: "Nothing under \(filter).\n", attributes: [.font: body, .foregroundColor: inkHead, .paragraphStyle: headPara]))
        } else if out.length == 0 {
            out.append(NSAttributedString(string: "Nothing on the list.", attributes: [.font: body, .foregroundColor: inkHead]))
        }
        if let note = sorting() { out.append(note) }
        return out
    }

    enum ItemState: String { case open = "[ ]", done = "[x]", dropped = "[-]" }

    /// Rewrites one item's box in list.md (nil deletes the line). Whatever keeps the list
    /// (e.g. the notebook mirror) reads the file back, so the change sticks.
    private func editListItem(_ index: Int, to state: ItemState?) {
        guard let text = listIfUnchanged() else { return }
        var lines = text.components(separatedBy: "\n")
        guard lines.indices.contains(index) else { return }
        let line = lines[index]
        guard let r = line.range(of: #"^\s*- \[[ xX-]\] "#, options: .regularExpression) else { return }
        if let state {
            lines[index] = line.replacingCharacters(in: r, with: "- \(state.rawValue) ")
        } else {
            lines.remove(at: index)
        }
        do { try lines.joined(separator: "\n").write(to: LIST_FILE, atomically: true, encoding: .utf8) }
        catch { NSLog("Point: list edit failed: \(error)"); return }
        reloadList(force: true)
    }

    private func currentState(_ index: Int) -> ItemState? {
        guard let text = try? String(contentsOf: LIST_FILE, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard lines.indices.contains(index) else { return nil }
        let l = lines[index].trimmingCharacters(in: .whitespaces)
        if l.hasPrefix("- [x]") || l.hasPrefix("- [X]") { return .done }
        if l.hasPrefix("- [-]") { return .dropped }
        return .open
    }

    @objc private func printList() {
        ListPrint.now { [weak self] said in
            self?.showBoxNote(said, button: nil)
        }
    }

    private func listMenu(for index: Int) -> NSMenu {
        let menu = NSMenu()
        let state = currentState(index)
        menu.addItem(addMenuItem(near: index))
        let edit = NSMenuItem(title: "Edit…", action: #selector(editText(_:)), keyEquivalent: "")
        edit.target = self
        edit.tag = index
        menu.addItem(edit)
        // Mission: which of your missions this item is for (Point's guess is ticked; pick another to correct it).
        let names = Missions.labelNames()
        if names.count > 2, let text = itemText(index) {
            let mission = NSMenuItem(title: "Mission", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let current = Missions.label(for: text, names: names)
            for (i, name) in names.enumerated() {
                if i == names.count - 2 { sub.addItem(.separator()) }
                let item = NSMenuItem(title: name, action: #selector(setMission(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [text, name]
                item.state = name == current ? .on : .off
                sub.addItem(item)
            }
            mission.submenu = sub
            menu.addItem(mission)
        }
        menu.addItem(.separator())
        let entries: [(String, ItemState?)] = [
            (state == .done ? "Mark open" : "Mark done", state == .done ? .open : .done),
            (state == .dropped ? "Bring back" : "Drop", state == .dropped ? .open : .dropped),
        ]
        for (title, target) in entries {
            let item = NSMenuItem(title: title, action: #selector(menuEdit(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [index, target?.rawValue ?? ""] as [Any]
            menu.addItem(item)
        }
        // Remind me in… : starts the dot's timer named after the item (it replaces a running timer).
        if let text = itemText(index) {
            let remind = NSMenuItem(title: "Remind me in…", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for m in Countdown.presets {
                let item = NSMenuItem(title: Countdown.menuTitle(minutes: m), action: #selector(remindIn(_:)), keyEquivalent: "")
                item.target = self
                item.tag = m
                item.representedObject = text
                sub.addItem(item)
            }
            sub.addItem(.separator())
            let custom = NSMenuItem(title: "Custom…", action: #selector(remindIn(_:)), keyEquivalent: "")
            custom.target = self
            custom.tag = 0
            custom.representedObject = text
            sub.addItem(custom)
            if Countdown.shared.running {
                sub.addItem(.separator())
                let note = NSMenuItem(title: "Replaces the running timer", action: nil, keyEquivalent: "")
                note.isEnabled = false
                sub.addItem(note)
            }
            remind.submenu = sub
            menu.addItem(.separator())
            // Focus on this for 25 min: one click, the same session the Now card starts.
            let start = NSMenuItem(title: "Focus on this for 25 min", action: #selector(focusNow(_:)), keyEquivalent: "")
            start.target = self
            start.representedObject = text
            menu.addItem(start)
            menu.addItem(remind)
            // Focus on this for… : the same timer, but Point watches and the dot brings you back if you drift.
            let focus = NSMenuItem(title: "Focus on this for…", action: nil, keyEquivalent: "")
            let focusSub = NSMenu()
            for m in Countdown.presets {
                let item = NSMenuItem(title: Countdown.menuTitle(minutes: m), action: #selector(focusOn(_:)), keyEquivalent: "")
                item.target = self
                item.tag = m
                item.representedObject = text
                focusSub.addItem(item)
            }
            focus.submenu = focusSub
            menu.addItem(focus)
        }
        menu.addItem(.separator())
        let del = NSMenuItem(title: "Delete", action: #selector(menuEdit(_:)), keyEquivalent: "")
        del.target = self
        del.representedObject = [index, "delete"] as [Any]
        menu.addItem(del)
        menu.addItem(.separator())
        let print = NSMenuItem(title: "Print list", action: #selector(printList), keyEquivalent: "")
        print.target = self
        menu.addItem(print)
        return menu
    }

    private func addMenuItem(near index: Int?) -> NSMenuItem {
        let add = NSMenuItem(title: "Add item…", action: #selector(addItem(_:)), keyEquivalent: "")
        add.target = self
        add.tag = index ?? -1
        return add
    }

    /// ⌘N, or Add item… in the right-click menu. The new item joins the section that was
    /// clicked (the top one otherwise), after its last open item.
    @objc private func addItem(_ sender: Any?) {
        let near = (sender as? NSMenuItem).map(\.tag).flatMap { $0 >= 0 ? $0 : nil }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = "New item"
            alert.addButton(withTitle: "Add")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            NSApp.activate(ignoringOtherApps: true)
            let ok = alert.runModal() == .alertFirstButtonReturn
            let new = field.stringValue.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            if ok, !new.isEmpty { self.insertItem(new, near: near) }
            self.panel?.makeKeyAndOrderFront(nil)
        }
    }

    private func insertItem(_ new: String, near: Int?) {
        guard let text = ListPlan.readForEdit() else { NSSound.beep(); return }
        var lines = text.components(separatedBy: "\n")
        let isHead = { (l: String) in l.hasPrefix("## ") }
        // The section: from the heading above the clicked line (or the first heading) to the next heading.
        let start = near.flatMap { n in lines.indices.contains(n) ? lines[...n].lastIndex(where: isHead) : nil }
            ?? lines.firstIndex(where: isHead)
        var at = lines.count
        if let start {
            let end = lines[(start + 1)...].firstIndex(where: isHead) ?? lines.count
            let lastOpen = lines[start..<end].lastIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- [ ] ") }
            at = (lastOpen ?? start) + 1
        } else {
            while at > 0, lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { at -= 1 }
        }
        lines.insert("- [ ] \(new)", at: at)
        do { try lines.joined(separator: "\n").write(to: LIST_FILE, atomically: true, encoding: .utf8) }
        catch { NSLog("Point: list edit failed: \(error)"); return }
        reloadList(force: true)
    }

    /// Fix an item's words (e.g. misread from a photo). The box and its state stay as they are.
    @objc private func editText(_ sender: NSMenuItem) {
        let index = sender.tag
        guard let old = itemText(index) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = "Edit item"
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.stringValue = old
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            NSApp.activate(ignoringOtherApps: true)
            let ok = alert.runModal() == .alertFirstButtonReturn
            defer { self.panel?.makeKeyAndOrderFront(nil) }   // or Esc and ⌘N stop reaching the pad
            let new = field.stringValue.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            guard ok, !new.isEmpty, new != old else { return }
            self.replaceItemText(index, with: new)
        }
    }

    private func replaceItemText(_ index: Int, with new: String) {
        guard let text = listIfUnchanged() else { return }
        var lines = text.components(separatedBy: "\n")
        guard lines.indices.contains(index),
              let r = lines[index].range(of: #"^\s*- \[[ xX-]\] "#, options: .regularExpression) else { return }
        lines[index] = String(lines[index][..<r.upperBound]) + new
        do { try lines.joined(separator: "\n").write(to: LIST_FILE, atomically: true, encoding: .utf8) }
        catch { NSLog("Point: list edit failed: \(error)"); return }
        reloadList(force: true)
    }

    @objc private func remindIn(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        if sender.tag > 0 {
            Countdown.shared.start(minutes: sender.tag, label: text)
            showToast("\(text) in \(Countdown.menuTitle(minutes: sender.tag))")
        } else {
            DispatchQueue.main.async { Countdown.askCustom(label: text) }
        }
    }

    @objc private func focusOn(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        FocusSession.shared.start(label: text, minutes: sender.tag, fromList: true)
    }

    @objc private func focusNow(_ sender: NSMenuItem) {
        if let text = sender.representedObject as? String { HubActions.start(text) }
    }

    /// The item's words, without its box.
    private func itemText(_ index: Int) -> String? {
        guard let text = try? String(contentsOf: LIST_FILE, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard lines.indices.contains(index),
              let r = lines[index].range(of: #"^\s*- \[[ xX-]\] "#, options: .regularExpression) else { return nil }
        return String(lines[index][r.upperBound...]).trimmingCharacters(in: .whitespaces)
    }

    @objc private func setMission(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        Missions.set(pair[0], to: pair[1])   // posts Missions.changed, which redraws the list
    }

    @objc private func menuEdit(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Any], let index = pair[0] as? Int, let raw = pair[1] as? String else { return }
        editListItem(index, to: raw == "delete" ? nil : ItemState(rawValue: raw))
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        save()
        UserDefaults.standard.set(sheet?.rawValue ?? -1, forKey: "hubSheet")   // lastOpen
        if Self.docked {
            hiding = true
            var out = panel.frame
            out.origin.x = out.maxX + 20
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().setFrame(out, display: true)
            }, completionHandler: { [weak self] in
                guard let self, self.hiding else { return }   // shown again meanwhile
                self.hiding = false
                self.panel?.orderOut(nil)
                self.dropSheet()
            })
        } else {
            UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
            UserDefaults.standard.set(NSStringFromSize(panel.frame.size), forKey: Self.sizeKey)
            panel.orderOut(nil)
            dropSheet()
        }
        listTimer?.invalidate()
        listTimer = nil
        CodeChatsController.shared.model.stop()
        HubModel.shared.stop()
        returnTo?.activate()
        returnTo = nil
    }

    /// Esc and ⌘W: a sheet goes first, then the window.
    private func escape() { if sheet != nil { closeSheet() } else { hide() } }

    /// The window is away: the next time it opens on its tab, with no sheet over it.
    private func dropSheet() {
        finishSlide()
        guard sheet != nil else { return }
        sheet = nil
        applyHidden()
        layoutHeader()
    }

    // ─── Persistence ─────────────────────────────────────────────────────────

    /// A spoken note: a new first line on the pad, so it's the first thing seen and never the
    /// part cut off at the size limit. Returns how to take it back, or nil if it couldn't be saved.
    func addNote(_ note: String) -> (() -> Void)? {
        let line = note.replacingOccurrences(of: "\n", with: " ")
        let before = isVisible ? (textView?.string ?? load()) : load()
        let after = String((line + (before.isEmpty ? "" : "\n") + before).prefix(NOTE_MAX_CHARS))
        guard write(after) else { return nil }
        return { [weak self] in
            guard let self else { return }
            let now = self.isVisible ? (self.textView?.string ?? self.load()) : self.load()
            // Take back only the line itself, in case the pad was edited in between.
            let restored = now.hasPrefix(line + "\n") ? String(now.dropFirst(line.count + 1)) : (now == line ? "" : now)
            _ = self.write(restored)
        }
    }

    private func write(_ text: String) -> Bool {
        do {
            try FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
            try text.write(to: STICKY_FILE, atomically: true, encoding: .utf8)
        } catch {
            NSLog("Point: sticky save failed: \(error)")
            return false
        }
        if isVisible { textView?.string = text }
        return true
    }

    private func load() -> String {
        let text = (try? String(contentsOf: STICKY_FILE, encoding: .utf8)) ?? ""
        return String(text.prefix(NOTE_MAX_CHARS))
    }

    private func save() {
        guard let textView else { return }
        do {
            try FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
            try textView.string.write(to: STICKY_FILE, atomically: true, encoding: .utf8)
        } catch {
            NSLog("Point: sticky save failed: \(error)")
        }
    }

    /// Last position the pad was left at, if it's still on a connected screen.
    private func savedOrigin(for size: NSSize) -> NSPoint? {
        guard let s = UserDefaults.standard.string(forKey: Self.originKey) else { return nil }
        let p = NSPointFromString(s)
        let frame = NSRect(origin: p, size: size)
        return NSScreen.screens.contains { $0.visibleFrame.intersects(frame) } ? p : nil
    }

    // ─── UI ──────────────────────────────────────────────────────────────────

    private func build() {
        // Drag any edge to resize; the size is kept between openings.
        let minSize = NSSize(width: 320, height: 180)
        var size = NSSize(width: 440, height: 340)
        if let saved = UserDefaults.standard.string(forKey: Self.sizeKey).map(NSSizeFromString),
           saved.width >= minSize.width, saved.height >= minSize.height { size = saved }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let origin = savedOrigin(for: size)
            ?? NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2 + vf.height * 0.12)

        let p = StickyPanel(contentRect: NSRect(origin: origin, size: size),
                            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        p.level = Ask.floats ? .floating : .normal
        p.appearance = NSAppearance(named: .darkAqua)   // the conversation is drawn for dark
        p.minSize = minSize
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        // Appear on whatever Space you're on (incl. over full-screen apps).
        // Note: .canJoinAllSpaces + .moveToActiveSpace together throws — keep only one.
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.onEscape = { [weak self] in self?.escape() }
        p.onToggleDone = { [weak self] in self?.toggleDone() }
        p.onShiftTab = { [weak self] in self?.switchTab() }
        p.onAskReturn = { [weak self] in
            guard let self, self.addField.currentEditor() != nil else { return false }
            self.boxEntered(ask: true)
            return true
        }
        p.onNew = { [weak self] in
            guard let self else { return false }
            if self.tab == .chat { self.newChat(); return true }
            if self.sheet == nil { self.panel?.makeFirstResponder(self.addField); return true }
            return false
        }

        let bg = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        bg.autoresizingMask = [.width, .height]
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.maskImage = Self.roundedMask(radius: NOTE_RADIUS)
        bg.wantsLayer = true
        bg.layer?.cornerRadius = NOTE_RADIUS
        bg.layer?.borderWidth = 0.5
        bg.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        windowBorder = bg.layer
        // The chosen colour, washed over the glass (Settings → Point's window).
        // A view, not a sublayer, so everything added after it draws on top.
        let wash = NSView(frame: bg.bounds)
        wash.autoresizingMask = [.width, .height]
        wash.wantsLayer = true
        wash.isHidden = true
        bg.addSubview(wash)
        tintView = wash

        // Text starts 20 points in on every tab: 12 here, 3 of inset, 5 the text view pads by itself.
        // (layoutContent places everything under the header row, here and whenever the window,
        // the text size or a panel's height changes.)
        let scroll = NSScrollView(frame: NSRect(x: 12, y: 12, width: size.width - 24, height: size.height - 48))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder

        let tv = NSTextView(frame: scroll.contentView.bounds)
        tv.autoresizingMask = [.width]
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.font = Self.font(HubLook.Size.body * CGFloat(Ask.textScale))
        tv.textColor = Self.ink
        NotificationCenter.default.addObserver(forName: Ask.textScaleChanged, object: nil, queue: .main) { [weak self] _ in
            self?.rescaleText()
        }
        NotificationCenter.default.addObserver(forName: Missions.changed, object: nil, queue: .main) { [weak self] _ in
            self?.listChanged()
        }
        tv.textColor = Self.ink
        tv.insertionPointColor = Self.primary
        tv.selectedTextAttributes = [.backgroundColor: Self.primary.withAlphaComponent(0.3)]
        tv.textContainerInset = NSSize(width: 3, height: 4)
        tv.defaultParagraphStyle = Self.notePara
        tv.typingAttributes[.paragraphStyle] = Self.notePara
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.delegate = self
        scroll.documentView = tv
        bg.addSubview(scroll)
        noteScroll = scroll

        let listScroll = NSScrollView(frame: scroll.frame)
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.scrollerStyle = .overlay
        listScroll.borderType = .noBorder
        let lv = ListTextView(frame: listScroll.contentView.bounds)
        lv.onTick = { [weak self] i in
            guard let self else { return }
            self.editListItem(i, to: self.currentState(i) == .open ? .done : .open)
        }
        lv.onMove = { [weak self] i, section in self?.moveItem(i, to: section) }
        lv.onFilter = { [weak self] name in self?.toggleFilter(name) }
        lv.onFold = { StickyNoteController.listFolded.toggle() }
        lv.onMenu = { [weak self] i in
            guard let self else { return nil }
            if let i { return self.listMenu(for: i) }
            let menu = NSMenu()
            menu.addItem(self.addMenuItem(near: nil))
            return menu
        }
        lv.autoresizingMask = [.width]
        lv.isEditable = false
        lv.isSelectable = true
        lv.drawsBackground = false
        lv.textContainerInset = NSSize(width: 3, height: 4)
        // As tall as its lines and no taller, so a short list can be given just that (layoutContent).
        lv.minSize = .zero
        lv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        lv.isVerticallyResizable = true
        listScroll.documentView = lv
        listScroll.isHidden = true
        bg.addSubview(listScroll)
        self.listScroll = listScroll

        // The two panels around Today's list, and the Week tab. Each draws the same data
        // (HubData.swift) and says how tall it is, so the list can take what is left.
        topHost = hubHost(\.topHeight) { TodayTop(data: $0) }
        bottomHost = hubHost(\.bottomHeight) { TodayBottom(data: $0) }
        weekHost = NSHostingView(rootView: AnyView(WeekLive()))
        weekHost.sizingOptions = []
        weekHost.isHidden = true
        gitaHost = NSHostingView(rootView: AnyView(GitaView()))
        gitaHost.sizingOptions = []
        gitaHost.isHidden = true
        journalHost = NSHostingView(rootView: AnyView(JournalView()))
        journalHost.sizingOptions = []
        journalHost.isHidden = true
        meetingsHost = NSHostingView(rootView: AnyView(MeetingsView()))
        meetingsHost.sizingOptions = []
        meetingsHost.isHidden = true
        projectsHost = NSHostingView(rootView: AnyView(ProjectsView()))
        projectsHost.sizingOptions = []
        projectsHost.isHidden = true
        capturesHost = NSHostingView(rootView: AnyView(CapturesView(compact: true).environmentObject(CaptureStore.shared)))
        capturesHost.sizingOptions = []
        capturesHost.isHidden = true
        for host in [topHost, bottomHost, weekHost, gitaHost, journalHost, meetingsHost, projectsHost, capturesHost] { bg.addSubview(host!) }

        // The box at the bottom of every tab: type, Return, and the line is added to today's list
        // or asked ("The box", above). Drawn like Chat's field: a soft fill, no bezel, the text
        // size of the list (styleBox sets the font and colours, layoutContent its place).
        let box = NSView(frame: NSRect(x: 12, y: 12, width: size.width - 24, height: 34))
        box.wantsLayer = true
        box.layer?.cornerRadius = HubLook.Corner.medium
        box.isHidden = true
        let add = BoxField(frame: box.bounds.insetBy(dx: 6, dy: 8))
        add.isBordered = false
        add.isBezeled = false
        add.drawsBackground = false
        add.focusRingType = .none
        add.usesSingleLineMode = true
        add.cell?.isScrollable = true
        add.cell?.wraps = false
        add.delegate = self
        add.cell?.sendsActionOnEndEditing = false
        add.autoresizingMask = [.width]
        add.onFocus = { [weak self] in
            // The Mac's model is slow on its first line: load it as the box takes the keyboard.
            guard let self, Date().timeIntervalSince(self.boxWarmed) > 30 else { return }
            self.boxWarmed = Date()
            Judge.prewarm()
        }
        box.addSubview(add)
        bg.addSubview(box)
        addField = add
        addBox = box
        // What the box just did, on one line above it, and the button that takes it back.
        let row = NSView(frame: .zero)
        row.wantsLayer = true
        row.isHidden = true
        bg.addSubview(row)
        boxRow = row
        let said = InkLine(frame: .zero)
        row.addSubview(said)
        boxNote = said
        let press = PillButton(title: "", target: self, action: #selector(boxButtonPressed))
        press.isBordered = false
        press.wantsLayer = true
        press.refusesFirstResponder = true   // a click on it leaves the cursor in the box
        row.addSubview(press)
        boxButton = press
        listView = lv

        // The sheet: everything under the header row, over the tab and the box. At its top the
        // strip (the day in one line), under it the conversation or the Claude Code chats.
        let over = NSView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height - 46))
        over.isHidden = true
        bg.addSubview(over)
        sheetView = over
        stripHost = hubHost(\.stripHeight) { SheetStrip(data: $0) }
        stripHost.isHidden = false
        over.addSubview(stripHost)
        func host() -> NSHostingView<AnyView> {
            let h = NSHostingView(rootView: AnyView(EmptyView()))
            h.frame = over.bounds
            h.isHidden = true
            over.addSubview(h)
            return h
        }
        chatHost = host()
        statusHost = host()
        statusHost.rootView = AnyView(ChatsCard(model: CodeChatsController.shared.model))

        let tabs = TextTabs(labels: Self.jumpOrder.map(\.name), target: self, action: #selector(tabChanged))
        tabs.selectedSegment = selectedTabIndex
        tabs.reordered = { [weak self] in self?.tabsReordered($0) }
        tabs.sizeToFit()
        tabs.frame.origin = NSPoint(x: size.width - tabs.frame.width - HubLook.margin, y: size.height - 12 - tabs.frame.height)
        tabs.autoresizingMask = [.minXMargin, .minYMargin]
        bg.addSubview(tabs)
        self.tabs = tabs
        tabs.toolTip = Self.keyHint
        // Meetings shows up as a tab with the first meeting.
        NotificationCenter.default.addObserver(forName: MeetingsModel.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshTabs()
        }

        // What is in front offers, to the left of the tabs (layoutHeader places and shows them).
        // Today: Plan today builds today's section from earlier days' open items plus new ones, and
        // the other button says how the list is grouped and changes it. A sheet: Close, and New for
        // the conversation. Chat brings a conversation that is going back up.
        func action(_ title: String, _ selector: Selector) -> NSButton {
            let b = HeaderButton(title: title, target: self, action: selector)   // its size and font: styleHeader
            b.autoresizingMask = [.minXMargin, .minYMargin]
            b.isHidden = true
            bg.addSubview(b)
            return b
        }
        planButton = action("Plan today", #selector(planToday))
        weekButton = action("Week", #selector(weekClicked))
        weekButton.setButtonType(.pushOnPushOff)
        weekButton.toolTip = "The week: open it over Today, press again to go back"
        meetingsButton = action("Meetings", #selector(meetingsClicked))
        meetingsButton.setButtonType(.pushOnPushOff)
        meetingsButton.toolTip = "Your meeting notes: open them over the journal, press again to go back"
        viewButton = action("By day", #selector(viewMenu(_:)))
        newButton = action("", #selector(newChat))
        newButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New chat")
        newButton.imagePosition = .imageOnly
        newButton.toolTip = "New chat (\u{2318}N)"
        earlierButton = action("Earlier", #selector(earlierClicked))
        earlierButton.setButtonType(.pushOnPushOff)
        earlierButton.toolTip = "Your earlier chats"
        closeButton = action("Close", #selector(closeClicked))
        closeButton.toolTip = "Close this (Esc)"
        chatButton = action("Chat", #selector(chatClicked))
        chatButton.toolTip = "Open or close your chats (\u{2318}\((Self.jumpOrder.firstIndex { $0.tab == .chat } ?? 1) + 1))"
        chatButton.setButtonType(.pushOnPushOff)
        chatButton.autoresizingMask = [.maxXMargin, .minYMargin]
        chatButton.isHidden = true
        // Top left, always there: record the screen and your voice.
        recordButton = action("", #selector(recordClicked))
        recordButton.autoresizingMask = [.maxXMargin, .minYMargin]
        recordButton.imagePosition = .imageLeading
        recordButton.isHidden = false
        NotificationCenter.default.addObserver(forName: ScreenRecorder.changed, object: nil, queue: .main) { [weak self] _ in
            self?.layoutHeader()
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: p, queue: .main) { [weak self] _ in
            self?.layoutHeader()
            self?.layoutContent()
        }
        NotificationCenter.default.addObserver(forName: HubModel.changed, object: nil, queue: .main) { [weak self] _ in
            self?.hubChanged()
        }

        let count = NSTextField(labelWithString: "")
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        count.alignment = .right
        count.frame = NSRect(x: size.width - 108, y: 12, width: 90, height: 13)
        count.isHidden = true
        bg.addSubview(count)

        p.contentView = bg
        panel = p
        textView = tv
        counter = count
        styleHeader()
        styleBox()
    }

    /// The note's lines breathe with the text size.
    private static var notePara: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = HubLook.leading(HubLook.Size.body * CGFloat(Ask.textScale))
        return p
    }

    /// The box follows the text size and the tint; what is above it ends where the box begins.
    private func styleBox() {
        guard let box = addBox, let add = addField, let note = boxNote, let button = boxButton else { return }
        let z = CGFloat(Ask.textScale)
        let font = Self.font(HubLook.Size.body * z)
        add.font = font
        // A line the judge is reading stays in the field, dimmed, until it has said what it is.
        let colour = boxWaiting == nil ? Self.ink : Self.inkFaint
        add.textColor = colour
        if let editor = add.currentEditor() as? NSTextView {
            editor.textColor = colour
            editor.typingAttributes[.foregroundColor] = colour
        }
        add.placeholderAttributedString = NSAttributedString(string: base == .gita ? "Ask about this verse, then Return" : "Ask, or add a to-do, then Return", attributes: [.font: font, .foregroundColor: Self.inkFaint])
        let fill = Self.field.cgColor
        box.layer?.backgroundColor = fill
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        note.words = NSAttributedString(string: boxSaid, attributes: [
            .font: Self.font(HubLook.Size.secondary * z), .foregroundColor: Self.inkFaint, .paragraphStyle: cut])
        button.attributedTitle = NSAttributedString(string: boxPress?.title ?? "", attributes: [
            .font: Self.font(HubLook.Size.secondary * z, .medium), .foregroundColor: Self.ink])
        button.layer?.backgroundColor = fill
        layoutContent()
    }

    /// Stretchable rounded-rect mask so the frosted glass gets real rounded corners.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let d = radius * 2 + 1
        let img = NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }

    private func updateCounter() {
        let n = textView.string.count
        // the count only matters near the cap; stay out of the way until then
        counter.isHidden = tab != .note || n < NOTE_MAX_CHARS * 8 / 10
        counter.stringValue = "\(NOTE_MAX_CHARS - n) left"
        counter.textColor = n >= NOTE_MAX_CHARS ? .systemRed : .tertiaryLabelColor
        // The note runs down to the box until the count shows; then it makes room for it.
        layoutContent()
    }

    // Hard cap at NOTE_MAX_CHARS (handles typing, paste, and dictation).
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange,
                  replacementString text: String?) -> Bool {
        guard let text else { return true }
        let current = textView.string as NSString
        let next = current.replacingCharacters(in: range, with: text)
        if next.count <= NOTE_MAX_CHARS { return true }
        let room = NOTE_MAX_CHARS - (current.length - range.length)
        if room > 0 { textView.insertText(String(text.prefix(room)), replacementRange: range) }
        NSSound.beep()
        return false
    }

    func textDidChange(_ notification: Notification) {
        restyleDone()
        updateCounter()
        save()
    }

    // ─── Done lines (⌘L) ─────────────────────────────────────────────────────
    // A line is "done" when it starts with DONE_MARK. Stored as plain text in
    // sticky.txt, so it survives relaunches; strikethrough is applied on display.

    private static let doneMark = "✓ "

    /// Toggle done on every line touched by the selection (or the caret's line).
    func toggleDone() {
        guard tab == .note, let tv = textView else { return }   // ⌘L is for the note, not the list
        let text = tv.string as NSString
        var lines: [NSRange] = []
        var loc = text.lineRange(for: tv.selectedRange()).location
        let end = NSMaxRange(text.lineRange(for: tv.selectedRange()))
        repeat {
            let line = text.lineRange(for: NSRange(location: loc, length: 0))
            lines.append(line)
            loc = NSMaxRange(line)
        } while loc < end
        // A trailing empty line after the last newline still counts when the caret sits there.
        let nonEmpty = lines.filter { text.substring(with: $0).trimmingCharacters(in: .whitespacesAndNewlines) != "" }
        guard !nonEmpty.isEmpty else { return }
        // If every touched line is done, un-mark them all; otherwise mark the rest.
        let allDone = nonEmpty.allSatisfy { text.substring(with: $0).hasPrefix(Self.doneMark) }
        let mark = Self.doneMark as NSString
        tv.undoManager?.beginUndoGrouping()
        for line in nonEmpty.reversed() {
            let isDone = text.substring(with: line).hasPrefix(Self.doneMark)
            if allDone && isDone {
                let r = NSRange(location: line.location, length: mark.length)
                if tv.shouldChangeText(in: r, replacementString: "") {
                    tv.textStorage?.replaceCharacters(in: r, with: "")
                    tv.didChangeText()
                }
            } else if !allDone && !isDone {
                let r = NSRange(location: line.location, length: 0)
                if tv.shouldChangeText(in: r, replacementString: Self.doneMark) {
                    tv.textStorage?.replaceCharacters(in: r, with: Self.doneMark)
                    tv.didChangeText()
                }
            }
        }
        tv.undoManager?.endUndoGrouping()
        tv.undoManager?.setActionName("Toggle Done")
        restyleDone()
    }

    /// ⌘+ / ⌘−: the note and the list follow the conversation's text size.
    private func rescaleText() {
        guard let tv = textView else { return }
        tv.font = Self.font(HubLook.Size.body * CGFloat(Ask.textScale))
        tv.textColor = Self.ink
        tv.insertionPointColor = Self.primary
        tv.selectedTextAttributes = [.backgroundColor: Self.primary.withAlphaComponent(Ice.on ? 0.35 : 0.3)]
        tv.defaultParagraphStyle = Self.notePara
        tv.typingAttributes[.paragraphStyle] = Self.notePara
        restyleDone()
        styleHeader()
        styleBox()
        if base == .list { reloadList(force: true) }
    }

    /// Strike through and dim done lines; everything else gets the normal style.
    private func restyleDone() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let text = storage.string as NSString
        let all = NSRange(location: 0, length: text.length)
        let font = tv.font ?? NSFont.systemFont(ofSize: 14)
        storage.beginEditing()
        storage.removeAttribute(.strikethroughStyle, range: all)
        storage.addAttribute(.foregroundColor, value: Self.ink, range: all)
        storage.addAttribute(.font, value: font, range: all)
        storage.addAttribute(.paragraphStyle, value: Self.notePara, range: all)
        text.enumerateSubstrings(in: all, options: .byLines) { sub, range, _, _ in
            guard let sub, sub.hasPrefix(Self.doneMark) else { return }
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            storage.addAttribute(.foregroundColor, value: Self.inkDone, range: range)
        }
        storage.endEditing()
        // New typing never inherits the struck style.
        tv.typingAttributes[.strikethroughStyle] = nil
        tv.typingAttributes[.foregroundColor] = Self.ink
    }
}

/// A sheet's content on a card, so it reads as something laid over the tab: the soft fill the
/// panels' cards use, on the margin, 10 points under the strip. `below` is the room under it: the
/// window's edge, or none when the sheet's own field follows.
struct SheetCard<Content: View>: View {
    var below: CGFloat = HubLook.Space.m
    /// Straight on the window's ground, edge to edge, as a chat is: no card behind it.
    var plain = false
    @ViewBuilder var content: Content
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        if plain {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, HubLook.Space.xs).padding(.bottom, below)
        } else {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.radius))
                .clipShape(RoundedRectangle(cornerRadius: HubLook.radius))
                .padding(.horizontal, HubLook.margin).padding(.top, HubLook.Space.m).padding(.bottom, below)
        }
    }
}

/// The chats sheet. The chats pad themselves to the window's margin; on the card that is taken
/// back to the card's own padding.
private struct ChatsCard: View {
    @ObservedObject var model: CodeChatsModel
    @AppStorage(Ask.textScaleKey) private var scale = 1.0

    var body: some View {
        let pad = StickyNoteController.cardPad(scale)
        SheetCard { StatusView(model: model).padding(.horizontal, pad - HubLook.margin).padding(.top, max(0, pad - 4)) }
    }
}

/// The Week tab, kept up to date with the real data. Not through HubLive: that gives a view the
/// height it asks for, and this one fills the room it is given and scrolls.
private struct WeekLive: View {
    @ObservedObject private var model = HubModel.shared
    var body: some View { WeekView(data: model.data) }
}

/// Today's list: a click on an item ticks it, a right-click offers drop and delete.
final class ListTextView: NSTextView {
    static let lineKey = NSAttributedString.Key("pointListLine")
    /// On every line: the heading it sits under. `headKey` marks the heading lines themselves.
    static let sectionKey = NSAttributedString.Key("pointListSection")
    static let headKey = NSAttributedString.Key("pointListHead")
    /// On a mission's heading: a click shows that label alone.
    static let filterKey = NSAttributedString.Key("pointListFilter")
    /// On the next few items on top (Next up): they tick like any other, and stay where they are.
    static let fixedKey = NSAttributedString.Key("pointListFixed")
    /// On the line under them that counts the rest: a click folds or unfolds it.
    static let foldKey = NSAttributedString.Key("pointListFold")
    var onFilter: ((String) -> Void)?
    var onFold: (() -> Void)?
    var onTick: ((Int) -> Void)?
    var onMove: ((Int, String) -> Void)?
    var onMenu: ((Int?) -> NSMenu?)?

    // A press on an item is a tick if the mouse stays put, and a drag to another day if it moves.
    private var press: (line: Int, section: String, at: NSPoint, range: NSRange, fixed: Bool)?
    private var dragging = false
    private var strayed = false     // the mouse left an item that can't be dragged: no tick either
    private var target: String?

    private func charIndex(at event: NSEvent) -> Int? {
        let p = convert(event.locationInWindow, from: nil)
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let glyph = lm.glyphIndex(for: NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y), in: tc)
        return min(lm.characterIndexForGlyph(at: glyph), storage.length - 1)
    }

    private func clearMarks() {
        guard let lm = layoutManager, let storage = textStorage else { return }
        let all = NSRange(location: 0, length: storage.length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
    }

    /// While dragging: the picked-up line fades and the day under the pointer lights up.
    private func mark(target section: String?) {
        guard let lm = layoutManager, let storage = textStorage, let press else { return }
        clearMarks()
        lm.addTemporaryAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, forCharacterRange: press.range)
        guard let section, section != press.section else { return }
        storage.enumerateAttribute(Self.headKey, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value as? String == section else { return }
            lm.addTemporaryAttribute(.backgroundColor, value: StickyNoteController.primary.withAlphaComponent(0.35), forCharacterRange: range)
            lm.addTemporaryAttribute(.foregroundColor, value: StickyNoteController.ink, forCharacterRange: range)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press else { super.mouseDragged(with: event); return }
        let p = convert(event.locationInWindow, from: nil)
        if !dragging {
            guard hypot(p.x - press.at.x, p.y - press.at.y) > 5 else { return }
            if press.fixed { strayed = true; return }
            dragging = true
            NSCursor.closedHand.set()
        }
        autoscroll(with: event)
        target = charIndex(at: event).flatMap { textStorage?.attribute(Self.sectionKey, at: $0, effectiveRange: nil) as? String }
        mark(target: target)
    }

    override func mouseUp(with event: NSEvent) {
        guard let press else { super.mouseUp(with: event); return }
        let moved = dragging, to = target, off = strayed
        self.press = nil; dragging = false; target = nil; strayed = false
        clearMarks()
        NSCursor.pointingHand.set()
        if off { return }
        if !moved { onTick?(press.line) }
        else if let to, to != press.section { onMove?(press.line, to) }
    }

    private func line(at event: NSEvent) -> Int? {
        let p = convert(event.locationInWindow, from: nil)
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let inContainer = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: inContainer, in: tc)
        // Only count clicks that land on the line itself, not the empty space below the list.
        guard lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).contains(inContainer) else { return nil }
        let char = lm.characterIndexForGlyph(at: glyph)
        guard char < storage.length else { return nil }
        return storage.attribute(Self.lineKey, at: char, effectiveRange: nil) as? Int
    }

    /// The label under the pointer, if the click landed on one.
    private func filterName(at event: NSEvent) -> String? {
        let p = convert(event.locationInWindow, from: nil)
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let inContainer = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: inContainer, in: tc)
        guard lm.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).insetBy(dx: -4, dy: 0).contains(inContainer) else { return nil }
        let char = lm.characterIndexForGlyph(at: glyph)
        guard char < storage.length else { return nil }
        return storage.attribute(Self.filterKey, at: char, effectiveRange: nil) as? String
    }

    /// The click landed on the line that folds the rest, anywhere along it.
    private func onFoldLine(_ event: NSEvent) -> Bool {
        let p = convert(event.locationInWindow, from: nil)
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0 else { return false }
        let inContainer = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: inContainer, in: tc)
        guard lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).contains(inContainer) else { return false }
        let char = lm.characterIndexForGlyph(at: glyph)
        return char < storage.length && storage.attribute(Self.foldKey, at: char, effectiveRange: nil) != nil
    }

    override func mouseDown(with event: NSEvent) {
        if let name = filterName(at: event) { onFilter?(name); return }
        if onFoldLine(event) { onFold?(); return }
        guard let i = line(at: event), let c = charIndex(at: event), let storage = textStorage else {
            super.mouseDown(with: event); return
        }
        var range = NSRange()
        _ = storage.attribute(Self.lineKey, at: c, effectiveRange: &range)
        let section = storage.attribute(Self.sectionKey, at: c, effectiveRange: nil) as? String ?? ""
        let fixed = storage.attribute(Self.fixedKey, at: c, effectiveRange: nil) != nil
        press = (i, section, convert(event.locationInWindow, from: nil), range, fixed)
        dragging = false; strayed = false; target = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return onMenu?(line(at: event)) ?? super.menu(for: event)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// The box's field. It says when it takes the keyboard.
private final class BoxField: NSTextField {
    var onFocus: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?() }
        return took
    }
}

/// A small button in the window's look: its words on a capsule of the soft fill.
private final class PillButton: NSButton {
    // Drawn by hand: a button's own title comes out twice as strong as a see-through colour asks.
    override func draw(_ dirtyRect: NSRect) {
        let title = attributedTitle, size = title.size()
        NSGraphicsContext.current?.cgContext.setAlpha(isHighlighted ? 0.5 : 1)
        title.draw(at: NSPoint(x: floor((bounds.width - size.width) / 2), y: floor((bounds.height - size.height) / 2)))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// One line of words, cut short with an ellipsis where it runs out of room. Drawn by hand for
/// the same reason: a label draws the soft ink near full strength.
private final class InkLine: NSView {
    var words = NSAttributedString() { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        words.draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { words.string }
}

final class StickyPanel: NSPanel {
    var onEscape: (() -> Void)?
    /// ⌘Return: true if the box had the keyboard and took it.
    var onAskReturn: (() -> Bool)?
    var onToggleDone: (() -> Void)?
    var onShiftTab: (() -> Void)?
    var onNew: (() -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .keyDown, event.keyCode == 48, flags == .shift, let onShiftTab {
            onShiftTab(); return
        }
        super.sendEvent(event)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    // LSUIElement apps have no Edit menu, so ⌘V/⌘C/… never reach the text view.
    // Route the standard editing shortcuts by hand (also how dictation pastes in).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased()
        else { return super.performKeyEquivalent(with: event) }
        let shift = flags.contains(.shift)
        // The journal's Markdown keys and Save, while its text has the cursor.
        if let j = firstResponder as? JournalTextView, j.handleKey(key, shift: shift, code: event.keyCode) { return true }
        if key == "l" && !shift { onToggleDone?(); return true }
        // ⌘I: the Geeta's Night page on and off, while it is in front.
        if key == "i" && !shift, StickyNoteController.shared.base == .gita, StickyNoteController.shared.sheet == nil {
            GitaLook.toggleNight(); return true
        }
        if key == "," { PointWindowController.shared.show(.settings); return true }
        switch key {   // text size of the conversation
        case "=", "+": Ask.stepTextScale(1); return true
        case "-", "_": Ask.stepTextScale(-1); return true
        case "0": Ask.stepTextScale(0); return true
        case "w": onEscape?(); return true
        default: break
        }
        if key == "n" && !shift, onNew?() == true { return true }
        if !shift, let n = Int(key), StickyNoteController.shared.jump(to: n) { return true }
        // Chat: ⌘[ back to your chats, ⌘F search them.
        if StickyNoteController.shared.sheet == .chat, !shift {
            if key == "[" { AskController.shared.showList(); return true }
            if key == "f" { AskController.shared.showList(); NotificationCenter.default.post(name: ChatMarks.focusSearch, object: nil); return true }
        }
        if event.keyCode == 36 || event.keyCode == 76, onAskReturn?() == true { return true }
        let action: Selector?
        switch key {
        case "v": action = #selector(NSText.paste(_:))
        case "c": action = #selector(NSText.copy(_:))
        case "x": action = #selector(NSText.cut(_:))
        case "a": action = #selector(NSText.selectAll(_:))
        case "z": action = shift ? Selector(("redo:")) : Selector(("undo:"))
        default: action = nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}
