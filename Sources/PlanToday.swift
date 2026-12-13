// "Plan today": from the header of Point's window, on Today. Tick the open items from earlier days you want
// to carry over, type (or dictate) what's new, and today's section is built at the top of list.md.
// ListPlan.swift does the rewriting.
//
// With missions written (Missions.swift), the items are grouped by mission instead of by day, a
// mission with nothing open says so, and the first open item of each mission starts ticked.

import SwiftUI

final class PlanTodayController: NSObject, NSWindowDelegate {
    static let shared = PlanTodayController()
    private var window: NSWindow?
    private var model: PlanTodayModel?

    func show() {
        if window == nil {
            let model = PlanTodayModel(onClose: { [weak self] in self?.window?.close() })
            self.model = model
            let w = NSWindow(contentViewController: NSHostingController(rootView: PlanTodayView(model: model)))
            w.title = "Plan today"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.backgroundColor = NSColor(RF.bg)
            w.setContentSize(NSSize(width: 520, height: 600))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        AppPresence.windowWillShow()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil; model = nil }

    func close() { window?.close() }

    /// A picture of the window as it stands, for checking it from outside.
    func snapshot(to path: String) -> Bool {
        guard let view = window?.contentView else { return false }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }

    /// For testing (`--plan-today-shot=<png path>`): open the window, tick the first two items,
    /// type one new one, save a picture of it, press the button, quit.
    func selfTest(savingTo path: String) {
        show()
        guard let model else { exit(1) }
        model.carry = Set(model.candidates.prefix(2).map(\.id))
        model.new = "Sample new item\n- and a second"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if let view = self?.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            model.build()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { exit(0) }
        }
    }
}

final class PlanTodayModel: ObservableObject {
    let today = ListPlan.heading(for: Date())
    @Published var candidates: [ListPlan.Candidate] = []
    @Published var carry: Set<Int> = []
    @Published var new = ""
    @Published var note: String?
    private(set) var adding = false   // today's section already exists
    private(set) var missions: [Missions.Mission] = []
    private var touched = false       // you've ticked something yourself: leave the ticks alone
    private var snapshot = ""
    private var observer: NSObjectProtocol?
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        load()
        // Labels can land while this is open (new items being sorted): regroup, and tick again if untouched.
        observer = NotificationCenter.default.addObserver(forName: Missions.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if !self.touched { self.carry = self.firstOfEachMission() }
            self.objectWillChange.send()
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func load() {
        snapshot = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
        candidates = ListPlan.candidates(in: snapshot, today: today)
        adding = ListPlan.hasSection(snapshot, today: today)
        missions = Missions.all()
        touched = false
        carry = firstOfEachMission()
        Missions.catchUp()
    }

    /// The top open item of each mission, when today is still to be planned.
    private func firstOfEachMission() -> Set<Int> {
        guard !missions.isEmpty, !adding else { return [] }
        let names = Missions.labelNames(missions)
        var picked: Set<Int> = []
        for m in missions {
            if let c = candidates.first(where: { Missions.label(for: $0.text, names: names) == m.name }) { picked.insert(c.id) }
        }
        return picked
    }

    func toggle(_ id: Int) {
        touched = true
        if carry.contains(id) { carry.remove(id) } else { carry.insert(id) }
    }

    func toggleAll() {
        touched = true
        carry = carry.count == candidates.count ? [] : Set(candidates.map(\.id))
    }

    var newItems: [String] { ListPlan.items(from: new) }
    var nothingChosen: Bool { carry.isEmpty && newItems.isEmpty }

    struct Group { let title: String; let color: Color?; let items: [ListPlan.Candidate]; let empty: String? }

    /// Candidates in order: under the day they're from, or, with missions, under their mission
    /// (every mission shown, even with nothing open), then Maintenance, Misc and what isn't sorted yet.
    var groups: [Group] {
        if missions.isEmpty {
            var out: [(String, [ListPlan.Candidate])] = []
            for c in candidates {
                if out.last?.0 == c.section { out[out.count - 1].1.append(c) } else { out.append((c.section, [c])) }
            }
            return out.map { Group(title: Self.dayTitle($0.0), color: nil, items: $0.1, empty: nil) }
        }
        let names = Missions.labelNames(missions)
        var by: [String: [ListPlan.Candidate]] = [:]
        var unsorted: [ListPlan.Candidate] = []
        for c in candidates {
            if let l = Missions.label(for: c.text, names: names) { by[l, default: []].append(c) } else { unsorted.append(c) }
        }
        var out: [Group] = []
        for name in names {
            let items = by[name] ?? []
            let color = Missions.color(for: name, missions: missions).map { Color(nsColor: $0) }
            if color != nil || !items.isEmpty {
                out.append(Group(title: name, color: color, items: items, empty: "Nothing open. Add one below."))
            }
        }
        if !unsorted.isEmpty { out.append(Group(title: "Not sorted yet", color: nil, items: unsorted, empty: nil)) }
        return out
    }

    /// "2026-12-04" → "Friday, Dec 4"; anything else as written.
    static func dayTitle(_ heading: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: heading) else { return heading.isEmpty ? "Earlier" : heading }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    func cancel() { onClose() }

    func build() {
        // The line numbers came from the file as it was when this opened. If another tool has
        // rewritten it since, they may point at other items: show the fresh list and ask again.
        let now = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
        guard now == snapshot else {
            load()
            note = "The list changed while this was open. Tick what to carry over again."
            return
        }
        let out = ListPlan.build(snapshot, today: today, carry: carry, new: newItems)
        do { try out.write(to: LIST_FILE, atomically: true, encoding: .utf8) }
        catch { note = "Couldn't save the list: \(error.localizedDescription)"; return }
        onClose()
        StickyNoteController.shared.showList()
    }
}

struct PlanTodayView: View {
    @ObservedObject var model: PlanTodayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.adding ? "Add to today" : "Plan today").font(.system(size: 26, weight: .heavy)).tracking(-0.5)
                Text(PlanTodayModel.dayTitle(model.today)).font(.system(size: 14)).foregroundStyle(RF.muted)
            }

            HStack {
                Text("Carry over").font(.system(size: 12, weight: .semibold)).foregroundStyle(RF.muted)
                Spacer()
                if !model.candidates.isEmpty {
                    Button(model.carry.count == model.candidates.count ? "None" : "All") { model.toggleAll() }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(RF.muted)
                }
            }
            .padding(.bottom, -8)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if model.candidates.isEmpty && model.missions.isEmpty {
                        Text("Nothing open from earlier days.").font(.system(size: 14)).foregroundStyle(RF.muted)
                            .padding(.vertical, 6)
                    }
                    ForEach(model.groups, id: \.title) { group in
                        Text(group.title.uppercased())
                            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(group.color ?? RF.muted)
                            .padding(.top, 8)
                        if group.items.isEmpty, let empty = group.empty {
                            Text(empty).font(.system(size: 13)).foregroundStyle(RF.muted).padding(.vertical, 4)
                        }
                        ForEach(group.items) { item in row(item) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.init(top: 6, leading: 14, bottom: 12, trailing: 14))
            }
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).fill(RF.panel))

            VStack(alignment: .leading, spacing: 8) {
                Text("New today, one per line").font(.system(size: 12, weight: .semibold)).foregroundStyle(RF.muted)
                TextEditor(text: $model.new)
                    .font(.system(size: 15)).foregroundStyle(RF.ink)
                    .scrollContentBackground(.hidden)
                    .padding(.init(top: 8, leading: 10, bottom: 8, trailing: 10))
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 14).fill(RF.raised))
            }

            if let note = model.note {
                Text(note).font(.system(size: 13)).foregroundStyle(RF.loop)
            }

            HStack {
                Text(summary).font(.system(size: 13)).foregroundStyle(RF.muted)
                Spacer()
                Button("Cancel") { model.cancel() }.buttonStyle(RFQuiet()).keyboardShortcut(.cancelAction)
                Button(model.adding ? "Add to today" : "Build today's list") { model.build() }
                    .buttonStyle(RFPrimary()).disabled(model.nothingChosen).opacity(model.nothingChosen ? 0.45 : 1)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.init(top: 34, leading: 28, bottom: 24, trailing: 28))
        .foregroundStyle(RF.ink)
        .background(RF.bg)
        .preferredColorScheme(.dark)
    }

    private var summary: String {
        let c = model.carry.count, n = model.newItems.count
        if c == 0 && n == 0 { return "Tick what carries over, add what's new." }
        return [c > 0 ? "\(c) carried over" : nil, n > 0 ? "\(n) new" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private func row(_ item: ListPlan.Candidate) -> some View {
        let on = model.carry.contains(item.id)
        return Button {
            model.toggle(item.id)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15)).foregroundStyle(on ? RF.green : RF.muted)
                Text(item.text).font(.system(size: 15)).foregroundStyle(on ? RF.ink : RF.ink.opacity(0.75))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
