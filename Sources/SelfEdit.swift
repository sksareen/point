// Point changes its own window when you ask, in Chat or by voice.
//
// Chat answers a request like "make the tab words bigger" with a line ⟦change point: …⟧. Point
// shows that plan as a card under the answer, with Make it and No, and changes nothing until
// Make it. Then:
//   1. a clean copy of Point's code at the last commit (never another session's half-done work),
//   2. Claude Code edits it, allowed only the window's front-end files and no commands,
//   3. Point checks it: only those files, no new ones, a small change, the build passes and is
//      signed with your certificate (an ad-hoc build loses the hotkey's permissions),
//   4. the change is committed in Point's folder (never pushed), the running build is kept,
//      the new one is installed and Point restarts,
//   5. Undo (menu bar, or "undo that" in Chat) reverts the commit and puts the kept build back.
// Only on a Mac with Point's code (AskMemory.pointSource) and Claude Code.

import Cocoa
import SwiftUI

final class SelfEdit: ObservableObject {
    static let shared = SelfEdit()

    enum Phase: Equatable {
        case asking
        case working(String)
        case failed(String)
        case declined
        case installing(String)
    }
    struct Proposal: Equatable {
        let turn: UUID
        let plan: String
        var phase: Phase
    }
    @Published private(set) var proposal: Proposal?

    /// The files Claude Code may change: what the window looks like and says, nothing that
    /// decides what Point reads, stores or sends, or how it runs Claude.
    static let allowed: [String] = [
        "Sources/TextTabs.swift", "Sources/HeaderButton.swift", "Sources/HubLook.swift", "Sources/IceLook.swift",
        "Sources/GitaLook.swift", "Sources/Sticky.swift", "Sources/TodayTop.swift", "Sources/TodayBottom.swift",
        "Sources/WeekView.swift", "Sources/JournalView.swift", "Sources/MeetingsView.swift",
        "Sources/ProjectsView.swift", "Sources/AgentsUI.swift", "Sources/PanelPreview.swift",
        "Sources/PhonePage.swift",
    ]
    /// Most lines added and removed together.
    static let maxLines = 200
    /// Longest Claude Code may take for one try.
    static let editSeconds: TimeInterval = 10 * 60

    /// Point's code on this Mac, if it is a git folder Point can build from.
    static var source: URL? {
        guard let src = AskMemory.pointSource else { return nil }
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.appendingPathComponent("build.sh").path),
              fm.fileExists(atPath: src.appendingPathComponent(".git").path) else { return nil }
        return src
    }
    static var available: Bool { source != nil && Agents.claudeBinary != nil }

    private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Point/self-edit", isDirectory: true)
    }

    // ─── The last change, for Undo ───────────────────────────────────────────

    struct Last: Codable {
        var said: String        // what changed, in Claude Code's words
        var commit: String
        var parent: String
        var files: [String]
        var previous: String    // the build that was running before, kept for Undo
    }
    private static let lastKey = "selfEditLast"
    private static let noticeKey = "selfEditNotice"
    static var last: Last? {
        get { UserDefaults.standard.data(forKey: lastKey).flatMap { try? JSONDecoder().decode(Last.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: lastKey) }
    }

    /// For Chat's prompt: what it may propose, and the last change it may undo.
    static func promptSection() -> String {
        guard available else { return "" }
        var p = "\nYou can also change Point itself (its window or its phone page: layout, wording, order, sizes, colours, spacing) "
            + "when they ask and no ⟦set⟧ setting above covers it. Add a last line exactly like "
            + "⟦change point: what to change, in one plain sentence⟧ and say in one short sentence that the plan is "
            + "below for them to approve. Point shows it with Make it and No and changes nothing until they tap "
            + "Make it. Only for how Point's own window looks and reads, never for what it reads, stores or sends.\n"
        if let last {
            p += "The last change to Point itself was: \(last.said) If they ask to undo it, add a last line exactly "
                + "like ⟦undo point change⟧ and say in a few words that Point will put it back and restart.\n"
        }
        return p
    }

    /// ⟦change point: …⟧ in an answer.
    static func proposal(in answer: String) -> String? {
        guard answer.contains("⟦") else { return nil }
        let re = try! NSRegularExpression(pattern: #"⟦\s*change\s+point\s*:\s*([^⟧]+?)\s*⟧"#, options: .caseInsensitive)
        let ns = answer as NSString
        return re.firstMatch(in: answer, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }
    static func asksUndo(_ answer: String) -> Bool {
        answer.range(of: #"⟦\s*undo\s+point\s+change\s*⟧"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // ─── The card's buttons ──────────────────────────────────────────────────

    var busy: Bool {
        switch proposal?.phase { case .working, .installing: return true; default: return false }
    }

    func propose(_ plan: String, turn: UUID) {
        guard !busy else { return }
        proposal = Proposal(turn: turn, plan: plan, phase: .asking)
    }

    func decline() {
        guard proposal?.phase == .asking else { return }
        proposal?.phase = .declined
    }

    private var running: Process?
    private var stopped = false

    func stop() {
        guard case .working = proposal?.phase else { return }
        stopped = true
        running?.terminate()
    }

    func make() {
        guard let p = proposal, p.phase == .asking || isFailed(p.phase), let src = Self.source else { return }
        stopped = false
        proposal?.phase = .working("Getting a clean copy of Point\u{2019}s code\u{2026}")
        let plan = p.plan
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = self.build(plan: plan, src: src)
            DispatchQueue.main.async {
                switch result {
                case .failure(let f):
                    self.proposal?.phase = .failed(self.stopped ? "Stopped." : f.why)
                case .success(let built):
                    self.proposal?.phase = .installing(built.said)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { Self.install(built) }
                }
            }
        }
    }

    private func isFailed(_ phase: Phase) -> Bool { if case .failed = phase { return true } else { return false } }
    private func step(_ s: String) { DispatchQueue.main.async { if case .working = self.proposal?.phase { self.proposal?.phase = .working(s) } } }

    // ─── Making the change ───────────────────────────────────────────────────

    struct Built {
        let app: URL
        let said: String
        let commit: String
        let parent: String
        let files: [String]
    }
    struct Failure: Error { let why: String }

    private func build(plan: String, src: URL) -> Result<Built, Failure> {
        let fm = FileManager.default
        let dir = Self.folder
        let base = dir.appendingPathComponent("base"), copy = dir.appendingPathComponent("copy")
        let out = dir.appendingPathComponent("out/Point.app")
        for d in [base, copy, out.deletingLastPathComponent()] { try? fm.removeItem(at: d) }
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        try? fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)

        // 1. A clean copy of the last commit: only what the build needs.
        guard let head = Self.git(src, "rev-parse", "HEAD") else { return .failure(Failure(why: "Couldn\u{2019}t read Point\u{2019}s code (git).")) }
        let paths = ["Sources", "Resources", "Fonts", "Info.plist", "build.sh"]
        let unpack = Self.run("/bin/bash", ["-c", "git -C \"$1\" archive \"$2\" -- \"${@:4}\" | tar -x -C \"$3\"", "_", src.path, head, base.path] + paths)
        guard unpack.status == 0 else { return .failure(Failure(why: "Couldn\u{2019}t copy Point\u{2019}s code: \(Self.tail(unpack.out))")) }
        guard Self.run("/usr/bin/ditto", [base.path, copy.path]).status == 0 else { return .failure(Failure(why: "Couldn\u{2019}t copy Point\u{2019}s code.")) }
        let signing = src.appendingPathComponent(".signing.local")
        if fm.fileExists(atPath: signing.path) { try? fm.copyItem(at: signing, to: copy.appendingPathComponent(".signing.local")) }

        // 2–3. Claude Code changes it; Point checks and builds. One more try if the build fails.
        var said = ""
        var buildErrors: String?
        var files: [String] = []
        for attempt in 1...2 {
            if stopped { return .failure(Failure(why: "Stopped.")) }
            step(attempt == 1 ? "Claude Code is changing the code\u{2026}" : "The build failed. Claude Code is fixing it\u{2026}")
            switch edit(plan: plan, in: copy, buildErrors: buildErrors) {
            case .failure(let f): return .failure(f)
            case .success(let s): said = s
            }
            if stopped { return .failure(Failure(why: "Stopped.")) }
            step("Checking what changed\u{2026}")
            switch Self.check(base: base, copy: copy, said: said) {
            case .failure(let f): return .failure(f)
            case .success(let changed): files = changed
            }
            step("Building Point\u{2026}")
            let b = Self.run("/bin/bash", ["build.sh"], in: copy, env: ["APP_DIR": out.path, "SKIP_ASR": "1"])
            if b.status == 0 { buildErrors = nil; break }
            buildErrors = Self.errors(b.out)
            if attempt == 2 { return .failure(Failure(why: "It didn\u{2019}t build:\n\(buildErrors ?? Self.tail(b.out))")) }
        }
        if stopped { return .failure(Failure(why: "Stopped.")) }

        // 4. Commit in Point's folder (never pushed), and give the build that commit's number.
        step("Saving the change\u{2026}")
        let commit: String
        switch Self.commit(files: files, from: copy, base: head, src: src, message: "Point changed itself: \(said)\n\nAsked: \(plan)\n") {
        case .failure(let f): return .failure(f)
        case .success(let c): commit = c
        }
        let count = Self.git(src, "rev-list", "--count", commit) ?? "0"
        let short = Self.git(src, "rev-parse", "--short", commit) ?? "nogit"
        _ = Self.run("/usr/libexec/PlistBuddy", ["-c", "Set :CFBundleVersion \(count).\(short)", out.appendingPathComponent("Contents/Info.plist").path])
        // The speech helper isn't rebuilt here: the running build's copy goes along.
        let asr = URL(fileURLWithPath: Bundle.main.bundlePath).appendingPathComponent("Contents/MacOS/point-asr")
        if fm.fileExists(atPath: asr.path) { try? fm.copyItem(at: asr, to: out.appendingPathComponent("Contents/MacOS/point-asr")) }
        let id = Self.signingID(copy)
        if fm.fileExists(atPath: out.appendingPathComponent("Contents/MacOS/point-asr").path) {
            _ = Self.run("/usr/bin/codesign", ["--force", "--sign", id, out.appendingPathComponent("Contents/MacOS/point-asr").path])
        }
        let signed = Self.run("/usr/bin/codesign", ["--force", "--sign", id, out.path])
        let who = Self.run("/usr/bin/codesign", ["-dvv", out.path]).out
        guard signed.status == 0, who.contains("Authority=") else {
            Self.revert(commit: commit, parent: head, files: files, src: src, message: "Undo: build wasn\u{2019}t signed")
            return .failure(Failure(why: "The build wasn\u{2019}t signed with your certificate, so the hotkey would stop working. Nothing changed."))
        }
        return .success(Built(app: out, said: said, commit: commit, parent: head, files: files))
    }

    /// One run of Claude Code in the copy: read, search and edit, nothing else.
    private func edit(plan: String, in copy: URL, buildErrors: String?) -> Result<String, Failure> {
        guard let bin = Agents.claudeBinary else { return .failure(Failure(why: "Claude Code isn\u{2019}t installed.")) }
        var prompt = """
        You are changing Point, a small Mac app (Swift, AppKit and SwiftUI), because its user asked for it.
        Point's code is in this folder. What they asked for:

        \(plan)

        Rules:
        - Change only these files: \(Self.allowed.joined(separator: ", ")). Don't create or delete files.
        - Front end only: layout, wording, order, sizes, colours, spacing. Don't change what Point reads, \
        stores or sends, its permissions, or how it runs anything.
        - Keep the change as small as the request allows, and keep the style of the code around it, \
        comments in plain words included.
        - Don't build or run anything: Point builds and checks your change after you.

        When you are done, reply with one short sentence saying what is different in Point's window, as \
        its user would see it: no file names, numbers from the code or notes about building. If it can't \
        be done within those files, change nothing and reply with CAN'T: and the reason.
        """
        if let buildErrors {
            prompt += "\n\nYou already made the change, but the build failed with:\n\(buildErrors)\nFix it, keeping to the same rules."
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        // Edits are let through file by file, only for the allowed ones; reading only in the copy.
        p.arguments = ["-p", "--safe-mode", "--model", "sonnet", "--no-session-persistence",
                       "--tools", "Read,Grep,Glob,Edit", "--permission-mode", "default",
                       "--allowedTools", "Read(./**)", "Grep", "Glob"] + Self.allowed.map { "Edit(./\($0))" }
        p.currentDirectoryURL = copy
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = stdout
        do { try p.run() } catch { return .failure(Failure(why: "Couldn\u{2019}t start Claude Code.")) }
        DispatchQueue.main.sync { running = p }
        try? stdin.fileHandleForWriting.write(contentsOf: Data(prompt.utf8))
        try? stdin.fileHandleForWriting.close()
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.editSeconds, execute: timer)
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timer.cancel()
        DispatchQueue.main.sync { running = nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if stopped { return .failure(Failure(why: "Stopped.")) }
        guard p.terminationStatus == 0 else {
            return .failure(Failure(why: p.terminationReason == .uncaughtSignal ? "Claude Code took too long." : "Claude Code stopped: \(Self.tail(text))"))
        }
        if text.uppercased().hasPrefix("CAN'T") || text.uppercased().hasPrefix("CAN\u{2019}T") {
            let why = text.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: .whitespaces)
            return .failure(Failure(why: why.isEmpty ? text : why))
        }
        return .success(text.components(separatedBy: .newlines).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "Changed it.")
    }

    /// Which files changed, if only allowed ones did and not by much.
    private static func check(base: URL, copy: URL, said: String) -> Result<[String], Failure> {
        let d = run("/usr/bin/diff", ["-rq", "-x", ".signing.local", base.path, copy.path])
        var changed: [String] = []
        for line in d.out.components(separatedBy: .newlines) where !line.isEmpty {
            if line.hasPrefix("Only in") {
                return .failure(Failure(why: "Claude Code added or removed a file, which isn\u{2019}t allowed. Nothing changed."))
            }
            // "Files <base>/X and <copy>/X differ"
            guard line.hasPrefix("Files "), let r = line.range(of: " and ") else { continue }
            let left = String(line[line.index(line.startIndex, offsetBy: 6)..<r.lowerBound])
            changed.append(String(left.dropFirst(base.path.count + 1)))
        }
        // Say why, in Claude Code's words: often the change needed a file it may not touch.
        guard !changed.isEmpty else {
            let why = said.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(Failure(why: "Claude Code didn\u{2019}t change anything." + (why.isEmpty ? "" : " It said: \(why)")))
        }
        let outside = changed.filter { !allowed.contains($0) }
        guard outside.isEmpty else {
            return .failure(Failure(why: "It touched \(outside.joined(separator: ", ")), which is outside the front end. Nothing changed."))
        }
        var lines = 0
        for f in changed {
            let u = run("/usr/bin/diff", ["-u", base.appendingPathComponent(f).path, copy.appendingPathComponent(f).path])
            lines += u.out.components(separatedBy: .newlines).filter {
                ($0.hasPrefix("+") && !$0.hasPrefix("+++")) || ($0.hasPrefix("-") && !$0.hasPrefix("---"))
            }.count
        }
        guard lines <= maxLines else {
            return .failure(Failure(why: "That\u{2019}s a bigger change than Point makes to itself (\(lines) lines, at most \(maxLines)). Nothing changed."))
        }
        return .success(changed)
    }

    // ─── Commits, without touching anyone else's staged work ────────────────

    /// Commit `files` (from `copy`) on top of HEAD through a private index, and bring the working
    /// copies of those files along. Refuses if HEAD's copy of one moved since `base`, or if
    /// someone has unsaved edits in one.
    private static func commit(files: [String], from copy: URL, base: String, src: URL, message: String) -> Result<String, Failure> {
        guard let head = git(src, "rev-parse", "HEAD") else { return .failure(Failure(why: "Couldn\u{2019}t read Point\u{2019}s code (git).")) }
        for f in files {
            if head != base, git(src, "rev-parse", "\(head):\(f)") != git(src, "rev-parse", "\(base):\(f)") {
                return .failure(Failure(why: "\(f) changed in Point\u{2019}s code while this was being made. Ask again."))
            }
            if run("/usr/bin/git", ["-C", src.path, "diff", "--quiet", "HEAD", "--", f]).status != 0 {
                return .failure(Failure(why: "\(f) has unsaved edits from another session, so Point left it alone. Ask again once those are saved."))
            }
        }
        var blobs: [(String, String)] = []
        for f in files {
            guard let b = git(src, "hash-object", "-w", copy.appendingPathComponent(f).path) else {
                return .failure(Failure(why: "Couldn\u{2019}t save the change (git)."))
            }
            blobs.append((f, b))
        }
        guard let c = commitTree(src: src, head: head, blobs: blobs, message: message) else {
            return .failure(Failure(why: "Couldn\u{2019}t save the change (git)."))
        }
        for f in files {
            let target = src.appendingPathComponent(f)
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: copy.appendingPathComponent(f), to: target)
        }
        refreshIndex(src: src, files: files)
        return .success(c)
    }

    /// A commit on `head` with these blobs set; HEAD moves to it only if it is still `head`.
    private static func commitTree(src: URL, head: String, blobs: [(String, String)], message: String) -> String? {
        let index = folder.appendingPathComponent("index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        let env = ["GIT_INDEX_FILE": index.path]
        guard run("/usr/bin/git", ["-C", src.path, "read-tree", head], env: env).status == 0 else { return nil }
        for (f, b) in blobs {
            guard run("/usr/bin/git", ["-C", src.path, "update-index", "--add", "--cacheinfo", "100644,\(b),\(f)"], env: env).status == 0 else { return nil }
        }
        guard let tree = run("/usr/bin/git", ["-C", src.path, "write-tree"], env: env).ok else { return nil }
        let full = message + "\nMade in Point by Claude Code, at its user's request.\n"
        guard let c = run("/usr/bin/git", ["-C", src.path, "commit-tree", tree, "-p", head], input: Data(full.utf8)).ok,
              run("/usr/bin/git", ["-C", src.path, "update-ref", "HEAD", c, head]).status == 0 else { return nil }
        return c
    }

    /// The shared index's entries for these files, to match HEAD (so a plain commit by someone
    /// else doesn't carry the old copies back). A lock held by another git retries a few times.
    private static func refreshIndex(src: URL, files: [String]) {
        for _ in 0..<5 {
            if run("/usr/bin/git", ["-C", src.path, "reset", "-q", "--"] + files).status == 0 { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    /// Put these files back as they were at `parent`, in a new commit. Nil, or what stopped it.
    @discardableResult
    private static func revert(commit: String, parent: String, files: [String], src: URL, message: String) -> String? {
        guard let head = git(src, "rev-parse", "HEAD") else { return "Couldn\u{2019}t read Point\u{2019}s code (git)." }
        var blobs: [(String, String)] = []
        for f in files {
            guard git(src, "rev-parse", "\(head):\(f)") == git(src, "rev-parse", "\(commit):\(f)") else {
                return "\(f) has changed again since, so the code was left as it is."
            }
            if run("/usr/bin/git", ["-C", src.path, "diff", "--quiet", "HEAD", "--", f]).status != 0 {
                return "\(f) has unsaved edits from another session, so the code was left as it is."
            }
            guard let b = git(src, "rev-parse", "\(parent):\(f)") else { return "Couldn\u{2019}t read the earlier \(f)." }
            blobs.append((f, b))
        }
        guard commitTree(src: src, head: head, blobs: blobs, message: message + "\n") != nil else { return "Couldn\u{2019}t save the undo (git)." }
        for (f, b) in blobs {
            let data = run("/usr/bin/git", ["-C", src.path, "cat-file", "blob", b]).data
            try? data.write(to: src.appendingPathComponent(f), options: .atomic)
        }
        refreshIndex(src: src, files: files)
        return nil
    }

    // ─── Installing and Undo ─────────────────────────────────────────────────

    /// Keep the running build, put the new one in its place, and restart.
    private static func install(_ built: Built) {
        let fm = FileManager.default
        let kept = folder.appendingPathComponent("previous/Point.app")
        try? fm.removeItem(at: kept)
        try? fm.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard run("/usr/bin/ditto", [Bundle.main.bundlePath, kept.path]).status == 0 else {
            shared.proposal?.phase = .failed("Couldn\u{2019}t keep the running build for Undo, so nothing was installed. The change is saved in the code.")
            return
        }
        last = Last(said: built.said, commit: built.commit, parent: built.parent, files: built.files, previous: kept.path)
        UserDefaults.standard.set("Point changed: \(built.said)", forKey: noticeKey)
        for d in ["base", "copy"] { try? fm.removeItem(at: folder.appendingPathComponent(d)) }   // the disk is often tight
        swap(to: built.app, thenRemove: true)
    }

    /// Undo the last change: the code back as it was, the kept build back in place, restart.
    /// Nil when it is under way, or what stopped it.
    @discardableResult
    static func undo() -> String? {
        guard let l = last, let src = source else { return "There\u{2019}s no change to Point to undo." }
        let codeNote = revert(commit: l.commit, parent: l.parent, files: l.files, src: src, message: "Undo: \(l.said)")
        guard FileManager.default.fileExists(atPath: l.previous) else {
            return "The earlier build is gone, so Point stays as it is." + (codeNote.map { " \($0)" } ?? " The code is back as it was; the next build will have it.")
        }
        last = nil
        UserDefaults.standard.set("Put back: \(l.said)" + (codeNote.map { " (\($0))" } ?? ""), forKey: noticeKey)
        swap(to: URL(fileURLWithPath: l.previous), thenRemove: true)
        return nil
    }

    /// Once Point has quit: the new build in place of this one, then open it.
    private static func swap(to app: URL, thenRemove: Bool = false) {
        let target = Bundle.main.bundlePath
        let script = """
        pid="$1"; new="$2"; target="$3"; remove="$4"
        for i in $(seq 1 150); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
        rm -rf "$target.new"
        if ditto "$new" "$target.new"; then
            rm -rf "$target.old"
            mv "$target" "$target.old" && mv "$target.new" "$target" && rm -rf "$target.old"
            [ "$remove" = 1 ] && rm -rf "$new"
        fi
        open "$target"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", script, "_", String(ProcessInfo.processInfo.processIdentifier), app.path, target, thenRemove ? "1" : "0"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            shared.proposal?.phase = .failed("Couldn\u{2019}t restart Point. The change is saved in the code.")
            return
        }
        NSApp.terminate(nil)
    }

    /// After a restart: say what changed and how to put it back.
    static func atLaunch() {
        guard let notice = UserDefaults.standard.string(forKey: noticeKey) else { return }
        UserDefaults.standard.removeObject(forKey: noticeKey)
        let hint = last != nil ? " To put it back: say \u{201C}undo that\u{201D} in Chat, or menu bar \u{2192} Undo last change to Point." : ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            CompanionDot.shared.say(notice + hint, seconds: 25)
        }
    }

    /// The menu bar's Undo, with a question first.
    static func undoFromMenu() {
        guard let l = last else { return }
        let a = NSAlert()
        a.messageText = "Undo the last change to Point?"
        a.informativeText = "\(l.said)\n\nPoint puts the earlier build back and restarts. The code goes back too, in a new commit."
        a.addButton(withTitle: "Undo and restart")
        a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if let why = undo() {
            let b = NSAlert()
            b.messageText = "Couldn\u{2019}t undo it"
            b.informativeText = why
            b.runModal()
        }
    }

    // ─── Running commands ────────────────────────────────────────────────────

    struct Ran {
        let status: Int32
        let data: Data
        var out: String { String(decoding: data, as: UTF8.self) }
        var ok: String? { status == 0 ? out.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
    }

    static func run(_ exe: String, _ args: [String], in dir: URL? = nil, env: [String: String] = [:], input: Data? = nil) -> Ran {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let dir { p.currentDirectoryURL = dir }
        var e = ProcessInfo.processInfo.environment
        e["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        for (k, v) in env { e[k] = v }
        p.environment = e
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        let stdin = Pipe()
        p.standardInput = input == nil ? FileHandle.nullDevice : stdin
        do { try p.run() } catch { return Ran(status: -1, data: Data("couldn't start \(exe)".utf8)) }
        if let input {
            try? stdin.fileHandleForWriting.write(contentsOf: input)
            try? stdin.fileHandleForWriting.close()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Ran(status: p.terminationStatus, data: data)
    }

    private static func git(_ src: URL, _ args: String...) -> String? {
        run("/usr/bin/git", ["-C", src.path] + args).ok
    }

    private static func signingID(_ dir: URL) -> String {
        let text = (try? String(contentsOf: dir.appendingPathComponent(".signing.local"), encoding: .utf8)) ?? ""
        for line in text.components(separatedBy: .newlines) where line.hasPrefix("POINT_SIGN_ID=") {
            return line.dropFirst("POINT_SIGN_ID=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        }
        return "Point Dev"
    }

    private static func tail(_ s: String, lines: Int = 4) -> String {
        s.components(separatedBy: .newlines).filter { !$0.isEmpty }.suffix(lines).joined(separator: "\n")
    }

    /// The compiler's error lines, at most a few.
    private static func errors(_ log: String) -> String {
        let e = log.components(separatedBy: .newlines).filter { $0.contains("error:") }
        return e.isEmpty ? tail(log) : e.prefix(6).joined(separator: "\n")
    }
}

/// The card under Chat's answer: the plan, Make it and No, then how it is going.
struct SelfEditCard: View {
    let scale: Double
    @ObservedObject private var edit = SelfEdit.shared
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        if let p = edit.proposal {
            VStack(alignment: .leading, spacing: HubLook.Space.s * scale) {
                Text(title(p.phase))
                    .font(.hub(size: HubLook.Size.body * scale, weight: HubLook.Weight.title))
                    .foregroundStyle(look.ink)
                Text(p.plan)
                    .font(.hub(size: HubLook.Size.body * scale))
                    .foregroundStyle(look.ink)
                    .fixedSize(horizontal: false, vertical: true)
                detail(p.phase)
            }
            .padding(HubLook.Space.m * scale)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: HubLook.radius, style: .continuous).fill(look.lift.opacity(0.5)))
        }
    }

    private func title(_ phase: SelfEdit.Phase) -> String {
        switch phase {
        case .asking: return "Change Point itself?"
        case .working: return "Changing Point"
        case .failed: return "Point wasn\u{2019}t changed"
        case .declined: return "Left Point as it is"
        case .installing: return "Done. Point restarts in a moment"
        }
    }

    @ViewBuilder private func detail(_ phase: SelfEdit.Phase) -> some View {
        switch phase {
        case .asking:
            Text("Front end only. Built and checked before it installs, and Undo puts it back.")
                .font(.hub(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
            HStack(spacing: HubLook.Space.s) {
                button("Make it", filled: true) { edit.make() }
                button("No", filled: false) { edit.decline() }
            }
        case .working(let step):
            HStack(spacing: HubLook.Space.s) {
                PulseDot(size: max(8, 6 * scale))
                Text(step).font(.hub(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
                Spacer()
                button("Stop", filled: false) { edit.stop() }
            }
        case .failed(let why):
            Text(why).font(.hub(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            button("Try again", filled: false) { edit.make() }
        case .declined:
            EmptyView()
        case .installing(let said):
            Text(said).font(.hub(size: HubLook.Size.secondary * scale)).foregroundStyle(look.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func button(_ title: String, filled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title)
                .font(.hub(size: HubLook.Size.secondary * scale, weight: HubLook.Weight.control))
                .foregroundStyle(filled ? look.onButton : look.ink)
                .padding(.horizontal, HubLook.Space.m * scale)
                .padding(.vertical, HubLook.Space.xs * scale + 2)
                .background(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous).fill(filled ? look.buttonFill : look.lift))
                .contentShape(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
        }
        .buttonStyle(.hubCapsule)
    }
}
