// Meeting notes, in place of Granola. Take notes starts two-track recording (MeetingAudio.swift)
// with rough live text; you type what matters to you. Stop runs both tracks through Parakeet
// (parakeet-mlx through uv, on this Mac) for the clean transcript, then Claude Code writes the
// notes around what you typed and picks out the promises made, which you tick onto Today.
//
// Each meeting is a folder under meetings/ in Point's data, all plain files so Claude sessions and
// the journal can read them: meeting.json, typed.md (what you wrote), transcript.json and
// transcript.md, notes.md, me.wav and them.wav. Nothing leaves this Mac except the transcript and
// your notes going to Claude for the write-up.

import AppKit
import AVFoundation
import CoreAudio
import Foundation

struct Meeting: Codable, Identifiable, Equatable {
    enum Stage: String, Codable { case recording, cleaning, writing, done, failed }
    struct Todo: Codable, Identifiable, Equatable {
        var id = UUID().uuidString
        var text: String
        var tick = false
        var added = false
    }
    var id: String
    var title: String
    var started: Date
    var ended: Date?
    var stage: Stage
    var todos: [Todo] = []
    /// Seconds from the start to each track's first sample (Parakeet's times are from the file's start).
    var meOffset: Double = 0
    var themOffset: Double = 0
    /// What went wrong, in words, if something did.
    var problem: String?
    /// "granola" for a meeting brought over from Granola.
    var source: String?
    /// The call app that was in front when it started.
    var app: String?

    /// Still the name it started with ("Zoom call at 11:30 AM"), so the write-up may name it.
    var titleIsDefault: Bool { title.hasSuffix(" at " + MeetingsModel.timeOfDay(started)) }
    var minutes: Int { Int(((ended ?? Date()).timeIntervalSince(started) / 60).rounded()) }
}

final class MeetingsModel: ObservableObject {
    static let shared = MeetingsModel()
    static let folder = POINT_DIR.appendingPathComponent("meetings", isDirectory: true)
    static let changed = Notification.Name("PointMeetingsChanged")

    @Published private(set) var meetings: [Meeting] = []
    @Published var selected: String?
    /// The one being recorded now.
    @Published private(set) var current: String?
    @Published private(set) var live: [MeetingLine] = []
    @Published private(set) var volatileMe = ""
    @Published private(set) var volatileThem = ""
    @Published private(set) var levels: (me: Float, them: Float) = (0, 0)
    @Published private(set) var now = Date()
    @Published var typed = ""
    @Published private(set) var notes = ""
    @Published private(set) var transcript: [MeetingLine] = []
    @Published var search = ""
    @Published private(set) var said: String?

    private var recorder: MeetingRecorder?
    private var ticker: Timer?
    private var typedSave: DispatchWorkItem?
    private let work = DispatchQueue(label: "point.meetings", qos: .utility)

    private init() { reload() }

    var recording: Bool { current != nil }
    var selectedMeeting: Meeting? { meetings.first { $0.id == selected } }

    /// Shown as a tab once there is a meeting, or one is being recorded.
    static var any: Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).contains { !$0.hasPrefix(".") }
    }

    // ─── Files ───────────────────────────────────────────────────────────────

    static func dir(_ id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }

    private static let coder: (JSONEncoder, JSONDecoder) = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (e, d)
    }()

    static func read(_ id: String) -> Meeting? {
        guard let data = try? Data(contentsOf: dir(id).appendingPathComponent("meeting.json")) else { return nil }
        return try? coder.1.decode(Meeting.self, from: data)
    }

    static func write(_ m: Meeting) {
        try? FileManager.default.createDirectory(at: dir(m.id), withIntermediateDirectories: true)
        if let data = try? coder.0.encode(m) { try? data.write(to: dir(m.id).appendingPathComponent("meeting.json"), options: .atomic) }
    }

    static func lines(_ id: String, _ name: String) -> [MeetingLine] {
        guard let data = try? Data(contentsOf: dir(id).appendingPathComponent(name)) else { return [] }
        return (try? JSONDecoder().decode([MeetingLine].self, from: data)) ?? []
    }

    static func text(_ id: String, _ name: String) -> String {
        (try? String(contentsOf: dir(id).appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    func reload() {
        let ids = ((try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []).filter { !$0.hasPrefix(".") }
        var list = ids.compactMap(Self.read)
        // A recording cut off by a quit or crash is kept as far as it got.
        for i in list.indices where list[i].stage == .recording && list[i].id != current {
            list[i].stage = .failed
            list[i].problem = "Point stopped while this was recording. The audio up to then is in its folder."
            Self.write(list[i])
        }
        meetings = list.sorted { $0.started > $1.started }
        if selected == nil || !meetings.contains(where: { $0.id == selected }) { selected = current ?? meetings.first?.id }
        loadSelected()
    }

    func select(_ id: String) {
        saveTyped()
        selected = id
        loadSelected()
    }

    private func loadSelected() {
        guard let id = selected else { typed = ""; notes = ""; transcript = []; return }
        typed = Self.text(id, "typed.md")
        notes = Self.text(id, "notes.md")
        let clean = Self.lines(id, "transcript.json")
        transcript = clean.isEmpty ? (id == current ? live : Self.lines(id, "live.json")) : clean
    }

    func typedChanged(_ s: String) {
        typed = s
        typedSave?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.saveTyped() }
        typedSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    private func saveTyped() {
        guard let id = selected else { return }
        try? typed.write(to: Self.dir(id).appendingPathComponent("typed.md"), atomically: true, encoding: .utf8)
    }

    private func update(_ id: String, _ change: (inout Meeting) -> Void) {
        guard var m = meetings.first(where: { $0.id == id }) ?? Self.read(id) else { return }
        change(&m)
        Self.write(m)
        if let i = meetings.firstIndex(where: { $0.id == id }) { meetings[i] = m } else { meetings.insert(m, at: 0) }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func rename(_ title: String) {
        guard let id = selected else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        update(id) { $0.title = t }
    }

    // ─── Recording ───────────────────────────────────────────────────────────

    static let callApps: [String: String] = [
        "us.zoom.xos": "Zoom", "com.microsoft.teams2": "Teams", "com.microsoft.teams": "Teams",
        "com.apple.FaceTime": "FaceTime", "com.tinyspeck.slackmacgap": "Slack", "com.hnc.Discord": "Discord",
        "net.whatsapp.WhatsApp": "WhatsApp", "com.cisco.webexmeetingsapp": "Webex",
    ]

    func toggle() { recording ? stop() : start() }

    func start(title: String? = nil) {
        guard current == nil else { return }
        let started = Date()
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let id = f.string(from: started)
        let app = NSWorkspace.shared.runningApplications.first { Self.callApps[$0.bundleIdentifier ?? ""] != nil && $0.isActive }
            .flatMap { Self.callApps[$0.bundleIdentifier ?? ""] }
        let name = title ?? "\(app.map { "\($0) call" } ?? "Meeting") at \(Self.timeOfDay(started))"
        let m = Meeting(id: id, title: name, started: started, stage: .recording, app: app)
        Self.write(m)
        current = id
        live = []
        volatileMe = ""; volatileThem = ""
        meetings.insert(m, at: 0)
        saveTyped()
        selected = id
        typed = ""; notes = ""; transcript = []
        NotificationCenter.default.post(name: Self.changed, object: nil)
        Task { @MainActor in
            let (format, locale) = await MeetingRecorder.prepare()
            guard self.current == id else { return }
            let r = MeetingRecorder(folder: Self.dir(id), format: format, locale: locale)
            for track in [r.me, r.them] {
                track.onFinal = { [weak self] line in
                    guard let self, self.current == id else { return }
                    self.live.append(line)
                    self.live.sort { $0.start < $1.start }
                    if self.selected == id { self.transcript = self.live }
                }
                track.onVolatile = { [weak self] text in
                    if track.who == .me { self?.volatileMe = text } else { self?.volatileThem = text }
                }
            }
            r.start()
            self.recorder = r
            if locale == nil { self.flash("Live text is off until Apple's speech model finishes downloading.") }
            if let p = r.problem { self.update(id) { $0.problem = p } }
            self.ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self, let r = self.recorder else { return }
                self.now = Date()
                self.levels = (r.me.level(), r.them.level())
            }
        }
    }

    func stop() {
        guard let id = current, let r = recorder else { current = nil; return }
        ticker?.invalidate(); ticker = nil
        recorder = nil
        saveTyped()
        let liveLines = live
        Task { @MainActor in
            await r.stop()
            let (meOff, themOff) = (r.me.startOffset, r.them.startOffset)
            self.current = nil
            self.volatileMe = ""; self.volatileThem = ""
            if let data = try? JSONEncoder().encode(liveLines) {
                try? data.write(to: Self.dir(id).appendingPathComponent("live.json"))
            }
            self.update(id) { $0.ended = Date(); $0.stage = .cleaning; $0.meOffset = meOff; $0.themOffset = themOff }
            self.process(id)
        }
    }

    /// Undo of a spoken "take notes": stop and throw the meeting away.
    func discardCurrent() {
        guard let id = current else { return }
        ticker?.invalidate(); ticker = nil
        recorder?.abandon()
        recorder = nil
        current = nil
        try? FileManager.default.removeItem(at: Self.dir(id))
        meetings.removeAll { $0.id == id }
        selected = meetings.first?.id
        loadSelected()
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// Point is quitting mid-meeting: close the audio files so they can be read; Try again makes the notes later.
    func quitting() {
        guard let r = recorder else { return }
        saveTyped()
        r.abandon()
        if let id = current { update(id) { $0.ended = Date(); $0.meOffset = r.me.startOffset; $0.themOffset = r.them.startOffset } }
    }

    // ─── After: clean transcript, then the notes ─────────────────────────────

    /// Runs the clean pass and the write-up for a stopped meeting (again, for one that failed).
    func process(_ id: String) {
        update(id) { $0.stage = .cleaning; $0.problem = nil }
        work.async { [weak self] in
            guard let self, let m = Self.read(id) else { return }
            var lines = Parakeet.transcribe(m)
            var problem: String?
            if lines == nil {
                problem = "The clean transcript didn't work, so these notes use the live text."
                lines = Self.lines(id, "live.json")
            }
            let merged = Self.dropEcho(lines ?? [])
            Self.save(transcript: merged, for: m)
            DispatchQueue.main.async {
                self.update(id) { $0.stage = .writing; $0.problem = problem }
                if self.selected == id { self.transcript = merged }
            }
            let result = Writeup.write(m, typed: Self.text(id, "typed.md"), lines: merged)
            DispatchQueue.main.async {
                if let r = result {
                    try? r.notes.write(to: Self.dir(id).appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
                    self.update(id) { m in
                        m.stage = .done
                        if let t = r.title, m.titleIsDefault { m.title = t }
                        m.todos = r.todos.map { Meeting.Todo(text: $0) }
                    }
                    if self.selected == id { self.notes = r.notes }
                } else {
                    self.update(id) {
                        $0.stage = merged.isEmpty ? .failed : .done
                        $0.problem = merged.isEmpty ? "Nothing was heard in this recording." : "Claude couldn't write the notes. The transcript is here; Try again writes them."
                    }
                }
            }
        }
    }

    /// Mic lines that are the call coming out of the speakers: same words on both tracks within a few seconds.
    static func dropEcho(_ lines: [MeetingLine]) -> [MeetingLine] {
        let words = { (s: String) in Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }
        let them = lines.filter { $0.who == .them }
        return lines.filter { l in
            guard l.who == .me else { return true }
            let w = words(l.text)
            guard w.count >= 3 else { return true }
            return !them.contains { t in
                abs(t.start - l.start) < 4 || (t.start < l.end && l.start < t.end)
                    ? Double(w.intersection(words(t.text)).count) / Double(w.count) > 0.6 : false
            }
        }.sorted { $0.start < $1.start }
    }

    static func save(transcript lines: [MeetingLine], for m: Meeting) {
        if let data = try? JSONEncoder().encode(lines) { try? data.write(to: dir(m.id).appendingPathComponent("transcript.json")) }
        var md = "# \(m.title)\n\n\(m.started.formatted(date: .complete, time: .shortened))\n\n"
        for l in lines { md += "**\(l.who == .me ? "Me" : "Them")** \(clock(l.start)): \(l.text)\n\n" }
        try? md.write(to: dir(m.id).appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
    }

    static func timeOfDay(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f.string(from: d)
    }

    static func clock(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    // ─── To-dos ──────────────────────────────────────────────────────────────

    func tick(_ todo: String) {
        guard let id = selected else { return }
        update(id) { m in if let i = m.todos.firstIndex(where: { $0.id == todo }) { m.todos[i].tick.toggle() } }
    }

    /// Ticked, not yet added: onto Today's list, after the first section's last open item.
    func addTicked() {
        guard let id = selected, let m = selectedMeeting else { return }
        let new = m.todos.filter { $0.tick && !$0.added }
        guard !new.isEmpty, let text = ListPlan.readForEdit() else { return }
        var lines = text.components(separatedBy: "\n")
        let head = lines.firstIndex { $0.hasPrefix("## ") }
        var at = lines.count
        if let head {
            let end = lines[(head + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.count
            at = (lines[head..<end].lastIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- [ ] ") } ?? head) + 1
        }
        lines.insert(contentsOf: new.map { "- [ ] \($0.text)" }, at: at)
        do { try lines.joined(separator: "\n").write(to: LIST_FILE, atomically: true, encoding: .utf8) } catch { flash("Couldn't add to Today."); return }
        update(id) { m in for i in m.todos.indices where m.todos[i].tick { m.todos[i].added = true } }
        flash("Added \(new.count) to Today")
    }

    func copyNotes() {
        guard let m = selectedMeeting else { return }
        let body = notes.isEmpty ? transcript.map { "\($0.who == .me ? "Me" : "Them"): \($0.text)" }.joined(separator: "\n") : notes
        let todos = m.todos.isEmpty ? "" : "\n\n## To do\n" + m.todos.map { "- [\($0.tick ? "x" : " ")] \($0.text)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("# \(m.title)\n\n\(body)\(todos)", forType: .string)
        flash("Copied")
    }

    func reveal() {
        guard let id = selected else { return }
        NSWorkspace.shared.activateFileViewerSelecting([Self.dir(id)])
    }

    func flash(_ s: String) {
        said = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if self?.said == s { self?.said = nil } }
    }
}

// ─── Parakeet ────────────────────────────────────────────────────────────────

/// The clean pass: NVIDIA's Parakeet TDT 0.6B v3 through parakeet-mlx, run by uv. The model is
/// cached in ~/.cache/huggingface after the first run (about 2.5 GB).
enum Parakeet {
    static let script = """
    import json, os, sys
    from parakeet_mlx import from_pretrained
    m = from_pretrained("mlx-community/parakeet-tdt-0.6b-v3")
    out = {}
    for name in sys.argv[1:]:
        path = os.path.join(os.getcwd(), name + ".wav")
        if not os.path.exists(path) or os.path.getsize(path) < 32000:
            out[name] = []
            continue
        r = m.transcribe(path, chunk_duration=120, overlap_duration=15)
        out[name] = [{"s": s.start, "e": s.end, "t": s.text.strip()} for s in r.sentences if s.text.strip()]
    print(json.dumps(out))
    """

    static var uv: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Both tracks' lines on the meeting's clock, or nil if it couldn't run.
    static func transcribe(_ m: Meeting) -> [MeetingLine]? {
        guard let uv else { NSLog("Point: no uv for Parakeet"); return nil }
        let scriptURL = MeetingsModel.folder.appendingPathComponent(".parakeet.py")
        try? script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: uv)
        p.arguments = ["run", "--quiet", "--with", "parakeet-mlx", "python", "-I", scriptURL.path, "me", "them"]
        p.currentDirectoryURL = MeetingsModel.dir(m.id)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        // Offline once the model is cached; the first run downloads it.
        let cached = FileManager.default.fileExists(atPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub/models--mlx-community--parakeet-tdt-0.6b-v3").path)
        if cached { env["HF_HUB_OFFLINE"] = "1" }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        var data = Data(), errData = Data()
        let g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { data = out.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.enter(); DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        do { try p.run() } catch { NSLog("Point: Parakeet didn't start: \(error)"); return nil }
        p.waitUntilExit()
        g.wait()
        guard p.terminationStatus == 0,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]] else {
            NSLog("Point: Parakeet failed (\(p.terminationStatus)): \(String(data: errData.suffix(2000), encoding: .utf8) ?? "")")
            return nil
        }
        var lines: [MeetingLine] = []
        for (name, who, offset) in [("me", MeetingLine.Who.me, m.meOffset), ("them", .them, m.themOffset)] {
            for s in json[name] ?? [] {
                guard let t = s["t"] as? String, let start = s["s"] as? Double, let end = s["e"] as? Double else { continue }
                lines.append(MeetingLine(who: who, start: start + offset, end: end + offset, text: Replacements.apply(t)))
            }
        }
        return lines.sorted { $0.start < $1.start }
    }
}

// ─── The write-up ────────────────────────────────────────────────────────────

enum Writeup {
    struct Result { var title: String?; var notes: String; var todos: [String] }

    static func prompt(_ m: Meeting, typed: String, lines: [MeetingLine]) -> String {
        let transcript = lines.map { "[\(MeetingsModel.clock($0.start))] \($0.who == .me ? "Vas" : "Them"): \($0.text)" }
            .joined(separator: "\n")
        return """
        Write meeting notes from the transcript below, the way Granola's notes work. "Vas" is the person \
        taking the notes (his microphone); "Them" is everyone else on the call (the computer's sound), \
        so tell people apart by what they say when you can.

        Rules:
        - First line: "Title: " and a title of at most six words naming what the meeting was about.
        - Then sections. Each starts "## " and a short topic name. Under it, bullets ("- ").
        - Vas's own notes come first and lead their bullet in bold, exactly as he wrote them (fix only \
        typos). After each, in plain text, one or two short sentences from the call that fill it in. \
        Then add bullets of your own for anything else that was decided, asked or promised.
        - Plain, short, specific: names, numbers, dates. No filler, no "the team discussed".
        - The transcript is machine-made and mishears words: write what was plainly meant.
        - Last section exactly "## To do": one "- [ ] " line per promise or next step that was said out \
        loud, starting with who ("Vas:", or the person's name, or "Them:"), and when if it was said. \
        None said: leave the section out.
        - Nothing before the Title line, nothing after the last section.

        Meeting: \(m.title), \(m.started.formatted(date: .abbreviated, time: .shortened)), \(m.minutes) min.

        Vas's notes:
        \(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "(none)" : typed)

        Transcript:
        \(transcript)
        """
    }

    static func write(_ m: Meeting, typed: String, lines: [MeetingLine]) -> Result? {
        guard !lines.isEmpty || !typed.isEmpty else { return nil }
        guard let reply = Agents.quick(prompt(m, typed: typed, lines: lines), model: "sonnet", timeout: 300) else { return nil }
        return parse(reply)
    }

    static func parse(_ reply: String) -> Result {
        var title: String?
        var notes: [String] = []
        var todos: [String] = []
        var inTodo = false
        for raw in reply.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if title == nil, notes.isEmpty, line.lowercased().hasPrefix("title:") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("## ") { inTodo = line.lowercased().hasPrefix("## to do") || line.lowercased().hasPrefix("## to-do") }
            if inTodo {
                if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") { todos.append(String(line.dropFirst(6))) }
                continue
            }
            notes.append(raw)
        }
        return Result(title: title?.isEmpty == false ? title : nil,
                      notes: notes.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), todos: todos)
    }
}

// ─── Noticing a call ─────────────────────────────────────────────────────────

/// Watches which apps use the microphone. When a call app (or a browser, for Meet) starts using
/// it, the dot offers to take notes, once per call. A meeting started while a call was on stops by
/// itself a minute after that app lets go of the mic, as Yogurt does.
final class MeetingWatch {
    static let shared = MeetingWatch()
    static let offerKey = "meetingOffer"
    static var offers: Bool {
        get { UserDefaults.standard.object(forKey: offerKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: offerKey) }
    }

    private static let browsers: [String: String] = [
        "com.google.Chrome": "Chrome", "com.apple.Safari": "Safari", "company.thebrowser.Browser": "Arc",
        "company.thebrowser.dia": "Dia", "com.microsoft.edgemac": "Edge", "org.mozilla.firefox": "Firefox",
        "com.brave.Browser": "Brave",
    ]
    private var timer: Timer?
    /// The call app on the mic now, and since when.
    private var onCall: (name: String, since: Date)?
    private var offered = false
    /// When the call app let go of the mic, while a meeting it started was recording.
    private var releasedAt: Date?
    private var callStartedMeeting = false

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.check() }
    }

    private func check() {
        let model = MeetingsModel.shared
        let app = Self.callAppOnMic()
        if let app {
            releasedAt = nil
            if onCall?.name != app { onCall = (app, Date()); offered = false }
            if model.recording { callStartedMeeting = true }
            // Offer after 10 s on the mic, so a quick voice memo or a dictation in the browser doesn't count.
            if !model.recording, !offered, Self.offers, let on = onCall, Date().timeIntervalSince(on.since) >= 10 {
                offered = true
                CompanionDot.shared.say("On a \(on.name) call? Hold \(TriggerKey.current.symbol), say “take notes”.", seconds: 12, mood: .remind)
            }
        } else {
            onCall = nil
            offered = false
            if model.recording, callStartedMeeting {
                if releasedAt == nil { releasedAt = Date() }
                if let r = releasedAt, Date().timeIntervalSince(r) >= 60 {
                    releasedAt = nil
                    callStartedMeeting = false
                    model.stop()
                    CompanionDot.shared.say("Call over. Writing your notes.", seconds: 6)
                }
            }
            if !model.recording { callStartedMeeting = false; releasedAt = nil }
        }
    }

    /// The name of a call app (or browser) using a microphone right now, Point aside.
    static func callAppOnMic() -> String? {
        func address(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return nil }
        let me = getpid()
        for obj in ids {
            var ra = address(kAudioProcessPropertyIsRunningInput)
            var running: UInt32 = 0
            var rs = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(obj, &ra, 0, nil, &rs, &running) == noErr, running != 0 else { continue }
            var pa = address(kAudioProcessPropertyPID)
            var pid: pid_t = 0
            var ps = UInt32(MemoryLayout<pid_t>.size)
            _ = AudioObjectGetPropertyData(obj, &pa, 0, nil, &ps, &pid)
            if pid == me { continue }
            var ba = address(kAudioProcessPropertyBundleID)
            var bundle: Unmanaged<CFString>?
            var bs = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(obj, &ba, 0, nil, &bs, &bundle) == noErr, let b = bundle?.takeRetainedValue() as String? else { continue }
            // Helpers carry their app's id with a suffix (com.google.Chrome.helper).
            for (id, name) in MeetingsModel.callApps.merging(browsers, uniquingKeysWith: { a, _ in a }) where b == id || b.hasPrefix(id + ".") {
                return name
            }
        }
        return nil
    }
}
