// "Plan today": from the sticky pad's List tab. Tick the open items from earlier days you want
// to carry over, type (or dictate) what's new, and today's section is built at the top of list.md.
// ListPlan.swift does the rewriting.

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
    private var snapshot = ""
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        load()
    }

    private func load() {
        snapshot = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
        candidates = ListPlan.candidates(in: snapshot, today: today)
        adding = ListPlan.hasSection(snapshot, today: today)
        carry = []
    }

    var newItems: [String] { ListPlan.items(from: new) }
    var nothingChosen: Bool { carry.isEmpty && newItems.isEmpty }

    /// Candidates in order, grouped under the day they're from.
    var groups: [(section: String, items: [ListPlan.Candidate])] {
        var out: [(String, [ListPlan.Candidate])] = []
        for c in candidates {
            if out.last?.0 == c.section { out[out.count - 1].1.append(c) } else { out.append((c.section, [c])) }
        }
        return out.map { (section: $0.0, items: $0.1) }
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
                    Button(model.carry.count == model.candidates.count ? "None" : "All") {
                        model.carry = model.carry.count == model.candidates.count ? [] : Set(model.candidates.map(\.id))
                    }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(RF.muted)
                }
            }
            .padding(.bottom, -8)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if model.candidates.isEmpty {
                        Text("Nothing open from earlier days.").font(.system(size: 14)).foregroundStyle(RF.muted)
                            .padding(.vertical, 6)
                    }
                    ForEach(model.groups, id: \.section) { group in
                        Text(PlanTodayModel.dayTitle(group.section).uppercased())
                            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(RF.muted)
                            .padding(.top, 8)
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
            if on { model.carry.remove(item.id) } else { model.carry.insert(item.id) }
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
