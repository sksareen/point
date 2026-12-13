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
            .padding(.horizontal, HubLook.margin).padding(.top, 4).padding(.bottom, 12)
            .fontDesign(HubLook.shared.design)
            .foregroundStyle(look.ink)
        }
    }

    // ─── The missions strip ──────────────────────────────────────────────────

    /// Text sizes (before the text scale) and spacing for the cards. Four or five cards are
    /// narrow: they get less padding and smaller type so the number is never cut.
    private struct StripSize { var gap, pad, name, number, small: CGFloat }
    private var stripSize: StripSize {
        // Spacing grows half as fast as the text, so a small window at the plain text size
        // still has room for the names.
        let room = (1 + scale) / 2
        switch data.missions.count {
        case ...3: return StripSize(gap: 6 * room, pad: 9 * room, name: 12, number: 19, small: 11)
        case 4: return StripSize(gap: 4.5 * room, pad: 6.5 * room, name: 11, number: 17, small: 10.5)
        default: return StripSize(gap: 3.8 * room, pad: 5.2 * room, name: 10, number: 15, small: 10)
        }
    }

    private var strip: some View {
        let size = stripSize
        return HStack(spacing: size.gap) {
            ForEach(data.missions) { mission in
                let selected = data.filter.map { $0.caseInsensitiveCompare(mission.name) == .orderedSame } ?? false
                Button { HubActions.filter(mission.name) } label: { card(mission, size, selected: selected) }
                    .buttonStyle(.plain)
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
            HStack(spacing: 4 + 1.5 * scale) {
                MissionRing(color: color, size: size.name * 0.84 * scale)
                Text(mission.name).font(.system(size: size.name * scale, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(height: rowHeight(size.name))
            Text(data.timeOn ? HubData.clock(mission.today) : "\(mission.open)")
                .font(.system(size: size.number * scale, weight: .medium)).monospacedDigit()
                .foregroundStyle(quiet ? look.softOnFill : look.ink)
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(height: rowHeight(size.number))
            Text(data.timeOn ? "\(mission.open) open" : "open")
                .font(.system(size: size.small * scale)).foregroundStyle(look.softOnFill)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(height: rowHeight(size.small))
        }
        .padding(.horizontal, size.pad).padding(.vertical, 5 + 3 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(selected ? look.ink.opacity(0.2) : look.fill, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            if selected { RoundedRectangle(cornerRadius: 10).strokeBorder(color, lineWidth: 1.5) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }

    /// The height of one line of text at this size, about what the font takes on its own.
    private func rowHeight(_ size: CGFloat) -> CGFloat { (size * scale * 1.2).rounded(.up) }

    /// Today's time that went to no mission. Misc holds what isn't sorted yet too: until it is,
    /// it serves no mission either.
    private var elsewhere: some View {
        Text("\(Missions.maintenance) \(HubData.clock(data.maintenanceToday)) \u{00B7} \(Missions.misc) \(HubData.clock(data.otherToday))")
            .font(.system(size: 11 * scale)).monospacedDigit().foregroundStyle(look.soft)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.top, 7)
    }

    // ─── The Now card ────────────────────────────────────────────────────────

    @ViewBuilder private var nowCard: some View {
        if let now = data.now {
            label("Now")
            if now.focusing { focusCard(now) } else { timerCard(now) }
        } else if let next = data.next {
            label("Next up")
            nextCard(next)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased()).kerning(1.0)
            .font(.system(size: 11.5 * scale, weight: .bold)).foregroundStyle(look.head)
            .padding(.top, showsStrip ? 14 : 0).padding(.bottom, 6)
    }

    /// A focus session: the task, its mission and the time left, and what to do with it.
    private func focusCard(_ now: HubData.Now) -> some View {
        filled {
            task(now.task.isEmpty ? "Focus session" : now.task)
            missionLine(now.mission, now.missionIndex, ends: now.ends)
            HStack(spacing: 8) {
                // The one solid button: finishing is what the session is for.
                Button("Done") { HubActions.done() }.buttonStyle(strongPill).help("Finish the session and tick the to-do")
                Group {
                    Button("+10 min") { HubActions.addTime() }.help("Keep going for ten more minutes")
                    Button("Stop") { HubActions.stop() }.help("Stop the timer without ticking anything")
                }
                .buttonStyle(pill)
            }
            .padding(.top, 3)
        }
    }

    /// A timer or stopwatch with no focus session behind it: one line and a way to stop it.
    private func timerCard(_ now: HubData.Now) -> some View {
        filled {
            HStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(now.task.isEmpty ? (now.ends == nil ? "Stopwatch" : "Timer") : now.task).lineLimit(1)
                        .font(.system(size: 17 * scale, weight: .semibold))
                    Group {
                        if let ends = now.ends {
                            TimeLeft(ends: ends, lead: " \u{00B7} ")
                        } else if let began = now.began {
                            TimeSince(began: began, lead: " \u{00B7} ")
                        }
                    }
                    .font(timeFont).layoutPriority(1)
                }
                Spacer(minLength: 0)
                // Stopping is all this card does, so it is the solid one.
                Button("Stop") { HubActions.stop() }.buttonStyle(strongPill).help("Stop the timer")
            }
        }
    }

    /// Nothing is running: the to-do to start, one click away.
    private func nextCard(_ next: HubData.Next) -> some View {
        filled {
            task(next.task)
            missionLine(next.mission, next.missionIndex, ends: nil)
            Button { HubActions.start(next.task) } label: {
                HStack(spacing: 4 + scale) {
                    Image(systemName: "play.fill").font(.system(size: 8.5 * scale))
                    Text("Start 25 min")
                }
            }
            // The one solid button here: starting is what this card is for.
            .buttonStyle(strongPill)
            .help("Start a 25 minute focus session on this")
            .padding(.top, 3)
        }
    }

    private var pill: PillStyle { PillStyle(scale: scale, ink: look.ink, fill: look.ink.opacity(0.16)) }
    /// Each state of the card has one of these: the thing to press.
    private var strongPill: PillStyle {
        PillStyle(scale: scale, ink: Color(nsColor: StickyNoteController.onLight ? .white : NSColor(white: 0.1, alpha: 1)),
                  fill: look.ink, strong: true)
    }
    /// The time left or gone: in full ink, a size under the task, so it reads at a glance.
    private var timeFont: Font { .system(size: 15 * scale, weight: .medium).monospacedDigit() }

    private func filled<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        // Padded like a mission card (three across), so the text in both starts on one line.
        VStack(alignment: .leading, spacing: 4 * scale) { content() }
            .padding(.horizontal, 9 * (1 + scale) / 2).padding(.vertical, 6 + 3.5 * scale)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(look.fill, in: RoundedRectangle(cornerRadius: 10))
    }

    private func task(_ text: String) -> some View {
        Text(text).font(.system(size: 17 * scale, weight: .semibold))
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }

    /// "Marathon · 19 min left" behind the mission's ring, the mission soft and the time in full
    /// ink. Just the time when there is no mission, just the mission when nothing is counting
    /// down, and no line at all with neither.
    @ViewBuilder private func missionLine(_ mission: String?, _ index: Int?, ends: Date?) -> some View {
        if mission != nil || ends != nil {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if let mission {
                    let small = 13 * scale
                    MissionRing(color: HubData.color(index) ?? look.faint, size: 11 * scale)
                        // Centred on the mission's letters, not sat on their baseline.
                        .alignmentGuide(.firstTextBaseline) { $0.height / 2 + small * 0.35 }
                        .padding(.trailing, 4 + 2 * scale)
                    Text(mission + (ends == nil ? "" : " \u{00B7} ")).lineLimit(1)
                        .font(.system(size: small)).foregroundStyle(look.softOnFill)
                }
                if let ends {
                    // A long mission name gives way, the time never does.
                    TimeLeft(ends: ends).font(timeFont).foregroundStyle(look.ink).layoutPriority(1)
                }
            }
        }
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
            .font(.system(size: (strong ? 12 : 11) * scale, weight: strong ? .semibold : .medium))
            .foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, (strong ? 7 : 5) + 4 * scale).padding(.vertical, (strong ? 2 : 1) + 2 * scale)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}
