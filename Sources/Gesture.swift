// The Right Option gesture.
//   hold + talk            → dictation pasted at the text cursor (and left on the clipboard)
//   hold + talk + draw loop → transcript + path to a full-screen PNG with your loop drawn on it
//   double-tap             → toggle Point's window (Sticky.swift)

import Cocoa
import AVFoundation

let OVERLAY_DELAY: TimeInterval = 0.15         // avoid flashing on quick taps
let MIC_DELAY: TimeInterval = 0.1              // the trigger is also a shortcut key (⌃C): don't open the mic for those
let MIN_HOLD: TimeInterval = 0.4               // shorter holds with no drawing = ignored
let LOOP_COLOR = NSColor(calibratedRed: 1.0, green: 0.18, blue: 0.25, alpha: 1.0)
let LOOP_WIDTH: CGFloat = 5.0
let MIN_LOOP_LENGTH: CGFloat = 40
/// Posted with object Bool (true = recording started, false = ended). Drives the menu bar icon.
let RECORDING_CHANGED = Notification.Name("PointRecordingChanged")               // shorter marks = a click/twitch, not a loop

/// A stroke counts as a deliberate loop only if its path is long enough.
func isLoop(_ stroke: [NSPoint]) -> Bool {
    var length: CGFloat = 0
    for (a, b) in zip(stroke, stroke.dropFirst()) {
        length += hypot(b.x - a.x, b.y - a.y)
        if length >= MIN_LOOP_LENGTH { return true }
    }
    return false
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

/// Marks the ⌘V that Point types itself, so the key watcher doesn't take it for you pressing a
/// key mid-hold (the last capture can paste while you've already started the next).
let OWN_KEY_MARK: Int64 = 0x504F494E54   // "POINT"

func postCommandV() {
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        if let e = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: down) {
            e.flags = .maskCommand
            e.setIntegerValueField(.eventSourceUserData, value: OWN_KEY_MARK)
            e.post(tap: .cghidEventTap)
        }
    }
}

// ─── Controller: watches the trigger key ────────────────────────────────────────

let TAP_MAX: TimeInterval = 0.25            // a press shorter than this is a "tap"
let DOUBLE_TAP_WINDOW: TimeInterval = 0.45  // two taps within this → toggle Point's window

final class CircleTalkController {
    private var monitors: [Any] = []
    private var held = false
    private var downAt = Date.distantPast
    private var lastTapAt = Date.distantPast
    private var otherKeyDuringHold = false
    private var session: CircleSession?
    private var pendingOverlay: DispatchWorkItem?
    private var pendingMic: DispatchWorkItem?
    /// Hands-free: Space pressed while holding the trigger keeps listening after release,
    /// until the trigger is pressed again (like Wispr Flow's hands-free mode).
    private var locked = false
    private var ignoreNextTriggerUp = false
    private var swallowSpaceUp = false
    private var keyTap: CFMachPort?

    func install() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.handle($0) }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] in
            self?.handle($0); return $0
        }) {
            monitors.append(m)
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                NSLog("Point: microphone %@", ok ? "granted" : "denied")
            }
        case .denied, .restricted:
            NSLog("Point: ⚠️ microphone denied — circles will work, transcripts won't")
        default: break
        }
        installKeyTap()
        AppleTranscriber.prewarm()
        NSLog("Point: ✅ active — hold %@ to dictate, draw to add a screenshot, double-tap for sticky", TriggerKey.current.symbol)
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            let key = TriggerKey.current
            // The partner key while holding: this one is a question for Point, not dictation.
            if event.keyCode == key.askPartner.keyCode {
                if held, key.askPartner.isDown(event.modifierFlags), let session, !session.isEnded {
                    otherKeyDuringHold = true   // not a tap
                    session.talkToPoint()
                }
                return
            }
            guard event.keyCode == key.keyCode else { return }
            let down = key.isDown(event.modifierFlags)
            if down && !held {
                if locked {
                    // Second press ends hands-free mode: paste what was said.
                    ignoreNextTriggerUp = true
                    finish()
                    return
                }
                held = true
                downAt = Date()
                otherKeyDuringHold = false
                begin()
                // Partner key already down (pressed first): ask Point.
                if key.askPartner.isDown(event.modifierFlags), let session, !session.isEnded {
                    otherKeyDuringHold = true
                    session.talkToPoint()
                }
            } else if !down {
                if ignoreNextTriggerUp { ignoreNextTriggerUp = false; return }
                guard held else { return }
                held = false
                if locked { return }  // hands-free: keep listening after release
                let wasTap = Date().timeIntervalSince(downAt) < TAP_MAX
                    && !otherKeyDuringHold
                    && !(session?.strokes.contains(where: isLoop) ?? false)
                finish()
                if wasTap { registerTap() }
            }
        case .keyDown:
            // Any key while holding means the trigger was part of a shortcut (or Esc) — bail out.
            if held, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != OWN_KEY_MARK {
                // Space after a deliberate hold locks hands-free mode (handled in the key tap).
                if event.keyCode == SPACE_KEY && (locked || Date().timeIntervalSince(downAt) >= HANDSFREE_MIN_HOLD) { return }
                otherKeyDuringHold = true
                if session != nil { cancel() }
            }
        default:
            break
        }
    }

    /// Double-tap the trigger key toggles Point's window. Single taps are ignored.
    private func registerTap() {
        let now = Date()
        if now.timeIntervalSince(lastTapAt) < DOUBLE_TAP_WINDOW {
            lastTapAt = .distantPast
            StickyNoteController.shared.toggle()
        } else {
            lastTapAt = now
        }
    }

    private func begin() {
        // The last capture may still be transcribing and pasting; it finishes by itself.
        if session?.isEnded == true { session = nil }
        guard session == nil else { return }
        let s = CircleSession(transcriber: AppleTranscriber())
        s.onDone = { [weak self, weak s] in
            if let s, self?.session === s { self?.session = nil }
        }
        session = s
        let mic = DispatchWorkItem { [weak s] in s?.start() }
        pendingMic = mic
        DispatchQueue.main.asyncAfter(deadline: .now() + MIC_DELAY, execute: mic)
        let work = DispatchWorkItem { [weak s] in s?.showOverlay() }
        pendingOverlay = work
        DispatchQueue.main.asyncAfter(deadline: .now() + OVERLAY_DELAY, execute: work)
    }

    private func finish() {
        locked = false
        pendingOverlay?.cancel()
        pendingMic?.cancel()
        session?.finish()
    }

    private func cancel() {
        locked = false
        pendingOverlay?.cancel()
        pendingMic?.cancel()
        session?.cancel()
        session = nil
    }

    private func lock() {
        guard let session, !locked else { return }
        locked = true
        session.lock()
        NSLog("Point: hands-free on — press %@ again to finish", TriggerKey.current.symbol)
    }

    // ─── Key tap: swallow the Space that locks, and Esc while locked ────────
    // A global NSEvent monitor can only watch keys, not stop them, so the Space would also
    // type into the front app. A session event tap (covered by the Accessibility grant) can.

    private func installKeyTap() {
        guard keyTap == nil else { return }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<CircleTalkController>.fromOpaque(info).takeUnretainedValue()
                return controller.handleTap(type: type, event: event)
            },
            userInfo: me
        ) else {
            NSLog("Point: ⚠️ key tap unavailable — hold-Space hands-free mode is off")
            return
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        keyTap = tap
    }

    fileprivate func handleTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let keyTap { CGEvent.tapEnable(tap: keyTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if code == SPACE_KEY {
            // Only a deliberate hold locks. A quick trigger+Space is a shortcut (⌃Space switches
            // input source, opens autocomplete): let it through, and the monitor cancels the session.
            let deliberate = Date().timeIntervalSince(downAt) >= HANDSFREE_MIN_HOLD
            if type == .keyDown && held && !locked && session != nil && deliberate {
                lock()
                swallowSpaceUp = true
                return nil
            }
            if held && locked {  // key repeat while still holding, or Space let go before the trigger
                if type == .keyUp { swallowSpaceUp = false }
                return nil
            }
            if type == .keyUp && swallowSpaceUp { swallowSpaceUp = false; return nil }
        }
        if code == ESC_KEY && locked && type == .keyDown {
            cancel()
            return nil
        }
        // Just after a spoken command, Esc means "that was dictation": paste it, and keep the Esc
        // from the app in front.
        if code == ESC_KEY && type == .keyDown && VoiceCommands.escArmed {
            DispatchQueue.main.async { VoiceCommands.pasteInstead() }
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}

let HANDSFREE_MIN_HOLD: TimeInterval = 0.4   // trigger must be held this long before Space locks
let SPACE_KEY: UInt16 = 49
let ESC_KEY: UInt16 = 53

// ─── One gesture ─────────────────────────────────────────────────────────────

final class CircleSession {
    var onDone: (() -> Void)?

    private let transcriber: Transcriber
    private let keyDown = Date()
    private let id = Int(Date().timeIntervalSince1970 * 1000)
    private let targetApp = NSWorkspace.shared.frontmostApplication
    private var overlays: [OverlayPanel] = []
    private var ended = false
    var isEnded: Bool { ended }
    private var marks: [String: Int] = [:]       // stage → ms since key down

    private(set) var strokes: [[NSPoint]] = []   // global (Cocoa) screen coordinates
    private(set) var liveText = ""
    private var heard: String?   // the engine's words, when a replacement changed them
    let markStyle = MarkStyle.current            // fixed for the whole hold
    /// Hands-free: still listening after the key was released. The overlay goes click-through
    /// (and stops dimming) so the Mac stays usable while you talk.
    private(set) var locked = false
    /// Right ⌥ + Right ⌘: what's said (and circled) goes to Point as a question, answered by the
    /// dot and kept in the Chat tab. Nothing is pasted. Once set, it stays set for the hold.
    private(set) var askingPoint = false

    func talkToPoint() {
        guard !askingPoint else { return }
        askingPoint = true
        WarmClaude.prepare()   // ready by the time you finish speaking
        redraw()
    }

    func lock() {
        locked = true
        overlays.forEach { $0.ignoresMouseEvents = true }
        redraw()
    }

    private var audioURL: URL { CAPTURES_DIR.appendingPathComponent("point_\(id).wav") }
    private var metaURL: URL { CAPTURES_DIR.appendingPathComponent("point_\(id).json") }

    init(transcriber: Transcriber) {
        self.transcriber = transcriber
        transcriber.onPartial = { [weak self] text in
            self?.liveText = text
            self?.redraw()
        }
        transcriber.onFirstAudio = { [weak self] in self?.mark("mic_first_audio") }
    }

    private func mark(_ stage: String) {
        if marks[stage] == nil { marks[stage] = Int(Date().timeIntervalSince(keyDown) * 1000) }
    }

    func start() {
        guard !ended else { return }
        try? FileManager.default.createDirectory(at: CAPTURES_DIR, withIntermediateDirectories: true)
        transcriber.start(recordingTo: audioURL)
    }

    func showOverlay() {
        guard !ended, overlays.isEmpty else { return }
        overlays = NSScreen.screens.map { OverlayPanel(screen: $0, session: self) }
        if locked { overlays.forEach { $0.ignoresMouseEvents = true } }
        overlays.forEach { $0.orderFrontRegardless() }
        mark("overlay_shown")
        AudioMute.mute()  // here, not at key-down, so quick taps don't blip your audio
        NotificationCenter.default.post(name: RECORDING_CHANGED, object: true)
        // Redraw ~15×/s so the recording dot pulses.
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            self?.redraw()
        }
    }

    func beginStroke(_ p: NSPoint) { strokes.append([p]); redraw() }

    func extendStroke(_ p: NSPoint) {
        guard let start = strokes.last?.first else { return }
        switch markStyle {
        case .loop:
            strokes[strokes.count - 1].append(p)
        case .rectangle:
            // A rectangle is a closed 5-point stroke, so capture/compose/isLoop treat it like a loop.
            strokes[strokes.count - 1] = [start, NSPoint(x: p.x, y: start.y), p,
                                          NSPoint(x: start.x, y: p.y), start]
        }
        redraw()
    }

    private func redraw() { overlays.forEach { $0.contentView?.needsDisplay = true } }
    private var pulseTimer: Timer?

    private func hideOverlay() {
        pulseTimer?.invalidate()
        pulseTimer = nil
        if !overlays.isEmpty { NotificationCenter.default.post(name: RECORDING_CHANGED, object: false) }
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
    }

    func cancel() {
        guard !ended else { return }
        ended = true
        hideOverlay()
        AudioMute.restore()
        transcriber.cancel()
        try? FileManager.default.removeItem(at: audioURL)
        onDone?()
    }

    func finish() {
        guard !ended else { return }
        mark("key_up")
        let drew = strokes.contains(where: isLoop)
        if !drew && Date().timeIntervalSince(keyDown) < MIN_HOLD {
            cancel()
            return
        }
        ended = true
        hideOverlay()
        AudioMute.restore()

        let screen = targetScreen()
        let strokes = self.strokes
        let target = targetApp
        let id = self.id

        Task {
            let heard = await transcriber.stop()
            let transcript = Replacements.apply(heard)
            await MainActor.run { if heard != transcript { self.heard = heard } }
            await MainActor.run { self.mark("transcript_ready") }
            let asking = await MainActor.run { self.askingPoint }
            if asking && !drew {
                // A short sentence that names a registry command ("left half", "open Figma") runs now.
                let ran = await MainActor.run { () -> Bool in
                    if Spells.run(transcript, target: target) {
                        self.writeMetadata(transcript: transcript, screenshot: nil, kind: "spell")
                        self.onDone?()
                        return true
                    }
                    guard let item = CommandRegistry.shared.match(transcript) else { return false }
                    self.writeMetadata(transcript: transcript, screenshot: nil, kind: "command")
                    self.onDone?()
                    // Window commands act on the frontmost app: give focus back to where the key was pressed.
                    let refocus = target.map { $0 != NSWorkspace.shared.frontmostApplication } ?? false
                    if refocus { target?.activate() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + (refocus ? 0.15 : 0)) {
                        CommandRegistry.shared.run(item)
                        CompanionDot.shared.say(item.title, seconds: 2)
                    }
                    return true
                }
                if ran { return }
                await MainActor.run { self.sendToPoint(transcript, picture: nil, target: target) }
                return
            }
            if !drew {
                // No loop drawn = plain dictation: transcript → clipboard → paste at the caret.
                await MainActor.run {
                    if transcript.isEmpty {
                        try? FileManager.default.removeItem(at: self.audioURL)
                        showToast(self.transcriber.unavailable ?? "Didn't catch anything")
                        self.onDone?()
                        return
                    }
                    // Onboarding practice: show it there, don't paste. Only while the welcome is the
                    // app in front; left open behind other work, it mustn't swallow real dictation.
                    if let hook = CAPTURE_INTERCEPT, NSApp.isActive {
                        hook(transcript, nil)
                        self.writeMetadata(transcript: transcript, screenshot: nil, kind: "dictation")
                        self.onDone?()
                        return
                    }
                    // All of it was an instruction to Point ("set a timer for two minutes"): do it, paste nothing.
                    if VoiceCommands.run(transcript, target: target) {
                        self.writeMetadata(transcript: transcript, screenshot: nil, kind: "command")
                        self.onDone?()
                        return
                    }
                    pasteText(transcript, target: target) {
                        self.mark("pasted")
                        self.writeMetadata(transcript: transcript, screenshot: nil, kind: "dictation")
                        self.onDone?()
                    }
                }
                return
            }
            // Let the window server drop the overlay (and the companion dot) before capturing.
            await MainActor.run { NotificationCenter.default.post(name: CAPTURE_WILL_SHOOT, object: nil) }
            try? await Task.sleep(nanoseconds: 80_000_000)
            let path = await Task.detached { captureAndCompose(screen: screen, strokes: strokes, id: id) }.value
            await MainActor.run {
                NotificationCenter.default.post(name: CAPTURE_DID_SHOOT, object: nil)
                self.mark("screenshot_saved")
                guard let path else {
                    self.writeMetadata(transcript: transcript, screenshot: nil, kind: "circle_failed")
                    showToast("⚠️ Screenshot failed — check Screen Recording permission")
                    self.onDone?()
                    return
                }
                if let hook = CAPTURE_INTERCEPT, NSApp.isActive {  // onboarding practice
                    hook(transcript, path)
                    self.writeMetadata(transcript: transcript, screenshot: path, kind: "circle")
                    self.onDone?()
                    return
                }
                if asking {
                    self.sendToPoint(transcript, picture: path, target: target)
                    return
                }
                deliver(path: path, transcript: transcript, target: target) {
                    self.mark("pasted")
                    self.writeMetadata(transcript: transcript, screenshot: path, kind: "circle")
                    self.onDone?()
                }
            }
        }
    }

    /// A question for Point, with what was circled if anything: the dot answers, the Chat tab keeps it.
    private func sendToPoint(_ transcript: String, picture: String?, target: NSRunningApplication?) {
        let kind = picture == nil ? "ask" : "ask_circle"
        defer { onDone?() }
        guard !transcript.isEmpty || picture != nil else {
            try? FileManager.default.removeItem(at: audioURL)
            showToast(transcriber.unavailable ?? "Didn't catch anything")
            return
        }
        writeMetadata(transcript: transcript, screenshot: picture, kind: kind)
        guard Ask.available else {
            showToast(Ask.enabled ? "Point can't answer: Claude Code isn't installed"
                                  : "Point can't answer: turn on Ask Point in Settings → General", seconds: 3)
            return
        }
        // Claude Code may read only the Ask pictures folder, so the screenshot goes there.
        var shown: String?
        if let picture {
            try? FileManager.default.createDirectory(at: Ask.pictures, withIntermediateDirectories: true)
            let copy = Ask.pictures.appendingPathComponent("circled-\(id).png")
            try? FileManager.default.removeItem(at: copy)
            if (try? FileManager.default.copyItem(at: URL(fileURLWithPath: picture), to: copy)) != nil { shown = copy.path }
        }
        let question = transcript.isEmpty ? "What is this?" : transcript
        AskController.shared.ask(question, about: target, picture: shown)
    }

    /// One JSON per gesture. `reference` is left null — fill it in by hand to score accuracy.
    private func writeMetadata(transcript: String, screenshot: String?, kind: String) {
        let audioPath = FileManager.default.fileExists(atPath: audioURL.path) ? audioURL.path : nil
        var audioSeconds: Double?
        if let audioPath, let f = try? AVAudioFile(forReading: URL(fileURLWithPath: audioPath)) {
            audioSeconds = (Double(f.length) / f.fileFormat.sampleRate * 100).rounded() / 100
        }
        var meta: [String: Any] = [
            "id": id,
            "created_at": ISO8601DateFormatter().string(from: keyDown),
            "engine": transcriber.engineName,
            "locale": Locale.current.identifier,
            "transcript": transcript,
            "reference": NSNull(),
            "kind": kind,
            "screenshot": screenshot ?? NSNull(),
            "audio": audioPath ?? NSNull(),
            "audio_seconds": audioSeconds ?? NSNull(),
            "app": targetApp?.localizedName ?? NSNull(),
            "bundle_id": targetApp?.bundleIdentifier ?? NSNull(),
            "strokes": strokes.filter(isLoop).count,
            "timings_ms": marks,
        ]
        meta["heard"] = heard
        do {
            let data = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: metaURL, options: .atomic)
            DispatchQueue.main.async { NotificationCenter.default.post(name: CaptureStore.didChange, object: nil) }
        } catch {
            NSLog("Point: metadata write failed: \(error)")
        }
    }

    /// The screen where drawing started, else the one under the cursor.
    private func targetScreen() -> NSRect {
        let anchor = strokes.first(where: isLoop)?.first ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        return screen.frame
    }
}

// ─── Capture + compose + deliver ─────────────────────────────────────────────

/// Screenshot `screenFrame` (Cocoa coords), draw strokes onto it, save PNG. Returns the path.
func captureAndCompose(screen screenFrame: NSRect, strokes: [[NSPoint]], id: Int) -> String? {
    // screencapture -R wants top-left-origin global coordinates.
    let mainHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
    let topY = mainHeight - screenFrame.maxY
    let rect = String(format: "%.0f,%.0f,%.0f,%.0f",
                      screenFrame.minX, topY, screenFrame.width, screenFrame.height)
    let tmp = NSTemporaryDirectory() + "point_capture_\(Int(Date().timeIntervalSince1970 * 1000)).png"
    defer { try? FileManager.default.removeItem(atPath: tmp) }

    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    task.arguments = ["-x", "-t", "png", "-R", rect, tmp]
    do { try task.run() } catch {
        NSLog("Point: screencapture failed: \(error)")
        return nil
    }
    task.waitUntilExit()

    guard task.terminationStatus == 0,
          let img = NSImage(contentsOfFile: tmp),
          let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        NSLog("Point: capture produced no image (Screen Recording permission?)")
        return nil
    }

    let w = cg.width, h = cg.height
    let scale = CGFloat(w) / screenFrame.width
    guard let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: cg.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setStrokeColor(LOOP_COLOR.cgColor)
    ctx.setLineWidth(LOOP_WIDTH * scale)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for stroke in strokes where isLoop(stroke) {
        // Both CG and Cocoa are bottom-left origin; just translate + scale.
        let pts = stroke.map {
            CGPoint(x: ($0.x - screenFrame.minX) * scale, y: ($0.y - screenFrame.minY) * scale)
        }
        ctx.addLines(between: pts)
        ctx.strokePath()
    }

    guard let out = ctx.makeImage(),
          let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])
    else { return nil }

    try? FileManager.default.createDirectory(at: CAPTURES_DIR, withIntermediateDirectories: true)
    let dest = CAPTURES_DIR.appendingPathComponent("point_\(id).png")
    do { try png.write(to: dest, options: .atomic) } catch {
        NSLog("Point: write failed: \(error)")
        return nil
    }
    return dest.path
}

/// Apps where the agent reads files from disk, so a path is the right thing to paste
/// (and pasting an image into a terminal does nothing).
let PATH_APPS: Set<String> = [
    "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
    "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
    "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92", // Cursor
    "com.exafunction.windsurf", "dev.zed.Zed", "dev.zed.Zed-Preview",
]

/// How long to give the target app to read the pasteboard before replacing it.
let PASTE_SETTLE: TimeInterval = 0.4

func deliver(path: String, transcript: String, target: NSRunningApplication?,
             onPasted: @escaping () -> Void) {
    NSLog("Point: circle → %@ (%d chars spoken)", path, transcript.count)
    DispatchQueue.global(qos: .utility).async { SauronHook.register(screenshot: path, app: target) }

    if let id = target?.bundleIdentifier, PATH_APPS.contains(id) {
        var text = transcript.isEmpty ? "" : transcript + "\n\n"
        text += "[Screenshot: \(path)]"
        pasteText(text, target: target, onPasted: onPasted)
        return
    }

    // Chat apps and browsers can't open a local path: paste the words, then the picture itself.
    // Afterwards the clipboard holds both, so pasting again elsewhere gives the words and the picture.
    let pasteImage = {
        guard let png = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            onPasted()
            return
        }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
        let ours = NSPasteboard.general.changeCount
        NSLog("Point: pasting screenshot image into %@", target?.localizedName ?? "front app")
        if let target, NSWorkspace.shared.frontmostApplication != target { target.activate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            postCommandV()
            onPasted()
            guard !transcript.isEmpty else { return }
            // Swap in words + picture once the target has read the image, unless you copied
            // something else in the meantime.
            DispatchQueue.main.asyncAfter(deadline: .now() + PASTE_SETTLE) {
                guard NSPasteboard.general.changeCount == ours else { return }
                copyWordsAndPicture(transcript, png: png)
            }
        }
    }
    if transcript.isEmpty {
        pasteImage()
    } else {
        pasteText(transcript + " ", target: target) {
            DispatchQueue.main.asyncAfter(deadline: .now() + PASTE_SETTLE, execute: pasteImage)
        }
    }
}

/// One clipboard item carrying the words and the screenshot together: rich-text apps (Notes, Mail,
/// Messages) take the RTFD with the picture inline, browsers and chat apps get the text and the
/// PNG, and text-only apps take the plain words.
func copyWordsAndPicture(_ text: String, png: Data) {
    let item = NSPasteboardItem()
    item.setString(text, forType: .string)
    let attachment = NSTextAttachment(fileWrapper: {
        let w = FileWrapper(regularFileWithContents: png)
        w.preferredFilename = "screenshot.png"
        return w
    }())
    let rich = NSMutableAttributedString(string: text + "\n")
    rich.append(NSAttributedString(attachment: attachment))
    if let rtfd = rich.rtfd(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]) {
        item.setData(rtfd, forType: .rtfd)
    }
    item.setData(png, forType: .png)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([item])
}

/// Put `text` on the clipboard (it stays there) and paste it at the text caret of `target`.
func pasteText(_ text: String, target: NSRunningApplication?, onPasted: @escaping () -> Void) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    NSLog("Point: pasting %d chars into %@", text.count, target?.localizedName ?? "front app")

    // Overlay never took focus, but re-assert in case something else did.
    if let target, NSWorkspace.shared.frontmostApplication != target { target.activate() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
        postCommandV()
        onPasted()
    }
}

// ─── Toast ───────────────────────────────────────────────────────────────────

private var activeToast: NSPanel?

/// Small non-activating pill at the bottom of the screen under the cursor; fades after ~1.6s.
func showToast(_ message: String, seconds: TimeInterval = 1.6) {
    activeToast?.orderOut(nil)

    let label = NSTextField(labelWithString: message)
    label.font = NSFont.systemFont(ofSize: 14, weight: .medium)
    label.textColor = .white
    label.sizeToFit()

    let pad: CGFloat = 14
    let size = NSSize(width: label.frame.width + pad * 2, height: label.frame.height + pad)
    let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        ?? NSScreen.main ?? NSScreen.screens[0]
    let origin = NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + 60)

    let panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .screenSaver
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    let bg = NSView(frame: NSRect(origin: .zero, size: size))
    bg.wantsLayer = true
    bg.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
    bg.layer?.cornerRadius = size.height / 2
    label.frame.origin = NSPoint(x: pad, y: pad / 2)
    bg.addSubview(label)
    panel.contentView = bg
    panel.orderFrontRegardless()
    activeToast = panel

    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; panel.animator().alphaValue = 0 }) {
            panel.orderOut(nil)
            if activeToast === panel { activeToast = nil }
        }
    }
}

// ─── Overlay ─────────────────────────────────────────────────────────────────

final class OverlayPanel: NSPanel {
    init(screen: NSScreen, session: CircleSession) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
        contentView = OverlayView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            screenFrame: screen.frame, session: session)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class OverlayView: NSView {
    private let screenFrame: NSRect
    private weak var session: CircleSession?

    init(frame: NSRect, screenFrame: NSRect, session: CircleSession) {
        self.screenFrame = screenFrame
        self.session = session
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { session?.beginStroke(NSEvent.mouseLocation) }
    override func mouseDragged(with event: NSEvent) { session?.extendStroke(NSEvent.mouseLocation) }

    override func draw(_ dirtyRect: NSRect) {
        guard let session else { return }
        if !session.locked {
            NSColor.black.withAlphaComponent(0.12).setFill()
            bounds.fill()
        }

        LOOP_COLOR.setStroke()
        for stroke in session.strokes where stroke.count > 1 {
            let path = NSBezierPath()
            path.lineWidth = LOOP_WIDTH
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: local(stroke[0]))
            stroke.dropFirst().forEach { path.line(to: local($0)) }
            path.stroke()
        }

        // Only the screen under the cursor shows the transcript pill.
        guard NSMouseInRect(NSEvent.mouseLocation, screenFrame, false) else { return }
        let hasLoop = session.strokes.contains(where: isLoop)
        let asking = session.askingPoint
        let mode = asking
            ? (hasLoop ? "Asking Point + screenshot" : "Asking Point")
            : session.locked
            ? (hasLoop ? "Hands-free + screenshot" : "Hands-free")
            : (hasLoop ? "Dictating + screenshot" : "Dictating")
        let send = asking ? "ask" : "paste"
        let detail: String
        if session.locked {
            let stop = "press \(TriggerKey.current.symbol) to \(send) · esc to cancel"
            detail = session.liveText.isEmpty ? stop : tail(session.liveText, max: 60) + "  ·  " + stop
        } else {
            detail = !session.liveText.isEmpty
                ? tail(session.liveText, max: 90)
                : asking ? (hasLoop ? "keep talking, let go to ask" : "let go to ask · " + session.markStyle.hint)
                : (hasLoop ? "keep talking, let go to paste" : "tap space for hands-free · " + session.markStyle.hint)
        }
        drawPill(mode: mode, detail: detail)
    }

    private func local(_ p: NSPoint) -> NSPoint {
        NSPoint(x: p.x - screenFrame.minX, y: p.y - screenFrame.minY)
    }

    private func tail(_ s: String, max: Int = 110) -> String {
        s.count <= max ? s : "…" + s.suffix(max)
    }

    /// Recording pill: pulsing red dot, what's being captured (bold), then your live words.
    private func drawPill(mode: String, detail: String) {
        let str = NSMutableAttributedString(string: mode, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        str.append(NSAttributedString(string: "   " + detail, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.82),
        ]))
        let size = str.size()
        let pad: CGFloat = 14
        let dot: CGFloat = 10
        let dotGap: CGFloat = 9
        let width = pad + dot + dotGap + size.width + pad
        let pill = NSRect(x: (bounds.width - width) / 2, y: 60, width: width, height: size.height + pad)
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()

        // Pulse between 45% and 100% opacity, about once a second.
        let t = Date().timeIntervalSinceReferenceDate
        let alpha = 0.45 + 0.55 * (0.5 + 0.5 * sin(t * 2 * .pi * 0.9))
        LOOP_COLOR.withAlphaComponent(alpha).setFill()
        let dotRect = NSRect(x: pill.minX + pad, y: pill.midY - dot / 2, width: dot, height: dot)
        NSBezierPath(ovalIn: dotRect).fill()

        str.draw(at: NSPoint(x: dotRect.maxX + dotGap, y: pill.minY + pad / 2))
    }
}
