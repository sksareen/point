// The top of the Today view: the missions strip, then what is running now or what to start next.
// It draws a HubData and calls HubActions, and touches nothing else, so `Point --render-panels`
// can draw it from made-up data.

import SwiftUI

/// The missions with today's time and open count, then the Now card. Takes the width it is given
/// and as much height as it needs. Nothing at all when missions are off and nothing is running.
struct TodayTop: View {
    let data: HubData
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @ObservedObject private var look = HubLook.shared

    private var showsStrip: Bool { data.missionsOn && !data.missions.isEmpty }

    var body: some View {
        if showsStrip || data.now != nil {
            VStack(alignment: .leading, spacing: 0) {
                if showsStrip {
                    strip
                    if data.timeOn { elsewhere }
                }
                nowCard
            }
            // The bottom space keeps the list below from touching the card.
            .padding(.horizontal, HubLook.margin).padding(.top, HubLook.Space.xs).padding(.bottom, HubLook.Space.l)
            .fontDesign(HubLook.shared.design)
            .foregroundStyle(look.ink)
        }
    }

    // ─── The missions strip ──────────────────────────────────────────────────

    /// Text sizes (before the text scale) and spacing for the cards. Four or five cards are
    /// narrow: they get less padding and smaller type so the number is never cut.
    private struct StripSize { var gap, pad, name, number, small: CGFloat }
    private var stripSize: StripSize {
        // On the type scale and the 4-point grid: three cards get the full card padding.
        switch data.missions.count {
        case ...3: return StripSize(gap: HubLook.Space.s, pad: HubLook.Space.m, name: HubLook.Size.secondary, number: HubLook.Size.title, small: HubLook.Size.secondary)
        case 4: return StripSize(gap: HubLook.Space.s, pad: HubLook.Space.s, name: HubLook.Size.label, number: HubLook.Size.body, small: HubLook.Size.label)
        default: return StripSize(gap: HubLook.Space.xs, pad: HubLook.Space.s, name: HubLook.Size.label, number: HubLook.Size.body, small: HubLook.Size.label)
        }
    }

    private var strip: some View {
        let size = stripSize
        return HStack(spacing: size.gap) {
            ForEach(data.missions) { mission in
                let selected = data.filter.map { $0.caseInsensitiveCompare(mission.name) == .orderedSame } ?? false
                Button { HubActions.filter(mission.name) } label: { card(mission, size, selected: selected) }
                    .buttonStyle(.hub)
                    .help(selected ? "Show the whole list again" : "Show only the to-dos under \(mission.name)")
            }
        }
        // Every card as tall as the tallest, even when one of them had to shrink its text.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ mission: HubData.Mission, _ size: StripSize, selected: Bool) -> some View {
        let color = HubData.color(mission.index) ?? look.faint
        // A zero reads softer, so the missions with something in them stand out.
        let quiet = data.timeOn ? mission.today < 60 : mission.open == 0
        // Each row keeps its full height when its text had to shrink, so the cards stay level.
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: HubLook.Space.xs * (1 + scale) / 2) {
                MissionRing(color: color, size: size.name * 0.84 * scale)
                Text(mission.name).font(.system(size: size.name * scale, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(height: rowHeight(size.name))
            Text(data.timeOn ? HubData.clock(mission.today) : "\(mission.open)")
                .font(.system(size: size.number * scale, weight: HubLook.Weight.title)).monospacedDigit()
                .foregroundStyle(quiet ? look.softOnFill : look.ink)
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(height: rowHeight(size.number))
            Text(data.timeOn ? "\(mission.open) open" : "open")
                .font(.system(size: size.small * scale)).foregroundStyle(look.softOnFill)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(height: rowHeight(size.small))
        }
        .padding(.horizontal, size.pad).padding(.vertical, size.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(selected ? look.ink.opacity(0.2) : look.fill, in: RoundedRectangle(cornerRadius: HubLook.radius))
        .overlay {
            if selected { RoundedRectangle(cornerRadius: HubLook.radius).strokeBorder(color, lineWidth: 1.5) }
        }
        .contentShape(RoundedRectangle(cornerRadius: HubLook.radius))
    }

    /// The height of one line of text at this size, about what the font takes on its own.
    private func rowHeight(_ size: CGFloat) -> CGFloat { (size * scale * 1.2).rounded(.up) }

    /// Today's time that went to no mission. Misc holds what isn't sorted yet too: until it is,
    /// it serves no mission either.
    private var elsewhere: some View {
        Text("\(Missions.maintenance) \(HubData.clock(data.maintenanceToday)) \u{00B7} \(Missions.misc) \(HubData.clock(data.otherToday))")
            .font(.system(size: HubLook.Size.secondary * scale)).monospacedDigit().foregroundStyle(look.soft)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.top, HubLook.Space.s)
    }

    // ─── The Now card ────────────────────────────────────────────────────────

    @ViewBuilder private var nowCard: some View {
        Group {
            if let now = data.now {
                if now.focusing { focusCard(now) } else { timerCard(now) }
            } else if let next = data.next {
                nextCard(next)
            }
        }
        .padding(.top, showsStrip ? HubLook.Space.l : 0)
        if let stale = data.stale, data.now == nil { staleRow(stale) }
    }

    /// "4 days" once a to-do has sat a while; nothing before that.
    private func sat(_ days: Int) -> String? { days >= Coach.staleDays ? "\(days) days" : nil }

    /// The coach's first move, under a task: the thing small enough to start.
    private func firstMove(_ text: String) -> some View {
        Text("\(Text("First move:").fontWeight(.semibold)) \(text)")
            .font(.system(size: HubLook.Size.body * scale)).foregroundStyle(look.softOnFill)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }

    /// The to-do that has sat longest, under the card: said plainly, with a way to shrink it or let it go.
    private func staleRow(_ stale: HubData.Stale) -> some View {
        VStack(alignment: .leading, spacing: HubLook.Space.xs) {
            HubLabel("Sitting \(stale.days) days", scale: scale)
                .padding(.bottom, HubLook.Space.xs)
            Text(stale.task).font(.system(size: HubLook.Size.body * scale, weight: HubLook.Weight.control))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let first = stale.first { firstMove(first) }
            HStack(spacing: 8) {
                if stale.steps >= 2 {
                    Button("Break down") { HubActions.breakDown(stale.task) }
                        .help("Add its steps to today's list")
                }
                Button("Drop") { HubActions.drop(stale.task) }.help("Cross it off without doing it")
            }
            .buttonStyle(pill)
            .padding(.top, HubLook.Space.s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Its text starts where the card's text above does.
        .padding(.horizontal, HubLook.Space.l).padding(.top, HubLook.Space.xl)
        .help(stale.note ?? "")
    }

    /// NOW or NEXT UP at the card's top left, the mission (ring and name, soft) at its top right.
    private func header(_ text: String, _ mission: String?, _ index: Int?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            HubLabel(text, scale: scale).lineLimit(1)
            Spacer(minLength: 0)
            if let mission {
                HStack(spacing: HubLook.Space.xs * (1 + scale) / 2 + 2) {
                    MissionRing(color: HubData.color(index) ?? look.faint, size: 10 * scale)
                    Text(mission).lineLimit(1)
                        .font(.system(size: HubLook.Size.button * scale)).foregroundStyle(look.softOnFill)
                }
            }
        }
    }

    /// A focus session: the task, the time left, and what to do with it.
    private func focusCard(_ now: HubData.Now) -> some View {
        filled {
            header("Now", now.mission, now.missionIndex)
            task(now.task.isEmpty ? "Focus session" : now.task)
            if let ends = now.ends { TimeLeft(ends: ends).font(timeFont) }
            HStack(spacing: 8) {
                // The one solid button: finishing is what the session is for.
                Button("Done") { HubActions.done() }.buttonStyle(strongPill).help("Finish the session and tick the to-do")
                Group {
                    Button("+10 min") { HubActions.addTime() }.help("Keep going for ten more minutes")
                    Button("Stop") { HubActions.stop() }.help("Stop the timer without ticking anything")
                }
                .buttonStyle(pill)
            }
            .padding(.top, HubLook.Space.s)
        }
    }

    /// A timer or stopwatch with no focus session behind it: its name, the time, and a way to stop it.
    private func timerCard(_ now: HubData.Now) -> some View {
        filled {
            header("Now", now.mission, now.missionIndex)
            task(now.task.isEmpty ? (now.ends == nil ? "Stopwatch" : "Timer") : now.task)
            Group {
                if let ends = now.ends {
                    TimeLeft(ends: ends)
                } else if let began = now.began {
                    TimeSince(began: began)
                }
            }
            .font(timeFont)
            // Stopping is all this card does, so it is the solid one.
            Button("Stop") { HubActions.stop() }.buttonStyle(strongPill).help("Stop the timer")
                .padding(.top, HubLook.Space.s)
        }
    }

    /// Nothing is running: the to-do to start, one click away.
    private func nextCard(_ next: HubData.Next) -> some View {
        filled {
            header(["Next up", sat(next.days)].compactMap { $0 }.joined(separator: " \u{00B7} "), next.mission, next.missionIndex)
            task(next.task)
            if let first = next.first { firstMove(first) }
            HStack(spacing: 8) {
                Button { HubActions.start(next.task) } label: {
                    HStack(spacing: HubLook.Space.xs + scale) {
                        Image(systemName: "play.fill").font(.system(size: HubLook.Size.label * scale))
                        Text("Start 25 min")
                    }
                }
                // The one solid button here: starting is what this card is for.
                .buttonStyle(strongPill)
                .help("Start a 25 minute focus session on this")
                if next.steps >= 2 {
                    Button("Break down") { HubActions.breakDown(next.task) }.buttonStyle(pill)
                        .help("Add its steps to today's list, so the first one comes up next")
                }
            }
            .padding(.top, HubLook.Space.s)
        }
    }

    private var pill: PillStyle { PillStyle(scale: scale, ink: look.ink, fill: look.ink.opacity(0.16)) }
    /// Each state of the card has one of these: the thing to press.
    private var strongPill: PillStyle {
        PillStyle(scale: scale, ink: Color(nsColor: StickyNoteController.onLight ? .white : NSColor(white: 0.1, alpha: 1)),
                  fill: look.ink, strong: true)
    }
    /// The time left or gone: its own line, the biggest type in the window, so it reads at a glance.
    private var timeFont: Font { .system(size: HubLook.Size.display * scale, weight: HubLook.Weight.title).monospacedDigit() }

    private func filled<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        // The main card: 16 all round, 8 between its lines.
        VStack(alignment: .leading, spacing: HubLook.Space.s) { content() }
            .padding(HubLook.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.radius))
    }

    private func task(_ text: String) -> some View {
        Text(text).font(.system(size: HubLook.Size.title * scale, weight: HubLook.Weight.title))
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
}

/// The open ring the list draws in front of a to-do, in a mission's colour.
struct MissionRing: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        Circle().strokeBorder(color, lineWidth: max(1.5, size * 0.16)).frame(width: size, height: size)
    }
}

/// "19 min left", then "40 s left" in the last minute. "time's up" once the end has passed.
private struct TimeLeft: View {
    let ends: Date
    var lead = ""

    var body: some View {
        TimelineView(TimeTicks(ends: ends)) { context in
            let text = HubData.left(ends.timeIntervalSince(context.date))
            // On its own it starts the line, so it gets a capital.
            Text(lead.isEmpty && text == HubData.timesUp ? "Time's up" : lead + text).monospacedDigit().lineLimit(1)
        }
    }
}

/// "12 min", counting up: how long a stopwatch has run.
private struct TimeSince: View {
    let began: Date
    var lead = ""

    var body: some View {
        TimelineView(TimeTicks(began: began)) { context in
            Text(lead + HubData.elapsed(context.date.timeIntervalSince(began))).monospacedDigit().lineLimit(1)
        }
    }
}

/// The moments a countdown (to `ends`) or a stopwatch (from `began`) reads differently, as
/// HubData.left and HubData.elapsed put it: once a minute, as the timer's own minute turns, and
/// every second in the minute that shows seconds. Nothing redraws in between.
struct TimeTicks: TimelineSchedule {
    var ends: Date? = nil
    var began: Date? = nil

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = start
        return AnyIterator {
            guard let now = next else { return nil }
            next = after(now).flatMap { $0 > now ? $0 : nil }
            return now
        }
    }

    /// The first moment after `date` that the words change; nil once a countdown is over.
    func after(_ date: Date) -> Date? {
        // Evened out as the words are, so a boundary is never counted twice.
        let even = { (t: TimeInterval) in (t * 20).rounded() / 20 }
        if let ends {
            let left = even(ends.timeIntervalSince(date))
            guard left > 0 else { return nil }
            // Rounded up: "19 min left" turns into "18" when 18 minutes are left.
            let at = left > 60 ? ((left / 60).rounded(.up) - 1) * 60 : left.rounded(.up) - 1
            return ends.addingTimeInterval(-at)
        }
        guard let began else { return nil }
        // Rounded down: "12 min" turns into "13" when 13 minutes have gone.
        let gone = max(0, even(date.timeIntervalSince(began)))
        let at = gone >= 60 ? ((gone / 60).rounded(.down) + 1) * 60 : gone.rounded(.down) + 1
        return began.addingTimeInterval(at)
    }
}

/// A small capsule button. `strong` is the one to press: bigger, and solid.
private struct PillStyle: ButtonStyle {
    let scale: Double
    let ink: Color
    let fill: Color
    var strong = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // A text button: 13 medium, 12 each side, 28 tall (all times the text size).
            .font(.system(size: HubLook.Size.secondary * scale, weight: HubLook.Weight.control))
            .foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, HubLook.Space.m * (1 + scale) / 2)
            .frame(minHeight: HubLook.control * (1 + scale) / 2)
            .background(fill, in: RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
    }
}
