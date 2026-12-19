// Snap.swift — window snapping: Raycast's window commands on the same keys, so Point can replace it.
//
//   ⌥⌘← / ⌥⌘→ / ⌥⌘↑ / ⌥⌘↓   left / right / top / bottom half; press again for a third, again
//                            for a quarter, again to come back to half
//   ⌥⌘Return                  maximize
//   ⌃⌥⌘M                      center
//   ⌃⌥← / ⌃⇧⌥← / ⌃⇧⌥→ / ⌃⌥→   first / second / third / last fourth (columns)
//   ⌃⌥↑ / ⌃⌥↓                 top / bottom fourth (rows)
//   ⌃⌥⌘← / → / ↑ / ↓          move to the display on that side, keeping relative size and place
//
// Off by default (menu bar → Window snapping), because Raycast holds the same keys until you clear
// them there. Hotkeys are Carbon global hotkeys: no permission beyond the Accessibility Point
// already has, which moving another app's window needs.

import Cocoa
import Carbon.HIToolbox

enum SnapLayout: String, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf, maximize, center
    case firstFourth, secondFourth, thirdFourth, lastFourth
    case topFourth, bottomFourth
    case displayLeft, displayRight, displayUp, displayDown

    var title: String {
        switch self {
        case .leftHalf: return "Left half"
        case .rightHalf: return "Right half"
        case .topHalf: return "Top half"
        case .bottomHalf: return "Bottom half"
        case .maximize: return "Maximize"
        case .center: return "Center"
        case .firstFourth: return "First fourth"
        case .secondFourth: return "Second fourth"
        case .thirdFourth: return "Third fourth"
        case .lastFourth: return "Last fourth"
        case .topFourth: return "Top fourth"
        case .bottomFourth: return "Bottom fourth"
        case .displayLeft: return "Display to the left"
        case .displayRight: return "Display to the right"
        case .displayUp: return "Display above"
        case .displayDown: return "Display below"
        }
    }

    /// Carbon key code and modifiers, matching Vas's Raycast setup.
    var hotkey: (key: Int, mods: Int) {
        let oc = optionKey | cmdKey, co = controlKey | optionKey, coc = controlKey | optionKey | cmdKey
        let cso = controlKey | shiftKey | optionKey
        switch self {
        case .leftHalf: return (kVK_LeftArrow, oc)
        case .rightHalf: return (kVK_RightArrow, oc)
        case .topHalf: return (kVK_UpArrow, oc)
        case .bottomHalf: return (kVK_DownArrow, oc)
        case .maximize: return (kVK_Return, oc)
        case .center: return (kVK_ANSI_M, coc)
        case .firstFourth: return (kVK_LeftArrow, co)
        case .lastFourth: return (kVK_RightArrow, co)
        case .secondFourth: return (kVK_LeftArrow, cso)
        case .thirdFourth: return (kVK_RightArrow, cso)
        case .topFourth: return (kVK_UpArrow, co)
        case .bottomFourth: return (kVK_DownArrow, co)
        case .displayLeft: return (kVK_LeftArrow, coc)
        case .displayRight: return (kVK_RightArrow, coc)
        case .displayUp: return (kVK_UpArrow, coc)
        case .displayDown: return (kVK_DownArrow, coc)
        }
    }

    /// Sizes a repeated press of the half keys steps through: half, third, quarter, then half again.
    static let cycle: [CGFloat] = [1.0 / 2, 1.0 / 3, 1.0 / 4]
    var cycles: Bool { [.leftHalf, .rightHalf, .topHalf, .bottomHalf].contains(self) }

    /// A half layout shrunk to `fraction` of the screen, still against the same edge.
    func edgeFrame(fraction f: CGFloat, visible v: CGRect) -> CGRect {
        let w = (v.width * f).rounded(.down), h = (v.height * f).rounded(.down)
        switch self {
        case .leftHalf: return CGRect(x: v.minX, y: v.minY, width: w, height: v.height)
        case .rightHalf: return CGRect(x: v.maxX - w, y: v.minY, width: w, height: v.height)
        case .topHalf: return CGRect(x: v.minX, y: v.minY, width: v.width, height: h)
        case .bottomHalf: return CGRect(x: v.minX, y: v.maxY - h, width: v.width, height: h)
        default: return frame(window: v, visible: v)
        }
    }

    /// The step of `cycle` the window already sits at for this layout, if any. Loose enough for
    /// apps that round their size to a grid (Terminal, editors), tight enough not to confuse steps.
    func cycleStep(of window: CGRect, visible v: CGRect) -> Int? {
        let slack: CGFloat = 24
        for (i, f) in SnapLayout.cycle.enumerated() {
            let t = edgeFrame(fraction: f, visible: v)
            let close: Bool
            switch self {
            case .leftHalf: close = abs(window.minX - t.minX) <= 4 && abs(window.width - t.width) <= slack
            case .rightHalf: close = abs(window.maxX - t.maxX) <= slack && abs(window.width - t.width) <= slack
            case .topHalf: close = abs(window.minY - t.minY) <= 4 && abs(window.height - t.height) <= slack
            case .bottomHalf: close = abs(window.maxY - t.maxY) <= slack && abs(window.height - t.height) <= slack
            default: close = false
            }
            if close { return i }
        }
        return nil
    }

    /// The target frame inside `visible` (a screen's visible frame, top-left origin like AX).
    /// Display moves are handled separately; for them this returns `window` unchanged.
    func frame(window: CGRect, visible v: CGRect) -> CGRect {
        let w2 = (v.width / 2).rounded(.down), h2 = (v.height / 2).rounded(.down)
        let w4 = (v.width / 4).rounded(.down), h4 = (v.height / 4).rounded(.down)
        switch self {
        case .leftHalf: return CGRect(x: v.minX, y: v.minY, width: w2, height: v.height)
        case .rightHalf: return CGRect(x: v.minX + w2, y: v.minY, width: v.width - w2, height: v.height)
        case .topHalf: return CGRect(x: v.minX, y: v.minY, width: v.width, height: h2)
        case .bottomHalf: return CGRect(x: v.minX, y: v.minY + h2, width: v.width, height: v.height - h2)
        case .maximize: return v
        case .center:
            let w = min(window.width, v.width), h = min(window.height, v.height)
            return CGRect(x: (v.midX - w / 2).rounded(), y: (v.midY - h / 2).rounded(), width: w, height: h)
        case .firstFourth: return CGRect(x: v.minX, y: v.minY, width: w4, height: v.height)
        case .secondFourth: return CGRect(x: v.minX + w4, y: v.minY, width: w4, height: v.height)
        case .thirdFourth: return CGRect(x: v.minX + 2 * w4, y: v.minY, width: w4, height: v.height)
        case .lastFourth: return CGRect(x: v.minX + 3 * w4, y: v.minY, width: v.width - 3 * w4, height: v.height)
        case .topFourth: return CGRect(x: v.minX, y: v.minY, width: v.width, height: h4)
        case .bottomFourth: return CGRect(x: v.minX, y: v.minY + 3 * h4, width: v.width, height: v.height - 3 * h4)
        case .displayLeft, .displayRight, .displayUp, .displayDown: return window
        }
    }

    /// Same relative place and size on another screen's visible frame.
    static func move(_ window: CGRect, from a: CGRect, to b: CGRect) -> CGRect {
        let sx = b.width / a.width, sy = b.height / a.height
        var w = (window.width * sx).rounded(), h = (window.height * sy).rounded()
        w = min(w, b.width); h = min(h, b.height)
        var x = (b.minX + (window.minX - a.minX) * sx).rounded()
        var y = (b.minY + (window.minY - a.minY) * sy).rounded()
        x = max(b.minX, min(x, b.maxX - w)); y = max(b.minY, min(y, b.maxY - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

final class WindowSnap {
    static let shared = WindowSnap()
    static let defaultsKey = "windowSnapping"
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey); shared.apply() }
    }

    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let menuItem = NSMenuItem(title: "Window snapping  (⌥⌘ arrows)", action: nil, keyEquivalent: "")

    /// Call once Accessibility is granted. Adds the menu item and registers keys if switched on.
    func install(in menu: NSMenu?) {
        if let menu, menuItem.menu == nil {
            menuItem.action = #selector(WindowSnapMenuTarget.toggle)
            menuItem.target = WindowSnapMenuTarget.shared
            let at = menu.items.firstIndex { $0.title.hasPrefix("Settings") } ?? menu.numberOfItems
            menu.insertItem(menuItem, at: at)
            menu.insertItem(.separator(), at: at + 1)
        }
        apply()
    }

    func apply() {
        menuItem.state = WindowSnap.enabled ? .on : .off
        unregister()
        guard WindowSnap.enabled else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard id.signature == WindowSnap.signature else { return OSStatus(eventNotHandledErr) }
                let all = SnapLayout.allCases
                if Int(id.id) < all.count {
                    let layout = all[Int(id.id)]
                    DispatchQueue.main.async { WindowSnap.shared.perform(layout) }
                }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        for (i, layout) in SnapLayout.allCases.enumerated() {
            let (key, mods) = layout.hotkey
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key), UInt32(mods), EventHotKeyID(signature: WindowSnap.signature, id: UInt32(i)),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { NSLog("Point: window hotkey %@ not registered (%d)", layout.title, status) }
        }
    }

    private func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }

    static let signature: OSType = 0x506E_5477  // "PnTw"

    // ─── Moving the front window ─────────────────────────────────────────────

    /// Snaps the focused window of the frontmost app. Returns false if there was nothing to move.
    @discardableResult
    func perform(_ layout: SnapLayout) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let window = value else { return false }
        let win = window as! AXUIElement
        guard let current = frame(of: win) else { return false }

        let screens = WindowSnap.visibleFrames()
        guard !screens.isEmpty else { return false }
        let i = WindowSnap.screenIndex(for: current, in: screens)
        let target: CGRect
        var cycleStep: Int?
        switch layout {
        case .displayLeft, .displayRight, .displayUp, .displayDown:
            guard let j = WindowSnap.neighbor(of: i, in: screens, toward: layout) else { return false }
            target = SnapLayout.move(current, from: screens[i], to: screens[j])
        case _ where layout.cycles:
            // Pressing the same key again steps narrower: half, third, quarter, half. Count it as a
            // repeat if the window is still where our last press left it (some apps won't go below
            // a minimum size, so geometry alone can miss), or if it already sits at one of the steps.
            let step: Int
            if let last = lastSnap, last.layout == layout, last.pid == app.processIdentifier,
               abs(last.frame.minX - current.minX) <= 2, abs(last.frame.minY - current.minY) <= 2,
               abs(last.frame.width - current.width) <= 2, abs(last.frame.height - current.height) <= 2 {
                step = (last.step + 1) % SnapLayout.cycle.count
            } else if let at = layout.cycleStep(of: current, visible: screens[i]) {
                step = (at + 1) % SnapLayout.cycle.count
            } else {
                step = 0
            }
            target = layout.edgeFrame(fraction: SnapLayout.cycle[step], visible: screens[i])
            cycleStep = step
        default:
            target = layout.frame(window: current, visible: screens[i])
        }

        // Apps with "enhanced UI" on (often after VoiceOver or some automation) animate and drop
        // size changes; switch it off while moving, as other window managers do.
        let enhanced = "AXEnhancedUserInterface" as CFString
        var wasEnhanced: CFTypeRef?
        AXUIElementCopyAttributeValue(axApp, enhanced, &wasEnhanced)
        let restore = (wasEnhanced as? Bool) == true
        if restore { AXUIElementSetAttributeValue(axApp, enhanced, kCFBooleanFalse) }
        // Size, position, size: a window moving to a smaller screen may refuse the size until it's there.
        set(win, size: target.size)
        set(win, origin: target.origin)
        set(win, size: target.size)
        if restore { AXUIElementSetAttributeValue(axApp, enhanced, kCFBooleanTrue) }
        if let cycleStep, let landed = frame(of: win) {
            lastSnap = (layout, cycleStep, landed, app.processIdentifier)
        } else {
            lastSnap = nil
        }
        return true
    }

    /// Where the last half-key press left a window, so the next press of the same key steps on.
    private var lastSnap: (layout: SnapLayout, step: Int, frame: CGRect, pid: pid_t)?

    private func frame(of win: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &s) == .success else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    private func set(_ win: AXUIElement, origin: CGPoint) {
        var o = origin
        if let v = AXValueCreate(.cgPoint, &o) { AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, v) }
    }

    private func set(_ win: AXUIElement, size: CGSize) {
        var s = size
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, v) }
    }

    /// Each screen's visible frame (no menu bar or Dock) in AX coordinates (top-left origin of the
    /// main display), ordered left to right so "next display" goes rightward.
    static func visibleFrames() -> [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        let top = primary.frame.maxY
        return NSScreen.screens
            .map { s in CGRect(x: s.visibleFrame.minX, y: top - s.visibleFrame.maxY,
                               width: s.visibleFrame.width, height: s.visibleFrame.height) }
            .sorted { $0.minX != $1.minX ? $0.minX < $1.minX : $0.minY < $1.minY }
    }

    /// The nearest screen on the given side of screens[i] (AX coordinates, y grows downward), or nil.
    static func neighbor(of i: Int, in screens: [CGRect], toward layout: SnapLayout) -> Int? {
        let c = CGPoint(x: screens[i].midX, y: screens[i].midY)
        var best: Int?, bestDist = CGFloat.greatestFiniteMagnitude
        for (j, s) in screens.enumerated() where j != i {
            let dx = s.midX - c.x, dy = s.midY - c.y
            let onSide: Bool
            switch layout {
            case .displayLeft: onSide = dx < -1
            case .displayRight: onSide = dx > 1
            case .displayUp: onSide = dy < -1
            default: onSide = dy > 1
            }
            guard onSide else { continue }
            // Favor the screen straight along the axis over one that is merely off to the side.
            let along = (layout == .displayLeft || layout == .displayRight) ? abs(dx) : abs(dy)
            let across = (layout == .displayLeft || layout == .displayRight) ? abs(dy) : abs(dx)
            let d = along + 2 * across
            if d < bestDist { best = j; bestDist = d }
        }
        return best
    }

    /// The screen holding most of the window, or the one under its center if none overlap.
    static func screenIndex(for window: CGRect, in screens: [CGRect]) -> Int {
        var best = 0, bestArea: CGFloat = -1
        for (i, s) in screens.enumerated() {
            let r = s.intersection(window)
            let area = r.isNull ? 0 : r.width * r.height
            if area > bestArea { best = i; bestArea = area }
        }
        if bestArea > 0 { return best }
        let c = CGPoint(x: window.midX, y: window.midY)
        return screens.firstIndex { $0.contains(c) } ?? 0
    }
}

final class WindowSnapMenuTarget: NSObject {
    static let shared = WindowSnapMenuTarget()
    @objc func toggle() {
        if !WindowSnap.enabled {
            let alert = NSAlert()
            alert.messageText = "Turn on window snapping?"
            alert.informativeText = "Point will use ⌥⌘ arrows and Raycast's other window keys. Clear those keys in Raycast first (Raycast Settings → Extensions → Window Management), or the two apps will fight over them."
            alert.addButton(withTitle: "Turn on")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        WindowSnap.enabled.toggle()
    }
}
