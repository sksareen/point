// Sticky pad: one persistent note that floats over everything.
// Toggle: double-tap the trigger key (or ⌃⇧N, or the menu). Esc hides.
// Text autosaves on every keystroke to ~/Library/Application Support/Point/sticky.txt and stays until you
// delete it. Max 1440 chars. With the pad open, hold the trigger key to dictate into it.

import Cocoa
import SwiftUI

let STICKY_FILE = POINT_DIR.appendingPathComponent("sticky.txt")
/// A read-only list another tool keeps up to date (e.g. a notebook mirror), shown on the pad's List tab.
/// Markdown: "## " headings and "- [ ]" / "- [x]" / "- [-]" items.
let LIST_FILE = POINT_DIR.appendingPathComponent("list.md")
let NOTE_MAX_CHARS = 1440

// Frosted glass that follows light/dark; one amber dot keeps the "sticky" cue.
private let NOTE_ACCENT = NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.18, alpha: 1.0)
private let NOTE_RADIUS: CGFloat = 14

final class StickyNoteController: NSObject, NSTextViewDelegate {
    static let shared = StickyNoteController()

    private static let originKey = "stickyOrigin"
    private static let sizeKey = "stickySize"

    private var panel: StickyPanel?
    private var textView: NSTextView!
    private var counter: NSTextField!
    private var hint: NSTextField!
    private var returnTo: NSRunningApplication?
    private var noteScroll: NSScrollView!
    private var listScroll: NSScrollView!
    private var listView: NSTextView!
    private var tabs: NSSegmentedControl!
    private var planButton: NSButton!
    private var viewButton: NSButton!
    private var addField: NSTextField!
    private var listTimer: Timer?
    private var listStamp: Date?
    /// Point's one window: the conversation, the to-do list, the note, and what's going on.
    /// ⇧⇥ goes to the next one.
    enum Tab: Int, CaseIterable { case chat, list, note, status }
    private var chatHost: NSHostingView<AnyView>!
    private var statusHost: NSHostingView<AnyView>!
    /// Kept between openings and launches.
    private(set) var tab: Tab = Tab(rawValue: UserDefaults.standard.integer(forKey: "hubTab")) ?? .chat {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "hubTab") }
    }
    private var showingList: Bool { tab == .list }

    var isVisible: Bool { panel?.isVisible == true }
    var isKey: Bool { panel?.isKeyWindow == true }
    var frame: NSRect { panel?.frame ?? .zero }

    /// Double-tap: open on the tab you left it on, or put the window away.
    func toggle() { isVisible ? hide() : show(tab) }

    func show() { show(tab) }

    /// `activate` false: comes forward without taking the keyboard (an answer arriving while you work).
    func show(_ t: Tab, activate: Bool = true) {
        if panel == nil { build() }
        if activate {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.bundleIdentifier != Bundle.main.bundleIdentifier { returnTo = front }
        }
        textView.string = load()
        restyleDone()
        updateCounter()
        tab = t
        tabs.selectedSegment = t.rawValue
        applyTab()
        applyFloat()
        applyLook()
        let wasVisible = isVisible && !hiding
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
            let parts = (UserDefaults.standard.string(forKey: tintKey) ?? "").split(separator: ",").compactMap { Double($0) }
            return parts.count == 3 ? NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1) : nil
        }
        set {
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
        guard let t = tint?.usingColorSpace(.sRGB) else { return false }
        return 0.299 * t.redComponent + 0.587 * t.greenComponent + 0.114 * t.blueComponent > 0.62
    }
    static var ink: NSColor { onLight ? NSColor(white: 0.08, alpha: 1) : .white }
    static var inkHead: NSColor { ink.withAlphaComponent(0.82) }
    static var inkDone: NSColor { ink.withAlphaComponent(0.55) }
    static var inkFaint: NSColor { ink.withAlphaComponent(0.6) }
    /// The system font's rounded cut: easier to read at list sizes over a busy background.
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    private var tintView: NSView?
    private var hiding = false

    // The List tab, with missions written: by day or by mission, and all of it or one label.
    static var byMission: Bool {
        get { UserDefaults.standard.bool(forKey: "listByMission") }
        set { UserDefaults.standard.set(newValue, forKey: "listByMission"); shared.listChanged() }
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
        if let c = Self.tint {
            tintView?.layer?.backgroundColor = c.withAlphaComponent(0.55).cgColor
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

    /// The conversation tab's content (AskController decides what it shows).
    func setChat(_ view: AnyView) {
        if panel == nil { build() }
        chatHost.rootView = view
    }

    func snapshot(to path: String) -> Bool {
        guard let view = panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }

    private func focusTab() {
        switch tab {
        case .note:
            panel?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        case .list: panel?.makeFirstResponder(addField)
        case .chat: panel?.makeFirstResponder(chatHost)   // the view puts the cursor in its field
        case .status: panel?.makeFirstResponder(nil)
        }
    }

    // ─── List tab ────────────────────────────────────────────────────────────

    func nextTab() { switchTab() }

    /// ⇧⇥: the next tab, round and round.
    private func switchTab() {
        tab = Tab(rawValue: (tab.rawValue + 1) % Tab.allCases.count) ?? .chat
        tabs.selectedSegment = tab.rawValue
        applyTab()
        focusTab()
    }

    @objc private func tabChanged() {
        tab = Tab(rawValue: tabs.selectedSegment) ?? .chat
        applyTab()
        focusTab()
    }

    private func applyTab() {
        let list = tab == .list
        planButton?.isHidden = !list
        viewButton?.isHidden = !list || !Missions.on
        addField?.isHidden = !list
        noteScroll.isHidden = tab != .note
        listScroll.isHidden = !list
        chatHost.isHidden = tab != .chat
        statusHost.isHidden = tab != .status
        hint.isHidden = tab == .chat || tab == .status
        if tab == .note { updateCounter() } else { counter.isHidden = true }
        listTimer?.invalidate()
        listTimer = nil
        if tab == .status { CodeChatsController.shared.model.start() } else { CodeChatsController.shared.model.stop() }
        if tab == .chat { chatHost.rootView = AskController.shared.chatView() }
        switch tab {
        case .list:
            hint.stringValue = Self.listHint
            reloadList(force: true)
            // Cheap check of the file's date while the list is on screen, so updates show up live.
            listTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.reloadList(force: false) }
        case .note: hint.stringValue = "⌘L done · ⇧⇥ next · esc to hide"
        case .status, .chat: break
        }
    }

    @objc private func planToday() { PlanTodayController.shared.show() }

    /// The View button's menu: how the list is grouped, and which label it shows.
    @objc private func viewMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for (title, mission) in [("By day", false), ("By mission", true)] {
            let item = NSMenuItem(title: title, action: #selector(pickGrouping(_:)), keyEquivalent: "")
            item.target = self
            item.tag = mission ? 1 : 0
            item.state = Self.byMission == mission ? .on : .off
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

    @objc private func pickGrouping(_ sender: NSMenuItem) { Self.byMission = sender.tag == 1 }
    @objc private func pickFilter(_ sender: NSMenuItem) { Self.missionFilter = sender.representedObject as? String }

    /// A click on a label in the count line or on a mission's heading: that label alone, or back to everything.
    private func toggleFilter(_ name: String) { Self.missionFilter = Self.missionFilter == name ? nil : name }

    private static var listHint: String {
        Missions.on && byMission ? "click to tick \u{00B7} drag to another mission \u{00B7} right-click for more"
                                 : "click to tick \u{00B7} drag to another day \u{00B7} right-click for more"
    }

    /// For testing (`--sticky-list-shot=<png path>`): open the List tab, add one item through the
    /// field, optionally move a line to a section ("line>section"), save a picture, quit.
    func selfTest(savingTo path: String, move: String?) {
        showList()
        addField.stringValue = "Typed in the field"
        addTyped()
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

    /// Enter in the field under the list: the words become an open item under today's date.
    /// The field keeps the cursor, so several can go in one after another.
    @objc private func addTyped() {
        let new = addField.stringValue.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty else { return }
        let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
        let out = ListPlan.build(text, today: ListPlan.heading(for: Date()), carry: [], new: [new])
        do { try out.write(to: LIST_FILE, atomically: true, encoding: .utf8) }
        catch { NSLog("Point: list edit failed: \(error)"); return }
        addField.stringValue = ""
        reloadList(force: true)
        listView.scroll(.zero)
    }

    /// An item dragged onto another day: its line moves there (and the day is created if it was
    /// only the stand-in "Today" heading).
    private func moveItem(_ index: Int, to section: String) {
        if Missions.on, Self.byMission {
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

    /// The list file changed elsewhere (Chat edited it): redraw if it's showing.
    func listChanged() { if isVisible && tab == .list { reloadList(force: true) } }

    /// Open the pad on its List tab, freshly read (after Plan today rewrites the file).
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
        viewButton?.isHidden = tab != .list || !Missions.on
        let scrollY = listScroll.contentView.bounds.origin.y
        listView.textStorage?.setAttributedString(Self.render(text))
        listView.scroll(NSPoint(x: 0, y: scrollY))
        if let stamp {
            hint.stringValue = "\(Self.listHint) · \(stamp.formatted(date: .omitted, time: .shortened))"
        }
    }

    /// Minimal markdown: headings, and items marked open, done (struck through) or dropped (faded).
    /// With missions written, each item's mark takes its mission's colour, and the list can be
    /// shown by mission instead of by day, or narrowed to one label.
    private static func render(_ text: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let today = ListPlan.heading(for: Date())
        var section = ""
        let z = CGFloat(Ask.textScale)
        let body = font(14 * z, .medium)
        let head = font(11.5 * z, .bold)
        let small = font(11.5 * z, .semibold)
        let para = NSMutableParagraphStyle(); para.lineSpacing = 3; para.paragraphSpacing = 2
        let headPara = NSMutableParagraphStyle(); headPara.paragraphSpacingBefore = 8; headPara.paragraphSpacing = 2
        let heading = { (name: String) -> NSAttributedString in
            NSAttributedString(string: (name == today ? "Today" : name).uppercased() + "\n", attributes: [
                .font: head, .kern: 1.0, .foregroundColor: inkHead, .paragraphStyle: headPara,
                ListTextView.headKey: name, ListTextView.sectionKey: name])
        }
        let missions = Missions.all()
        let labels = Missions.labelNames(missions)
        let filter = missions.isEmpty ? nil : missionFilter.flatMap { f in labels.first { $0 == f } }
        let lines = text.components(separatedBy: "\n")   // split exactly as the edits do, so a line's number means the same in both

        /// One line of the file as it's drawn; nil for blanks, the title and day headings.
        let draw = { (index: Int, section: String) -> NSAttributedString? in
            let line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("# ") || line.hasPrefix("## ") { return nil }
            var attrs: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: ink, .paragraphStyle: para,
                                                        ListTextView.sectionKey: section]
            var shown = line
            var markColor: NSColor?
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
                    attrs[.font] = font(14 * z)
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                } else if mark == "–  " {
                    attrs[.foregroundColor] = inkDone.withAlphaComponent(0.45)
                    attrs[.font] = font(14 * z)
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                break
            }
            if line.hasPrefix("> ") {
                shown = String(line.dropFirst(2))
                attrs[.foregroundColor] = inkHead
                attrs[.font] = NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)
            }
            let drawn = NSMutableAttributedString(string: shown + "\n", attributes: attrs)
            if let markColor {
                drawn.addAttributes([.foregroundColor: markColor, .font: font(14 * z, .heavy)], range: NSRange(location: 0, length: 1))
                drawn.removeAttribute(.strikethroughStyle, range: NSRange(location: 0, length: 1))
            }
            return drawn
        }

        // ── By mission: each label a heading with its open count; click a heading to see it alone.
        if !missions.isEmpty, byMission {
            for group in Missions.groups(in: text, missions: missions) where filter == nil || group.label == filter {
                let name = group.label ?? "Not sorted yet"
                let color = Missions.color(for: group.label, missions: missions, onLight: onLight) ?? inkHead
                let open = group.items.filter(\.open).count
                let h = NSMutableAttributedString(string: name.uppercased(), attributes: [.font: head, .kern: 1.0, .foregroundColor: color])
                h.append(NSAttributedString(string: "  \(open)", attributes: [.font: head, .foregroundColor: inkFaint]))
                if filter != nil { h.append(NSAttributedString(string: "   show all", attributes: [.font: small, .foregroundColor: inkFaint])) }
                h.append(NSAttributedString(string: "\n"))
                var keys: [NSAttributedString.Key: Any] = [.paragraphStyle: headPara, ListTextView.sectionKey: group.label ?? ""]
                if let label = group.label { keys[ListTextView.headKey] = label; keys[ListTextView.filterKey] = label }
                h.addAttributes(keys, range: NSRange(location: 0, length: h.length))
                out.append(h)
                if group.items.isEmpty {
                    out.append(NSAttributedString(string: "Nothing open.\n", attributes: [
                        .font: font(13 * z), .foregroundColor: inkFaint, .paragraphStyle: para, ListTextView.sectionKey: group.label ?? ""]))
                }
                for item in group.items { if let drawn = draw(item.line, group.label ?? "") { out.append(drawn) } }
            }
            if out.length == 0 { out.append(NSAttributedString(string: "Nothing on the list.", attributes: [.font: body, .foregroundColor: inkHead])) }
            return out
        }

        // ── By day. With missions, a line on top counts the open items under each label; click
        // one to see only that label, again to see everything.
        if !missions.isEmpty, !text.isEmpty {
            let bar = NSMutableAttributedString()
            let (tally, unsorted) = Missions.counts(in: text, missions: missions)
            for (i, entry) in tally.enumerated() {
                if i > 0 { bar.append(NSAttributedString(string: "  \u{00B7}  ", attributes: [.font: small, .foregroundColor: inkFaint])) }
                var color = Missions.color(for: entry.name, missions: missions, onLight: onLight) ?? inkFaint
                if let filter, filter != entry.name { color = color.withAlphaComponent(0.4) }
                var attrs: [NSAttributedString.Key: Any] = [.font: small, .foregroundColor: color, ListTextView.filterKey: entry.name]
                if filter == entry.name { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                bar.append(NSAttributedString(string: "\(entry.name)\u{00A0}\(entry.open)", attributes: attrs))
            }
            if unsorted > 0 {
                bar.append(NSAttributedString(string: "  \u{00B7}  sorting\u{00A0}\(unsorted)\u{2026}", attributes: [.font: small, .foregroundColor: inkFaint]))
            }
            bar.append(NSAttributedString(string: "\n"))
            let barPara = NSMutableParagraphStyle(); barPara.paragraphSpacing = 2; barPara.lineSpacing = 2
            bar.addAttribute(.paragraphStyle, value: barPara, range: NSRange(location: 0, length: bar.length))
            out.append(bar)
        }
        // No section for today yet: a stand-in heading, so there's somewhere to drag things to.
        // Dropping on it (or adding an item) creates the real one.
        if !text.isEmpty, filter == nil, !ListPlan.hasSection(text, today: today) { out.append(heading(today)) }
        var pending: NSAttributedString?   // a day's heading, held back until one of its items is drawn (filtering)
        var drew = false
        for (index, raw) in lines.enumerated() {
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
        let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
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
            })
        } else {
            UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.originKey)
            UserDefaults.standard.set(NSStringFromSize(panel.frame.size), forKey: Self.sizeKey)
            panel.orderOut(nil)
        }
        listTimer?.invalidate()
        listTimer = nil
        CodeChatsController.shared.model.stop()
        returnTo?.activate()
        returnTo = nil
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
        p.onEscape = { [weak self] in self?.hide() }
        p.onToggleDone = { [weak self] in self?.toggleDone() }
        p.onShiftTab = { [weak self] in self?.switchTab() }
        p.onNew = { [weak self] in
            guard let self, self.showingList else { return false }
            self.panel?.makeFirstResponder(self.addField); return true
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
        // The chosen colour, washed over the glass (Settings → Point's window).
        // A view, not a sublayer, so everything added after it draws on top.
        let wash = NSView(frame: bg.bounds)
        wash.autoresizingMask = [.width, .height]
        wash.wantsLayer = true
        wash.isHidden = true
        bg.addSubview(wash)
        tintView = wash

        let dot = NSView(frame: NSRect(x: 18, y: size.height - 24, width: 6, height: 6))
        dot.autoresizingMask = [.minYMargin]
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NOTE_ACCENT.cgColor
        dot.layer?.cornerRadius = 3
        bg.addSubview(dot)

        let title = NSTextField(labelWithString: "POINT")
        title.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        title.textColor = .tertiaryLabelColor
        title.attributedStringValue = NSAttributedString(string: "POINT", attributes: [.kern: 1.2, .font: title.font!, .foregroundColor: NSColor.tertiaryLabelColor])
        title.frame = NSRect(x: 30, y: size.height - 28, width: 200, height: 14)
        title.autoresizingMask = [.minYMargin]
        bg.addSubview(title)

        let scroll = NSScrollView(frame: NSRect(x: 12, y: 32, width: size.width - 24, height: size.height - 68))
        scroll.autoresizingMask = [.width, .height]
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
        tv.font = Self.font(14 * CGFloat(Ask.textScale), .medium)
        tv.textColor = Self.ink
        NotificationCenter.default.addObserver(forName: Ask.textScaleChanged, object: nil, queue: .main) { [weak self] _ in
            self?.rescaleText()
        }
        NotificationCenter.default.addObserver(forName: Missions.changed, object: nil, queue: .main) { [weak self] _ in
            self?.listChanged()
        }
        tv.textColor = Self.ink
        tv.insertionPointColor = NOTE_ACCENT
        tv.selectedTextAttributes = [.backgroundColor: NOTE_ACCENT.withAlphaComponent(0.3)]
        tv.textContainerInset = NSSize(width: 6, height: 4)
        let para = NSMutableParagraphStyle(); para.lineSpacing = 3
        tv.defaultParagraphStyle = para
        tv.typingAttributes[.paragraphStyle] = para
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.delegate = self
        scroll.documentView = tv
        bg.addSubview(scroll)
        noteScroll = scroll

        let listScroll = NSScrollView(frame: scroll.frame)
        listScroll.autoresizingMask = [.width, .height]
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
        lv.textContainerInset = NSSize(width: 6, height: 4)
        listScroll.documentView = lv
        listScroll.isHidden = true
        bg.addSubview(listScroll)
        self.listScroll = listScroll

        // Under the list: type, Enter, and it's on today's list.
        let add = NSTextField(frame: NSRect(x: 16, y: 32, width: size.width - 32, height: 24))
        add.placeholderString = "Add to today, then ↩"
        add.font = NSFont.systemFont(ofSize: 13)
        add.bezelStyle = .roundedBezel
        add.focusRingType = .none
        add.target = self
        add.action = #selector(addTyped)
        add.cell?.sendsActionOnEndEditing = false
        add.autoresizingMask = [.width, .maxYMargin]
        add.isHidden = true
        bg.addSubview(add)
        addField = add
        listScroll.frame = NSRect(x: scroll.frame.minX, y: scroll.frame.minY + 30,
                                  width: scroll.frame.width, height: scroll.frame.height - 30)
        listView = lv

        // The conversation and what's going on: SwiftUI, filling the window under the tabs.
        func host() -> NSHostingView<AnyView> {
            let h = NSHostingView(rootView: AnyView(EmptyView()))
            h.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height - 38)
            h.autoresizingMask = [.width, .height]
            h.isHidden = true
            bg.addSubview(h)
            return h
        }
        chatHost = host()
        statusHost = host()
        statusHost.rootView = AnyView(StatusView(model: CodeChatsController.shared.model))

        let tabs = NSSegmentedControl(labels: ["Chat", "List", "Notes", "Status"], trackingMode: .selectOne,
                                      target: self, action: #selector(tabChanged))
        tabs.controlSize = .mini
        tabs.font = NSFont.systemFont(ofSize: 10)
        tabs.selectedSegment = tab.rawValue
        tabs.sizeToFit()
        tabs.frame.origin = NSPoint(x: size.width - tabs.frame.width - 14, y: size.height - 30)
        tabs.autoresizingMask = [.minXMargin, .minYMargin]
        bg.addSubview(tabs)
        self.tabs = tabs

        // List tab only: build today's section from earlier days' open items plus new ones.
        let plan = NSButton(title: "Plan today", target: self, action: #selector(planToday))
        plan.bezelStyle = .accessoryBarAction
        plan.controlSize = .mini
        plan.font = NSFont.systemFont(ofSize: 10)
        plan.sizeToFit()
        plan.frame.origin = NSPoint(x: tabs.frame.minX - plan.frame.width - 8, y: size.height - 30)
        plan.autoresizingMask = [.minXMargin, .minYMargin]
        plan.isHidden = true
        bg.addSubview(plan)
        planButton = plan

        // List tab, with missions written: by day or by mission, everything or one label.
        let view = NSButton(title: "View", target: self, action: #selector(viewMenu(_:)))
        view.bezelStyle = .accessoryBarAction
        view.controlSize = .mini
        view.font = NSFont.systemFont(ofSize: 10)
        view.sizeToFit()
        view.frame.origin = NSPoint(x: plan.frame.minX - view.frame.width - 6, y: size.height - 30)
        view.autoresizingMask = [.minXMargin, .minYMargin]
        view.isHidden = true
        bg.addSubview(view)
        viewButton = view

        let hint = NSTextField(labelWithString: "")
        self.hint = hint
        hint.font = NSFont.systemFont(ofSize: 10)
        hint.textColor = Self.inkFaint
        hint.frame = NSRect(x: 18, y: 12, width: 400, height: 13)
        hint.autoresizingMask = [.maxYMargin]
        bg.addSubview(hint)

        let count = NSTextField(labelWithString: "")
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        count.alignment = .right
        count.frame = NSRect(x: size.width - 108, y: 12, width: 90, height: 13)
        count.autoresizingMask = [.minXMargin, .maxYMargin]
        bg.addSubview(count)

        p.contentView = bg
        panel = p
        textView = tv
        counter = count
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
        counter.isHidden = n < NOTE_MAX_CHARS * 8 / 10
        counter.stringValue = "\(NOTE_MAX_CHARS - n) left"
        counter.textColor = n >= NOTE_MAX_CHARS ? .systemRed : .tertiaryLabelColor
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
        guard !showingList, let tv = textView else { return }   // ⌘L is for the note, not the list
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
        tv.font = Self.font(14 * CGFloat(Ask.textScale), .medium)
        tv.textColor = Self.ink
        hint?.textColor = Self.inkFaint
        restyleDone()
        if tab == .list { reloadList(force: true) }
        addField?.font = NSFont.systemFont(ofSize: min(15, 13 * CGFloat(Ask.textScale)))   // the field is one fixed height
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

/// The List tab's text: a click on an item ticks it, a right-click offers drop and delete.
final class ListTextView: NSTextView {
    static let lineKey = NSAttributedString.Key("pointListLine")
    /// On every line: the heading it sits under. `headKey` marks the heading lines themselves.
    static let sectionKey = NSAttributedString.Key("pointListSection")
    static let headKey = NSAttributedString.Key("pointListHead")
    /// On a label's name in the count line, and on a mission's heading: a click shows that label alone.
    static let filterKey = NSAttributedString.Key("pointListFilter")
    var onFilter: ((String) -> Void)?
    var onTick: ((Int) -> Void)?
    var onMove: ((Int, String) -> Void)?
    var onMenu: ((Int?) -> NSMenu?)?

    // A press on an item is a tick if the mouse stays put, and a drag to another day if it moves.
    private var press: (line: Int, section: String, at: NSPoint, range: NSRange)?
    private var dragging = false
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
            lm.addTemporaryAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.35), forCharacterRange: range)
            lm.addTemporaryAttribute(.foregroundColor, value: StickyNoteController.ink, forCharacterRange: range)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press else { super.mouseDragged(with: event); return }
        let p = convert(event.locationInWindow, from: nil)
        if !dragging {
            guard hypot(p.x - press.at.x, p.y - press.at.y) > 5 else { return }
            dragging = true
            NSCursor.closedHand.set()
        }
        autoscroll(with: event)
        target = charIndex(at: event).flatMap { textStorage?.attribute(Self.sectionKey, at: $0, effectiveRange: nil) as? String }
        mark(target: target)
    }

    override func mouseUp(with event: NSEvent) {
        guard let press else { super.mouseUp(with: event); return }
        let moved = dragging, to = target
        self.press = nil; dragging = false; target = nil
        clearMarks()
        NSCursor.pointingHand.set()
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

    override func mouseDown(with event: NSEvent) {
        if let name = filterName(at: event) { onFilter?(name); return }
        guard let i = line(at: event), let c = charIndex(at: event), let storage = textStorage else {
            super.mouseDown(with: event); return
        }
        var range = NSRange()
        _ = storage.attribute(Self.lineKey, at: c, effectiveRange: &range)
        let section = storage.attribute(Self.sectionKey, at: c, effectiveRange: nil) as? String ?? ""
        press = (i, section, convert(event.locationInWindow, from: nil), range)
        dragging = false; target = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return onMenu?(line(at: event)) ?? super.menu(for: event)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class StickyPanel: NSPanel {
    var onEscape: (() -> Void)?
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
        if key == "l" && !shift { onToggleDone?(); return true }
        if key == "," { PointWindowController.shared.show(.settings); return true }
        switch key {   // text size of the conversation
        case "=", "+": Ask.stepTextScale(1); return true
        case "-", "_": Ask.stepTextScale(-1); return true
        case "0": Ask.stepTextScale(0); return true
        case "w": onEscape?(); return true
        default: break
        }
        if key == "n" && !shift, onNew?() == true { return true }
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
