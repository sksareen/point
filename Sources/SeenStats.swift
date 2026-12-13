// What the app-stay log says about how long you stay on one thing. No AppKit, so it can be
// tested with made-up stays.

import Foundation

struct Stay: Codable, Equatable {
    var app: String
    var start: Int   // seconds since 1970
    var end: Int
    /// What the window was showing: its title, or "Claude Code: project". Only there when the
    /// titles switch was on; lines written before it, or with it off, have none.
    var what: String? = nil
    var seconds: Int { max(0, end - start) }
}

struct SeenStats {
    /// A glance at another app this short doesn't end a stay: you looked something up and came back.
    static let glance = 60

    var stays: [Stay] = []          // merged, glances folded in
    var activeSeconds = 0
    var typical = 0                 // median stay, seconds
    var longStays = 0               // stays of 30 minutes or more
    var shareLong = 0.0             // share of active time spent in those
    var switchesPerHour = 0.0
    var longest: Stay?
    var days = 0

    init(_ raw: [Stay]) {
        // 1. Join back-to-back rows in the same app. 2. Fold in glances: A, a short B, A again is one stay in A.
        var merged: [Stay] = []
        for s in raw.sorted(by: { $0.start < $1.start }) where s.seconds > 0 {
            if let last = merged.last, last.app == s.app, s.start - last.end <= Self.glance {
                merged[merged.count - 1].end = max(last.end, s.end)
            } else if merged.count >= 2, merged[merged.count - 2].app == s.app,
                      merged[merged.count - 1].seconds < Self.glance,
                      s.start - merged[merged.count - 1].end <= Self.glance,
                      merged[merged.count - 1].start - merged[merged.count - 2].end <= Self.glance {
                merged.removeLast()
                merged[merged.count - 1].end = s.end
            } else {
                merged.append(s)
            }
        }
        stays = merged
        guard !merged.isEmpty else { return }
        let lengths = merged.map(\.seconds).sorted()
        activeSeconds = lengths.reduce(0, +)
        typical = lengths[(lengths.count - 1) / 2]
        let long = merged.filter { $0.seconds >= 1800 }
        longStays = long.count
        shareLong = activeSeconds > 0 ? Double(long.map(\.seconds).reduce(0, +)) / Double(activeSeconds) : 0
        switchesPerHour = activeSeconds > 0 ? Double(merged.count - 1) / (Double(activeSeconds) / 3600) : 0
        longest = merged.max { $0.seconds < $1.seconds }
        days = Set(merged.map { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: Double($0.start))) }).count
    }

    static func span(_ seconds: Int) -> String {
        if seconds < 90 { return "\(seconds) sec" }
        let m = Int((Double(seconds) / 60).rounded())
        return m < 90 ? "\(m) min" : String(format: "%.1f hours", Double(seconds) / 3600)
    }

    /// One or two plain sentences for the dot.
    func sentence(period: String) -> String {
        guard let longest, activeSeconds >= 600 else { return "Not enough yet. Ask me again later \(period == "today" ? "today" : "this week")." }
        var s = "\(period.prefix(1).uppercased() + period.dropFirst()): you usually stay \(Self.span(typical)) in one app. Longest: \(Self.span(longest.seconds)) in \(longest.app)."
        if longStays > 0 { s += " \(Int((shareLong * 100).rounded()))% of your time was in blocks of 30 min or more." }
        return s
    }

    var json: [String: Any] {
        ["active_minutes": activeSeconds / 60, "typical_stay_seconds": typical, "stays": stays.count,
         "stays_30min_plus": longStays, "share_of_time_in_30min_plus": (shareLong * 100).rounded() / 100,
         "switches_per_hour": (switchesPerHour * 10).rounded() / 10, "days": days,
         "longest": longest.map { ["app": $0.app, "minutes": $0.seconds / 60, "start": $0.start] as [String: Any] } ?? NSNull()]
    }
}

/// One thing you said, when, and the subject it was about (labelled by reading your captures).
struct Said: Equatable {
    var time: Int        // seconds since 1970
    var subject: String
}

/// How long you stay on one subject, judged by what you said. A stretch is a run of captures on
/// the same subject; it lasts until the first capture about something else. A break of 30
/// minutes ends the sitting, and the stretch with it.
struct SubjectStats {
    static let sittingGap = 1800

    struct Stretch: Equatable { var subject: String; var start: Int; var seconds: Int; var captures: Int }

    var stretches: [Stretch] = []   // those with a known length
    var typical = 0
    var longest: Stretch?
    var subjects = 0
    var returns = 0                 // times you came back to a subject you'd left, within a sitting
    var captures = 0

    init(_ said: [Said]) {
        let all = said.sorted { $0.time < $1.time }
        captures = all.count
        subjects = Set(all.map { $0.subject.lowercased() }).count
        var sitting: [Said] = []
        func close() {
            guard !sitting.isEmpty else { return }
            var seen = Set<String>()
            var i = 0
            while i < sitting.count {
                var j = i
                while j + 1 < sitting.count, sitting[j + 1].subject.lowercased() == sitting[i].subject.lowercased() { j += 1 }
                let key = sitting[i].subject.lowercased()
                if !seen.insert(key).inserted { returns += 1 }
                // Until the next capture on something else; the last run of a sitting ends at its last capture.
                let end = j + 1 < sitting.count ? sitting[j + 1].time : sitting[j].time
                if end > sitting[i].time {
                    stretches.append(Stretch(subject: sitting[i].subject, start: sitting[i].time, seconds: end - sitting[i].time, captures: j - i + 1))
                }
                i = j + 1
            }
            sitting = []
        }
        for s in all {
            if let last = sitting.last, s.time - last.time > Self.sittingGap { close() }
            sitting.append(s)
        }
        close()
        let lengths = stretches.map(\.seconds).sorted()
        if !lengths.isEmpty { typical = lengths[(lengths.count - 1) / 2] }
        longest = stretches.max { $0.seconds < $1.seconds }
    }

    func sentence(period: String) -> String {
        guard let longest, stretches.count >= 5 else { return "You haven't said enough \(period) for me to tell what you stay on." }
        var s = "From what you said \(period): about \(SeenStats.span(typical)) on one subject before you move. Longest: \(SeenStats.span(longest.seconds)) on \(longest.subject)."
        if returns > 0 { s += " \(subjects) subjects, and you came back to an earlier one \(returns) time\(returns == 1 ? "" : "s")." }
        return s
    }

    var json: [String: Any] {
        ["captures": captures, "subjects": subjects, "returns_to_earlier_subject": returns,
         "stretches": stretches.count, "typical_stretch_seconds": typical,
         "longest": longest.map { ["subject": $0.subject, "minutes": $0.seconds / 60, "start": $0.start, "captures": $0.captures] as [String: Any] } ?? NSNull()]
    }
}
