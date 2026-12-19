// MenuExtras.swift — menu bar items for the microphone, the trigger key, and drawing on screen.
//
//   Microphone ▸   the Mac's default, then every input device; a check marks the one in use.
//                  The choice is the same setting as Settings → General (Microphone.chosenUID),
//                  which dictation, asking Point and meeting notes already read.
//   Trigger key ▸  the hotkey that drives Point, with what each press does. Pick another to change it.
//   Draw square / Draw line   click-drag on the screen to leave a mark; Esc or right-click clears.

import Cocoa

final class MenuExtras: NSObject, NSMenuDelegate {
    static let shared = MenuExtras()

    private let micItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
    private let keyItem = NSMenuItem(title: "Hotkey", action: nil, keyEquivalent: "")
    private let micMenu = NSMenu(title: "Microphone")
    private let keyMenu = NSMenu(title: "Hotkey")

    /// The items to add to the status menu, in order.
    func items() -> [NSMenuItem] {
        micMenu.delegate = self
        keyMenu.delegate = self
        micItem.submenu = micMenu
        keyItem.submenu = keyMenu
        refreshKeyTitle()
        NotificationCenter.default.addObserver(forName: TriggerKey.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshKeyTitle()
        }
        let square = NSMenuItem(title: "Draw square", action: #selector(drawSquare), keyEquivalent: "")
        let line = NSMenuItem(title: "Draw line", action: #selector(drawLine), keyEquivalent: "")
        square.target = self
        line.target = self
        square.image = NSImage(systemSymbolName: "square", accessibilityDescription: nil)
        line.image = NSImage(systemSymbolName: "line.diagonal", accessibilityDescription: nil)
        micItem.image = NSImage(systemSymbolName: "mic", accessibilityDescription: nil)
        keyItem.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        return [micItem, keyItem, square, line]
    }

    private func refreshKeyTitle() { keyItem.title = "Hotkey: \(TriggerKey.current.symbol)" }

    // Rebuilt each time it opens, so a mic plugged in a minute ago is there.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === micMenu { buildMic() } else if menu === keyMenu { buildKey() }
    }

    private func buildMic() {
        let chosen = Microphone.chosenUID
        let inputs = Microphone.inputs()
        let same = NSMenuItem(title: "Same as the Mac" + (Microphone.defaultName.map { " (\($0))" } ?? ""),
                              action: #selector(pickMic(_:)), keyEquivalent: "")
        same.target = self
        same.representedObject = ""
        same.state = chosen == nil || chosen!.isEmpty ? .on : .off
        micMenu.addItem(same)
        micMenu.addItem(.separator())
        for d in inputs {
            let item = NSMenuItem(title: d.name, action: #selector(pickMic(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = d.uid
            item.state = chosen == d.uid ? .on : .off
            micMenu.addItem(item)
        }
        if let chosen, !chosen.isEmpty, !inputs.contains(where: { $0.uid == chosen }) {
            let gone = NSMenuItem(title: "Chosen mic isn't connected", action: nil, keyEquivalent: "")
            gone.isEnabled = false
            micMenu.addItem(gone)
        }
    }

    @objc private func pickMic(_ sender: NSMenuItem) {
        Microphone.chosenUID = sender.representedObject as? String
    }

    private func buildKey() {
        let current = TriggerKey.current
        let ask = current.askPartner
        for header in ["Hold \(current.symbol): talk and dictate",
                       "Hold \(current.symbol) + \(ask.symbol): ask Point",
                       "Double-tap \(current.symbol): open Point"] {
            let h = NSMenuItem(title: header, action: nil, keyEquivalent: "")
            h.isEnabled = false
            keyMenu.addItem(h)
        }
        keyMenu.addItem(.separator())
        let label = NSMenuItem(title: "Change the key", action: nil, keyEquivalent: "")
        label.isEnabled = false
        keyMenu.addItem(label)
        for key in TriggerKey.allCases {
            let item = NSMenuItem(title: key.menuTitle, action: #selector(pickKey(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key.rawValue
            item.state = key == current ? .on : .off
            keyMenu.addItem(item)
        }
    }

    @objc private func pickKey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let key = TriggerKey(rawValue: raw) else { return }
        TriggerKey.current = key
    }

    @objc private func drawSquare() { ScreenDraw.shared.begin(.square) }
    @objc private func drawLine() { ScreenDraw.shared.begin(.line) }
}

// ─── Drawing on screen ────────────────────────────────────────────────────────

/// Click-drag marks in Point's red, over every screen. The panels catch the mouse until you
/// press Esc or right-click, which clears the marks and gives the screen back.
final class ScreenDraw {
    static let shared = ScreenDraw()
    enum Shape { case square, line }

    fileprivate struct Mark { var shape: Shape; var from: NSPoint; var to: NSPoint }
    fileprivate var marks: [Mark] = []
    fileprivate var shape: Shape = .square
    private var panels: [NSPanel] = []
    private var keyMonitors: [Any] = []

    var active: Bool { !panels.isEmpty }

    func begin(_ shape: Shape) {
        self.shape = shape
        if active { redraw(); return }  // already drawing: just switch what the next drag makes
        panels = NSScreen.screens.map { screen in
            let p = DrawPanel(screen: screen)
            p.contentView = DrawView(frame: NSRect(origin: .zero, size: screen.frame.size), screenFrame: screen.frame)
            p.orderFrontRegardless()
            return p
        }
        let esc: (NSEvent) -> Bool = { $0.keyCode == 53 }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if esc(e) { DispatchQueue.main.async { self?.end() } }
        }) { keyMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard esc(e) else { return e }
            self?.end()
            return nil
        }) { keyMonitors.append(m) }
        NSCursor.crosshair.push()
    }

    func end() {
        guard active else { return }
        keyMonitors.forEach { NSEvent.removeMonitor($0) }
        keyMonitors = []
        panels.forEach { $0.orderOut(nil) }
        panels = []
        marks = []
        NSCursor.pop()
    }

    fileprivate func start(at p: NSPoint) { marks.append(Mark(shape: shape, from: p, to: p)); redraw() }
    fileprivate func drag(to p: NSPoint) {
        guard !marks.isEmpty else { return }
        marks[marks.count - 1].to = p
        redraw()
    }
    private func redraw() { panels.forEach { $0.contentView?.needsDisplay = true } }
}

private final class DrawPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DrawView: NSView {
    private let screenFrame: NSRect
    init(frame: NSRect, screenFrame: NSRect) {
        self.screenFrame = screenFrame
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { ScreenDraw.shared.start(at: NSEvent.mouseLocation) }
    override func mouseDragged(with event: NSEvent) { ScreenDraw.shared.drag(to: NSEvent.mouseLocation) }
    override func rightMouseDown(with event: NSEvent) { ScreenDraw.shared.end() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private func local(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x - screenFrame.minX, y: p.y - screenFrame.minY) }

    override func draw(_ dirtyRect: NSRect) {
        // A faint wash so you can tell the screen is in drawing mode; clicks never reach the apps below.
        NSColor.black.withAlphaComponent(0.04).setFill()
        bounds.fill()
        LOOP_COLOR.setStroke()
        for m in ScreenDraw.shared.marks {
            let a = local(m.from), b = local(m.to)
            let path: NSBezierPath
            switch m.shape {
            case .square:
                path = NSBezierPath(rect: NSRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                                 width: abs(a.x - b.x), height: abs(a.y - b.y)))
                path.lineJoinStyle = .round
            case .line:
                path = NSBezierPath()
                path.move(to: a)
                path.line(to: b)
            }
            path.lineWidth = LOOP_WIDTH
            path.lineCapStyle = .round
            path.stroke()
        }
    }
}
