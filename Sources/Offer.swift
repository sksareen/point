// When the dot may offer to start something: "3 minutes on 'Draft the email'? Just try."
// Only the rules live here, so they can be tested without a clock; OfferRunner.swift reads the
// Mac and speaks. The hard part of an app that talks first is not becoming noise, so every
// rule below is a reason to stay quiet.

import Foundation

struct OfferRules {
    /// Least time between two offers.
    var interval: Double = 45 * 60
    /// Least quiet time after a session ends (or Point starts) before the first offer.
    var settle: Double = 20 * 60
    /// With no input for this long the chair is empty: say nothing.
    var awayAfter: Double = 180
    /// How long an offer can be answered.
    var answerWindow: Double = 60
    /// Offers left unanswered in a row before it stops for the day.
    var giveUpAfter = 2
    /// "Anything you want to start?" with an empty list: at most this many a day, this far apart.
    var emptyAsksPerDay = 2
    var emptyAskGap: Double = 3 * 3600

    struct Reading {
        var now: Double
        var day: String              // local day, e.g. "2026-12-08"
        var busy: Bool               // a timer or focus session is running
        var listening: Bool          // Point is recording
        var onCall: Bool             // another app has the microphone
        var asleep: Bool             // screen off or locked
        var idle: Double             // seconds since any input
        var items: [String]          // unticked list items, top first
    }

    enum Offer: Equatable {
        case item(String)
        case anything                // the list is empty
    }

    private(set) var pending: (offer: Offer, until: Double, asked: Bool)?
    private var quietSince: Double?
    private var lastOffer: Double?
    private var ignored = 0
    private var silentDay: String?
    private var lastItem: String?
    private var emptyAsks: (day: String, count: Int, last: Double)?

    /// Call every half minute or so. Returns an offer to speak now, if any.
    mutating func read(_ r: Reading) -> Offer? {
        expire(now: r.now, day: r.day)
        if quietSince == nil { quietSince = r.now }
        if r.busy { quietSince = r.now; return nil }
        guard pending == nil, !r.listening, !r.onCall, !r.asleep, r.idle < awayAfter,
              silentDay != r.day,
              r.now - (quietSince ?? r.now) >= settle,
              lastOffer.map({ r.now - $0 >= interval }) ?? true else { return nil }
        if r.items.isEmpty {
            let today = emptyAsks.flatMap { $0.day == r.day ? $0 : nil }
            guard (today?.count ?? 0) < emptyAsksPerDay,
                  emptyAsks.map({ r.now - $0.last >= emptyAskGap }) ?? true else { return nil }
            emptyAsks = (r.day, (today?.count ?? 0) + 1, r.now)
        }
        return make(items: r.items, now: r.now, asked: false)
    }

    /// The user asked ("what should I do?"): offer now, whatever the timing rules say.
    mutating func ask(items: [String], now: Double) -> Offer {
        make(items: items, now: now, asked: true)
    }

    private mutating func make(items: [String], now: Double, asked: Bool) -> Offer {
        let offer: Offer
        if items.isEmpty { offer = .anything } else {
            // The one after last time's, so it doesn't keep on about the same item.
            let next = lastItem.flatMap { items.firstIndex(of: $0) }.map { items[($0 + 1) % items.count] } ?? items[0]
            lastItem = next
            offer = .item(next)
        }
        pending = (offer, now + answerWindow, asked)
        if !asked { lastOffer = now }
        return offer
    }

    /// Yes: returns what was offered, if it's still open.
    mutating func accept(now: Double) -> Offer? {
        guard let p = pending, now <= p.until else { return nil }
        pending = nil
        ignored = 0
        return p.offer
    }

    /// "Not now": an answer, so it doesn't count toward going silent.
    mutating func decline(now: Double) -> Bool {
        guard let p = pending, now <= p.until else { return false }
        pending = nil
        ignored = 0
        return true
    }

    /// An offer nobody answered. Two in a row and it's quiet until tomorrow.
    private mutating func expire(now: Double, day: String) {
        guard let p = pending, now > p.until else { return }
        pending = nil
        guard !p.asked else { return }
        ignored += 1
        if ignored >= giveUpAfter { silentDay = day; ignored = 0 }
    }

    /// What to say. `pick` chooses among the lines (random in the app, fixed in tests).
    static func line(for offer: Offer, minutes: Int, pick: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String {
        switch offer {
        case .anything:
            return "Anything you want to start?"
        case .item(let item):
            let short = item.count > 40 ? String(item.prefix(39)) + "…" : item
            let lines = [
                "\(minutes) minutes on “\(short)”? Just try.",
                "Start small: \(minutes) minutes on “\(short)”?",
                "“\(short)”. Just \(minutes) minutes?",
                "Want to start “\(short)”? \(minutes) minutes.",
            ]
            return lines[pick(lines.count)]
        }
    }
}
