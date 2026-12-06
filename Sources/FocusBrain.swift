// The judgment behind focus nudges, kept free of AppKit so it can be tested with made-up
// readings. It is fed a reading every few seconds (which app is in front, how long since a
// key press, how long since any input) and now and then answers with something for the dot to do.

import Foundation

struct FocusBrain {
    struct Reading {
        var now: TimeInterval
        var front: String?       // bundle id of the app in front
        var frontName: String?   // its name, for the record of where you went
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

    // ─── What happened, for the session's record ─────────────────────────────
    /// A trip away from the task of a minute or more. `start` is seconds into the session.
    struct Trip: Equatable { var start: Double; var seconds: Double; var apps: [String: Double] }
    struct Nudge: Equatable { var kind: String; var at: Double; var backAfter: Double? }

    private(set) var onTaskSeconds = 0.0
    private(set) var awaySeconds = 0.0
    private(set) var idleSeconds = 0.0       // away from the Mac
    private(set) var settlingSeconds = 0.0   // before the task app was known
    private(set) var trips: [Trip] = []
    private(set) var glances = 0             // trips away shorter than a minute
    private(set) var firstDrift: Double?     // seconds into the session when the first real trip began
    private(set) var nudgeLog: [Nudge] = []
    private(set) var snoozes = 0
    private var began: Double?
    private var lastRead: Double?
    private var trip: Trip?
    private var measuredGone = false
    private enum Bucket { case none, onTask, away }
    private var bucket = Bucket.none

    static let driftAfter = 60.0

    /// Share of active time on the task, 0…1. Nil until there is some.
    var share: Double? {
        let total = onTaskSeconds + awaySeconds
        return total >= 30 ? onTaskSeconds / total : nil
    }

    /// The trips, including one still in progress.
    var allTrips: [Trip] { trips + (trip.map { $0.seconds >= Self.driftAfter ? [$0] : [] } ?? []) }

    private mutating func measure(_ r: Reading) {
        if began == nil { began = r.now }
        let dt = lastRead.map { max(0, min(r.now - $0, tick * 3)) } ?? 0
        lastRead = r.now
        if r.anyIdle >= Self.goneAfter && !r.listening {
            if !measuredGone {
                measuredGone = true
                // The input stopped a while before we could tell: hand that time back.
                var back = max(0, r.anyIdle - dt)
                switch bucket {
                case .onTask: back = min(back, onTaskSeconds); onTaskSeconds -= back
                case .away:
                    back = min(back, awaySeconds, trip?.seconds ?? 0); awaySeconds -= back
                    trip?.seconds -= back
                case .none: back = min(back, settlingSeconds); settlingSeconds -= back
                }
                idleSeconds += back
            }
            idleSeconds += dt
            return
        }
        measuredGone = false
        guard !taskApps.isEmpty else { settlingSeconds += dt; bucket = .none; return }
        let onTask = r.listening || (r.front.map { taskApps.contains($0) || $0 == own } ?? false)
        let at = r.now - (began ?? r.now)
        if onTask {
            onTaskSeconds += dt; bucket = .onTask
            endTrip()
            for i in nudgeLog.indices where nudgeLog[i].backAfter == nil { nudgeLog[i].backAfter = at - nudgeLog[i].at }
        } else {
            awaySeconds += dt; bucket = .away
            if trip == nil { trip = Trip(start: max(0, at - dt), seconds: 0, apps: [:]) }
            trip!.seconds += dt
            trip!.apps[r.frontName ?? r.front ?? "?", default: 0] += dt
            if trip!.seconds >= Self.driftAfter, firstDrift == nil { firstDrift = trip!.start }
        }
    }

    private mutating func endTrip() {
        guard let t = trip else { return }
        trip = nil
        if t.seconds >= Self.driftAfter { trips.append(t) } else { glances += 1 }
    }

    init(away: Double, stalled: Double, own: String? = nil) {
        self.away = away; self.stalled = stalled; self.own = own
    }

    mutating func snooze(until: TimeInterval) { snoozeUntil = until; snoozes += 1 }
    mutating func stop() { stopped = true }

    /// Another app counts as on task too ("research in the browser is part of my writing").
    mutating func add(app: String, now: TimeInterval) {
        guard !taskApps.contains(app) else { return }
        taskApps.append(app)
        lastOnTask = now; lastKey = now; step = 0
    }

    mutating func read(_ r: Reading) -> Action? {
        measure(r)   // the record keeps going even after the nudges stop
        guard !stopped else { return nil }
        clock = r.now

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

    private var clock = 0.0

    private mutating func count(_ action: Action) -> Action {
        nudges += 1
        if nudges > Self.maxNudges { stopped = true; return .giveUp }
        let kind: String
        switch action {
        case .ask: kind = "ask"
        case .askHarder: kind = "bounce"
        case .flyTo: kind = "fly"
        case .stalled: kind = "not_typing"
        default: kind = "other"
        }
        nudgeLog.append(Nudge(kind: kind, at: clock - (began ?? clock), backAfter: nil))
        return action
    }
}
