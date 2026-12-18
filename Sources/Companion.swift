// The companion dot: a small dot that trails the cursor. For now it's only a presence: it
// follows you, breathes and drifts a little on its own, pulses while Point is listening, and steps out of the way of screenshots.
// Off by default; turn it on from the menu bar (Companion dot). Settings → Companion dot has the
// colour and a Fine-tune group (position, size, pulse, follow, glow).
// While a Countdown runs, a ring around the dot winds down, and the time left shows beside it when the cursor rests.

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
    static let textSize = DotSetting(key: "dotTextSize", fallback: 12, range: 10...24) // points, for the words beside the dot
    static let all = [clock, distance, size, pulse, follow, glow, textSize]
    /// Seconds the mouse must rest before the dot swims to catch your eye. 0 = never (the default).
    static let swimAfter = DotSetting(key: "dotSwimAfter", fallback: 0, range: 0...600)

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

    /// What the dot wants, shown in its colour while a line is up: amber when it is reminding you
    /// of something, blue when it is asking you something and waiting for an answer.
    enum Mood { case remind, attention, alarm }
    private(set) var mood: Mood?
    static let remindColor = NSColor(srgbRed: 1.0, green: 0.71, blue: 0.12, alpha: 1)
    static let attentionColor = NSColor(srgbRed: 0.33, green: 0.56, blue: 1.0, alpha: 1)
    static let alarmColor = NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)

    /// Off: the dot sits still where it rests (no drifting, no breathing).
    static var drifts: Bool {
        get { UserDefaults.standard.object(forKey: "dotDrifts") == nil ? true : UserDefaults.standard.bool(forKey: "dotDrifts") }
        set { UserDefaults.standard.set(newValue, forKey: "dotDrifts"); shared.refresh() }
    }
    var shownColor: NSColor {
        switch mood {
        case .remind: return Self.remindColor
        case .attention: return Self.attentionColor
        case .alarm: return Self.alarmColor
        case nil: return Self.color
        }
    }

    func setMood(_ m: Mood?) {
        guard m != mood else { return }
        mood = m
        guard let dot else { return }
        // Ease into the new colour, then a short swell so the change is noticed.
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = dot.presentation()?.backgroundColor ?? dot.backgroundColor
        fade.toValue = shownColor.cgColor
        fade.duration = 0.5
        dot.add(fade, forKey: "mood")
        refresh()
        if m != nil {
            let swell = CABasicAnimation(keyPath: "transform.scale")
            swell.fromValue = 1
            swell.toValue = 1.5
            swell.duration = 0.35
            swell.autoreverses = true
            swell.repeatCount = 2
            dot.add(swell, forKey: "moodSwell")
        }
    }

    static func resetFineTune() {
        all.forEach { $0.reset() }
        shared.refresh()
    }

    private let canvas: CGFloat = 640       // window size: the dot at full pulse plus glow, the ring and its text, or an agent's message beside it
    private var panel: NSPanel?
    private var body: CALayer?              // drifts; carries the dot and the timer ring so they move as one
    private var dot: CALayer?
    private var ring: CAShapeLayer?
    private var label: CALayer?             // countdown pill, its CATextLayer is the only sublayer
    private var lastMove = Date()
    private var restCheck: DispatchWorkItem?
    private var flashEnd: DispatchWorkItem?
    private var timer: Timer?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var pos = CGPoint.zero
    private var hiddenForShot = false
    private var listening = false
    private var previewEnd: DispatchWorkItem?
    private var swimCheck: DispatchWorkItem?
    private var swimming = false
    private var swimCount = 0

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
        dot.backgroundColor = shownColor.cgColor
        // A white edge with a dark hairline outside it, so one of the two contrasts with any background.
        dot.borderWidth = 1
        dot.borderColor = NSColor.white.withAlphaComponent(0.95).cgColor
        let edge = dot.sublayers?.first ?? CALayer()
        edge.frame = CGRect(x: -0.5, y: -0.5, width: d + 1, height: d + 1)
        edge.cornerRadius = (d + 1) / 2
        edge.borderWidth = 0.5
        edge.borderColor = NSColor.black.withAlphaComponent(0.5).cgColor
        if edge.superlayer == nil { dot.addSublayer(edge) }
        dot.shadowColor = shownColor.cgColor
        dot.shadowOpacity = Float(Self.glow.value)
        dot.shadowRadius = d / 2
        if let ring { styleRing(ring) }   // the label follows the new ring size on the next tick
        CATransaction.commit()
        startIdleLife()
        if listening || previewEnd != nil { startPulse() }
        pos = target()
        place()
        timerChanged()
        scheduleSwim()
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
        let b = CALayer()
        b.position = CGPoint(x: canvas / 2, y: canvas / 2)
        view.layer?.addSublayer(b)
        let d = CALayer()
        d.position = .zero
        d.shadowOffset = .zero
        b.addSublayer(d)
        p.contentView = view
        body = b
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
        restCheck?.cancel()
        restCheck = nil
        flashEnd?.cancel()
        flashEnd = nil
        swimCheck?.cancel()
        swimCheck = nil
        swimming = false
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        // With the observers gone these would never be set back, and the next show would
        // start out pulsing, or frozen.
        listening = false
        hiddenForShot = false
        sayEnd?.cancel(); sayEnd = nil
        pointEnd?.cancel(); pointEnd = nil
        pointGoal = nil
        panel?.orderOut(nil)
        panel = nil
        body = nil
        dot = nil
        ring = nil
        label = nil
        beacon = nil
    }

    /// Where the dot rests: `distance` points from the cursor tip, in the `clock` direction
    /// (12 is straight up, 3 is right).
    // An agent pointing: the dot flies to `pointGoal` with a label, then comes back to the cursor.
    private var pointGoal: CGPoint?
    private var pointEnd: DispatchWorkItem?
    private var shownForPoint = false
    /// An agent's message showing beside the dot (point_say).
    private var sayEnd: DispatchWorkItem?
    private var saying: Bool { sayEnd != nil }

    // ─── Nudge ───────────────────────────────────────────────────────────────
    // An agent that's waiting on you (e.g. a Claude Code session that finished its turn): the dot
    // bounces, flies to that app's window with the message, then keeps a slow beacon ring until
    // you switch to the app.
    private var waiting: [String: Int] = [:]   // app bundle id → how many are waiting there
    private var beacon: CAShapeLayer?
    private var activationObserver: NSObjectProtocol?

    func nudge(_ text: String, app bundleID: String?) {
        if activationObserver == nil {
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let self,
                      let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier,
                      self.waiting.removeValue(forKey: id) != nil else { return }
                self.updateBeacon()
            }
        }
        if panel == nil { shownForPoint = true; show() }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        // Only wait on an app that's running: the ring clears when it comes to the front.
        let running = bundleID.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? false
        let away = running && bundleID != frontmost
        if away, let bundleID { waiting[bundleID, default: 0] += 1 }
        let total = waiting.values.reduce(0, +)
        let shown = total > 1 ? "\(text)  (\(total) waiting)" : text
        bounce()
        if away, let bundleID, let spot = Self.windowSpot(of: bundleID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.point(at: spot, label: shown, seconds: 2.8)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.9) { self?.say(shown) }
            }
        } else {
            say(shown)
        }
        updateBeacon()
    }

    func bounce() {
        guard let dot else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [1, 1.9, 0.85, 1.4, 0.95, 1]
        a.keyTimes = [0, 0.2, 0.4, 0.6, 0.8, 1]
        a.duration = 0.8
        dot.add(a, forKey: "nudgeBounce")
    }

    /// A slow pulsing ring while something is waiting and the dot is on.
    private func updateBeacon() {
        let want = !waiting.isEmpty && Self.enabled && body != nil
        if !want {
            beacon?.removeFromSuperlayer()
            beacon = nil
            return
        }
        guard beacon == nil, let body else { return }
        let r = ringRadius + 5
        let b = CAShapeLayer()
        b.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        b.fillColor = nil
        b.strokeColor = Self.color.cgColor
        b.lineWidth = 2
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.15
        pulse.toValue = 0.9
        pulse.duration = 1.1
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        b.add(pulse, forKey: "beacon")
        body.insertSublayer(b, at: 0)
        beacon = b
    }

    /// Near the top of the app's frontmost on-screen window, in Cocoa coordinates. Window bounds
    /// don't need Screen Recording; nil if the app has no window on this Space.
    static func windowSpot(of bundleID: String) -> CGPoint? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier
                         && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  rect.width >= 200, rect.height >= 150 else { continue }
            return CGPoint(x: rect.midX, y: mainHeight - rect.minY - min(70, rect.height / 2))
        }
        return nil
    }

    /// An agent talking: its words wrap beside the dot for a few seconds, longer for more words.
    /// `seconds`: how long it stays; by default longer for more words.
    func say(_ text: String, seconds: Double? = nil, mood: Mood? = nil) {
        if panel == nil { shownForPoint = true; show() }
        // While Point waits for your answer, everything it says stays in that colour.
        setMood(mood ?? (AskController.shared.awaitingReply ? .attention : nil))
        setLabel(text, message: true)
        label?.isHidden = false
        sayEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.endSay() }
        sayEnd = end   // set before wake(), which hides the label unless a message is showing
        wake()
        DispatchQueue.main.asyncAfter(deadline: .now() + (seconds ?? min(20, 5 + Double(text.count) * 0.1)), execute: end)
    }

    /// Take the message down now (a reply that moved to a window, or one taken back).
    func unsay() {
        guard let end = sayEnd else { return }
        end.cancel()
        endSay()
    }

    private func endSay() {
        sayEnd = nil
        setMood(nil)
        label?.isHidden = true
        if pointGoal == nil {
            if shownForPoint && !Self.enabled { hide() }
            shownForPoint = false
        }
        wake()
    }

    func point(at p: CGPoint, label text: String, seconds: Double) {
        if panel == nil { shownForPoint = true; show() }
        pointGoal = p
        if !text.isEmpty {
            setLabel(text, message: text.count > 28)
            label?.isHidden = false
        }
        wake()
        pointEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pointGoal = nil
            self.pointEnd = nil
            // A message that arrived while pointing stays until its own time is up.
            if !self.saying {
                self.label?.isHidden = true
                if self.shownForPoint && !Self.enabled { self.hide() }
                self.shownForPoint = false
            }
            self.wake()
        }
        pointEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: end)
    }

    private func target() -> CGPoint {
        if let pointGoal { return pointGoal }
        let m = NSEvent.mouseLocation
        let angle = Self.clock.value / 12 * 2 * Double.pi
        let r = Self.distance.value
        return CGPoint(x: m.x + CGFloat(sin(angle) * r), y: m.y + CGFloat(cos(angle) * r))
    }

    private func place() {
        panel?.setFrameOrigin(NSPoint(x: pos.x - canvas / 2, y: pos.y - canvas / 2))
        // Keep a showing label on whichever side of the dot has room.
        if let label, !label.isHidden {
            let x = labelX(width: label.frame.width)
            if x != label.frame.origin.x {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                label.frame.origin.x = x
                CATransaction.commit()
            }
        }
    }

    /// Right of the dot, or left of it when that would run off the screen's right edge.
    private func labelX(width: CGFloat) -> CGFloat {
        let gap = ringRadius + 5
        let edge = NSScreen.screens.first { $0.frame.contains(pos) }?.frame.maxX ?? .greatestFiniteMagnitude
        return pos.x + gap + width <= edge - 4 ? gap : -gap - width
    }

    /// The follow loop only runs while the dot is catching up, so an idle mouse costs nothing.
    private func wake() {
        noteCursorMoved()
        if swimming { stopSwim() }
        if swimCheck == nil { scheduleSwim() }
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
        guard let dot, let body else { return }
        ["breathe", "glowSize", "glowStrength"].forEach { dot.removeAnimation(forKey: $0) }
        ["driftX", "driftY"].forEach { body.removeAnimation(forKey: $0) }
        guard Self.drifts, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        func loop(_ key: String, _ path: String, from: Double, to: Double, seconds: Double, additive: Bool = false,
                  on layer: CALayer? = nil) {
            let a = CABasicAnimation(keyPath: path)
            a.fromValue = from
            a.toValue = to
            a.duration = seconds
            a.autoreverses = true
            a.repeatCount = .infinity
            a.isAdditive = additive
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            (layer ?? dot).add(a, forKey: key)
        }
        let d = Self.size.value, glow = Self.glow.value
        loop("breathe", "transform.scale", from: 0.92, to: 1.18, seconds: 2.2)
        loop("glowSize", "shadowRadius", from: d * 0.3, to: d * 1.1, seconds: 2.2)
        loop("glowStrength", "shadowOpacity", from: glow * 0.5, to: min(1, glow * 1.6), seconds: 2.2)
        // Periods that don't divide into each other, so the path never visibly repeats.
        // The drift is on the body, so the timer ring and text travel with the dot instead of the dot bumping into them.
        loop("driftX", "position.x", from: -6, to: 6, seconds: 3.7, additive: true, on: body)
        loop("driftY", "position.y", from: -5, to: 5, seconds: 2.9, additive: true, on: body)
    }

    // ─── Swim ────────────────────────────────────────────────────────────────
    // When the mouse has rested for `swimAfter` seconds, the dot swims slow loops around its spot
    // to catch your eye: a figure-eight one time, a golden-ratio spiral out and back the next.
    // The first mouse move brings it home.

    private func scheduleSwim() {
        swimCheck?.cancel()
        swimCheck = nil
        let wait = Self.swimAfter.value
        guard wait > 0, panel != nil else { return }
        let still = Date().timeIntervalSince(lastMove)
        let check = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.swimCheck = nil
            let still = Date().timeIntervalSince(self.lastMove)
            if still + 0.05 >= Self.swimAfter.value { self.startSwim() } else { self.scheduleSwim() }
        }
        swimCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, wait - still), execute: check)
    }

    private func startSwim() {
        guard !swimming, let body, Self.swimAfter.value > 0, !hiddenForShot, pointGoal == nil, !saying, !listening,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        swimming = true
        swimCount += 1
        let path = CGMutablePath()
        path.move(to: .zero)
        let a = CAKeyframeAnimation(keyPath: "position")
        if swimCount % 2 == 1 {
            // Figure-eight (lemniscate of Gerono): starts and crosses at the dot's own spot.
            for i in 1...240 {
                let t = Double(i) / 240 * 2 * .pi
                path.addLine(to: CGPoint(x: 70 * sin(t), y: 80 * sin(t) * cos(t)))
            }
            a.duration = 8
        } else {
            // Golden spiral: the radius grows by φ every quarter turn, about two turns out to 90 pt, then back in.
            let phi = (1 + sqrt(5.0)) / 2, r0 = 2.0, rMax = 90.0
            let end = log(rMax / r0) / log(phi) * .pi / 2
            for i in 1...240 {
                let th = Double(i) / 240 * end
                let r = r0 * pow(phi, th / (.pi / 2))
                path.addLine(to: CGPoint(x: r * cos(th), y: r * sin(th)))
            }
            a.duration = 7
            a.autoreverses = true
        }
        a.path = path
        a.isAdditive = true
        a.calculationMode = .paced
        a.repeatCount = .infinity
        body.add(a, forKey: "swim")
    }

    private func stopSwim() {
        swimming = false
        guard let body, body.animation(forKey: "swim") != nil else { return }
        // Glide home from wherever it is in the loop instead of jumping.
        let now = body.presentation()?.position ?? body.position
        body.removeAnimation(forKey: "swim")
        let back = CABasicAnimation(keyPath: "position")
        back.fromValue = CGPoint(x: now.x - body.position.x, y: now.y - body.position.y)
        back.toValue = CGPoint.zero
        back.isAdditive = true
        back.duration = 0.35
        back.timingFunction = CAMediaTimingFunction(name: .easeOut)
        body.add(back, forKey: "swimHome")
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

    // ─── Timer ───────────────────────────────────────────────────────────────

    /// Clear of the dot at the top of its breath, so the ring never touches it.
    private var ringRadius: CGFloat { CGFloat(Self.size.value) / 2 * 1.18 + 3.5 }

    /// Called by Countdown on start, every tick, cancel and finish.
    func timerChanged() {
        guard let body else { return }
        let c = Countdown.shared
        guard c.running else {
            if flashEnd == nil { clearTimer() }
            return
        }
        if flashEnd != nil {   // a new timer started during the flash
            endFlash()
            noteCursorMoved()
        }
        if let ring {
            // A one-second linear slide per tick, so the ring sweeps instead of stepping.
            CATransaction.begin()
            CATransaction.setAnimationDuration(1)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
            // The stopwatch ring empties each minute: jump there instead of sweeping backwards.
            if c.isStopwatch && CGFloat(c.fraction) < ring.strokeEnd { CATransaction.setDisableActions(true) }
            ring.strokeEnd = CGFloat(c.fraction)
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let r = CAShapeLayer()
            styleRing(r)
            r.strokeEnd = CGFloat(c.fraction)
            body.insertSublayer(r, below: dot)
            ring = r
            CATransaction.commit()
            noteCursorMoved()   // a fresh timer waits for the cursor to rest before showing the text
        }
        if let label, !label.isHidden, !saying, pointGoal == nil { setLabel(c.labeledText) }
    }

    /// The flash at the end. Sound and toast come from Countdown; with the dot off they're all there is.
    func flashTimerDone() {
        guard let body else { return }
        setMood(.alarm)
        if ring == nil { timerChanged() }
        label?.isHidden = true
        if let ring {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ring.removeAnimation(forKey: "strokeEnd")
            ring.strokeEnd = 1
            CATransaction.commit()
        }
        // Time's up: the dot turns red (above) and swells to five times its size and back, a few times over.
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1
            a.toValue = 0.35
            a.duration = 0.25
            a.autoreverses = true
            a.repeatCount = 10   // 10 × 0.5 s = 5 s
            body.add(a, forKey: "flash")
            if let dot {
                let swell = CABasicAnimation(keyPath: "transform.scale")
                swell.fromValue = 1
                swell.toValue = 5
                swell.duration = 0.5
                swell.autoreverses = true
                swell.repeatCount = 5   // 5 × 1 s = 5 s
                swell.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                dot.add(swell, forKey: "alarm")
            }
        }
        let end = DispatchWorkItem { [weak self] in
            self?.endFlash()
            if !Countdown.shared.running { self?.clearTimer() }
        }
        flashEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: end)
    }

    private func endFlash() {
        flashEnd?.cancel()
        flashEnd = nil
        body?.removeAnimation(forKey: "flash")
        dot?.removeAnimation(forKey: "alarm")
        if mood == .alarm { setMood(nil) }
    }

    private func clearTimer() {
        restCheck?.cancel()
        restCheck = nil
        ring?.removeFromSuperlayer()
        ring = nil
        // The label may be busy with a message (the focus summary lands as the timer clears).
        guard !saying, pointGoal == nil else { return }
        label?.removeFromSuperlayer()
        label = nil
    }

    /// A circle from 12 o'clock drawn clockwise, so as strokeEnd falls the ring winds back toward 12
    /// anticlockwise (the other way looked wrong).
    private func styleRing(_ r: CAShapeLayer) {
        let path = CGMutablePath()
        path.addArc(center: .zero, radius: ringRadius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        r.path = path
        r.fillColor = nil
        r.strokeColor = Self.color.cgColor
        r.lineWidth = 1.75
        r.lineCap = .round
    }

    /// Any cursor movement hides the countdown text; it comes back after 0.8 s of rest.
    private func noteCursorMoved() {
        lastMove = Date()
        guard pointGoal == nil, !saying else { return }   // a pointing label or message stays until it's done
        if let label, !label.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            label.isHidden = true
            CATransaction.commit()
        }
        if restCheck == nil && ring != nil { scheduleRestCheck(after: 0.8) }
    }

    private func scheduleRestCheck(after seconds: TimeInterval) {
        let check = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restCheck = nil
            guard Countdown.shared.running, self.flashEnd == nil, self.ring != nil, self.pointGoal == nil, !self.saying else { return }
            let still = Date().timeIntervalSince(self.lastMove)
            if still >= 0.8 {
                self.setLabel(Countdown.shared.labeledText)
                self.label?.isHidden = false   // implicit fade in
            } else {
                self.scheduleRestCheck(after: 0.8 - still)
            }
        }
        restCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: check)
    }

    /// Small monospaced-digit text on a dark pill, to the right of the ring, so it reads on any background.
    private func setLabel(_ text: String, message: Bool = false) {
        guard let body else { return }
        let t = CGFloat(Self.textSize.value)
        let font = message ? NSFont.systemFont(ofSize: t, weight: .medium)
                           : NSFont.monospacedDigitSystemFont(ofSize: t - 1, weight: .medium)
        let scale = panel?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let pill: CALayer
        let textLayer: CATextLayer
        if let label, let t = label.sublayers?.first as? CATextLayer {
            pill = label
            textLayer = t
        } else {
            pill = CALayer()
            pill.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
            pill.isHidden = true
            textLayer = CATextLayer()
            textLayer.font = font
            textLayer.fontSize = font.pointSize
            textLayer.foregroundColor = NSColor.white.cgColor
            textLayer.alignmentMode = .center
            pill.addSublayer(textLayer)
            body.addSublayer(pill)
            label = pill
        }
        textLayer.contentsScale = scale
        textLayer.string = text
        textLayer.font = font
        textLayer.fontSize = font.pointSize
        textLayer.isWrapped = message
        textLayer.alignmentMode = message ? .left : .center
        // Messages wrap to fit in the window beside the dot; timer text is one line.
        let maxW = canvas / 2 - ringRadius - 24
        let size = (text as NSString).boundingRect(
            with: NSSize(width: message ? maxW : .greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).size
        let w = ceil(size.width)
        let lineH = ceil(font.ascender - font.descender + font.leading)
        let textH = message ? ceil(size.height) : lineH
        let pad: CGFloat = message ? 8 : 5
        let h: CGFloat = textH + (message ? 10 : 3)
        pill.frame = CGRect(x: labelX(width: w + pad * 2), y: -h / 2, width: w + pad * 2, height: h)
        pill.cornerRadius = min(h / 2, 10)
        textLayer.frame = CGRect(x: pad, y: (h - textH) / 2, width: w + 1, height: textH)
        CATransaction.commit()
    }
}
