// The Meetings tab: the list on the left (Take notes on top), the meeting on the right. While one
// records: your notes beside the rough live text, Me and Them in two colours, and Stop. After:
// the notes Claude wrote around yours, the promises to tick onto Today, and the clean transcript.

import SwiftUI

struct MeetingsView: View {
    @ObservedObject private var model = MeetingsModel.shared
    @ObservedObject private var look = HubLook.shared
    @AppStorage(Ask.textScaleKey) private var scale = 1.0
    @State private var showTranscript = false

    private let themColor = Color(red: 0.50, green: 0.70, blue: 1.0)
    private func size(_ s: CGFloat) -> CGFloat { s * CGFloat(scale) }

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                list.frame(width: min(250, max(190, g.size.width * 0.34)))
                Rectangle().fill(look.line).frame(width: 1)
                detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .fontDesign(look.design)
        .foregroundStyle(look.ink)
        .onAppear { if !model.recording { model.reload() } }
    }

    // ─── The list ─────────────────────────────────────────────────────────────

    private var list: some View {
        VStack(alignment: .leading, spacing: HubLook.Space.s) {
            Button(action: { model.toggle() }) {
                HStack(spacing: HubLook.Space.s) {
                    Circle().fill(model.recording ? Color.red : look.accent).frame(width: 8, height: 8)
                    Text(model.recording ? "Stop notes" : "Take notes").font(.system(size: size(13), weight: .semibold))
                    Spacer()
                    if model.recording { Text(MeetingsModel.clock(elapsed)).monospacedDigit().font(.system(size: size(13))) }
                }
                .padding(.horizontal, HubLook.Space.m)
                .frame(height: HubLook.control + 4)
                .background(RoundedRectangle(cornerRadius: HubLook.pill).fill(look.fill))
            }
            .buttonStyle(.hubCapsule)
            TextField("Search meetings", text: $model.search)
                .textFieldStyle(.plain)
                .font(.system(size: size(13)))
                .padding(.horizontal, HubLook.Space.m)
                .frame(height: HubLook.field)
                .background(RoundedRectangle(cornerRadius: HubLook.pill).fill(look.fill))
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.0) { name, items in
                        HubLabel(name, scale: scale).padding(.top, HubLook.Space.m).padding(.bottom, 2)
                        ForEach(items) { m in row(m) }
                    }
                    if model.meetings.isEmpty {
                        Text("Your meetings land here. Press Take notes when a call starts.")
                            .font(.system(size: size(13))).foregroundStyle(look.soft).padding(.top, HubLook.Space.m)
                    }
                }
            }
        }
        .padding(.horizontal, HubLook.Space.m)
        .padding(.top, HubLook.Space.m)
    }

    private var filtered: [Meeting] {
        let q = model.search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return model.meetings }
        return model.meetings.filter { m in
            m.title.lowercased().contains(q)
                || MeetingsModel.text(m.id, "notes.md").lowercased().contains(q)
                || MeetingsModel.text(m.id, "transcript.md").lowercased().contains(q)
        }
    }

    private var groups: [(String, [Meeting])] {
        let cal = Calendar.current
        var today: [Meeting] = [], week: [Meeting] = [], earlier: [Meeting] = []
        for m in filtered {
            if cal.isDateInToday(m.started) { today.append(m) }
            else if m.started > Date().addingTimeInterval(-7 * 86400) { week.append(m) }
            else { earlier.append(m) }
        }
        return [("Today", today), ("This week", week), ("Earlier", earlier)].filter { !$0.1.isEmpty }
    }

    private func row(_ m: Meeting) -> some View {
        let on = m.id == model.selected
        return Button(action: { model.select(m.id); showTranscript = false }) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if m.stage == .recording { Circle().fill(Color.red).frame(width: 6, height: 6) }
                    else if m.stage == .cleaning || m.stage == .writing { PulseDot(size: 6) }
                    Text(m.title).font(.system(size: size(14), weight: on ? .semibold : .regular)).lineLimit(1)
                }
                Text(meta(m, short: true)).font(.system(size: size(12))).foregroundStyle(look.soft).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .padding(.horizontal, HubLook.Space.s)
            .background(RoundedRectangle(cornerRadius: HubLook.pill).fill(on ? look.fill : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.hubCapsule)
    }

    private func meta(_ m: Meeting, short: Bool = false) -> String {
        var parts: [String] = []
        parts.append(short && Calendar.current.isDateInToday(m.started)
                     ? MeetingsModel.timeOfDay(m.started)
                     : m.started.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
        if m.stage != .recording, m.ended != nil { parts.append("\(max(1, m.minutes)) min") }
        if !short, let app = m.app { parts.append(app) }
        if m.source == "granola" { parts.append("from Granola") }
        if short, case let n = m.todos.filter(\.added).count, n > 0 { parts.append("\(n) on Today") }
        return parts.joined(separator: " · ")
    }

    private var elapsed: Double {
        guard let m = model.meetings.first(where: { $0.id == model.current }) else { return 0 }
        return model.now.timeIntervalSince(m.started)
    }

    // ─── One meeting ──────────────────────────────────────────────────────────

    @ViewBuilder private var detail: some View {
        if let m = model.selectedMeeting {
            VStack(alignment: .leading, spacing: 0) {
                header(m)
                if m.id == model.current { recording(m) } else { after(m) }
            }
        } else {
            VStack(spacing: HubLook.Space.s) {
                Text("No meeting open").font(.system(size: size(HubLook.Size.title), weight: .semibold))
                Text("Take notes records your mic and the Mac's sound, then writes the notes when you stop.")
                    .font(.system(size: size(13))).foregroundStyle(look.soft).multilineTextAlignment(.center)
            }
            .padding(HubLook.Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ m: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TitleField(title: m.title, size: size(HubLook.Size.title)) { model.rename($0) }
            HStack(spacing: HubLook.Space.s) {
                Text(meta(m)).font(.system(size: size(13))).foregroundStyle(look.soft)
                Spacer()
                if let s = model.said { Text(s).font(.system(size: size(12))).foregroundStyle(look.accent) }
            }
        }
        .padding(.horizontal, HubLook.margin)
        .padding(.top, HubLook.Space.l)
        .padding(.bottom, HubLook.Space.m)
    }

    // ─── While it records ─────────────────────────────────────────────────────

    private func recording(_ m: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let p = m.problem {
                Text(p).font(.system(size: size(12))).foregroundStyle(Color.orange)
                    .padding(.horizontal, HubLook.margin).padding(.bottom, HubLook.Space.s)
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: HubLook.Space.s) {
                    HubLabel("Your notes", scale: scale)
                    NotesEditor(text: model.typed, size: size(15)) { model.typedChanged($0) }
                }
                .padding(.horizontal, HubLook.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(look.line).frame(width: 1)
                liveColumn.frame(width: 300)
            }
        }
    }

    private var liveColumn: some View {
        VStack(alignment: .leading, spacing: HubLook.Space.s) {
            HStack(spacing: HubLook.Space.s) {
                HubLabel("Live text", scale: scale)
                Spacer()
                meter("Me", look.accent, model.levels.me)
                meter("Them", themColor, model.levels.them)
            }
            Text("Rough while you talk. A clean copy replaces it when you stop.")
                .font(.system(size: size(12))).foregroundStyle(look.soft)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: HubLook.Space.m) {
                        ForEach(model.live) { l in line(l) }
                        if !model.volatileThem.isEmpty { partial(.them, model.volatileThem) }
                        if !model.volatileMe.isEmpty { partial(.me, model.volatileMe) }
                        Color.clear.frame(height: 1).id("end")
                    }
                }
                .onChange(of: model.live.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: model.volatileMe + model.volatileThem) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .padding(.horizontal, HubLook.Space.l)
        .padding(.bottom, HubLook.Space.m)
    }

    private func meter(_ name: String, _ color: Color, _ level: Float) -> some View {
        HStack(spacing: 4) {
            ZStack(alignment: .leading) {
                Capsule().fill(look.fill).frame(width: 22, height: 4)
                Capsule().fill(color).frame(width: max(3, 22 * CGFloat(min(1, sqrt(level) * 1.4))), height: 4)
            }
            Text(name).font(.system(size: size(11))).foregroundStyle(look.soft)
        }
    }

    private func line(_ l: MeetingLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(l.who == .me ? "Me" : "Them") · \(MeetingsModel.clock(l.start))")
                .font(.system(size: size(11), weight: .semibold))
                .foregroundStyle(l.who == .me ? look.accent : themColor)
            Text(l.text).font(.system(size: size(13))).foregroundStyle(look.head).textSelection(.enabled)
        }
    }

    private func partial(_ who: MeetingLine.Who, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(who == .me ? "Me" : "Them").font(.system(size: size(11), weight: .semibold))
                .foregroundStyle(who == .me ? look.accent : themColor)
            Text(text).font(.system(size: size(13))).foregroundStyle(look.soft)
        }
    }

    // ─── After ────────────────────────────────────────────────────────────────

    private func after(_ m: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: HubLook.Space.l) {
                if m.source != "granola" || !model.transcript.isEmpty {
                    tabWord("Notes", on: !showTranscript) { showTranscript = false }
                    tabWord("Transcript", on: showTranscript) { showTranscript = true }
                }
                Spacer()
                small("Copy") { model.copyNotes() }
                Button(action: { model.reveal() }) {
                    Image(systemName: "folder").font(.system(size: size(12))).foregroundStyle(look.soft)
                        .frame(width: 26, height: 24)
                        .background(RoundedRectangle(cornerRadius: HubLook.Corner.small).fill(look.fill))
                }
                .buttonStyle(.hubCapsule)
                .help("Show in Finder")
                .accessibilityLabel("Show in Finder")
            }
            .padding(.horizontal, HubLook.margin)
            .padding(.bottom, HubLook.Space.s)
            status(m)
            ScrollView(showsIndicators: false) {
                if showTranscript { transcript } else { notes(m) }
            }
        }
    }

    @ViewBuilder private func status(_ m: Meeting) -> some View {
        let busy = m.stage == .cleaning || m.stage == .writing
        if busy || m.problem != nil {
            HStack(spacing: HubLook.Space.s) {
                if busy { PulseDot(size: 7) }
                Text(busy ? (m.stage == .cleaning ? "Making the clean transcript…" : "Writing the notes…") : m.problem ?? "")
                    .font(.system(size: size(12))).foregroundStyle(busy ? look.soft : Color.orange)
                if !busy { small("Try again") { model.process(m.id) } }
            }
            .padding(.horizontal, HubLook.margin)
            .padding(.bottom, HubLook.Space.s)
        }
    }

    private func notes(_ m: Meeting) -> some View {
        VStack(alignment: .leading, spacing: HubLook.Space.s) {
            if model.notes.isEmpty {
                if !model.typed.isEmpty {
                    HubLabel("Your notes", scale: scale)
                    Text(model.typed).font(.system(size: size(15))).textSelection(.enabled)
                }
            } else {
                ForEach(Array(model.notes.components(separatedBy: "\n").enumerated()), id: \.0) { _, raw in markdownLine(raw) }
            }
            if !m.todos.isEmpty { todos(m) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HubLook.margin)
        .padding(.bottom, HubLook.Space.xl)
    }

    @ViewBuilder private func markdownLine(_ raw: String) -> some View {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("## ") || line.hasPrefix("# ") {
            HubLabel(String(line.drop(while: { $0 == "#" }).dropFirst()), scale: scale).padding(.top, HubLook.Space.m)
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            let depth = min(3, raw.prefix { $0 == " " }.count / 2)
            HStack(alignment: .firstTextBaseline, spacing: HubLook.Space.s) {
                Text(depth > 0 ? "◦" : "•").foregroundStyle(look.faint)
                inline(String(line.dropFirst(2)))
            }
            .padding(.leading, CGFloat(depth) * 16)
        } else if !line.isEmpty {
            inline(line)
        }
    }

    /// Bold (what you wrote) in full ink, the rest a step softer.
    private func inline(_ s: String) -> some View {
        var a = (try? AttributedString(markdown: s)) ?? AttributedString(s)
        a.foregroundColor = look.softOnFill
        for run in a.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            a[run.range].foregroundColor = look.ink
        }
        return Text(a).font(.system(size: size(15))).lineSpacing(HubLook.leading(size(15))).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func todos(_ m: Meeting) -> some View {
        let waiting = m.todos.filter { $0.tick && !$0.added }.count
        return VStack(alignment: .leading, spacing: HubLook.Space.s) {
            HubLabel("To do", scale: scale).padding(.top, HubLook.Space.l)
            Text("Promises made in the call. Tick the ones that should go on Today.")
                .font(.system(size: size(12))).foregroundStyle(look.soft)
            ForEach(m.todos) { t in
                Button(action: { if !t.added { model.tick(t.id) } }) {
                    HStack(alignment: .firstTextBaseline, spacing: HubLook.Space.s) {
                        Image(systemName: t.added ? "checkmark.circle.fill" : t.tick ? "checkmark.square.fill" : "square")
                            .foregroundStyle(t.tick || t.added ? look.accent : look.soft)
                        Text(t.text).font(.system(size: size(14))).foregroundStyle(t.added ? look.soft : look.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if t.added { Text("on Today").font(.system(size: size(11))).foregroundStyle(look.soft) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if waiting > 0 {
                Button(action: { model.addTicked() }) {
                    Text("Add \(waiting) to Today").font(.system(size: size(13), weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.85))
                        .padding(.horizontal, HubLook.Space.m).frame(height: HubLook.control)
                        .background(RoundedRectangle(cornerRadius: HubLook.pill).fill(look.accent))
                }
                .buttonStyle(.hubCapsule)
                .padding(.top, 4)
            }
        }
    }

    private var transcript: some View {
        VStack(alignment: .leading, spacing: HubLook.Space.m) {
            if model.transcript.isEmpty {
                Text("No transcript yet.").font(.system(size: size(13))).foregroundStyle(look.soft)
            }
            ForEach(model.transcript) { l in line(l) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HubLook.margin)
        .padding(.bottom, HubLook.Space.xl)
    }

    private func tabWord(_ s: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).font(.system(size: size(13), weight: on ? .semibold : .regular)).foregroundStyle(on ? look.ink : look.soft)
                .fixedSize()
        }
        .buttonStyle(.plain)
    }

    private func small(_ s: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).font(.system(size: size(12))).foregroundStyle(look.soft)
                .padding(.horizontal, HubLook.Space.s).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: HubLook.Corner.small).fill(look.fill))
        }
        .buttonStyle(.hubCapsule)
    }
}

/// The meeting's name, edited in place; saved on Return or when it loses focus.
private struct TitleField: View {
    let title: String
    let size: CGFloat
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Meeting", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: size, weight: .semibold))
            .focused($focused)
            .onAppear { text = title }
            .onChange(of: title) { _, t in if !focused { text = t } }
            .onSubmit { save(text) }
            .onChange(of: focused) { _, f in if !f { save(text) } }
    }
}

/// Plain typing for your own notes during the call.
private struct NotesEditor: View {
    let text: String
    let size: CGFloat
    let changed: (String) -> Void
    @State private var local = ""
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            if local.isEmpty {
                Text("Type what matters. Point fills in the rest when you stop.")
                    .font(.system(size: size)).foregroundStyle(look.faint).padding(.top, 1).padding(.leading, 5)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $local)
                .font(.system(size: size))
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .onChange(of: local) { _, s in changed(s) }
        }
        .onAppear { local = text }
    }
}
