// The judgment behind focus nudges, kept free of AppKit so it can be tested with made-up
// readings. It is fed a reading every few seconds (which app is in front, how long since a
// key press, how long since any input) and now and then answers with something for the dot to do.

import Foundation

struct FocusBrain {
    struct Reading {
        var now: TimeInterval
        var front: String?       // bundle id of the app in front
        var keyIdle: Double      // seconds since the last key press, anywhere
        var anyIdle: Double      // seconds since any input at all
        var listening = false    // Point is taking dictation
    }

    enum Action: Equatable {
        case watching(String)    // the task app was just chosen
        case ask                 // first nudge: the task's own words, as a question
        case askHarder           // second: a bounce, and the time left
        case flyTo(String)       // third: go to the task app's window and wait there
        case stalled             // in the app, but no typing for a while: one quiet line
        case back                // first input after being away from the Mac
        case giveUp              // too many nudges this session: stop asking
    }

    /// Seconds away from the task app before the first nudge.
    var away: Double
    /// Seconds in the task app without a key press before the quiet line. 0 turns it off.
    var stalled: Double
    /// Seconds between readings.
    var tick: Double = 5
    /// Point's own bundle id: its windows (the sticky, Settings) never count as drifting.
    var own: String?

    static let goneAfter = 180.0   // no input at all for this long: you left the desk, or you're thinking
    static let maxNudges = 8       // per session
    static let typingTicks = 3     // readings with typing before an app becomes the task app

    private(set) var taskApps: [String] = []
    private(set) var stopped = false
    private var typing: [String: Int] = [:]
    private var lastOnTask = 0.0
    private var lastKey = 0.0
    private var lastStall = -Double.infinity
    private var snoozeUntil = 0.0
    private var step = 0            // how far up the ladder this trip away has gone
    private var patience = 1.0      // doubles when a whole ladder is ignored
    private var goneAt: Double?
    private var nudges = 0

    init(away: Double, stalled: Double, own: String? = nil) {
        self.away = away; self.stalled = stalled; self.own = own
    }

    mutating func snooze(until: TimeInterval) { snoozeUntil = until }
    mutating func stop() { stopped = true }

    /// Another app counts as on task too ("research in the browser is part of my writing").
    mutating func add(app: String, now: TimeInterval) {
        guard !taskApps.contains(app) else { return }
        taskApps.append(app)
        lastOnTask = now; lastKey = now; step = 0
    }

    mutating func read(_ r: Reading) -> Action? {
        guard !stopped else { return nil }

        // Gone: nudging an empty chair, or someone thinking with their hands off the keys, is the
        // worst thing this can do. Say nothing, and take the idle time off the clocks afterwards.
        if r.anyIdle >= Self.goneAfter && !r.listening {
            if goneAt == nil { goneAt = r.now - r.anyIdle }
            return nil
        }
        if let since = goneAt {
            goneAt = nil
            let gap = r.now - since
            lastOnTask += gap; lastKey += gap
            if !taskApps.isEmpty && r.now >= snoozeUntil { return .back }
        }

        // No task app yet: it's the first app you type in for a little while.
        if taskApps.isEmpty {
            guard let f = r.front, f != own, r.keyIdle <= tick + 1 else { return nil }
            typing[f, default: 0] += 1
            guard typing[f]! >= Self.typingTicks else { return nil }
            taskApps = [f]; lastOnTask = r.now; lastKey = r.now
            return .watching(f)
        }

        let onTask = r.front.map { taskApps.contains($0) || $0 == own } ?? false
        if onTask || r.listening {
            if step >= 3 { patience = min(patience * 2, 4) }   // the whole ladder was ignored: ask less
            step = 0
            lastOnTask = r.now
            if r.keyIdle <= tick + 1 || r.listening || r.front == own { lastKey = r.now }
            guard r.now >= snoozeUntil, stalled > 0, r.now - lastKey >= stalled,
                  r.now - lastStall >= max(600, stalled) else { return nil }
            lastStall = r.now
            return count(.stalled)
        }

        // Somewhere else. The typing clock only runs inside the task app.
        lastKey = r.now
        if r.now < snoozeUntil { lastOnTask = r.now; return nil }
        let gone = r.now - lastOnTask, first = away * patience
        if step == 0, gone >= first { step = 1; return count(.ask) }
        if step == 1, gone >= first * 1.67 { step = 2; return count(.askHarder) }
        if step == 2, gone >= first * 3.33 { step = 3; return count(.flyTo(taskApps[0])) }
        return nil
    }

    private mutating func count(_ action: Action) -> Action {
        nudges += 1
        if nudges > Self.maxNudges { stopped = true; return .giveUp }
        return action
    }
}
