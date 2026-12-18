// Agent control: lets an AI agent on this Mac see, test and drive the running Point, so it can
// check its own changes and use the dot as a body. Off by default (Settings → AI agents).
//
// The agent's MCP server (`Point --mcp`, a separate process) forwards each request to the running
// app over a Unix socket in Point's folder, readable only by this user. Nothing listens on the
// network. Every request is logged to agent-actions.log. Agents can't type or paste into other
// apps or start the microphone through this.

import Cocoa

enum AgentControl {
    static let settingKey = "agentControl"
    static var socketPath: String { POINT_DIR.appendingPathComponent("control.sock").path }
    static var logURL: URL { POINT_DIR.appendingPathComponent("agent-actions.log") }

    /// Read once, at launch, and after that changed only by the switch in Settings: a process
    /// that edits Point's preferences from outside can't turn control on under a running Point.
    private static var on = UserDefaults.standard.bool(forKey: settingKey)
    static var enabled: Bool {
        get { on }
        set { on = newValue; UserDefaults.standard.set(newValue, forKey: settingKey) }
    }

    private static var recording = false

    // ─── App side: the server ────────────────────────────────────────────────

    static func startServer() {
        _ = enabled
        NotificationCenter.default.addObserver(forName: RECORDING_CHANGED, object: nil, queue: .main) { note in
            recording = (note.object as? Bool) ?? false
        }
        // A client that hangs up before its reply must not kill Point. Per-socket SO_NOSIGPIPE isn't
        // enough: macOS refuses to set it once the peer has gone.
        signal(SIGPIPE, SIG_IGN)
        try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
        let path = socketPath
        // Another Point (the installed one, while a dev build runs) is already answering here:
        // leave its socket alone, or it goes deaf and agents think Point quit.
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        if probe >= 0 {
            let taken = connect(probe, path) == 0
            close(probe)
            if taken { NSLog("Point: another Point is already serving agents; this one won't"); return }
        }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        // Owner-only from the moment it exists: no window between bind and chmod.
        let oldMask = umask(0o077)
        let bound = fd >= 0 && bind(fd, path) == 0
        umask(oldMask)
        guard bound else { NSLog("Point: control socket unavailable"); return }
        chmod(path, 0o600)
        guard listen(fd, 64) == 0 else { return }
        Thread.detachNewThread {
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { usleep(50_000); continue }   // out of file handles: don't spin
                DispatchQueue.global(qos: .userInitiated).async { serve(client) }
            }
        }
    }

    private static func serve(_ client: Int32) {
        defer { close(client) }
        // A client that goes away mid-reply must not kill Point (SIGPIPE), and one that connects
        // and says nothing must not hold a thread forever.
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        guard let line = readLine(client),
              let req = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let cmd = req["cmd"] as? String else { return }
        let args = req["args"] as? [String: Any] ?? [:]
        let reply: [String: Any]
        if !enabled {
            reply = ["error": "Agent control is off. The user can turn it on in Point → Settings → AI agents → Let agents control Point."]
        } else {
            log(cmd, args)
            do { reply = try run(cmd, args) } catch { reply = ["error": "\(error)"] }
        }
        var data = (try? JSONSerialization.data(withJSONObject: reply, options: [.withoutEscapingSlashes])) ?? Data()
        data.append(0x0A)
        data.withUnsafeBytes { _ = write(client, $0.baseAddress, data.count) }
    }

    struct Failure: Error, CustomStringConvertible { let description: String }

    private static func onMain<T>(_ work: () throws -> T) rethrows -> T {
        try DispatchQueue.main.sync(execute: work)
    }

    private static func run(_ cmd: String, _ a: [String: Any]) throws -> [String: Any] {
        switch cmd {
        case "state":
            return onMain { state() }

        case "open":
            let what = a["what"] as? String ?? ""
            try onMain {
                switch what {
                case "captures": PointWindowController.shared.show(.captures)
                case "settings": PointWindowController.shared.show(.settings)
                case "sticky": StickyNoteController.shared.show()
                case "words": WordsController.shared.show()
                case "close": PointWindowController.shared.close(); StickyNoteController.shared.hide()
                default: throw Failure(description: "what must be captures, settings, sticky, words or close")
                }
            }
            return ["ok": true, "opened": what]

        case "set":
            let key = a["key"] as? String ?? ""
            let value = a["value"]
            try onMain {
                switch key {
                case "dot": CompanionDot.enabled = try bool(value)
                case "mute_while_talking": AudioMute.enabled = try bool(value)
                case "mark":
                    guard let s = value as? String, let m = MarkStyle(rawValue: s) else {
                        throw Failure(description: "mark must be loop or rectangle") }
                    MarkStyle.current = m
                case "timer_presets":
                    guard let list = value as? [Any] else { throw Failure(description: "timer_presets must be a list of minutes") }
                    let minutes = list.compactMap { ($0 as? NSNumber)?.intValue ?? ($0 as? String).flatMap(Countdown.parseMinutes) }
                    guard minutes.count == list.count, !minutes.isEmpty, minutes.allSatisfy({ (1...1440).contains($0) }) else {
                        throw Failure(description: "each length must be 1–1440 minutes") }
                    Countdown.presets = Array(Set(minutes)).sorted()
                default:
                    throw Failure(description: "key must be dot, mute_while_talking, mark or timer_presets")
                }
            }
            return ["ok": true, "state": onMain { state() }]

        case "timer":
            let action = a["action"] as? String ?? ""
            try onMain {
                let c = Countdown.shared
                switch action {
                case "start":
                    guard let m = (a["minutes"] as? NSNumber)?.intValue, (1...1440).contains(m) else {
                        throw Failure(description: "minutes must be 1–1440") }
                    if a["focus"] as? Bool == true { FocusSession.shared.start(label: a["label"] as? String, minutes: m) }
                    else { c.start(minutes: m, label: a["label"] as? String) }
                case "cancel": c.cancel()
                case "flash": CompanionDot.shared.flashTimerDone()   // the time's-up alert alone, for testing
                case "stopwatch_start": c.startStopwatch()
                case "stopwatch_stop": c.stopStopwatch()
                default: throw Failure(description: "action must be start, cancel, stopwatch_start or stopwatch_stop")
                }
            }
            return ["ok": true, "timer": onMain { timerState() }]

        case "offer":
            // The dot's to-do suggestions. "ask" makes it offer now; "accept" and "decline" answer it.
            let action = a["action"] as? String ?? "state"
            var did: String?
            try onMain {
                switch action {
                case "ask": Offers.shared.suggest()
                case "accept": did = Offers.shared.accept()
                case "decline": Offers.shared.decline()
                case "state": break
                default: throw Failure(description: "action must be ask, accept, decline or state")
                }
            }
            let pending: String? = onMain {
                switch Offers.shared.pending {
                case .item(let i)?: return i
                case .anything?: return "(anything)"
                case nil: return nil
                }
            }
            return ["ok": true, "enabled": Offers.enabled, "pending": pending ?? NSNull(), "did": did ?? NSNull(),
                    "open_items": onMain { Offers.openItems().count }, "timer": onMain { timerState() }]

        case "ask":
            // Ask Point a question, as if spoken. `file`: a PDF to ask about; `bundle_id`: that app's front
            // window; neither: a follow-up to the open conversation, or about the app in front if there is
            // none. With no question, reports the conversation so far. {"end": true} ends the conversation first.
            if a["end"] as? Bool == true { onMain { AskController.shared.endConversation() } }
            // {"reopen": "words"}: opens the earlier chat whose first question has those words.
            if let words = a["reopen"] as? String, !words.isEmpty {
                guard let chat = ChatHistory.all().first(where: { $0.title.localizedCaseInsensitiveContains(words) }) else {
                    throw Failure(description: "no earlier chat like that")
                }
                onMain { AskController.shared.reopen(chat) }
            }
            let question = (a["question"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            if !question.isEmpty {
                guard Ask.available else { throw Failure(description: "Ask Point is off (Settings → General), or Claude Code isn't installed") }
                let file = (a["file"] as? String).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
                if let file, !FileManager.default.fileExists(atPath: file.path) { throw Failure(description: "no such file") }
                let named = (a["bundle_id"] as? String).flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
                onMain {
                    // Neither a file nor an app named: a follow-up, if a conversation is open.
                    if file == nil, named == nil, AskController.shared.isLive { AskController.shared.followUp(question) }
                    else { AskController.shared.ask(question, about: file == nil ? (named ?? NSWorkspace.shared.frontmostApplication) : nil, file: file, look: true) }
                }
            }
            if let shot = a["snapshot"] as? String { _ = onMain { AskController.shared.snapshot(to: shot) } }
            return onMain {
                let s = AskController.shared.session
                return ["ok": true, "open": AskController.shared.isOpen, "live": AskController.shared.isLive,
                        "by_dot": AskController.shared.lastDotText ?? NSNull(), "level": AskController.shared.level, "busy": s?.busy ?? false, "source": s?.source ?? "",
                        "chat_id": s?.chatID ?? NSNull(), "memory": AskMemory.report(), "router": Ask.routerOn, "subagents": Ask.subagentsOn,
                        "turns": (s?.turns ?? []).map { ["question": $0.question, "answer": $0.answer, "done": $0.done,
                                                        "failed": $0.failed ?? NSNull(), "status": $0.status, "steps": $0.steps, "route": $0.route,
                                                        "route_seconds": $0.routeSeconds.map { ($0 * 100).rounded() / 100 as Any } ?? NSNull()] as [String: Any] }]
            }

        case "self_edit":
            // Point changing its own window (SelfEdit.swift). {"make": true} presses Make it on the
            // card showing; {"no": true} presses No; {"undo": true} undoes the last change. Reports
            // the card and the last change.
            if a["make"] as? Bool == true { onMain { SelfEdit.shared.make() } }
            if a["no"] as? Bool == true { onMain { SelfEdit.shared.decline() } }
            if a["undo"] as? Bool == true, let why = onMain({ SelfEdit.undo() }) { throw Failure(description: why) }
            return onMain {
                let p = SelfEdit.shared.proposal
                return ["ok": true, "available": SelfEdit.available, "plan": p?.plan ?? NSNull(),
                        "phase": p.map { "\($0.phase)" } ?? NSNull(), "last": SelfEdit.last?.said ?? NSNull()]
            }

        case "ask_memory":
            // Ask Point's memory of Claude Code chats. `on`: flip the switch (off deletes the copy);
            // `refresh`: bring the copy up to date now and wait for it. Reports what the copy holds.
            if let on = a["on"] as? Bool { onMain { AskMemory.enabled = on } }
            if a["refresh"] as? Bool == true, AskMemory.enabled {
                let done = DispatchSemaphore(value: 0)
                var counts: [String: Any] = [:]
                AskMemory.refresh { counts = $0; done.signal() }
                guard done.wait(timeout: .now() + 120) == .success else { throw Failure(description: "still reading the chats; ask again") }
                return ["ok": true, "memory": counts]
            }
            return ["ok": true, "memory": AskMemory.report()]

        case "note":
            // What the note in Point's window would get for these spoken words, without saving it; nil if they aren't a note.
            return ["ok": true, "note": VoiceCommand.noteBody(a["text"] as? String ?? "") ?? NSNull()]

        case "code_chat":
            // Your Claude Code and other agents' chats in Chat. {"earlier": true} shows the list;
            // {"list": true} reports what it lists; {"open": words} opens the first whose title has
            // those words; {"send": text} replies in the open one. Reports the open chat.
            var listed: [[String: Any]]?
            if a["list"] as? Bool == true {
                let held = CodeSessions.held()
                listed = CodeSessions.list(limit: 60).map { ["title": $0.title, "project": $0.project, "source": $0.sourceName,
                                                             "can_reply": $0.canReply, "held": held.contains($0.id)] }
            }
            if a["earlier"] as? Bool == true { onMain { StickyNoteController.shared.show(.chat); AskController.shared.showList() } }
            if let words = a["open"] as? String {
                guard let s = CodeSessions.list(limit: 300).first(where: { $0.title.localizedCaseInsensitiveContains(words) }) else {
                    throw Failure(description: "no chat like that")
                }
                onMain { StickyNoteController.shared.show(.chat); AskController.shared.openCode(s) }
                Thread.sleep(forTimeInterval: 1.5)
            }
            if let text = a["send"] as? String { onMain { AskController.shared.code?.send(text) } }
            return onMain { () -> [String: Any] in
                var out: [String: Any] = ["ok": true, "earlier": AskController.shared.showingEarlier,
                                          "sheet": StickyNoteController.shared.sheet == .chat ? "chat" : "none"]
                if let listed { out["list"] = listed }
                if let c = AskController.shared.code {
                    out["open"] = ["title": c.session.title, "busy": c.busy, "held": c.heldElsewhere, "can_reply": c.session.canReply,
                                   "failed": c.failed ?? NSNull(), "entries": c.entries.count,
                                   "last": c.entries.suffix(3).map { ["who": "\($0.who)", "text": String($0.text.prefix(200)), "steps": $0.steps.count] }]
                }
                return out
            }

        case "hub":
            // Point's window. {"tab": "today|week|notes"} opens it on that tab; "chat" and "chats" open
            // that sheet over the tab in front (the old names list, note and status still work).
            // {"sheet": "close"} closes a sheet; {"fold": true|false} folds or unfolds the rest of the
            // list under Next up; {"next": true} is ⇧⇥; {"snapshot": path} saves a picture;
            // {"hide": true} puts it away, after the picture. With {"quiet": true} the window opens
            // without taking the keyboard from the app in front. Reports "tab" (today, week or
            // notes), "sheet" (chat, chats or none) and "box_cursor" (the box has the cursor).
            // For testing the box: {"box": "a line"} types the line into it and presses Return, waits for
            // what comes of it and reports that under "box" (kind, items, the line shown above the box
            // and its button, what the field holds); with {"ask": true} it is ⌘Return, with {"esc": true}
            // Esc. {"box_button": true} presses that button; {"chat_button": true} presses Chat.
            let hub = StickyNoteController.shared
            onMain {
                let tabs: [String: StickyNoteController.Tab] = [
                    "today": .list, "journal": .journal, "week": .week, "notes": .note, "meetings": .meetings, "projects": .projects, "geeta": .gita, "chat": .chat, "chats": .status,
                    "list": .list, "note": .note, "status": .status]
                if let t = (a["tab"] as? String).flatMap({ tabs[$0] }) { hub.show(t, activate: a["quiet"] as? Bool != true) }
                if a["sheet"] as? String == "close" { hub.closeSheet() }
                if a["chat_button"] as? Bool == true { hub.pressChat() }
                if let f = a["fold"] as? Bool { StickyNoteController.listFolded = f }
                if let d = a["dock"] as? Bool { StickyNoteController.docked = d }
                if let o = a["opacity"] as? Double { StickyNoteController.opacity = o }
                if let t = a["tint"] as? String {
                    let p = t.split(separator: ",").compactMap { Double($0) }
                    StickyNoteController.tint = p.count == 3 ? NSColor(srgbRed: p[0], green: p[1], blue: p[2], alpha: 1) : nil
                }
                if let z = a["text_step"] as? Int { Ask.stepTextScale(z) }
                if a["next"] as? Bool == true { hub.nextTab() }
            }
            var box: [String: Any]?
            if let line = a["box"] as? String {
                // The judge answers on the main queue, so the wait is here, off it.
                let done = DispatchSemaphore(value: 0)
                let began = Date()
                DispatchQueue.main.async {
                    let key: StickyNoteController.BoxKey = a["esc"] as? Bool == true ? .esc : a["ask"] as? Bool == true ? .ask : .enter
                    hub.typeInBox(line, key: key) { box = $0; done.signal() }
                }
                guard done.wait(timeout: .now() + 10) == .success else { throw Failure(description: "the box didn't answer") }
                box?["ms"] = Int(Date().timeIntervalSince(began) * 1000)
            }
            if a["box_button"] as? Bool == true { box = onMain { hub.pressBoxButton() } }
            return onMain { () -> [String: Any] in
                let saved = (a["snapshot"] as? String).map { hub.snapshot(to: $0) }
                if a["hide"] as? Bool == true { hub.hide() }
                let tab = hub.base == .week ? "week" : hub.base == .note ? "notes" : hub.base == .gita ? "geeta" : hub.base == .journal ? "journal" : hub.base == .meetings ? "meetings" : hub.base == .projects ? "projects" : "today"
                let sheet = hub.sheet == .chat ? "chat" : hub.sheet == .status ? "chats" : "none"
                var out: [String: Any] = ["ok": true, "open": hub.isVisible, "tab": tab, "sheet": sheet,
                                          "folded": StickyNoteController.listFolded, "box_cursor": hub.boxHasCursor,
                                          "docked": StickyNoteController.docked, "opacity": StickyNoteController.opacity,
                                          "frame": NSStringFromRect(hub.frame)]
                if let saved { out["saved"] = saved }
                if let box { out["box"] = box }
                // {"plan": path} opens Plan today and saves a picture of it; {"plan": "close"} puts it away.
                if let path = a["plan"] as? String {
                    if path == "close" { PlanTodayController.shared.close() }
                    else { PlanTodayController.shared.show(); out["plan_saved"] = PlanTodayController.shared.snapshot(to: path) }
                }
                return out
            }

        case "hub_data":
            // What the Today and Week views are showing: missions with their time and open counts,
            // what is running, what is next, chats waiting, the week's reps and lessons. Read fresh, so
            // it is the same with the window away. "loads" counts how often the window's own copy was
            // loaded; it stands still while the window is away.
            return ["ok": true, "data": HubModel.dump(), "loads": onMain { HubModel.shared.loads }]

        case "hub_action":
            // What the Today view's cards do, by the same path as a click. {"do": "start", "task": words}
            // starts 25 minutes on a to-do ("minutes" for another length); "done" ends the session and
            // ticks it; "add_time" gives the timer 10 more minutes ("minutes" for another amount); "stop"
            // stops it; {"do": "filter", "label": name} shows that label alone, again for everything;
            // "chats" opens the chats. Reports the timer and whether a focus session is going.
            let action = a["do"] as? String ?? ""
            let minutes = (a["minutes"] as? NSNumber)?.intValue
            try onMain {
                switch action {
                case "start":
                    guard let task = a["task"] as? String, !task.isEmpty else { throw Failure(description: "task is required") }
                    HubActions.start(task, minutes: minutes ?? 25)
                case "done": HubActions.done()
                case "add_time": HubActions.addTime(minutes: minutes ?? 10)
                case "stop": HubActions.stop()
                case "filter":
                    guard let label = (a["label"] as? String).flatMap({ Missions.resolve($0) }) else { throw Failure(description: "no such label") }
                    HubActions.filter(label)
                case "chats": HubActions.openChats()
                default: throw Failure(description: "do is start, done, add_time, stop, filter or chats")
                }
            }
            return onMain {
                ["ok": true, "timer": timerState(), "focusing": FocusSession.shared.active,
                 "filter": StickyNoteController.missionFilter ?? "all"]
            }

        case "phone":
            return onMain { Phone.status() }   // read only: it can only be turned on in Settings

        case "print_preview":
            // Makes the printed page as a PDF at `path`; prints nothing.
            let path = a["path"] as? String ?? ""
            guard !path.isEmpty, let page = onMain({ ListPrint.pdf() }) else { throw Failure(description: "path is required") }
            try page.write(to: URL(fileURLWithPath: path))
            return ["ok": true, "printer": ListPrint.brother ?? "default"]

        case "judge":
            // What the box would make of a line. {"text": …} gives the verdict and how long it took, and
            // changes nothing; with {"box": true} it is read the way the "Ask or add" box reads it, where a
            // line with no "add" in it can be a to-do. {"selftest": true} runs the built-in lines against a
            // made-up list.
            if a["selftest"] as? Bool == true {
                var out = Judge.selfTestBlocking()
                out["ok"] = true
                return out
            }
            guard let text = a["text"] as? String else { throw Failure(description: "text or selftest needed") }
            let began = Date()
            let v = a["box"] as? Bool == true ? Judge.boxVerdictBlocking(text) : Judge.verdictBlocking(text)
            return ["ok": true, "available": Judge.available, "kind": v.kind.rawValue, "items": v.items, "why": v.why,
                    "bare": v.bare, "ms": Int(Date().timeIntervalSince(began) * 1000)]

        case "reps":
            // Exposure reps and lessons: the week's count, every list item's kind, the recent lessons.
            // {"sort": true} tags untagged items first and waits for it; {"lesson": text} saves one;
            // {"item": words, "kind": "ship|claim|ask|none"} corrects one.
            var tagged: Int?
            if a["sort"] as? Bool == true { tagged = Reps.tagNow() ?? -1 }
            if let lesson = a["lesson"] as? String, !Reps.addLesson(lesson) { throw Failure(description: "nothing new to save") }
            if let item = a["item"] as? String, let k = a["kind"] as? String {
                guard let kind = Reps.Kind(words: k) else { throw Failure(description: "kind is ship, claim, ask or none") }
                guard onMain({ Reps.correct(item, to: kind) }) else { throw Failure(description: "no such item") }
            }
            var out = onMain { Reps.status() }
            if let tagged { out["tagged"] = tagged }
            return out

        case "missions":
            // The missions and every list item's label. {"sort": true} sorts unlabeled items first and
            // waits for it; {"item": words, "label": name} sets one by hand; {"view": "next|day|mission"}
            // and {"filter": name or "all"} change what Today's list shows.
            if let v = a["view"] as? String {
                guard let order = StickyNoteController.ListOrder(rawValue: v) else { throw Failure(description: "view is next, day or mission") }
                onMain { StickyNoteController.listOrder = order }
            }
            if let f = a["filter"] as? String { onMain { StickyNoteController.missionFilter = Missions.resolve(f) } }
            var sorted: Int?
            if a["sort"] as? Bool == true { sorted = Missions.sortNow() ?? -1 }
            if let item = a["item"] as? String, let label = a["label"] as? String {
                guard let name = Missions.resolve(label) else { throw Failure(description: "no such label") }
                onMain { Missions.set(item, to: name) }
            }
            let text = (try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? ""
            let missions = Missions.all()
            let names = Missions.labelNames(missions)
            let counts = Missions.counts(in: text, missions: missions)
            var out: [String: Any] = [
                "ok": true, "missions": missions.map { ["name": $0.name, "about": $0.about] },
                "items": Missions.items(in: text).map { ["text": $0.text, "open": $0.open, "day": $0.section,
                                                        "label": Missions.label(for: $0.text, names: names) ?? ""] as [String: Any] },
                "counts": counts.labels.map { "\($0.name) \($0.open)" }.joined(separator: ", "),
                "unsorted": counts.unsorted,
                "view": onMain { StickyNoteController.listOrder.rawValue },
                "filter": onMain { StickyNoteController.missionFilter } ?? "all",
            ]
            if let sorted { out["sorted"] = sorted }
            return out

        case "mission_time":
            // Time per mission, from the activity log. {"days": n}: seconds per label for today (1) or
            // the last n days, and the biggest things under Other. {"sort": true} sorts unlabeled things
            // first and waits. {"thing": words, "label": name} (or {"app": name, "label": name} for a
            // whole app) sets a rule by hand; the label "auto" takes it away. {"things": n} adds the
            // top n things by time with the label each has. {"front": true} (or a bundle id) adds what
            // Point would note right now for the app in front (or that app), without logging it.
            // {"try": ["App: title", ...]} asks the sorter about those names and keeps nothing.
            guard MissionTime.on else {
                return ["ok": true, "on": false,
                        "why": "Needs the activity log and its window titles (Settings > What Point sees), and a missions.md."]
            }
            var out: [String: Any] = ["ok": true, "on": true]
            if let label = a["label"] as? String {
                let done: Bool
                if let app = a["app"] as? String { done = MissionTime.setRule(app: app, title: a["title"] as? String ?? "", to: label) }
                else if let thing = a["thing"] as? String { done = MissionTime.setRule(thing, to: label) }
                else { throw Failure(description: "thing or app is required with label") }
                guard done else { throw Failure(description: "no such label, or nothing that was in front goes by those words") }
            }
            if a["sort"] as? Bool == true { out["sorted"] = MissionTime.sortNow() ?? -1 }
            let days = min(90, max(1, (a["days"] as? NSNumber)?.intValue ?? 1))
            let rows = { (r: [MissionTime.Row]) in r.map { ["name": $0.name, "seconds": $0.seconds] as [String: Any] } }
            if let t = MissionTime.totals(days: days, top: 5) {
                out["days"] = days; out["labels"] = rows(t.rows); out["mostly_other"] = rows(t.mostlyOther)
                out["total_seconds"] = t.total; out["untitled_seconds"] = t.untitled
                out["summary"] = t.rows.map { "\($0.name) \(MissionTime.clock($0.seconds))" }.joined(separator: ", ")
            }
            if let n = (a["things"] as? NSNumber)?.intValue, n > 0 {
                out["things"] = MissionTime.things(days: days).prefix(min(n, 100)).map {
                    ["name": $0.thing.name, "seconds": $0.seconds, "label": $0.label ?? ""] as [String: Any]
                }
            }
            if let names = a["try"] as? [String], !names.isEmpty {
                let got = Missions.sortActivity(Array(names.prefix(60)), taught: MissionTime.rules().map(\.line), missions: Missions.all())
                guard let got else { throw Failure(description: "Claude didn't answer") }
                out["tried"] = names.prefix(60).enumerated().map { ["name": $0.element, "label": got[$0.offset] ?? ""] }
            }
            if let front = a["front"] {
                // A bundle id means that app, and nothing if it isn't running; anything else, the app in front.
                let app = (front as? String).map { id in NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id } }
                    ?? onMain { NSWorkspace.shared.frontmostApplication }
                if let app { out["front"] = ["app": app.localizedName ?? "", "what": FrontWindow.what(of: app) ?? ""] }
            }
            out["rules"] = MissionTime.rules().map { ["app": $0.app, "title": $0.title, "label": $0.label] }
            out["unsorted"] = MissionTime.unsorted().count
            return out

        case "code_chats":
            // The list "what's going on" shows; {"open": true} opens the window.
            if a["open"] as? Bool == true { onMain { CodeChatsController.shared.show() } }
            let list = CodeChats.list()
            return ["ok": true, "chats": list.map { ["title": $0.title, "project": $0.project, "state": "\($0.state)",
                                                     "seconds_ago": Int(-$0.updated.timeIntervalSinceNow), "last": $0.lastLine,
                                                     "app_id": $0.appID ?? ""] as [String: Any] }]

        case "reach_out":
            // {"kind": "morning"|"long_read"|"drift"} starts one now (testing); without it, reports the state.
            if let k = (a["kind"] as? String).flatMap(Reachout.Kind.init(rawValue:)) { onMain { Reachout.shared.reach(k, force: true) } }
            return onMain { ["ok": true] .merging(Reachout.shared.status) { a, _ in a } }

        case "front_document":
            // What Point would read for a question about this app's front window. Reads nothing.
            guard let app = (a["bundle_id"] as? String).flatMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first })
                    ?? NSWorkspace.shared.frontmostApplication else { throw Failure(description: "no such app") }
            let doc = FrontDocument.document(of: app)
            return ["ok": true, "app": app.localizedName ?? "", "title": doc.title,
                    "document": doc.url?.absoluteString ?? NSNull(),
                    "pdf": doc.url.flatMap(FrontDocument.pdfSource)?.absoluteString ?? NSNull(),
                    "has_selection": FrontDocument.selection(of: app) != nil]

        case "voice_command":
            // What a dictation of `text` would do: run it if it's a spoken command. For testing the
            // phrases without a microphone; nothing is pasted either way.
            let text = a["text"] as? String ?? ""
            let target = (a["bundle_id"] as? String).flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
            let ran = onMain { VoiceCommands.run(text, target: target) }
            return ["ok": true, "ran": ran, "timer": onMain { timerState() }]

        case "point_at":
            guard let x = (a["x"] as? NSNumber)?.doubleValue, let y = (a["y"] as? NSNumber)?.doubleValue else {
                throw Failure(description: "x and y are required: screen points from the top-left of the main display") }
            let label = String((a["label"] as? String ?? "").prefix(28))
            let seconds = min(30, max(1, (a["seconds"] as? NSNumber)?.doubleValue ?? 4))
            onMain {
                // Agents speak in top-left screen coordinates, like screenshots; Cocoa's origin is bottom-left.
                let mainHeight = NSScreen.screens.first?.frame.height ?? 0
                CompanionDot.shared.point(at: CGPoint(x: x, y: mainHeight - y), label: label, seconds: seconds)
            }
            return ["ok": true, "seconds": seconds]

        case "nudge":
            let text = String((a["text"] as? String ?? "").prefix(140))
            guard !text.isEmpty else { throw Failure(description: "text is required") }
            let app = a["app"] as? String
            onMain { CompanionDot.shared.nudge(text, app: app) }
            return ["ok": true]

        case "seen":
            var out: [String: Any] = ["ok": true]
            // By subject, from the user's captures. "read" labels any new captures first (slow: it runs Claude Code).
            if a["read"] as? Bool == true {
                do { out["by_subject_14_days"] = try SubjectReading.read().json }
                catch { throw Failure(description: error.localizedDescription) }
            } else if let subjects = SubjectReading.cachedStats() {
                out["by_subject_14_days"] = subjects.json
            }
            out["focus_sessions"] = FocusSession.sessions(last: 30)
            // By app, from the activity log, if the user has turned it on.
            if StayLog.enabled {
                let days = min(90, max(1, (a["days"] as? NSNumber)?.intValue ?? 7))
                let stats = onMain { StayLog.stats(days: days) }
                out["by_app"] = stats.json; out["days_asked"] = days
                if a["stays"] as? Bool == true {
                    out["stay_list"] = stats.stays.suffix(500).map { ["app": $0.app, "start": $0.start, "end": $0.end] }
                }
            } else {
                out["by_app"] = "The activity log is off. The user turns it on in Settings > What Point sees."
            }
            return out

        case "say":
            let text = String((a["text"] as? String ?? "").prefix(140))
            guard !text.isEmpty else { throw Failure(description: "text is required") }
            onMain { CompanionDot.shared.say(text) }
            return ["ok": true]

        case "record":
            // {"do": "start" | "stop"}; with neither, says what the recorder is doing and where the last one is.
            if let act = a["do"] as? String {
                onMain { act == "start" ? ScreenRecorder.shared.start() : ScreenRecorder.shared.stop() }
            }
            return onMain { ["state": "\(ScreenRecorder.shared.state)", "last": ScreenRecorder.shared.last?.path ?? ""] }

        case "transcribe":
            var isDir: ObjCBool = false
            guard let path = a["path"] as? String, FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
                  !isDir.boolValue, ["wav", "m4a", "caf", "aiff", "aif", "mp3", "mp4", "flac"].contains((path as NSString).pathExtension.lowercased()) else {
                throw Failure(description: "path must be an audio file on this Mac") }
            let start = Date()
            let sem = DispatchSemaphore(value: 0)
            var heard = "", failure: Error?
            Task {
                do { heard = try await AppleTranscriber.transcribeFile(URL(fileURLWithPath: path)) } catch { failure = error }
                sem.signal()
            }
            guard sem.wait(timeout: .now() + 90) == .success else { throw Failure(description: "transcription timed out") }
            if let failure { throw failure }
            let pasted = Replacements.apply(heard)
            return ["heard": heard, "would_paste": pasted, "replaced": heard != pasted,
                    "ms": Int(Date().timeIntervalSince(start) * 1000), "engine": "apple-speechtranscriber"]

        case "score":
            // Every capture the user corrected and still has audio for, played back through the
            // engine as it is today, and scored against what they said they said.
            let limit = min(200, max(1, (a["limit"] as? NSNumber)?.intValue ?? 60))
            let files = ((try? FileManager.default.contentsOfDirectory(at: CAPTURES_DIR, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            var set: [(id: String, audio: URL, reference: String, then: String, seconds: Double)] = []
            var uncorrected = 0
            for url in files {
                guard let data = try? Data(contentsOf: url),
                      let meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let path = meta["audio"] as? String, FileManager.default.fileExists(atPath: path) else { continue }
                guard let reference = meta["reference"] as? String, !Score.words(reference).isEmpty else { uncorrected += 1; continue }
                if set.count < limit {
                    set.append((url.deletingPathExtension().lastPathComponent, URL(fileURLWithPath: path), reference,
                                meta["heard"] as? String ?? meta["transcript"] as? String ?? "",
                                (meta["audio_seconds"] as? NSNumber)?.doubleValue ?? 0))
                }
            }
            guard !set.isEmpty else {
                throw Failure(description: "No corrected captures with a recording yet. The user corrects one in Point > Captures > Correct… (\(uncorrected) recordings are waiting).") }
            let pairs = Replacements.load()
            var then = Score(), engine = Score(), pasted = Score()
            var clips: [[String: Any]] = [], failed = 0
            let start = Date()
            for clip in set {
                // The caller stops listening after 100 s: answer with what's done rather than nothing.
                if Date().timeIntervalSince(start) > 75 { break }
                let sem = DispatchSemaphore(value: 0)
                var heard: String?
                Task {
                    heard = try? await AppleTranscriber.transcribeFile(clip.audio)
                    sem.signal()
                }
                guard sem.wait(timeout: .now() + 90) == .success, let heard else { failed += 1; continue }
                let e = Score(heard: heard, reference: clip.reference)
                let p = Score(heard: Replacements.apply(heard, pairs), reference: clip.reference)
                then = then + Score(heard: clip.then, reference: clip.reference)
                engine = engine + e; pasted = pasted + p
                clips.append(["id": clip.id, "words": e.words, "errors": e.errors,
                              "errors_after_replacements": p.errors, "seconds": clip.seconds])
            }
            clips.sort { ($0["errors_after_replacements"] as? Int ?? 0) > ($1["errors_after_replacements"] as? Int ?? 0) }
            return ["engine": "apple-speechtranscriber", "clips": clips.count, "failed": failed,
                    "corrected_captures": set.count,   // more than clips: it ran out of time; ask with a smaller limit
                    "audio_minutes": (set.reduce(0) { $0 + $1.seconds } / 6).rounded() / 10,
                    "uncorrected_recordings": uncorrected,
                    "engine_alone": engine.json,
                    "with_replacements": pasted.json,
                    "as_first_heard": then.json,
                    "still_misheard": pasted.commonSwaps(),
                    "worst_clips": Array(clips.prefix(10)),
                    "ms": Int(Date().timeIntervalSince(start) * 1000)]

        case "window_screenshot":
            let path = NSTemporaryDirectory() + "point_window_\(Int(Date().timeIntervalSince1970)).png"
            let size: NSSize? = try onMain {
                guard let png = PointWindowController.shared.snapshotPNG() else {
                    throw Failure(description: "no Point window is open; use open first") }
                try png.data.write(to: URL(fileURLWithPath: path))
                return png.size
            }
            return ["path": path, "width": size?.width ?? 0, "height": size?.height ?? 0]

        default:
            throw Failure(description: "unknown command \(cmd)")
        }
    }

    private static func bool(_ v: Any?) throws -> Bool {
        guard let b = (v as? NSNumber)?.boolValue else { throw Failure(description: "value must be true or false") }
        return b
    }

    private static func timerState() -> [String: Any] {
        let c = Countdown.shared
        return ["running": c.running, "mode": c.isStopwatch ? "stopwatch" : (c.running ? "timer" : "none"),
                "display": c.running ? c.displayText : "", "label": c.label ?? "", "presets": Countdown.presets,
                "focus": ["active": FocusSession.shared.active, "watching": FocusSession.shared.watching,
                          "apps": FocusSession.shared.taskAppNames,
                          "on_task": FocusSession.shared.liveShare ?? ""]]
    }

    private static func state() -> [String: Any] {
        let reports = ((try? FileManager.default.contentsOfDirectory(atPath:
            NSHomeDirectory() + "/Library/Logs/DiagnosticReports")) ?? [])
            .filter { $0.hasPrefix("Point-") }.sorted(by: >).prefix(3)
        return [
            "version": APP_VERSION,
            "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "",
            "listening": recording,
            "dot": CompanionDot.enabled,
            "mute_while_talking": AudioMute.enabled,
            "trigger": TriggerKey.current.rawValue,
            "mark": MarkStyle.current.rawValue,
            "timer": timerState(),
            "windows": NSApp.windows.filter { $0.isVisible && !$0.title.isEmpty }.map(\.title),
            "sticky_open": StickyNoteController.shared.isVisible,
            "replacements": Replacements.load().count,
            "recent_crash_reports": Array(reports),
        ]
    }

    private static func log(_ cmd: String, _ args: [String: Any]) {
        let argText = ((try? JSONSerialization.data(withJSONObject: args)).flatMap { String(data: $0, encoding: .utf8) } ?? "")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(cmd) \(argText.prefix(300))\n"
        // Keep the log from growing without end: past 1 MB, the old one becomes agent-actions.old.log.
        if let size = (try? FileManager.default.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 1_000_000 {
            let old = POINT_DIR.appendingPathComponent("agent-actions.old.log")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: logURL, to: old)
        }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    // ─── Point --nudge: for Claude Code hooks (Stop, Notification) ───────────

    /// Reads the hook's JSON from stdin, words it ("point: <last line of the reply>"), finds the app the
    /// session runs in, and asks the running Point to nudge. Always exits 0 so it never blocks the agent.
    static func nudgeCLI(_ args: [String]) -> Never {
        var hook: [String: Any] = [:]
        if isatty(0) == 0, let obj = try? JSONSerialization.jsonObject(with: FileHandle.standardInput.readDataToEndOfFile()) as? [String: Any] {
            hook = obj
        }
        let event = hook["hook_event_name"] as? String ?? ""
        let kind = hook["notification_type"] as? String ?? ""
        let message = hook["message"] as? String ?? ""
        // The Stop nudge already covered "waiting for your input"; only real asks get a second one.
        if event == "Notification" && (kind == "idle_prompt" || message.lowercased().contains("waiting for your input")) { exit(0) }
        let project = projectName(hook["cwd"] as? String)
        var text = args.first { !$0.hasPrefix("--") } ?? ""
        if text.isEmpty {
            if event == "Notification", !message.isEmpty {
                text = message
            } else {
                text = (hook["transcript_path"] as? String).flatMap(lastReplyLine) ?? "done, waiting for you"
            }
            if let project { text = "\(project): \(text)" }
        }
        var a: [String: Any] = ["text": String(text.prefix(140))]
        if let app = hostApp() { a["app"] = app }
        _ = request("nudge", a)
        exit(0)
    }

    /// "point" for .../point and for its worktrees (.../point/.claude/worktrees/<name>).
    private static func projectName(_ cwd: String?) -> String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        if let r = cwd.range(of: "/.claude/worktrees/") {
            return (String(cwd[..<r.lowerBound]) as NSString).lastPathComponent
        }
        return (cwd as NSString).lastPathComponent
    }

    /// The last line of the session's last reply, usually its question or summary.
    private static func lastReplyLine(_ path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
        guard let data = try? fh.readToEnd(), let tail = String(data: data, encoding: .utf8) else { return nil }
        for line in tail.split(separator: "\n").reversed() {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  obj["type"] as? String == "assistant",
                  let content = (obj["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            let text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            let last = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .last { !$0.isEmpty && !$0.hasPrefix("```") }
            guard var last else { continue }
            for mark in ["**", "`", "#"] { last = last.replacingOccurrences(of: mark, with: "") }
            return last.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// The app the hook's session runs in (Claude, Terminal, Ghostty…): the nearest ancestor process
    /// that is a regular app.
    private static func hostApp() -> String? {
        var pid = getppid()
        for _ in 0..<40 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
               let id = app.bundleIdentifier { return id }
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
            let parent = info.kp_eproc.e_ppid
            guard parent > 1 else { return nil }
            pid = parent
        }
        return nil
    }

    // ─── Agent side: the client the MCP server and --nudge use ───────────────

    static func request(_ cmd: String, _ args: [String: Any]) -> [String: Any] {
        signal(SIGPIPE, SIG_IGN)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return ["error": "socket failed"] }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 100, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard connect(fd, socketPath) == 0 else {
            return ["error": "Point isn't running. The user can open it from Applications."]
        }
        guard var data = try? JSONSerialization.data(withJSONObject: ["cmd": cmd, "args": args]) else {
            return ["error": "bad arguments"] }
        data.append(0x0A)
        data.withUnsafeBytes { _ = write(fd, $0.baseAddress, data.count) }
        guard let reply = readLine(fd),
              let obj = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] else {
            return ["error": "no reply from Point"] }
        return obj
    }

    // ─── Socket helpers ──────────────────────────────────────────────────────

    private static func address(_ path: String) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            let bytes = Array(path.utf8.prefix(buf.count - 1))
            buf.copyBytes(from: bytes)
        }
        return addr
    }

    private static func bind(_ fd: Int32, _ path: String) -> Int32 {
        var addr = address(path)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func connect(_ fd: Int32, _ path: String) -> Int32 {
        var addr = address(path)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// Reads up to the first newline (or the end), at most 1 MB.
    private static func readLine(_ fd: Int32) -> Data? {
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while out.count < 1_000_000 {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            out.append(contentsOf: buf[0..<n])
            if buf[0..<n].contains(0x0A) { break }
        }
        if let nl = out.firstIndex(of: 0x0A) { out = out[..<nl] }
        return out.isEmpty ? nil : Data(out)
    }
}
