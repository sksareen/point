// The bottom of the Today view, and the slim strip above an open sheet. Both draw a HubData and
// read nothing else.

import SwiftUI

/// Under the list: the chats waiting for you, and this week's reps. Takes the width it is given
/// and as much height as it needs. Nothing at all when there is nothing to show.
struct TodayBottom: View {
    let data: HubData
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        if data.waiting > 0 || data.working > 0 || data.missionsOn {
            VStack(alignment: .leading, spacing: HubLook.Space.s) {
                if data.waiting > 0 { waitingRow } else if data.working > 0 { workingRow }
                if data.missionsOn { reps }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The list scrolls under the top edge: room there, so a cut line doesn't sit on the card.
            .padding(.horizontal, HubLook.margin).padding(.top, HubLook.Space.m).padding(.bottom, HubLook.Space.s)
            .fontDesign(HubLook.shared.design)
        }
    }

    /// "1 ship", "0 ships", "2 feedback asks".
    private func count(_ n: Int, _ word: String) -> String { "\(n) \(word)" + (n == 1 ? "" : "s") }

    /// Chats need you: a card, the one thing down here that asks for a click.
    private var waitingRow: some View {
        let waiting = count(data.waiting, "chat") + " waiting for you"
        let working = Text("\u{00B7} \(data.working) working").fontWeight(.regular).foregroundStyle(look.softOnFill)
        return Button(action: HubActions.openChats) {
            HStack(spacing: HubLook.Space.s) {
                Circle().fill(look.accent).frame(width: 8 * scale, height: 8 * scale)
                // When the row is too narrow, the chats still working are the first words to go.
                ViewThatFits(in: .horizontal) {
                    if data.working > 0 { Text("\(Text(waiting)) \(working)") }
                    Text(waiting)
                    Text(count(data.waiting, "chat") + " waiting")
                }
                .font(.system(size: HubLook.Size.body * scale, weight: HubLook.Weight.control)).foregroundStyle(look.ink).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: HubLook.Size.label * scale, weight: HubLook.Weight.title)).foregroundStyle(look.softOnFill)
            }
            .padding(.horizontal, HubLook.Space.m).padding(.vertical, HubLook.Space.s)
            .frame(minHeight: HubLook.field)
            .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.radius))
            .contentShape(RoundedRectangle(cornerRadius: HubLook.radius))
        }
        .buttonStyle(.hub)
        .help("Show your Claude Code chats")
    }

    /// Chats are working and none needs you: said quietly, no card.
    private var workingRow: some View {
        Button(action: HubActions.openChats) {
            HStack(spacing: HubLook.Space.s) {
                Circle().fill(Color.green).frame(width: 8 * scale, height: 8 * scale)
                Text(count(data.working, "chat") + " working").lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: HubLook.Size.label * scale, weight: HubLook.Weight.title)).foregroundStyle(look.soft)
            }
            .font(.system(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show your Claude Code chats")
    }

    /// This week's reps on one line. Zeros are shown: a week with none should be seen.
    private var reps: some View {
        let long = "This week: " + [count(data.ships, "ship"), count(data.asks, "feedback ask"), count(data.claims, "bold claim")]
            .joined(separator: " \u{00B7} ")
        let short = "This week: " + [count(data.ships, "ship"), count(data.asks, "ask"), count(data.claims, "claim")]
            .joined(separator: " \u{00B7} ")
        return ViewThatFits(in: .horizontal) {
            Text(long).lineLimit(1)
            Text(short).lineLimit(1)
            Text(short).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
    }
}

/// One line above a sheet that covers Today: each mission's time today and what is running.
/// Always one line high, so the sheet under it does not move when a timer starts or ends.
struct SheetStrip: View {
    let data: HubData
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        Group {
            if let ends = data.now?.ends {
                // "19 min left" as on the Now card: redrawn once a minute, as the timer's own minute
                // turns, and every second in the last one.
                TimelineView(TimeTicks(ends: ends)) { tick in
                    line(left: HubData.left(ends.timeIntervalSince(tick.date)))
                }
            } else if let began = data.now?.began {
                // A stopwatch counts up, in minutes gone.
                TimelineView(TimeTicks(began: began)) { tick in
                    line(left: HubData.elapsed(tick.date.timeIntervalSince(began)))
                }
            } else {
                line(left: nil)
            }
        }
        .font(.system(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft).lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .padding(.horizontal, HubLook.margin).padding(.vertical, HubLook.Space.xs)
        .fontDesign(HubLook.shared.design)
    }

    private var hasTail: Bool { data.now != nil || (data.missionsOn && data.next?.task.isEmpty == false) }

    private func line(left: String?) -> some View {
        ZStack(alignment: .leading) {
            Text(" ").hidden()      // holds the height when there is nothing to say
            // The first that fits: everything, then without the task's name, then without the missions.
            ViewThatFits(in: .horizontal) {
                row(missions: true, task: true, left: left)
                if hasTail {
                    row(missions: true, task: false, left: left)
                    row(missions: false, task: true, left: left)
                }
            }
            // The full width, always: asked again with only the room it took, it would pick a shorter form.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(missions: Bool, task: Bool, left: String?) -> some View {
        HStack(spacing: 8 * scale) {
            if missions && data.missionsOn {
                ForEach(data.missions) { mission in ring(mission) }
            }
            tail(task: task, left: left)
        }
    }

    /// A mission as its ring and one number: today's time, or its open to-dos when time isn't counted.
    private func ring(_ mission: HubData.Mission) -> some View {
        let value: String = data.timeOn ? HubData.clock(mission.today) : String(mission.open)
        let said: String = "\(mission.name): \(value) \(data.timeOn ? "today" : "open")"
        let color: Color = HubData.color(mission.index) ?? look.faint
        return HStack(spacing: 3.5 * scale) {
            Circle().strokeBorder(color, lineWidth: 1.5 * scale).frame(width: 8.5 * scale, height: 8.5 * scale)
            Text(value).monospacedDigit()
        }
        .fixedSize()
        .help(said)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(said)
    }

    /// What is running, or what comes next. Only the task's name gives way when the line is short.
    @ViewBuilder
    private func tail(task: Bool, left: String?) -> some View {
        if let now = data.now {
            // A timer with no task behind it is named for what it is.
            let kind = now.focusing ? "Focus" : now.ends == nil ? "Stopwatch" : "Timer"
            HStack(spacing: 3 * scale) {
                Text("Now:").fixedSize()
                if task {
                    name(now.task.isEmpty ? kind : now.task)
                    if let left { Text("\u{00B7} " + left).monospacedDigit().fixedSize() }
                } else {
                    Text(left ?? kind).monospacedDigit().fixedSize()
                }
            }
            .fontWeight(.medium).foregroundStyle(look.ink)
        } else if task, data.missionsOn, let next = data.next, !next.task.isEmpty {
            HStack(spacing: 3 * scale) {
                Text("Next:").fixedSize()
                name(next.task)
            }
        }
    }

    /// A task's name, cut in the middle when long: the longest cut that fits. (A Text cut by the
    /// system keeps the whole width it was offered, which leaves a hole before the time.) Under
    /// about ten letters a name says too little, so that is the least the line has to hold.
    private func name(_ text: String) -> some View {
        NeedsOnly(width: 56 * scale) {
            ViewThatFits(in: .horizontal) {
                ForEach(Self.cuts(text), id: \.self) { Text($0) }
            }
        }
    }

    /// The name whole, then with more and more of its middle left out, down to a few letters.
    /// A cut falls between words where the kept part has a space to fall on, so no word is left
    /// as a stray letter or two. Longest first. No cut comes twice: ViewThatFits stops the app on
    /// two children with one id.
    static func cuts(_ text: String) -> [String] {
        let letters = Array(text)
        guard letters.count > 7 else { return [text] }
        let trim = { (part: ArraySlice<Character>) in String(part).trimmingCharacters(in: .whitespaces) }
        // No line holds more than about ninety letters, so longer cuts are never the answer.
        var out = letters.count <= 92 ? [text] : []
        for kept in stride(from: min(letters.count - 2, 90), through: 5, by: -1) {
            var head = letters.prefix((kept + 1) / 2), tail = letters.suffix(kept / 2)
            if letters[head.endIndex] != " ", let space = head.lastIndex(of: " "), space > head.startIndex {
                head = head[..<space]
            }
            if letters[tail.startIndex - 1] != " ", let space = tail.firstIndex(of: " "), space + 1 < tail.endIndex {
                tail = tail[(space + 1)...]
            }
            out.append(trim(head) + "\u{2026}" + trim(tail))
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }.enumerated()
            .sorted { ($0.element.count, -$0.offset) > ($1.element.count, -$1.offset) }.map(\.element)
    }
}

/// Holds one view and says it needs no more than `width` (less, when the view is smaller), then
/// gives it whatever room there is. ViewThatFits goes by what a view says it needs, and a long
/// name says its whole length: this way a line counts as fitting while a few letters of the name do.
private struct NeedsOnly: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        return view.sizeThatFits(ProposedViewSize(width: proposal.width ?? width, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
