// The companion dot: a small dot that trails the cursor. For now it's only a presence: it
// follows you, breathes and drifts a little on its own, pulses while Point is listening, and steps out of the way of screenshots.
// Off by default; turn it on from the menu bar (Companion dot). Settings → Companion dot has the
// colour and a Fine-tune group (position, size, pulse, follow, glow).

import Cocoa
import QuartzCore

let CAPTURE_WILL_SHOOT = Notification.Name("PointCaptureWillShoot")
let CAPTURE_DID_SHOOT = Notification.Name("PointCaptureDidShoot")

/// One adjustable number for the dot, stored in UserDefaults.
struct DotSetting {
    let key: String
    let fallback: Double
    let range: ClosedRange<Double>

    var value: Double {
        get {
            guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
            return min(max(UserDefaults.standard.double(forKey: key), range.lowerBound), range.upperBound)
        }
        nonmutating set {
            UserDefaults.standard.set(min(max(newValue, range.lowerBound), range.upperBound), forKey: key)
            CompanionDot.shared.refresh()
        }
    }

    func reset() { UserDefaults.standard.removeObject(forKey: key) }
}

final class CompanionDot {
    static let shared = CompanionDot()
    private static let defaultsKey = "companionDot"
    private static let colorKey = "companionDotColor"
    static let changed = Notification.Name("PointCompanionDotChanged")

    // Fine-tune settings.
    static let clock = DotSetting(key: "dotClock", fallback: 2, range: 0...12)        // position, as on a clock face
    static let distance = DotSetting(key: "dotDistance", fallback: 26, range: 8...80) // points from the cursor tip
    static let size = DotSetting(key: "dotSize", fallback: 10, range: 4...24)         // diameter in points
    static let pulse = DotSetting(key: "dotPulse", fallback: 1.7, range: 1...3)       // how big it grows while listening
    static let follow = DotSetting(key: "dotFollow", fallback: 0.2, range: 0.04...1)  // 1 = glued to the cursor, low = floaty
    static let glow = DotSetting(key: "dotGlow", fallback: 0.55, range: 0...1)
    static let all = [clock, distance, size, pulse, follow, glow]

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
            shared.refresh()
        }
    }

    static func resetFineTune() {
        all.forEach { $0.reset() }
        shared.refresh()
    }

    private let canvas: CGFloat = 120       // window size: room for the largest dot at full pulse, plus glow
    private var panel: NSPanel?
    private var dot: CALayer?
    private var timer: Timer?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var pos = CGPoint.zero
    private var hiddenForShot = false
    private var listening = false
    private var previewEnd: DispatchWorkItem?

    func apply() {
        if Self.enabled { show() } else { hide() }
    }

    /// Re-read the settings and redraw. Called whenever one changes.
    func refresh() {
        guard let dot else { return }
        let d = CGFloat(Self.size.value)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        dot.cornerRadius = d / 2
        dot.backgroundColor = Self.color.cgColor
        // A white edge with a dark hairline outside it, so one of the two contrasts with any background.
        dot.borderWidth = 1
        dot.borderColor = NSColor.white.withAlphaComponent(0.95).cgColor
        let edge = dot.sublayers?.first ?? CALayer()
        edge.frame = CGRect(x: -0.5, y: -0.5, width: d + 1, height: d + 1)
        edge.cornerRadius = (d + 1) / 2
        edge.borderWidth = 0.5
        edge.borderColor = NSColor.black.withAlphaComponent(0.5).cgColor
        if edge.superlayer == nil { dot.addSublayer(edge) }
        dot.shadowColor = Self.color.cgColor
        dot.shadowOpacity = Float(Self.glow.value)
        dot.shadowRadius = d / 2
        CATransaction.commit()
        startIdleLife()
        if listening || previewEnd != nil { startPulse() }
        pos = target()
        place()
    }

    /// Show the pulse for a moment, so a change to it can be seen without talking.
    func previewPulse() {
        guard dot != nil else { return }
        previewEnd?.cancel()
        startPulse()
        let end = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.previewEnd = nil
            if !self.listening { self.dot?.removeAnimation(forKey: "pulse") }  // breathing shows again underneath
        }
        previewEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: end)
    }

    private func show() {
        guard panel == nil else { return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: canvas, height: canvas),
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

        let view = NSView(frame: NSRect(x: 0, y: 0, width: canvas, height: canvas))
        view.wantsLayer = true
        let d = CALayer()
        d.position = CGPoint(x: canvas / 2, y: canvas / 2)
        d.shadowOffset = .zero
        view.layer?.addSublayer(d)
        p.contentView = view
        dot = d
        panel = p
        refresh()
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
        previewEnd?.cancel()
        previewEnd = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        panel?.orderOut(nil)
        panel = nil
        dot = nil
    }

    /// Where the dot rests: `distance` points from the cursor tip, in the `clock` direction
    /// (12 is straight up, 3 is right).
    private func target() -> CGPoint {
        let m = NSEvent.mouseLocation
        let angle = Self.clock.value / 12 * 2 * Double.pi
        let r = Self.distance.value
        return CGPoint(x: m.x + CGFloat(sin(angle) * r), y: m.y + CGFloat(cos(angle) * r))
    }

    private func place() {
        panel?.setFrameOrigin(NSPoint(x: pos.x - canvas / 2, y: pos.y - canvas / 2))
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
        let k = CGFloat(Self.follow.value)   // share of the gap closed each frame
        pos.x += dx * k
        pos.y += dy * k
        place()
    }

    private func setListening(_ on: Bool) {
        listening = on
        if on { startPulse() } else if previewEnd == nil { dot?.removeAnimation(forKey: "pulse") }
    }

    /// Breathing (size and glow) plus a slow drift around the resting spot. Core Animation runs
    /// these itself, so an idle dot costs Point no timer.
    private func startIdleLife() {
        guard let dot else { return }
        ["breathe", "glowSize", "glowStrength", "driftX", "driftY"].forEach { dot.removeAnimation(forKey: $0) }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        func loop(_ key: String, _ path: String, from: Double, to: Double, seconds: Double, additive: Bool = false) {
            let a = CABasicAnimation(keyPath: path)
            a.fromValue = from
            a.toValue = to
            a.duration = seconds
            a.autoreverses = true
            a.repeatCount = .infinity
            a.isAdditive = additive
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dot.add(a, forKey: key)
        }
        let d = Self.size.value, glow = Self.glow.value
        loop("breathe", "transform.scale", from: 0.92, to: 1.18, seconds: 2.2)
        loop("glowSize", "shadowRadius", from: d * 0.3, to: d * 1.1, seconds: 2.2)
        loop("glowStrength", "shadowOpacity", from: glow * 0.5, to: min(1, glow * 1.6), seconds: 2.2)
        // Periods that don't divide into each other, so the path never visibly repeats.
        loop("driftX", "position.x", from: -6, to: 6, seconds: 3.7, additive: true)
        loop("driftY", "position.y", from: -5, to: 5, seconds: 2.9, additive: true)
    }

    private func startPulse() {
        guard let dot else { return }
        dot.removeAnimation(forKey: "pulse")
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0
        pulse.toValue = Self.pulse.value
        pulse.duration = 0.55
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.add(pulse, forKey: "pulse")
    }
}
