// The dot speaks first: once in a while, when nothing is running, it offers a short start on
// one of your list items. Off by default (Settings → Focus). Offer.swift decides when; this
// reads the Mac, says the line, and starts the session on a yes.
//
// Yes is said, not clicked (the dot follows the cursor, so there is nothing to click): hold the
// key and say "yes", or use menu bar → Focus. It reads how long since your last input and
// whether another app has the microphone. Nothing is recorded or sent.

import Cocoa
import CoreAudio

final class Offers {
    static let shared = Offers()
    static let tryMinutes = 3
    private static let onKey = "dotOffers"
    private static let everyKey = "dotOffersEveryMinutes"

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: onKey) }
        set { UserDefaults.standard.set(newValue, forKey: onKey); shared.apply() }
    }

    /// Least minutes between two offers.
    static var everyMinutes: Int {
        get { let m = UserDefaults.standard.integer(forKey: everyKey); return m > 0 ? m : 45 }
        set { UserDefaults.standard.set(newValue, forKey: everyKey); shared.apply() }
    }

    private var rules = OfferRules()
    private var ticker: Timer?
    private var asleep = false
    private var listening = false
    private var observers: [NSObjectProtocol] = []

    /// An offer is showing and can still be answered.
    var pending: OfferRules.Offer? {
        rules.pending.flatMap { $0.until >= Self.now ? $0.offer : nil }
    }

    private static var now: Double { Date().timeIntervalSinceReferenceDate }
    private static var today: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date())
    }

    /// Start or stop watching, to match the setting. Call at launch.
    func apply() {
        rules.interval = Double(Self.everyMinutes * 60)
        rules.settle = min(20 * 60, rules.interval)
        ticker?.invalidate(); ticker = nil
        guard Self.enabled else { return }
        if observers.isEmpty {
            let ws = NSWorkspace.shared.notificationCenter
            let sleepy: [(NSNotification.Name, Bool)] = [
                (NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false),
                (NSWorkspace.sessionDidResignActiveNotification, true), (NSWorkspace.sessionDidBecomeActiveNotification, false),
            ]
            observers = sleepy.map { name, value in
                ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.asleep = value }
            }
            observers.append(NotificationCenter.default.addObserver(forName: RECORDING_CHANGED, object: nil, queue: .main) { [weak self] note in
                self?.listening = note.object as? Bool ?? false
            })
        }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        let since = { (t: CGEventType) in CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: t) }
        let idle = [since(.keyDown), since(.mouseMoved), since(.leftMouseDown), since(.scrollWheel)].min() ?? 0
        let reading = OfferRules.Reading(
            now: Self.now, day: Self.today,
            busy: Countdown.shared.running || FocusSession.shared.active || FocusSession.shared.asking != nil,
            listening: listening, onCall: !listening && Self.microphoneInUse, asleep: asleep, idle: idle,
            items: Self.openItems())
        if let offer = rules.read(reading) { speak(offer) }
    }

    /// "What should I do?": offer the next item now.
    func suggest() {
        speak(rules.ask(items: Self.openItems(), now: Self.now))
    }

    private func speak(_ offer: OfferRules.Offer) {
        let dot = CompanionDot.shared
        dot.say(OfferRules.line(for: offer, minutes: Self.tryMinutes) + "  Hold \(TriggerKey.current.symbol), say yes.", mood: .remind)
        dot.bounce()
    }

    /// Yes. Starts the short session (or opens the list when there was nothing on it).
    /// Returns what it did, for a toast; nil if no offer was open.
    @discardableResult
    func accept() -> String? {
        guard let offer = rules.accept(now: Self.now) else { return nil }
        switch offer {
        case .item(let item):
            FocusSession.shared.start(label: item, minutes: Self.tryMinutes, fromList: true)
            return "Focus: \(item) · \(Countdown.menuTitle(minutes: Self.tryMinutes))"
        case .anything:
            StickyNoteController.shared.show()
            return "Your list"
        }
    }

    @discardableResult
    func decline() -> Bool { rules.decline(now: Self.now) }

    /// Unticked items in list.md, top first.
    static func openItems() -> [String] {
        guard let text = try? String(contentsOf: LIST_FILE, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n").compactMap { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("- [ ] ") else { return nil }
            let item = l.dropFirst(6).trimmingCharacters(in: .whitespaces)
            return item.isEmpty ? nil : item
        }
    }

    /// Some app is using the default microphone: most likely a call. Point's own recording counts
    /// too, so ask only while Point isn't listening.
    static var microphoneInUse: Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }
}
