// What the app-stay log says about how long you stay on one thing. No AppKit, so it can be
// tested with made-up stays.

import Foundation

struct Stay: Codable, Equatable {
    var app: String
    var start: Int   // seconds since 1970
    var end: Int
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
        days = Set(merged.map { $0.start / 86400 }).count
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
