// The companion dot: a small red dot that trails the cursor. For now it's only a presence: it
// follows you, pulses while Point is listening, and steps out of the way of screenshots.
// Off by default; turn it on from the menu bar (Companion dot).

import Cocoa
import QuartzCore

let CAPTURE_WILL_SHOOT = Notification.Name("PointCaptureWillShoot")
let CAPTURE_DID_SHOOT = Notification.Name("PointCaptureDidShoot")

final class CompanionDot {
    static let shared = CompanionDot()
    private static let defaultsKey = "companionDot"

    static let changed = Notification.Name("PointCompanionDotChanged")
    private static let colorKey = "companionDotColor"

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
            shared.apply()
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// The dot's colour, stored as "r,g,b" (0…1). Defaults to Point's red.
    static var color: NSColor {
        get {
            let parts = (UserDefaults.standard.string(forKey: colorKey) ?? "").split(separator: ",").compactMap { Double($0) }
            guard parts.count == 3 else { return LOOP_COLOR }
            return NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1)
        }
        set {
            let c = newValue.usingColorSpace(.sRGB) ?? LOOP_COLOR
            UserDefaults.standard.set("\(c.redComponent),\(c.greenComponent),\(c.blueComponent)", forKey: colorKey)
            shared.dot?.backgroundColor = c.cgColor
            shared.dot?.shadowColor = c.cgColor
        }
    }

    private let size: CGFloat = 36          // window; the dot itself is 10 pt, the rest is room to pulse
    private let offset = CGPoint(x: 12, y: 22)    // where it rests: above the cursor tip, a little to the right
    private var panel: NSPanel?
    private var dot: CALayer?
    private var timer: Timer?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var pos = CGPoint.zero
    private var hiddenForShot = false

    func apply() {
        if Self.enabled { show() } else { hide() }
    }

    private func show() {
        guard panel == nil else { return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.sharingType = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let view = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.wantsLayer = true
        let d = CALayer()
        d.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        d.position = CGPoint(x: size / 2, y: size / 2)
        d.cornerRadius = 5
        d.backgroundColor = Self.color.cgColor
        d.shadowColor = Self.color.cgColor
        d.shadowOpacity = 0.55
        d.shadowRadius = 5
        d.shadowOffset = .zero
        view.layer?.addSublayer(d)
        p.contentView = view
        dot = d
        panel = p

        pos = target()
        place()
        p.orderFrontRegardless()

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.wake() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.wake(); return e }) { monitors.append(m) }

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: RECORDING_CHANGED, object: nil, queue: .main) { [weak self] note in
            self?.setListening((note.object as? Bool) ?? false)
        })
        observers.append(nc.addObserver(forName: CAPTURE_WILL_SHOOT, object: nil, queue: .main) { [weak self] _ in
            self?.hiddenForShot = true
            self?.panel?.orderOut(nil)
        })
        observers.append(nc.addObserver(forName: CAPTURE_DID_SHOOT, object: nil, queue: .main) { [weak self] _ in
            self?.hiddenForShot = false
            self?.panel?.orderFrontRegardless()
            self?.wake()
        })
    }

    private func hide() {
        timer?.invalidate()
        timer = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        panel?.orderOut(nil)
        panel = nil
        dot = nil
    }

    private func target() -> CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x + offset.x, y: m.y + offset.y)
    }

    private func place() {
        panel?.setFrameOrigin(NSPoint(x: pos.x - size / 2, y: pos.y - size / 2))
    }

    /// The follow loop only runs while the dot is catching up, so an idle mouse costs nothing.
    private func wake() {
        guard timer == nil, panel != nil, !hiddenForShot else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func step() {
        let goal = target()
        let dx = goal.x - pos.x, dy = goal.y - pos.y
        if abs(dx) < 0.4 && abs(dy) < 0.4 {
            pos = goal
            place()
            timer?.invalidate()
            timer = nil
            return
        }
        pos.x += dx * 0.2     // ease toward the cursor: a short, soft trail
        pos.y += dy * 0.2
        place()
    }

    private func setListening(_ on: Bool) {
        guard let dot else { return }
        dot.removeAnimation(forKey: "pulse")
        guard on else { return }
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0
        pulse.toValue = 1.7
        pulse.duration = 0.55
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.add(pulse, forKey: "pulse")
    }
}
