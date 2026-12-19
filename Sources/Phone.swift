// Your list on your phone: a small web page Point serves over Tailscale. Off unless turned on in
// Settings. The phone reads and edits list.md, the same file the Mac shows; nothing is copied.
//
// Who can reach it: only addresses on your tailnet (100.64.0.0/10 and fd7a:115c:a1e0::/48) and
// this Mac itself, and every request to the list needs the key in the page's address. Tailscale
// encrypts the traffic between your devices.

import Cocoa
import Network

enum Phone {
    static let port: UInt16 = 8473
    private static let onKey = "phoneServer", tokenKey = "phoneToken"

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: onKey) }
        set { UserDefaults.standard.set(newValue, forKey: onKey); newValue ? start() : stop() }
    }

    /// The key in the page's address. Made once; "New key" in Settings makes another, which
    /// shuts out a phone that has the old one.
    static var token: String {
        if let t = UserDefaults.standard.string(forKey: tokenKey), t.count >= 20 { return t }
        return newToken()
    }
    @discardableResult static func newToken() -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let t = String((0..<24).map { _ in chars[Int.random(in: 0..<chars.count)] })
        UserDefaults.standard.set(t, forKey: tokenKey)
        return t
    }

    /// This Mac's Tailscale address, if Tailscale is up.
    static var tailscaleIP: String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var at: UnsafeMutablePointer<ifaddrs>? = first
        while let a = at {
            if let sa = a.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN))
                let ip = String(cString: buf)
                if inTailnet(ip) { return ip }
            }
            at = a.pointee.ifa_next
        }
        return nil
    }

    /// The address to open on the phone (nil while Tailscale is down).
    static var address: String? { tailscaleIP.map { "http://\($0):\(port)/?k=\(token)" } }

    static func inTailnet(_ host: String) -> Bool {
        let h = host.lowercased()
        if h.hasPrefix("fd7a:115c:a1e0:") { return true }
        let p = h.split(separator: ".").compactMap { Int($0) }
        return p.count == 4 && p[0] == 100 && (64...127).contains(p[1])
    }
    private static func allowed(_ host: String) -> Bool {
        let h = host.split(separator: "%").first.map(String.init) ?? host
        return inTailnet(h) || h == "127.0.0.1" || h == "::1" || h == "::ffff:127.0.0.1"
    }

    // ─── The server ────────────────────────────────────────────────────────────

    private static var listener: NWListener?
    private static let queue = DispatchQueue(label: "point.phone")

    static func start() {
        guard listener == nil, enabled, let port = NWEndpoint.Port(rawValue: port) else { return }
        guard let l = try? NWListener(using: .tcp, on: port) else { NSLog("Point: phone server could not start"); return }
        l.newConnectionHandler = { serve($0) }
        l.stateUpdateHandler = { state in
            if case .failed(let error) = state { NSLog("Point: phone server failed: \(error)"); stop() }
        }
        _ = token   // made now, so requests on the server's queue only ever read it
        l.start(queue: queue)
        listener = l
    }

    static func stop() {
        listener?.cancel()
        listener = nil
    }

    static var running: Bool { listener != nil }

    private static func serve(_ c: NWConnection) {
        var host = ""
        if case .hostPort(let h, _) = c.endpoint { host = "\(h)" }
        guard allowed(host) else { c.cancel(); return }
        c.start(queue: queue)
        read(c, Data())
    }

    /// Reads until the headers and the body they announce are in (requests are small).
    private static func read(_ c: NWConnection, _ got: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            var all = got
            if let data { all.append(data) }
            if all.count > 256 * 1024 { c.cancel(); return }
            if let request = Request(all) {
                let (status, type, body) = respond(request)
                send(c, status, type, body)
            } else if done || error != nil {
                c.cancel()
            } else {
                read(c, all)
            }
        }
    }

    private static func send(_ c: NWConnection, _ status: Int, _ type: String, _ body: Data) {
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 409: "Conflict", 500: "Error"][status] ?? "OK"
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    private struct Request {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data

        init?(_ data: Data) {
            guard let end = data.range(of: Data("\r\n\r\n".utf8)),
                  let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { return nil }
            var lines = head.components(separatedBy: "\r\n")
            let first = lines.removeFirst().split(separator: " ")
            guard first.count >= 2 else { return nil }
            var headers: [String: String] = [:]
            for line in lines {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            let length = Int(headers["content-length"] ?? "0") ?? 0
            let body = data[end.upperBound...]
            guard body.count >= length else { return nil }   // more to come
            method = String(first[0])
            let target = URLComponents(string: String(first[1]))
            path = target?.path ?? "/"
            query = Dictionary((target?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            self.headers = headers
            self.body = Data(body.prefix(length))
        }
    }

    private static func json(_ status: Int, _ object: Any) -> (Int, String, Data) {
        (status, "application/json; charset=utf-8", (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8))
    }

    private static func respond(_ r: Request) -> (Int, String, Data) {
        switch (r.method, r.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return (200, "text/html; charset=utf-8", Data(PhonePage.html.utf8))
        case ("GET", "/apple-touch-icon.png"), ("GET", "/apple-touch-icon-precomposed.png"):
            return (200, "image/png", icon)   // no key: it is only Point's icon
        case ("GET", "/fonts/Newsreader.ttf"), ("GET", "/fonts/HankenGrotesk.ttf"):
            // No key: the page's two typefaces (OFL), the same files the Mac window uses.
            let name = String(r.path.dropFirst("/fonts/".count))
            guard let url = Bundle.main.resourceURL?.appendingPathComponent("Fonts/" + name),
                  let data = try? Data(contentsOf: url) else { return json(404, ["error": "not found"]) }
            return (200, "font/ttf", data)
        default: break
        }
        guard r.path.hasPrefix("/api/") else { return json(404, ["error": "not found"]) }
        guard (r.headers["x-point-key"] ?? r.query["k"]) == token else { return json(401, ["error": "wrong key"]) }
        // Earlier chats are read from their files here, off the main thread.
        if r.method == "GET", r.path == "/api/chats" {
            let f = DateFormatter(); f.dateFormat = "EEE d MMM, HH:mm"
            return json(200, ["chats": ChatHistory.all(limit: 30).map {
                ["id": $0.id, "title": $0.title, "when": f.string(from: $0.when), "last": String(AskController.plain($0.last).prefix(140))] }])
        }
        if r.method == "POST", r.path == "/api/chat/reopen" {
            guard let body = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any], let id = body["id"] as? String,
                  let chat = ChatHistory.all().first(where: { $0.id == id }) else { return json(404, ["error": "That chat is gone"]) }
            return DispatchQueue.main.sync { AskController.shared.reopen(chat); return json(200, chatState()) }
        }
        // The journal is files in the Obsidian vault, read and appended to here, off the main thread.
        if r.path == "/api/journal/names", r.method == "GET" { return json(200, ["names": Journal.names()]) }
        if r.path == "/api/journal" {
            if r.method == "GET" { return json(200, Journal.state(r.query["date"])) }
            guard r.method == "POST", let body = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any] else {
                return json(400, ["error": "bad request"])
            }
            // "whole" and "was": a saved day edited on the phone, written back in place of the note.
            let result = (body["whole"] as? String).map { Journal.replace($0, dateString: body["date"] as? String, expected: body["was"] as? String ?? "") }
                ?? Journal.append(body["text"] as? String ?? "", dateString: body["date"] as? String)
            guard result.ok else { return json(500, ["error": result.said]) }
            var out = result.state; out["said"] = result.said
            return json(200, out)
        }
        // Projects, Captures and Meetings read files and run attic: off the main thread too.
        if let out = elsewhere(r) { return out }
        // The file is edited where the Mac edits it, on the main thread, one change at a time.
        return DispatchQueue.main.sync { api(r) }
    }

    // ─── Projects, Captures, Meetings ─────────────────────────────────────────

    private static func elsewhere(_ r: Request) -> (Int, String, Data)? {
        let body = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] ?? [:]
        switch (r.method, r.path) {
        case ("GET", "/api/projects"):
            // attic's board as it is, the same one the Mac's Projects tab draws.
            guard let bin = ProjectsModel.attic else {
                return json(200, ["problem": "Projects reads attic, which isn't on your Mac."])
            }
            guard let data = ProjectsModel.run(bin, ["work", "--json", "--hide", "point-ask"]),
                  (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                return json(200, ["problem": "attic didn't answer. Try again in a moment."])
            }
            return (200, "application/json; charset=utf-8", data)
        case ("POST", "/api/projects"):
            guard let bin = ProjectsModel.attic, let id = body["id"] as? String else { return json(400, ["error": "bad request"]) }
            if body["do"] as? String == "open" {
                // On the Mac: the chat comes up in the Claude app or its terminal, as a click there does.
                guard let data = ProjectsModel.run(bin, ["work", "--json", "--hide", "point-ask"]),
                      let board = try? JSONDecoder().decode(WorkBoard.self, from: data),
                      let item = board.projects.flatMap(\.items).first(where: { $0.id == id }) else {
                    return json(404, ["error": "That chat is gone"])
                }
                DispatchQueue.main.async { ProjectsModel.shared.open(item) }
                return json(200, ["said": "Opening it on your Mac"])
            }
            _ = ProjectsModel.run(bin, ["work", "seen", id])
            DispatchQueue.main.async { ProjectsModel.shared.refresh() }
            return json(200, ["said": "Marked as looked at"])
        case ("GET", "/api/captures"):
            let q = (r.query["q"] ?? "").trimmingCharacters(in: .whitespaces), kind = r.query["kind"] ?? ""
            let iso = ISO8601DateFormatter()
            let found = CaptureStore.readAll().filter { c in
                if kind == "shots", c.screenshot == nil { return false }
                if kind == "said", c.screenshot != nil { return false }
                return q.isEmpty || c.transcript.localizedCaseInsensitiveContains(q) || (c.app ?? "").localizedCaseInsensitiveContains(q)
            }
            return json(200, ["total": found.count, "captures": found.prefix(200).map { c -> [String: Any] in
                ["id": c.id, "when": iso.string(from: c.date), "kind": c.kind, "text": c.transcript,
                 "app": c.app ?? NSNull(), "shot": c.screenshot != nil, "corrected": c.corrected]
            }])
        case ("GET", "/api/capture/shot"):
            guard let id = Int(r.query["id"] ?? ""),
                  let url = CaptureStore.readAll().first(where: { $0.id == id })?.screenshot,
                  let data = try? Data(contentsOf: url) else { return json(404, ["error": "not found"]) }
            // ?w=<px>: a small JPEG for list rows, so the list doesn't pull every full screenshot.
            if let w = Int(r.query["w"] ?? ""), w > 0, w <= 800,
               let t = CaptureThumb.make(url, maxPixel: w), let tiff = t.tiffRepresentation,
               let jpg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) {
                return (200, "image/jpeg", jpg)
            }
            return (200, url.pathExtension.lowercased() == "jpg" ? "image/jpeg" : "image/png", data)
        case ("GET", "/api/meetings"):
            let ids = ((try? FileManager.default.contentsOfDirectory(atPath: MeetingsModel.folder.path)) ?? []).filter { !$0.hasPrefix(".") }
            let iso = ISO8601DateFormatter()
            let list = ids.compactMap(MeetingsModel.read).sorted { $0.started > $1.started }
            return json(200, ["meetings": list.prefix(100).map { m -> [String: Any] in
                ["id": m.id, "title": m.title, "started": iso.string(from: m.started), "minutes": m.minutes,
                 "stage": m.stage.rawValue, "todos": m.todos.filter { !$0.added }.count]
            }])
        case ("GET", "/api/meeting"):
            guard let id = r.query["id"], !id.contains("/"), let m = MeetingsModel.read(id) else { return json(404, ["error": "That meeting is gone"]) }
            return json(200, meeting(m))
        case ("POST", "/api/meeting"):
            // The promises picked on the phone go onto Today, as "Add to Today" does on the Mac.
            guard let id = body["id"] as? String, !id.contains("/"), let picked = body["todos"] as? [String] else { return json(400, ["error": "bad request"]) }
            return DispatchQueue.main.sync {
                guard var m = MeetingsModel.read(id) else { return json(404, ["error": "That meeting is gone"]) }
                let new = m.todos.filter { picked.contains($0.id) && !$0.added }
                guard !new.isEmpty else { return json(200, meeting(m)) }
                _ = Judge.carryOut(Judge.Verdict(kind: .add, items: new.map(\.text), why: "phone"))
                for i in m.todos.indices where picked.contains(m.todos[i].id) { m.todos[i].tick = true; m.todos[i].added = true }
                MeetingsModel.write(m)
                MeetingsModel.shared.reload()
                var out = meeting(m); out["said"] = "Added \(new.count) to Today"
                return json(200, out)
            }
        default:
            return nil
        }
    }

    /// The clean transcript as written, else its lines (or the live ones) as "Me:" and "Them:".
    private static func transcript(_ id: String) -> String {
        let written = MeetingsModel.text(id, "transcript.md")
        if !written.isEmpty { return written }
        let clean = MeetingsModel.lines(id, "transcript.json")
        return (clean.isEmpty ? MeetingsModel.lines(id, "live.json") : clean)
            .map { "**\($0.who == .me ? "Me" : "Them"):** \($0.text)" }.joined(separator: "\n\n")
    }

    /// One meeting for the phone: its notes, the promises in it, what was typed, the transcript.
    private static func meeting(_ m: Meeting) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        return ["id": m.id, "title": m.title, "started": iso.string(from: m.started), "minutes": m.minutes,
                "stage": m.stage.rawValue, "problem": m.problem ?? NSNull(),
                "notes": MeetingsModel.text(m.id, "notes.md"), "typed": MeetingsModel.text(m.id, "typed.md"),
                "transcript": String(transcript(m.id).prefix(200_000)),
                "todos": m.todos.map { ["id": $0.id, "text": $0.text, "added": $0.added] as [String: Any] }]
    }

    /// The home-screen icon: the menu bar's pointing hand, white on the page's own blue. A full
    /// square, since the phone rounds the corners itself and would show see-through ones as black.
    private static let icon: Data = {
        let side = 180
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return Data() }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let square = NSRect(x: 0, y: 0, width: side, height: side)
        NSGradient(starting: NSColor(srgbRed: 0.09, green: 0.13, blue: 0.23, alpha: 1),
                   ending: NSColor(srgbRed: 0.15, green: 0.24, blue: 0.42, alpha: 1))?.draw(in: square, angle: 90)
        let look = NSImage.SymbolConfiguration(pointSize: 100, weight: .regular).applying(.init(paletteColors: [.white]))
        if let hand = NSImage(systemSymbolName: "hand.point.up.left.fill", accessibilityDescription: nil)?.withSymbolConfiguration(look) {
            let fit = CGFloat(side) * 0.58 / max(hand.size.width, hand.size.height)
            let w = hand.size.width * fit, h = hand.size.height * fit
            hand.draw(in: NSRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h))
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }()

    // ─── The list ──────────────────────────────────────────────────────────────

    private static func api(_ r: Request) -> (Int, String, Data) {
        if r.method == "GET", r.path == "/api/list" {
            guard let text = ListPlan.readForEdit() else { return json(500, ["error": "Couldn’t read the list"]) }
            return json(200, payload(text))
        }
        if r.method == "GET", r.path == "/api/chat" { return json(200, chatState()) }
        if r.method == "GET", r.path == "/api/gita" { return gitaToday() }
        if r.method == "GET", r.path == "/api/week" { return json(200, week()) }
        guard r.method == "POST", let body = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any] else {
            return json(400, ["error": "bad request"])
        }
        switch r.path {
        case "/api/ask":
            // The same conversation as the Mac's Chat: asked here, it shows there too.
            let text = (body["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return json(400, ["error": "empty"]) }
            guard Ask.available else { return json(400, ["error": "Ask Point is off on your Mac"]) }
            if let c = (body["chapter"] as? NSNumber)?.intValue, (1...18).contains(c) {
                UserDefaults.standard.set(c, forKey: Gita.chapterKey)
                UserDefaults.standard.set((body["verse"] as? NSNumber)?.intValue ?? 0, forKey: Gita.verseKey)
                Gita.phoneAskUntil = Date().addingTimeInterval(120)
            }
            if body["new"] as? Bool == true { AskController.shared.endConversation() }
            AskController.shared.ask(text, about: nil, typed: true)
            return json(200, chatState())
        case "/api/chat/new":
            AskController.shared.endConversation()
            return json(200, chatState())
        case "/api/gita" where ["go", "step", "today"].contains(body["do"] as? String ?? ""):
            // Moving to another verse, on the Mac too: a chapter and verse, a step, or the day's verse.
            switch body["do"] as? String {
            case "step": Gita.step((body["by"] as? NSNumber)?.intValue ?? 1)
            case "today": if let (c, v) = Gita.today() { Gita.go(c.n, v.n) }
            default:
                guard let c = (body["chapter"] as? NSNumber)?.intValue else { return json(400, ["error": "no such verse"]) }
                if let v = (body["verse"] as? NSNumber)?.intValue { Gita.go(c, v) } else { Gita.open(chapter: c) }
            }
            return gitaToday()
        case "/api/gita":
            guard let c = (body["chapter"] as? NSNumber)?.intValue, let v = (body["verse"] as? NSNumber)?.intValue,
                  let ch = Gita.chapter(c), let verse = ch.verses.first(where: { $0.n == v }) else { return json(400, ["error": "no such verse"]) }
            switch body["do"] as? String ?? "" {
            case "commentary":
                // Written in the background; the page asks for the chapter again until it is there.
                Gita.writeCommentary(ch, verse) { _ in }
            case "note":
                Gita.setNote("\(c).\(v)", body["text"] as? String ?? "")
            default: return json(400, ["error": "bad request"])
            }
            return gitaToday()
        case "/api/coach":
            // Today's coach buttons: Break down adds the steps under today; Drop crosses it off.
            let task = body["task"] as? String ?? ""
            guard !task.isEmpty else { return json(400, ["error": "bad request"]) }
            switch body["do"] as? String ?? "" {
            case "breakdown": HubActions.breakDown(task)
            case "drop": HubActions.drop(task)
            default: return json(400, ["error": "bad request"])
            }
            return listReply(nil)
        case "/api/week":
            // A thing not sorted yet, put under a mission, Maintenance or Misc from now on.
            guard let app = body["app"] as? String, let label = body["label"] as? String else { return json(400, ["error": "bad request"]) }
            HubActions.assign(HubData.Thing(app: app, title: body["title"] as? String ?? "", seconds: 0), to: label)
            return json(200, week())
        case "/api/print":
            guard let page = ListPrint.pdf() else { return json(500, ["error": "Couldn’t read the list"]) }
            let result = ListPrint.send(page)
            return result.ok ? json(200, ["said": result.said]) : json(500, ["error": result.said])
        case "/api/timer":
            // The same moves as Today's Now card. A session started here is not watched: you are
            // away from the Mac, so which app is in front there says nothing about the task.
            let c = Countdown.shared, focus = FocusSession.shared
            let minutes = (body["minutes"] as? NSNumber)?.intValue ?? 25
            switch body["do"] as? String ?? "" {
            case "start":
                guard (1...1440).contains(minutes) else { return json(400, ["error": "bad length"]) }
                let task = (body["task"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                if task.isEmpty { c.start(minutes: minutes) }
                else { HubActions.start(task, minutes: minutes); focus.stopWatching() }
            case "stopwatch": c.startStopwatch()
            case "more":
                if focus.asking != nil, !c.running { focus.answer("more_time"); focus.stopWatching() }
                else { HubActions.addTime() }
            case "done":
                focus.done()
                StickyNoteController.shared.listChanged()
            case "stop":
                if focus.asking != nil, !c.running { focus.answer("stopped") } else { c.cancel() }
            default: return json(400, ["error": "bad request"])
            }
            HubModel.shared.refresh()
            return listReply(nil)
        case "/api/add":
            let text = (body["text"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return json(400, ["error": "empty"]) }
            let said = Judge.carryOut(Judge.Verdict(kind: .add, items: [text], why: "phone"))
            return listReply(said)
        case "/api/tick", "/api/edit", "/api/delete":
            // Each change names the line by number and by its words, so a list that moved on
            // since the phone read it is not changed in the wrong place.
            guard let n = body["line"] as? Int, let was = body["was"] as? String else { return json(400, ["error": "bad request"]) }
            guard let text = ListPlan.readForEdit() else { return json(500, ["error": "Couldn’t read the list"]) }
            var lines = text.components(separatedBy: "\n")
            guard lines.indices.contains(n), lines[n] == was else { return json(409, ["error": "The list changed on the Mac. Showing it again."]) }
            let indent = String(was.prefix { $0 == " " })
            let line = was.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("- ["), line.count >= 6 else { return json(400, ["error": "not an item"]) }
            let words = String(line.dropFirst(6))
            switch r.path {
            case "/api/tick":
                lines[n] = indent + (line.hasPrefix("- [ ] ") ? "- [x] " : "- [ ] ") + words
            case "/api/edit":
                let new = (body["text"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                guard !new.isEmpty else { return json(400, ["error": "empty"]) }
                lines[n] = indent + String(line.prefix(6)) + new
            default:
                lines.remove(at: n)
            }
            do { try lines.joined(separator: "\n").write(to: LIST_FILE, atomically: true, encoding: .utf8) }
            catch { return json(500, ["error": "Couldn’t save the list"]) }
            StickyNoteController.shared.listChanged()
            return listReply(nil)
        default:
            return json(404, ["error": "not found"])
        }
    }

    /// What the page draws: the file's lines, today's heading, and, with missions written, each
    /// item's label by line number and the missions with their colours.
    private static func payload(_ text: String) -> [String: Any] {
        var out: [String: Any] = ["lines": text.components(separatedBy: "\n"), "today": ListPlan.heading(for: Date()),
                                  "presets": Countdown.presets, "gita": Gita.on, "chat": Ask.available, "journal": Journal.on,
                                  "tabs": tabs(), "meetings": MeetingsModel.shared.recording || MeetingsModel.any,
                                  "recording": MeetingsModel.shared.recording]
        let missions = Missions.all()
        let names = Missions.labelNames(missions)
        // A task with the mission it sits under and that mission's colour, for the Now card.
        let card = { (task: String) -> [String: Any] in
            var o: [String: Any] = ["task": task]
            guard !missions.isEmpty, !task.isEmpty, let label = Missions.label(for: task, names: names) else { return o }
            o["mission"] = label
            if let c = Missions.color(for: label, missions: missions) { o["color"] = LookSettings.hex(c) }
            return o
        }
        // Times go as seconds left or gone, not clock times: the phone's clock may not match the Mac's.
        let c = Countdown.shared, focus = FocusSession.shared
        if c.running {
            var now = card(focus.active ? (focus.current?.task ?? "") : "")
            if !focus.active, let label = c.label { now["task"] = label }
            now["focusing"] = focus.active
            if c.isStopwatch { now["gone"] = Int(c.elapsed) } else { now["left"] = Int(c.remaining.rounded(.up)) }
            out["now"] = now
        } else if let asking = focus.asking {
            out["asking"] = card(asking.task ?? "")
        }
        let open = Missions.items(in: text).filter(\.open)
        let today = ListPlan.heading(for: Date())
        if let next = (missions.isEmpty ? nil : Missions.nextUp(in: text, missions: missions, today: today).first)
            ?? open.first(where: { $0.section == today }) ?? open.first {
            out["next"] = card(next.text)
        }
        // The to-do coach, as on the Mac's Today: how long Next has sat and its smallest first
        // move, and the other to-do that has sat longest.
        let ages = Coach.ages(of: open)
        let age = { (t: String) in ages[Missions.key(t)] ?? 0 }
        let advise = { (o: inout [String: Any], task: String) in
            let a = Coach.advice(for: task)
            o["days"] = age(task); o["first"] = a?.first ?? NSNull(); o["steps"] = a?.steps.count ?? 0; o["why"] = a?.note ?? NSNull()
        }
        var want: [String] = []
        if var n = out["next"] as? [String: Any], let task = n["task"] as? String { advise(&n, task); out["next"] = n; want.append(task) }
        let nextKey = want.first.map(Missions.key)
        if let oldest = open.filter({ Missions.key($0.text) != nextKey && age($0.text) >= Coach.staleDays }).max(by: { age($0.text) < age($1.text) }) {
            var s = card(oldest.text); advise(&s, oldest.text); out["stale"] = s; want.append(oldest.text)
        }
        if !want.isEmpty { Coach.catchUp(want) }
        guard !missions.isEmpty else { return out }
        var labels: [String: String] = [:]
        for item in Missions.items(in: text) {
            if let label = Missions.label(for: item.text, names: names) { labels[String(item.line)] = label }
        }
        out["labels"] = labels
        out["missions"] = names.map { name -> [String: String] in
            var m = ["name": name]
            if let c = Missions.color(for: name, missions: missions) { m["color"] = LookSettings.hex(c) }
            return m
        }
        return out
    }

    // ─── Chat and Geeta ────────────────────────────────────────────────────────

    /// The open conversation, as the Mac's Chat shows it.
    private static func chatState() -> [String: Any] {
        let s = AskController.shared.session
        return ["on": Ask.available, "history": ChatHistory.on, "busy": s?.busy ?? false,
                "turns": (s?.turns ?? []).map { t -> [String: Any] in
                    ["q": t.question, "a": Ask.directives(t.answer).0, "done": t.done, "failed": t.failed ?? NSNull(), "status": t.status] }]
    }

    /// The tabs in the Mac's order (dragged there), as the phone's names. Week sits under Today
    /// and Meetings under Journal, in a second row, as on the Mac.
    private static func tabs() -> [String] {
        StickyNoteController.jumpOrder.compactMap { t -> String? in
            switch t.tab {
            case .list: return "today"
            case .chat: return Ask.available ? "chat" : nil
            case .journal: return "journal"
            case .meetings: return "meetings"
            case .projects: return "projects"
            case .captures: return "captures"
            case .gita: return "gita"
            default: return nil
            }
        }
    }

    /// The Week view's numbers: time by mission since Monday, the reps, the lessons, and what
    /// isn't sorted yet. Read as the Mac last added them up; a fresh count is asked for here.
    private static func week() -> [String: Any] {
        let m = HubModel.shared
        let fresh = m.loads > 0
        m.refresh()
        let d = m.data
        let hex = { (i: Int) in LookSettings.hex(Missions.color(at: i)) }
        var rows: [[String: Any]] = d.missions.map { ["name": $0.name, "seconds": $0.week, "color": hex($0.index)] }
        rows.append(["name": Missions.maintenance, "seconds": d.maintenanceWeek, "quiet": true])
        rows.append(["name": Missions.misc, "seconds": d.otherWeek, "quiet": true, "faint": true])
        return ["fresh": fresh, "missionsOn": d.missionsOn, "timeOn": d.timeOn, "total": d.totalWeek, "rows": rows,
                "ships": d.ships, "asks": d.asks, "claims": d.claims,
                "lessons": d.lessons.map { ["day": $0.day, "text": $0.text] },
                "unassigned": d.unassigned.map { ["app": $0.app, "title": $0.title, "name": $0.name, "seconds": $0.seconds] as [String: Any] },
                "labels": d.labels]
    }

    /// The verse open now, as the Mac's Geeta tab shows it, with its commentary and their note.
    private static func gitaToday() -> (Int, String, Data) {
        guard Gita.on, let (ch, v) = Gita.current() else { return json(404, ["error": "The Geeta tab is off on your Mac"]) }
        let key = "\(ch.n).\(v.n)"
        if Ask.available { Gita.writeCommentary(ch, v) { _ in } }   // one request at most; cached after
        return json(200, ["chapter": ch.n, "english": ch.english, "name": ch.name,
                          "verse": ["n": v.n, "sa": v.sa, "tr": v.tr, "en": Gita.english(v)] as [String: Any],
                          "commentary": Gita.readCommentary()[key] ?? NSNull(), "note": Gita.notes()[key] ?? NSNull(),
                          "ask": Ask.available, "index": (ch.verses.firstIndex(of: v) ?? 0) + 1, "count": ch.verses.count,
                          "chapters": Gita.chapters.map { ["n": $0.n, "english": $0.english] as [String: Any] }])
    }

    /// After a change: the list as it is now, so the page redraws from the file.
    private static func listReply(_ said: String?) -> (Int, String, Data) {
        let text = ListPlan.readForEdit() ?? ""
        var out = payload(text)
        if let said { out["said"] = said }
        return json(200, out)
    }

    /// For the control socket.
    static func status() -> [String: Any] {
        ["ok": true, "enabled": enabled, "running": running, "tailscale_ip": tailscaleIP ?? NSNull(), "port": Int(port)]
    }
}
