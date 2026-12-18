// The Week view: where the week's time went by mission, the reps, the lessons, and the things
// that count under no mission yet. It draws a HubData and reads nothing else; assigning a thing
// goes through HubActions.

import SwiftUI

/// Fills the room it is given and scrolls itself.
struct WeekView: View {
    let data: HubData
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        Group {
            if data.missionsOn {
                // A week that fits is drawn as it is, and only a longer one scrolls. (A picture
                // of the panel, PanelPreview, cannot draw a scroll view.) No scroll bar: where
                // bars always show, one would take its width out of the right margin.
                ViewThatFits(in: .vertical) {
                    sections
                    ScrollView(showsIndicators: false) { sections }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                off
            }
        }
        .fontDesign(HubLook.shared.design)
        .foregroundStyle(look.ink)
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            label("Time this week", note: data.timeOn ? HubData.clock(data.totalWeek) : nil, first: true)
            if data.timeOn {
                time
            } else {
                sentence("Time per mission is off until the activity log and its window titles are turned on in Settings.")
            }

            label("Reps")
            HStack(spacing: HubLook.Space.s) {
                rep(data.ships, "Ships")
                rep(data.asks, "Feedback asks")
                rep(data.claims, "Bold claims")
            }
            .fixedSize(horizontal: false, vertical: true)     // the three cards are as tall as the tallest
            .padding(.horizontal, HubLook.margin)

            label("Lessons")
            if data.lessons.isEmpty {
                sentence("Nothing yet. After a ship, a bold claim or a feedback ask, Point asks what you learned.")
            } else {
                lessons
            }

            if data.timeOn, !data.unassigned.isEmpty {
                label("Not sorted yet, where does it go?")
                unassigned
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, HubLook.Space.xl)
    }

    // ─── Time this week ───────────────────────────────────────────────────────

    private struct TimeRow {
        let name: String
        let seconds: Int
        let color: Color
        var quiet = false         // Maintenance and Misc: no mission, so they recede and have no ring
    }

    /// A row per mission, then Maintenance and Misc (what serves no mission, and what isn't
    /// sorted yet), with a bar each on one scale: the week's largest row fills the width.
    private var time: some View {
        let rows = data.missions.map { TimeRow(name: $0.name, seconds: $0.week, color: HubData.color($0.index) ?? look.soft) }
            + [TimeRow(name: Missions.maintenance, seconds: data.maintenanceWeek, color: look.ink.opacity(0.42), quiet: true),
               TimeRow(name: Missions.misc, seconds: data.otherWeek, color: look.faint, quiet: true)]
        let most = max(rows.map(\.seconds).max() ?? 0, 1)
        let size = HubLook.Size.body * scale, thick = 8 * scale, gap: CGFloat = 10
        // A mission's ring, as on Today's cards. Every name starts after its room, ring or not,
        // so the names line up.
        let ring = 11 * scale, ringGap = 4 + 2 * scale
        // Both text columns are as wide as their longest entry, so every bar starts and ends on
        // the same lines. Digits are measured as zeros: they are drawn at one width.
        let longest = (rows.map { Self.width($0.name, size, .medium) }.max() ?? 0) + ring + ringGap
        let clockWidth = rows.map { Self.width(String(HubData.clock($0.seconds).map { $0.isNumber ? "0" : $0 }), size) }.max() ?? 0
        return ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            // The hidden name gives the row its height. The row is laid out over it, on the
            // width it turns out to have.
            Text(row.name).fontWeight(.medium).lineLimit(1).hidden()
                .frame(maxWidth: .infinity)
                .overlay {
                    GeometryReader { line in
                        // A very long name gives way before the bars do.
                        let nameWidth = min(longest, line.size.width * 0.42)
                        let track = max(0, line.size.width - nameWidth - clockWidth - 2 * gap)
                        // Under a minute reads 0:00: a hairline says the row is there and empty.
                        // Anything more is at least a dot, so a few minutes don't look like none.
                        let bar = row.seconds < 60 ? max(2, 1.5 * scale)
                            : max(thick, track * CGFloat(row.seconds) / CGFloat(most))
                        HStack(spacing: gap) {
                            HStack(spacing: ringGap) {
                                if row.quiet { Color.clear.frame(width: ring, height: ring) }
                                else { MissionRing(color: row.color, size: ring) }
                                Text(row.name).fontWeight(.medium).lineLimit(1)
                                    .foregroundStyle(row.quiet ? look.soft : look.ink)
                            }
                            .frame(width: nameWidth, alignment: .leading)
                            Capsule().fill(row.color)
                                .frame(width: min(track, bar), height: thick)
                                .frame(width: track, alignment: .leading)
                            Text(HubData.clock(row.seconds)).monospacedDigit().foregroundStyle(look.soft)
                                .fixedSize().frame(width: clockWidth, alignment: .trailing)
                        }
                        .frame(height: line.size.height)
                    }
                }
                .font(.system(size: size))
                .padding(.horizontal, HubLook.margin).padding(.vertical, HubLook.Space.xs)
        }
    }

    // ─── Reps ─────────────────────────────────────────────────────────────────

    private func rep(_ count: Int, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(count)").font(.system(size: HubLook.Size.title * scale, weight: HubLook.Weight.title)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            // In a narrow window the name takes a second line, not smaller letters than its neighbours.
            Text(name).font(.system(size: HubLook.Size.secondary * scale)).foregroundStyle(look.softOnFill)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(HubLook.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.radius))
    }

    // ─── Lessons ──────────────────────────────────────────────────────────────

    /// Newest first: the day in a column as wide as the longest, the lesson wrapping beside it.
    private var lessons: some View {
        let size = HubLook.Size.body * scale
        let days = data.lessons.map { Self.shortDay($0.day) }
        let dayWidth = min(days.map { Self.width($0, size) }.max() ?? 0, 6 * size)
        return ForEach(Array(data.lessons.enumerated()), id: \.offset) { i, lesson in
            HStack(alignment: .firstTextBaseline, spacing: HubLook.Space.m) {
                Text(days[i]).lineLimit(1).foregroundStyle(look.soft).frame(width: dayWidth, alignment: .leading)
                Text(lesson.text).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: size)).lineSpacing(HubLook.leading(size))
            .padding(.vertical, HubLook.rowPad)
            .overlay(alignment: .bottom) { look.line.frame(height: 1) }
            .padding(.horizontal, HubLook.margin)
        }
    }

    private static let dayIn: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let weekday: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE"; return f }()
    private static let dayOfMonth: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d MMM"; return f }()

    /// "2026-03-03" → "Tue" for today and the six days before it, "3 Mar" when older.
    static func shortDay(_ day: String, now: Date = Date()) -> String {
        guard let date = dayIn.date(from: day) else { return day }
        let calendar = Calendar.current
        let age = calendar.dateComponents([.day], from: date, to: calendar.startOfDay(for: now)).day ?? 0
        return ((0...6).contains(age) ? weekday : dayOfMonth).string(from: date)
    }

    // ─── Not sorted yet ───────────────────────────────────────────────────────

    private var unassigned: some View {
        ForEach(data.unassigned) { thing in
            HStack(spacing: HubLook.Space.m) {
                Text(thing.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(HubData.clock(thing.seconds)).monospacedDigit().foregroundStyle(look.soft).fixedSize()
                if !data.labels.isEmpty {
                    Button { pick(for: thing) } label: {
                        Text("Assign").font(.system(size: HubLook.Size.secondary * scale, weight: HubLook.Weight.control))
                            .padding(.horizontal, HubLook.Space.m).frame(minHeight: HubLook.control)
                            .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
                    }
                    .buttonStyle(.hubCapsule).fixedSize()
                    .help("From now on, count this under a mission, Maintenance or Misc")
                }
            }
            .font(.system(size: HubLook.Size.body * scale))
            .padding(.vertical, HubLook.Space.xs)
            .frame(minHeight: 32)
            .overlay(alignment: .bottom) { look.line.frame(height: 1) }
            .padding(.horizontal, HubLook.margin)
        }
    }

    /// The Assign pill's menu: every label a thing can count under, the missions first.
    private func pick(for thing: HubData.Thing) {
        let menu = NSMenu()
        for (i, label) in data.labels.enumerated() {
            if i > 0, i == data.missions.count { menu.addItem(.separator()) }
            menu.addItem(PickItem(label) { HubActions.assign(thing, to: label) })
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // ─── Missions off ─────────────────────────────────────────────────────────

    private var off: some View {
        VStack(spacing: HubLook.Space.s) {
            Text("Week shows where your time went, by mission.")
            Text("Write your missions one per line in \(Missions.file.lastPathComponent), in Point's folder.")
        }
        .font(.system(size: HubLook.Size.body * scale)).foregroundStyle(look.soft)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, HubLook.margin).padding(.vertical, HubLook.Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // ─── Shared pieces ────────────────────────────────────────────────────────

    /// A section's label, like the headings on the chats sheet, with an optional figure beside it.
    private func label(_ text: String, note: String? = nil, first: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: HubLook.Space.s) {
            HubLabel(text, scale: scale)
            if let note {
                Text(note).monospacedDigit().foregroundStyle(look.soft)
                    .font(.system(size: HubLook.Size.label * scale, weight: HubLook.Weight.title))
            }
        }
        .padding(.horizontal, HubLook.margin).padding(.top, first ? HubLook.Space.xs : HubLook.sectionGap).padding(.bottom, HubLook.Space.s)
    }

    /// A soft sentence standing in for a section that has nothing to show.
    private func sentence(_ text: String) -> some View {
        Text(text).font(.system(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
            .lineSpacing(HubLook.leading(HubLook.Size.secondary * scale))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, HubLook.margin)
    }

    /// How wide a line is drawn in the window's font, to size a column by its longest entry.
    private static func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: StickyNoteController.font(size, weight)]).width) + 1
    }
}

/// A menu item that runs a closure, so a SwiftUI button can open a plain menu.
private final class PickItem: NSMenuItem {
    private var run: () -> Void = {}

    convenience init(_ title: String, _ run: @escaping () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.run = run
        target = self
    }

    @objc private func fire() { run() }
}
