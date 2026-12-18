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
        // The file is edited where the Mac edits it, on the main thread, one change at a time.
        return DispatchQueue.main.sync { api(r) }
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
        if r.method == "GET", r.path == "/api/gita" { return gita(Int(r.query["c"] ?? "") ?? Gita.chapterNow) }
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
        case "/api/gita" where body["do"] as? String == "place" || body["do"] as? String == "pick":
            // Where they are on the phone, so the Mac opens there too. Nothing to redraw.
            guard let c = (body["chapter"] as? NSNumber)?.intValue, let v = (body["verse"] as? NSNumber)?.intValue,
                  let ch = Gita.chapter(c), v == 0 || ch.verses.contains(where: { $0.n == v }) else { return json(400, ["error": "no such verse"]) }
            Gita.open(chapter: c)
            if body["do"] as? String == "place" { Gita.setPlace(max(v, 1)) }
            else { UserDefaults.standard.set(v, forKey: Gita.verseKey) }
            return json(200, ["ok": true])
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
            return gita(c)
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
                                  "presets": Countdown.presets, "gita": Gita.on, "chat": Ask.available, "journal": Journal.on]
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

    /// One chapter with the reader's notes and the commentary written so far.
    private static func gita(_ n: Int) -> (Int, String, Data) {
        guard Gita.on, let ch = Gita.chapter(n) else { return json(404, ["error": "The Geeta tab is off on your Mac"]) }
        Gita.open(chapter: n)   // the Mac opens where the phone left off
        let mine = { (all: [String: String]) in all.filter { $0.key.hasPrefix("\(n).") } }
        return json(200, ["chapter": n, "name": ch.name, "english": ch.english, "sanskrit": ch.sanskrit,
                          "chapters": Gita.chapters.map { ["n": $0.n, "name": $0.name, "english": $0.english] as [String: Any] },
                          "verses": ch.verses.map { ["n": $0.n, "sa": $0.sa, "tr": $0.tr, "en": $0.en] as [String: Any] },
                          "notes": mine(Gita.notes()), "commentary": mine(Gita.readCommentary()),
                          "place": Gita.placeNow, "picked": Gita.verseNow ?? 0, "theme": GitaLook.theme.rawValue])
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

// ─── The page ─────────────────────────────────────────────────────────────────

enum PhonePage {
    static let html = #"""
    <!DOCTYPE html>
    <html lang="en"><head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
    <meta name="apple-mobile-web-app-title" content="Point">
    <meta name="theme-color" content="#0e2a47" media="(prefers-color-scheme: dark)">
    <meta name="theme-color" content="#f7fafc" media="(prefers-color-scheme: light)">
    <title>Point</title>
    <link rel="apple-touch-icon" href="apple-touch-icon.png">
    <link rel="icon" href="apple-touch-icon.png">
    <style>
    /* Ice tangerine, as the Mac window: night when the phone is dark, day when it is light.
       --accent is the tangerine spark; --primary fills buttons and checked boxes. */
    @font-face { font-family: "Hanken Grotesk"; src: url(fonts/HankenGrotesk.ttf) format("truetype"); font-weight: 100 900; font-display: swap; }
    @font-face { font-family: "Newsreader"; src: url(fonts/Newsreader.ttf) format("truetype"); font-weight: 200 800; font-display: swap; }
    :root { color-scheme: dark; --ground: #0e2a47; --ink: #f2f8fd; --soft: #97b0c9; --faint: rgba(242,248,253,.3); --fill: #153556; --line: #22456a;
      --lift: #22456a; --primary: #bfe3fa; --on-primary: #0e2a47; --accent: #ff8a3d; --spark-wash: rgba(255,138,61,.18);
      --bar: rgba(14,42,71,.92); --code: rgba(0,0,0,.25); --sans: "Hanken Grotesk", -apple-system, system-ui, sans-serif;
      --title: "Newsreader", "Iowan Old Style", Georgia, serif; }
    @media (prefers-color-scheme: light) {
      :root { color-scheme: light; --ground: #f7fafc; --ink: #0e2a47; --soft: #5a7591; --faint: rgba(14,42,71,.3); --fill: #eaf4fb; --line: #d6e6f2;
        --lift: #d6e6f2; --primary: #0e2a47; --on-primary: #fff; --bar: rgba(247,250,252,.92); --code: rgba(14,42,71,.06); }
    }
    * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
    html, body { margin: 0; background: var(--ground); color: var(--ink);
      font: 17px/1.45 var(--sans); }
    main { padding: calc(env(safe-area-inset-top) + 16px) 20px calc(env(safe-area-inset-bottom) + 96px); max-width: 640px; margin: 0 auto; }
    header { display: flex; align-items: baseline; justify-content: space-between; margin-bottom: 8px; }
    h1 { font-family: var(--title); font-size: 28px; font-weight: 300; line-height: 1.2; margin: 0; }
    .toggle { background: var(--fill); color: var(--soft); border: 0; border-radius: 6px; padding: 4px 16px; min-height: 44px; font: inherit; font-size: 14px; font-weight: 500; }
    .dot { display: inline-block; width: 10px; height: 10px; border-radius: 50%; border: 2px solid var(--soft); margin-right: 8px; }
    h2 { font-size: 12px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: var(--soft); margin: 24px 0 8px; }
    ul { list-style: none; margin: 0; padding: 0; }
    li { display: flex; align-items: flex-start; gap: 12px; padding: 8px 0; min-height: 44px; border-bottom: 1px solid var(--line); }
    .box { flex: none; width: 24px; height: 24px; margin-top: 1px; border-radius: 50%; border: 2px solid var(--soft); background: none; padding: 0; }
    li.done .box { background: var(--primary); border-color: transparent; }
    li.done .box::after { content: "✓"; color: var(--on-primary); font-size: 14px; font-weight: 600; display: block; line-height: 20px; }
    li.dropped .box { border-style: dashed; border-color: var(--faint); }
    .text { flex: 1; min-width: 0; word-wrap: break-word; padding-top: 1px; }
    li.done .text, li.dropped .text { color: var(--faint); text-decoration: line-through; }
    .text input { width: 100%; font: inherit; color: var(--ink); background: var(--fill); border: 0; border-radius: 6px; padding: 4px 8px; outline: none; }
    .empty { color: var(--soft); margin-top: 32px; }
    .go { flex: none; width: 44px; height: 44px; margin: -8px 0; border-radius: 50%; border: 0; background: var(--fill); color: var(--soft); font-size: 12px; padding: 0 0 0 2px; }
    #now { background: var(--fill); border-radius: 8px; padding: 16px; margin: 12px 0 4px; }
    #now .kind { font-size: 12px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: var(--soft); }
    #now .task { font-family: var(--title); font-size: 20px; font-weight: 300; line-height: 1.2; margin-top: 8px; word-wrap: break-word; }
    #now .mission { font-size: 14px; color: var(--soft); margin-top: 4px; }
    #now .clock { font-family: var(--title); font-size: 44px; font-weight: 300; font-variant-numeric: tabular-nums; line-height: 1.15; margin-top: 8px; }
    #now .row { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px; align-items: center; }
    #now .row span { font-size: 14px; color: var(--soft); margin-right: 4px; }
    .pill { background: var(--lift); color: var(--ink); border: 0; border-radius: 6px; padding: 8px 16px; min-height: 44px; font: inherit; font-size: 17px; font-weight: 500; }
    .pill.strong { background: var(--primary); color: var(--on-primary); }
    .pill.small { padding: 8px 12px; font-size: 14px; }
    #tabs { display: flex; gap: 4px; margin-bottom: 16px; }
    #tabs button { flex: 1; min-height: 44px; background: none; color: var(--soft); border: 0; border-radius: 6px; padding: 8px 0; font: inherit; font-size: 17px; font-weight: 500; }
    #tabs button.on { background: var(--fill); color: var(--ink); font-weight: 600; }
    .bar { display: flex; gap: 8px; align-items: center; margin-bottom: 12px; }
    .bar select { flex: 1; min-width: 0; font: inherit; font-weight: 500; color: var(--ink); background: var(--fill); border: 0; border-radius: 6px; padding: 8px 12px; min-height: 44px; -webkit-appearance: none; appearance: none; }
    .sub { color: var(--soft); font-size: 14px; margin-bottom: 8px; }
    .verse { padding: 12px 0; border-bottom: 1px solid var(--line); }
    .verse .n { font-size: 12px; font-weight: 600; color: var(--accent); margin-right: 8px; }
    .verse .n.noted::after { content: " ✎"; }
    .verse .sa { white-space: pre-line; font-size: 20px; margin: 12px 0 8px; }
    .verse .tr { white-space: pre-line; font-style: italic; color: var(--soft); font-size: 17px; margin-bottom: 12px; }
    .verse .com { background: var(--fill); border-radius: 8px; padding: 12px; margin: 12px 0; font-size: 17px; white-space: pre-wrap; }
    .verse textarea { width: 100%; min-height: 84px; font: inherit; color: var(--ink); background: var(--fill); border: 0; border-radius: 6px; padding: 12px; outline: none; margin-top: 8px; resize: vertical; }
    .q { background: var(--fill); border-radius: 8px 8px 6px 8px; padding: 8px 12px; margin: 24px 0 16px auto; width: fit-content; max-width: 88%; word-wrap: break-word; }
    .a { white-space: pre-wrap; word-wrap: break-word; }
    .a a { color: var(--accent); }
    .a code { background: var(--fill); border-radius: 4px; padding: 0 4px; font-size: 14px; }
    .working { color: var(--soft); font-size: 17px; }
    .chatrow { padding: 12px 0; border-bottom: 1px solid var(--line); }
    .chatrow b { font-weight: 500; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
    .chatrow span { color: var(--soft); font-size: 14px; }
    form.add { position: fixed; left: 0; right: 0; bottom: 0; padding: 12px 16px calc(env(safe-area-inset-bottom) + 12px);
      background: var(--bar); -webkit-backdrop-filter: blur(16px); backdrop-filter: blur(16px); }
    form.add input { width: 100%; max-width: 640px; display: block; margin: 0 auto; font: inherit; color: var(--ink); background: var(--fill);
      border: 0; border-radius: 6px; padding: 12px 16px; min-height: 44px; outline: none; }
    form.add input::placeholder { color: var(--soft); }
    #note { position: fixed; left: 50%; transform: translateX(-50%); bottom: calc(env(safe-area-inset-bottom) + 74px); background: rgba(0,0,0,.75);
      color: #fff; padding: 8px 16px; border-radius: 6px; font-size: 14px; opacity: 0; transition: opacity .2s; pointer-events: none; white-space: nowrap; }
    #note.on { opacity: 1; }
    /* A tap shows at once; the 24px tick circle answers to a 44px area. */
    button { transition: opacity .1s, transform .1s; }
    button:active { opacity: .6; transform: scale(.97); }
    button:disabled { opacity: .5; }
    .box { position: relative; }
    .box::before { content: ""; position: absolute; inset: -12px; }
    :focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
    /* The Geeta reads like a page: the Mac's theme (Paper, Sepia, Night), a serif, room between lines. */
    body.g-paper { --ink: #2B2A26; --soft: #6E675C; --faint: rgba(43,42,38,.35); --fill: rgba(43,42,38,.06); --accent: #9A6B3A; --page: #FBF7EE; }
    body.g-sepia { --ink: #5B4636; --soft: #86705A; --faint: rgba(91,70,54,.35); --fill: rgba(91,70,54,.07); --accent: #96643A; --page: #F4ECD8; }
    body.g-night { --ink: #CFCAC0; --soft: #9A958B; --faint: rgba(207,202,192,.35); --fill: rgba(207,202,192,.07); --accent: #C2A06A; --page: #121212; }
    html:has(body[class^="g-"]), body[class^="g-"] { background: var(--page); }
    body[class^="g-"] .pill { background: var(--fill); color: var(--ink); }
    body[class^="g-"] form.add { background: color-mix(in srgb, var(--page) 92%, transparent); }
    body[class^="g-"] form.add input::placeholder { color: var(--soft); }
    body[class^="g-"] #vGita { font-family: "Iowan Old Style", Georgia, "Times New Roman", serif; line-height: 1.6; }
    body[class^="g-"] #vGita .verse { border-bottom-color: var(--fill); padding: 14px 0; }
    body[class^="g-"] #vGita .verse .n { font-weight: 600; font-variant: small-caps; letter-spacing: .03em; }
    body[class^="g-"] #vGita .verse .com { line-height: 1.6; }
    body[class^="g-"] #vGita .bar select { font-family: inherit; }
    /* Journal: an Obsidian-like editor that saves into the vault's daily note. */
    /* Journal, laid out like Apple Notes: text straight on the page, a slim row on top, the
       formatting strip only while typing, sitting on the keyboard. */
    html[data-tab="journal"] main { padding-bottom: calc(env(safe-area-inset-bottom) + 12px); }
    html[data-tab="journal"] #tabs { margin-bottom: 2px; }
    html[data-tab="journal"] #tabs button { min-height: 36px; padding: 4px 0; }
    .jhead { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-height: 40px; }
    #jInfo { color: var(--soft); font-size: 14px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .jbtns { display: flex; align-items: center; flex: none; margin-right: -8px; }
    .jbtns button { height: 40px; min-width: 40px; padding: 0 8px; border: 0; background: none; color: var(--accent);
      font: inherit; font-size: 16px; font-weight: 600; display: inline-flex; align-items: center; justify-content: center; }
    .jbtns svg { width: 22px; height: 22px; }
    #jAa { font-size: 17px; letter-spacing: -.02em; opacity: .75; }
    #jAa.on { opacity: 1; }
    #jText { display: block; width: 100%; margin: 4px 0 0; padding: 0; font: inherit; font-size: 17px; line-height: 1.5; color: var(--ink);
      background: none; border: 0; border-radius: 0; outline: none; resize: none; overflow: hidden; caret-color: var(--accent); }
    #jText::placeholder { color: var(--soft); }
    #jText[hidden], #jSuggest[hidden], #jDock[hidden], #jSheet[hidden], .jtools[hidden] { display: none; }
    #jPreview { margin-top: 4px; }
    #jDock { position: fixed; left: 0; right: 0; top: 0; z-index: 20; padding-bottom: 6px; background: var(--bar);
      -webkit-backdrop-filter: blur(16px); backdrop-filter: blur(16px); border-top: 1px solid var(--line); }
    .jtools { display: flex; align-items: center; overflow-x: auto; -webkit-overflow-scrolling: touch; scrollbar-width: none; margin: 0 -16px; padding: 0 8px; height: 44px;
      border-bottom: 1px solid var(--line); }
    .jtools::-webkit-scrollbar { display: none; }
    .jtools button { flex: none; min-width: 40px; height: 40px; padding: 0 8px; border: 0; background: none; color: var(--ink);
      font: inherit; font-size: 17px; font-weight: 600; }
    .jtools button.wide { font-size: 14px; }
    .jtools .sep { flex: none; width: 1px; height: 20px; background: var(--faint); margin: 0 4px; }
    #jSuggest { display: flex; gap: 8px; overflow-x: auto; scrollbar-width: none; padding: 8px 12px 0; }
    #jSuggest::-webkit-scrollbar { display: none; }
    #jSuggest button { flex: none; min-height: 36px; max-width: 70vw; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; border: 0;
      border-radius: 6px; padding: 0 12px; background: var(--spark-wash); color: var(--accent); font: inherit; font-size: 14px; font-weight: 500; }
    #jSheet { position: fixed; inset: 0; z-index: 30; background: var(--ground); overflow-y: auto; -webkit-overflow-scrolling: touch;
      padding: calc(env(safe-area-inset-top) + 8px) 20px calc(env(safe-area-inset-bottom) + 24px); }
    #jSheet .in { max-width: 640px; margin: 0 auto; }
    .jday { display: flex; align-items: center; gap: 4px; min-height: 44px; }
    .jday b { flex: 1; font-size: 17px; text-align: center; }
    .jday button { height: 44px; min-width: 40px; border: 0; background: none; color: var(--accent); font: inherit; font-size: 22px; font-weight: 600; padding: 0 8px; }
    .jday button:disabled { color: var(--faint); }
    .jday .close { font-size: 16px; }
    #jFile { display: block; text-align: center; color: var(--soft); font-size: 12px; margin-bottom: 4px; }
    .md { line-height: 1.5; word-wrap: break-word; }
    .md h1, .md h2, .md h3, .md h4, .md h5, .md h6 { font-weight: 600; line-height: 1.2; margin: 24px 0 8px; letter-spacing: 0; text-transform: none; color: var(--ink); }
    .md h1 { font-family: var(--title); font-weight: 300; font-size: 28px; } .md h2 { font-size: 20px; } .md h3, .md h4, .md h5, .md h6 { font-size: 17px; }
    .md p { margin: 8px 0; }
    .md ul, .md ol { margin: 8px 0; padding-left: 24px; }
    .md ul { list-style: disc; } .md ol { list-style: decimal; }
    .md li { display: list-item; padding: 4px 0; border: 0; min-height: 0; }
    .md li.task { list-style: none; margin-left: -24px; }
    .md li.task.done { color: var(--soft); text-decoration: line-through; }
    .md blockquote { margin: 8px 0; padding: 4px 12px; border-left: 3px solid var(--accent); color: var(--soft); }
    .md code { background: var(--fill); border-radius: 4px; padding: 0 4px; font: 14px ui-monospace, Menlo, monospace; }
    .md pre { background: var(--code); border-radius: 8px; padding: 12px; overflow-x: auto; }
    .md pre code { background: none; padding: 0; }
    .md mark { background: rgba(255,138,61,.35); color: inherit; border-radius: 4px; padding: 0 4px; }
    .md a { color: var(--accent); }
    .md .wl, .md .tag { color: var(--accent); background: var(--spark-wash); border-radius: 4px; padding: 0 8px; }
    .md hr { border: 0; border-top: 1px solid var(--line); margin: 16px 0; }
    @media (prefers-reduced-motion: reduce) { *, *::before, *::after { transition: none !important; animation: none !important; } }
    </style></head>
    <body>
    <main>
      <nav id="tabs" hidden><button data-tab="today">Today</button><button data-tab="journal">Journal</button><button data-tab="gita">Geeta</button><button data-tab="chat">Chat</button></nav>
      <section id="vToday">
      <header><h1>Today</h1><span class="buttons"><button class="toggle" id="group" hidden></button> <button class="toggle" id="showDone">Show done</button> <button class="toggle" id="print">Print</button></span></header>
      <div id="now" hidden></div>
      <div id="list"></div>
      </section>
      <section id="vJournal" hidden>
        <div class="jhead"><span id="jInfo"></span><span class="jbtns">
          <button id="jOpen" type="button" aria-label="Entries"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><rect x="3.5" y="5" width="17" height="15.5" rx="3"/><path d="M3.5 10h17M8 3v4M16 3v4"/></svg></button>
          <button id="jAa" type="button" aria-label="Formatting">Aa</button>
          <button id="jMode" type="button" aria-label="Preview"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/></svg></button>
          <button id="jSave" type="button">Save</button>
        </span></div>
        <div class="jtools" id="jTools" hidden></div>
        <textarea id="jText" placeholder="Write…" autocapitalize="sentences" spellcheck="true"></textarea>
        <div id="jPreview" class="md" hidden></div>
        <div id="jDock" hidden><div id="jSuggest" hidden></div></div>
        <div id="jSheet" hidden><div class="in">
          <div class="jday"><button id="jPrev" type="button" aria-label="Earlier day">‹</button><b id="jDay"></b><button id="jNext" type="button" aria-label="Later day">›</button><button id="jEdit" type="button">Edit</button><button class="close" id="jClose" type="button">Done</button></div>
          <small id="jFile"></small>
          <div id="jNote" class="md"></div>
        </div></div>
      </section>
      <section id="vGita" hidden></section>
      <section id="vChat" hidden></section>
    </main>
    <form class="add" id="add"><input id="addText" placeholder="Add to today" enterkeyhint="done" autocomplete="off"></form>
    <div id="note"></div>
    <script>
    const params = new URLSearchParams(location.search);
    if (params.get("k")) localStorage.setItem("pointKey", params.get("k"));
    const key = localStorage.getItem("pointKey") || "";
    let labels = {}, missions = [], byMission = localStorage.getItem("byMission") === "1";
    let now = null, next = null, asking = null, presets = [], endsAt = 0, beganAt = 0, rang = false, audio = null;
    let lines = [], today = "", showDone = localStorage.getItem("showDone") === "1", editing = null;

    let tab = localStorage.getItem("tab") || "today", gitaOn = false, chatOn = false, journalOn = false, loaded = false;
    let g = null, openVerse = 0, waiting = {}, chat = null, chats = null, chatTimer = 0, asked = null;
    const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };

    function drawTabs() {
      // Until the Mac has said which tabs are on, keep the one they were on (so a reload lands back there).
      if (loaded && (tab === "gita" && !gitaOn || tab === "chat" && !chatOn || tab === "journal" && !journalOn)) tab = "today";
      const nav = document.getElementById("tabs");
      nav.hidden = !gitaOn && !chatOn && !journalOn;
      document.getElementById("vJournal").hidden = tab !== "journal";
      document.getElementById("add").hidden = tab === "journal";
      document.documentElement.dataset.tab = tab;
      if (tab !== "journal") document.getElementById("jSheet").hidden = true;
      if (tab === "journal") requestAnimationFrame(jGrow);
      for (const b of nav.children) {
        b.hidden = b.dataset.tab === "gita" && !gitaOn || b.dataset.tab === "chat" && !chatOn || b.dataset.tab === "journal" && !journalOn;
        b.className = b.dataset.tab === tab ? "on" : "";
        b.onclick = () => setTab(b.dataset.tab);
      }
      document.getElementById("vToday").hidden = tab !== "today";
      document.getElementById("vGita").hidden = tab !== "gita";
      paintGita();
      document.getElementById("vChat").hidden = tab !== "chat";
      document.getElementById("addText").placeholder = tab === "today" ? "Add to today" : tab === "gita" ? "Ask about this chapter" : "Ask Point";
    }
    function setTab(t) {
      tab = t; localStorage.setItem("tab", t); drawTabs();
      if (t === "gita") loadGita(); else if (t === "chat") loadChat(true); else if (t === "journal") loadJournal(); else load();
      window.scrollTo(0, 0);
    }

    // ─── Geeta ───
    // Opens the chapter where they left off, here or on the Mac: the verse they picked open, and
    // the verse that was at the top of the page at the top again.
    let restoring = false, placeTimer = 0, placeSent = 0;
    async function loadGita(c) {
      const d = await call("/api/gita" + (c ? "?c=" + c : "")).catch(() => null);
      if (!d || !d.verses) return;
      openVerse = d.picked || 0; g = d; placeSent = d.place || 1;
      paintGita();
      drawGita();
      restoring = true;
      const at = document.getElementById("v" + placeSent);
      if (at && placeSent > 1) at.scrollIntoView({ block: "start" }); else window.scrollTo(0, 0);
      setTimeout(() => { restoring = false; }, 400);
    }
    function sendPlace() {
      if (tab !== "gita" || !g || restoring || document.hidden) return;
      let v = 1;
      for (const box of document.querySelectorAll("#vGita .verse")) {
        if (box.getBoundingClientRect().bottom > 8) { v = +box.id.slice(1); break; }
      }
      if (v === placeSent) return;
      placeSent = v;
      call("/api/gita", { do: "place", chapter: g.chapter, verse: v }).catch(() => {});
    }
    window.addEventListener("scroll", () => { clearTimeout(placeTimer); placeTimer = setTimeout(sendPlace, 700); }, { passive: true });
    const gitaDo = async (what, v, more) => {
      const d = await call("/api/gita", Object.assign({ do: what, chapter: g.chapter, verse: v }, more || {}));
      if (d && d.verses) { g = d; drawGita(); }
      return d;
    };
    function waitFor(key, tries) {
      if (!waiting[key] || tries > 45) { delete waiting[key]; if (tab === "gita") drawGita(); return; }
      setTimeout(async () => {
        const d = await call("/api/gita?c=" + g.chapter).catch(() => null);
        if (d && d.verses && d.chapter === g.chapter) {
          g = d;
          if (g.commentary[key]) delete waiting[key];
          // Not while a note is being typed: redrawing would throw the words away.
          if (tab === "gita" && document.activeElement.tagName !== "TEXTAREA") drawGita();
        }
        waitFor(key, tries + 1);
      }, 4000);
    }
    // The page takes the Mac's Geeta theme while the Geeta tab is open.
    function paintGita() {
      const theme = tab === "gita" && g && g.theme ? "g-" + g.theme : "";
      if (document.body.className !== theme) document.body.className = theme;
      const ground = getComputedStyle(document.body).getPropertyValue(theme ? "--page" : "--ground").trim();
      for (const meta of document.querySelectorAll('meta[name="theme-color"]')) meta.content = ground || meta.content;
    }
    function drawGita() {
      const root = document.getElementById("vGita");
      root.innerHTML = "";
      if (!g) return;
      const bar = el("div", "bar");
      const step = (text, n) => { const b = el("button", "pill small", text); b.disabled = n < 1 || n > g.chapters.length; b.onclick = () => loadGita(n); return b; };
      const pick = el("select");
      for (const c of g.chapters) { const o = el("option", "", c.n + " · " + c.english); o.value = c.n; o.selected = c.n === g.chapter; pick.appendChild(o); }
      pick.onchange = () => loadGita(+pick.value);
      bar.append(step("‹", g.chapter - 1), pick, step("›", g.chapter + 1));
      root.append(bar, el("div", "sub", g.sanskrit + " · " + g.name));
      for (const v of g.verses) {
        const key = g.chapter + "." + v.n, open = openVerse === v.n;
        const box = el("div", "verse"), head = el("div");
        box.id = "v" + v.n;
        head.append(el("span", "n" + (g.notes[key] ? " noted" : ""), key), document.createTextNode(v.en || v.tr));
        head.onclick = () => {
          openVerse = open ? 0 : v.n; drawGita();
          call("/api/gita", { do: "pick", chapter: g.chapter, verse: openVerse }).catch(() => {});
        };
        box.appendChild(head);
        if (open) {
          box.append(el("div", "sa", v.sa), el("div", "tr", v.tr));
          if (g.commentary[key]) box.appendChild(el("div", "com", g.commentary[key]));
          else if (waiting[key]) box.appendChild(el("div", "working", "Writing the commentary… about a minute."));
          else { const b = el("button", "pill small", "Read a commentary"); b.onclick = () => { waiting[key] = true; gitaDo("commentary", v.n); waitFor(key, 0); }; box.appendChild(b); }
          const note = el("textarea"); note.placeholder = "Your note on " + key; note.value = g.notes[key] || "";
          const save = el("button", "pill small", "Save note");
          save.onclick = async () => { const d = await gitaDo("note", v.n, { text: note.value }); if (d && d.verses) say("Saved"); };
          const r = el("div", "bar"); r.style.marginTop = "8px"; r.appendChild(save);
          box.append(note, r);
        }
        root.appendChild(box);
      }
    }

    // ─── Chat ───
    const esc = t => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
    const md = t => esc(t).replace(/\[([^\]]+)\]\((https?:[^)\s]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>')
      .replace(/\*\*(.+?)\*\*/g, "<b>$1</b>").replace(/`([^`\n]+)`/g, "<code>$1</code>")
      .replace(/^#{1,4} (.*)$/gm, "<b>$1</b>").replace(/^(\s*)[-*] /gm, "$1• ");
    async function loadChat(scroll) {
      clearTimeout(chatTimer);
      const d = await call("/api/chat").catch(() => null);
      if (d && d.turns) gotChat(d, scroll);
    }
    function gotChat(d, scroll) {
      const before = chat ? JSON.stringify(chat.turns) : "";
      chat = d;
      // A question just sent is not in the conversation until the Mac has taken it up: show it
      // here meanwhile, and keep asking until it is.
      if (asked && (d.turns.length > asked.had || Date.now() > asked.until)) asked = null;
      if (tab !== "chat") return;
      if (JSON.stringify(d.turns) !== before || scroll) { drawChat(); if (!chats) window.scrollTo(0, document.body.scrollHeight); }
      clearTimeout(chatTimer);
      if (asked || d.busy || d.turns.some(t => !t.done)) chatTimer = setTimeout(() => loadChat(), 1500);
    }
    function drawChat() {
      const root = document.getElementById("vChat");
      root.innerHTML = "";
      const bar = el("div", "bar");
      const fresh = el("button", "pill small", "+ New");
      fresh.onclick = async () => { chats = null; const d = await call("/api/chat/new", {}); if (d && d.turns) gotChat(d, true); };
      bar.appendChild(fresh);
      if (chat && chat.history) {
        const old = el("button", "pill small", chats ? "Back" : "Earlier");
        old.onclick = async () => {
          if (chats) { chats = null; drawChat(); return; }
          const d = await call("/api/chats").catch(() => null);
          chats = d && d.chats || []; drawChat();
        };
        bar.appendChild(old);
      }
      root.appendChild(bar);
      if (chats) {
        if (!chats.length) root.appendChild(el("p", "empty", "No earlier chats."));
        for (const c of chats) {
          const row = el("div", "chatrow"); row.append(el("b", "", c.title), el("span", "", c.when + " · " + c.last));
          row.onclick = async () => { chats = null; const d = await call("/api/chat/reopen", { id: c.id }); if (d && d.turns) gotChat(d, true); };
          root.appendChild(row);
        }
        return;
      }
      if (!asked && (!chat || !chat.turns.length)) { root.appendChild(el("p", "empty", "Ask anything below. It is the same chat as on your Mac.")); return; }
      for (const t of chat ? chat.turns : []) {
        if (t.q) root.appendChild(el("div", "q", t.q));
        if (t.a) { const a = el("div", "a"); a.innerHTML = md(t.a); root.appendChild(a); }
        if (t.failed) root.appendChild(el("div", "working", t.failed));
        else if (!t.done) root.appendChild(el("div", "working", t.status || "Thinking…"));
      }
      if (asked) root.append(el("div", "q", asked.q), el("div", "working", "Thinking…"));
    }

    // ─── Journal ───
    // Written here, saved as a timed entry in today's daily note in the Obsidian vault on the Mac.
    // The draft lives in this phone's storage until it is saved, so nothing typed is lost.
    const ta = document.getElementById("jText"), dock = document.getElementById("jDock");
    let jFocused = false;
    let jDate = "", jToday = "", jPreview = false, jNames = null, jHist = [], jLastSnap = 0;
    // A saved day being edited: {date, was}. Save then writes the whole note back.
    let jEditing = null, jShown = null;
    ta.value = localStorage.getItem("jDraft") || "";

    // A small Markdown renderer for what Obsidian shows: headings, emphasis, lists, tasks,
    // quotes, code, [[links]] and #tags. Everything is escaped first.
    function jInline(t) {
      const codes = [];
      let s = esc(t).replace(/`([^`]+)`/g, (_, c) => { codes.push(c); return "\u0000" + (codes.length - 1) + "\u0000"; });
      s = s.replace(/!?\[\[([^\]|]+)(?:\|([^\]]+))?\]\]/g, (_, a, b) => '<span class="wl">' + (b || a) + "</span>")
        .replace(/\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>')
        .replace(/(^|[\s(])(https?:\/\/[^\s<)]+)/g, '$1<a href="$2" target="_blank" rel="noopener">$2</a>')
        .replace(/\*\*(.+?)\*\*/g, "<b>$1</b>").replace(/__(.+?)__/g, "<b>$1</b>")
        .replace(/(^|[^*\w])\*(?!\s)(.+?)\*(?!\w)/g, "$1<i>$2</i>").replace(/(^|[^_\w])_(?!\s)(.+?)_(?!\w)/g, "$1<i>$2</i>")
        .replace(/~~(.+?)~~/g, "<s>$1</s>").replace(/==(.+?)==/g, "<mark>$1</mark>")
        .replace(/(^|\s)#([\p{L}\p{N}_\/-]*[\p{L}_\/-][\p{L}\p{N}_\/-]*)/gu, '$1<span class="tag">#$2</span>');
      return s.replace(/\u0000(\d+)\u0000/g, (_, n) => "<code>" + codes[n] + "</code>");
    }
    function jRender(src) {
      const lines = src.replace(/\r/g, "").split("\n");
      let out = "", list = null, para = [], quote = [];
      const flushPara = () => { if (para.length) out += "<p>" + para.map(jInline).join("<br>") + "</p>"; para = []; };
      const flushQuote = () => { if (quote.length) out += "<blockquote>" + quote.map(jInline).join("<br>") + "</blockquote>"; quote = []; };
      const closeList = () => { if (list) out += "</" + list + ">"; list = null; };
      const flush = () => { flushPara(); flushQuote(); closeList(); };
      const item = (kind, html, cls, indent) => {
        flushPara(); flushQuote();
        if (list !== kind) { closeList(); out += "<" + kind + ">"; list = kind; }
        out += "<li" + (cls ? ' class="' + cls + '"' : "") + (indent ? ' style="margin-left:' + indent * 9 + 'px"' : "") + ">" + html + "</li>";
      };
      for (let i = 0; i < lines.length; i++) {
        const l = lines[i];
        let m;
        if (/^\s*```/.test(l)) {
          flush();
          const code = [];
          while (++i < lines.length && !/^\s*```/.test(lines[i])) code.push(lines[i]);
          out += "<pre><code>" + esc(code.join("\n")) + "</code></pre>";
        } else if (i === 0 && l === "---") {
          // Properties at the top of a note are not shown, as in Obsidian's reading view.
          while (++i < lines.length && lines[i] !== "---") {}
        } else if ((m = l.match(/^(#{1,6}) (.*)$/))) {
          flush(); out += "<h" + m[1].length + ">" + jInline(m[2]) + "</h" + m[1].length + ">";
        } else if ((m = l.match(/^(\s*)[-*+] \[([ xX])\] (.*)$/))) {
          const done = m[2] !== " ";
          item("ul", (done ? "☑ " : "☐ ") + jInline(m[3]), "task" + (done ? " done" : ""), m[1].length);
        } else if ((m = l.match(/^(\s*)[-*+] (.*)$/))) {
          item("ul", jInline(m[2]), "", m[1].length);
        } else if ((m = l.match(/^(\s*)\d+[.)] (.*)$/))) {
          item("ol", jInline(m[2]), "", m[1].length);
        } else if ((m = l.match(/^>\s?(.*)$/))) {
          flushPara(); closeList(); quote.push(m[1]);
        } else if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(l)) {
          flush(); out += "<hr>";
        } else if (!l.trim()) {
          flush();
        } else {
          flushQuote(); closeList(); para.push(l);
        }
      }
      flush();
      return out;
    }

    // Editing: every change goes through here, so Undo can take it back.
    function jSnap(force) {
      const now = Date.now();
      if (!force && now - jLastSnap < 1200) return;
      jLastSnap = now;
      const last = jHist[jHist.length - 1];
      if (last && last.v === ta.value) return;
      jHist.push({ v: ta.value, s: ta.selectionStart, e: ta.selectionEnd });
      if (jHist.length > 200) jHist.shift();
    }
    function jSet(v, s, e) {
      ta.value = v; ta.focus(); ta.setSelectionRange(s, e == null ? s : e); jChanged();
    }
    // The text fills the rest of the screen and grows past it; while typing, it leaves room at
    // the bottom for the strip on the keyboard.
    function jGrow() {
      if (!ta.offsetParent) return;
      if (jFocused) { jFit(); return; }
      ta.style.overflowY = "hidden"; ta.style.paddingBottom = "0";
      const top = ta.getBoundingClientRect().top + window.scrollY;
      ta.style.minHeight = Math.max(160, window.innerHeight - top - 16) + "px";
      ta.style.height = "auto"; ta.style.height = ta.scrollHeight + "px";
    }
    function jInfo(words) {
      const day = new Date().toLocaleDateString(undefined, { weekday: "long", day: "numeric", month: "short" });
      document.getElementById("jInfo").textContent = day + (words ? " · " + words + (words === 1 ? " word" : " words") : "");
    }
    function jChanged() {
      if (!jEditing) localStorage.setItem("jDraft", ta.value);   // an edit of a saved day is no draft
      jGrow();
      const n = ta.value.trim() ? ta.value.trim().split(/\s+/).length : 0;
      jInfo(n);
      jSuggest();
    }
    const jLine = () => {
      const v = ta.value, s = ta.selectionStart, e = ta.selectionEnd;
      const ls = v.lastIndexOf("\n", s - 1) + 1;
      let le = v.indexOf("\n", e); if (le < 0) le = v.length;
      return [ls, le];
    };
    function jWrap(a, b) {
      jSnap(true);
      const v = ta.value, s = ta.selectionStart, e = ta.selectionEnd, sel = v.slice(s, e);
      if (v.slice(s - a.length, s) === a && v.slice(e, e + b.length) === b) {
        jSet(v.slice(0, s - a.length) + sel + v.slice(e + b.length), s - a.length, e - a.length); return;
      }
      jSet(v.slice(0, s) + a + sel + b + v.slice(e), s + a.length, e + a.length);
    }
    const PRE = /^(\s*)(- \[[ xX]\] |[-*+] |\d+[.)] |> )?/;
    function jPrefix(kind) {
      jSnap(true);
      const v = ta.value, [ls, le] = jLine(), old = v.slice(ls, le), lines = old.split("\n"), c = ta.selectionStart;
      const has = l => { const p = (l.match(PRE)[2] || ""); return kind === "1. " ? /^\d/.test(p) : kind === "- " ? /^[-*+] $/.test(p) : p === kind; };
      const off = lines.every(has);
      let n = 0;
      const out = lines.map(l => {
        const m = l.match(PRE), body = l.slice(m[0].length);
        if (off) return m[1] + body;
        n++; return m[1] + (kind === "1. " ? n + ". " : kind) + body;
      }).join("\n");
      const v2 = v.slice(0, ls) + out + v.slice(le);
      if (lines.length === 1) jSet(v2, Math.max(ls, c + out.length - old.length));
      else jSet(v2, ls, ls + out.length);
    }
    function jHeading() {
      jSnap(true);
      const v = ta.value, [ls] = jLine(), c = ta.selectionStart;
      let le = v.indexOf("\n", ls); if (le < 0) le = v.length;
      const line = v.slice(ls, le), m = line.match(/^(#{1,6}) /);
      const level = m ? m[1].length : 0, body = m ? line.slice(m[0].length) : line;
      const next = level >= 3 ? body : "#".repeat(level + 1) + " " + body;
      jSet(v.slice(0, ls) + next + v.slice(le), Math.max(ls, c + next.length - line.length));
    }
    function jInsert(text) {
      jSnap(true);
      const v = ta.value, s = ta.selectionStart, e = ta.selectionEnd;
      jSet(v.slice(0, s) + text + v.slice(e), s + text.length);
    }
    function jUndo() {
      const last = jHist.pop();
      if (!last) { say("Nothing to undo"); return; }
      if (last.v === ta.value) { jUndo(); return; }
      jSet(last.v, last.s, last.e);
    }
    const jActions = [
      ["H", "Heading", jHeading], ["B", "Bold", () => jWrap("**", "**")], ["I", "Italic", () => jWrap("*", "*")],
      ["S", "Strikethrough", () => jWrap("~~", "~~")], ["==", "Highlight", () => jWrap("==", "==")], null,
      ["•", "Bullet list", () => jPrefix("- ")], ["1.", "Numbered list", () => jPrefix("1. ")], ["☐", "Checkbox", () => jPrefix("- [ ] ")],
      ["❝", "Quote", () => jPrefix("> ")], null,
      ["[[ ]]", "Link to a note", () => jWrap("[[", "]]")], ["#", "Tag", () => jInsert("#")], ["</>", "Code", () => jWrap("`", "`")], null,
      ["↶", "Undo", jUndo],
    ];
    // A tap on the toolbar must not take the focus (and the keyboard) away from the text. Acting
    // on touchend and cancelling it does that; a swipe along the bar does nothing.
    function jTap(b, act) {
      let x = 0, y = 0;
      b.addEventListener("touchstart", e => { x = e.touches[0].clientX; y = e.touches[0].clientY; }, { passive: true });
      b.addEventListener("touchend", e => {
        const t = e.changedTouches[0];
        if (Math.abs(t.clientX - x) > 10 || Math.abs(t.clientY - y) > 10) return;
        e.preventDefault(); act();
      });
      b.addEventListener("mousedown", e => e.preventDefault());
      b.addEventListener("click", act);
    }
    for (const a of jActions) {
      const bar = document.getElementById("jTools");
      if (!a) { bar.appendChild(el("span", "sep")); continue; }
      const b = el("button", a[0].length > 2 ? "wide" : "", a[0]);
      b.type = "button"; b.setAttribute("aria-label", a[1]);
      if (a[0] === "B") b.style.fontWeight = "800";
      if (a[0] === "I") b.style.fontStyle = "italic";
      if (a[0] === "S") b.style.textDecoration = "line-through";
      if (a[0] === "==") { b.style.color = "var(--accent)"; }
      jTap(b, () => { if (jPreview) jMode(false); a[2](); });
      bar.appendChild(b);
    }

    // Return on a list, task, numbered or quote line carries it on; on an empty one it ends it.
    function jEnter() {
      const v = ta.value, s = ta.selectionStart;
      if (s !== ta.selectionEnd) return false;
      const ls = v.lastIndexOf("\n", s - 1) + 1;
      const before = v.slice(ls, s);
      const m = before.match(/^(\s*)(- \[[ xX]\] |[-*+] \[[ xX]\] |[-*+] |(\d+)([.)]) |> ?)/);
      if (!m) return false;
      jSnap(true);
      let le = v.indexOf("\n", s); if (le < 0) le = v.length;
      if (!v.slice(ls + m[0].length, le).trim()) {
        jSet(v.slice(0, ls) + m[1] + v.slice(le), ls + m[1].length);
        return true;
      }
      let p = m[2];
      if (m[3]) p = (+m[3] + 1) + m[4] + " ";
      else if (/\[[xX]\]/.test(p)) p = p.replace(/\[[xX]\]/, "[ ]");
      const add = "\n" + m[1] + p;
      jSet(v.slice(0, s) + add + v.slice(s), s + add.length);
      return true;
    }
    const jIsEnter = t => t === "insertLineBreak" || t === "insertParagraph";
    ta.addEventListener("beforeinput", e => { jSnap(false); if (jIsEnter(e.inputType) && jEnter()) e.preventDefault(); });
    ta.addEventListener("keydown", e => {
      // Browsers without beforeinput.
      if (e.key === "Enter" && !e.shiftKey && !e.isComposing && !("onbeforeinput" in ta) && jEnter()) e.preventDefault();
    });
    ta.addEventListener("input", jChanged);
    ta.addEventListener("click", jSuggest);
    ta.addEventListener("keyup", e => { if (e.key && e.key.startsWith("Arrow")) jSuggest(); });

    // [[ suggestions: the vault's note names, most recently edited first.
    async function jSuggest() {
      const box = document.getElementById("jSuggest");
      const v = ta.value, c = ta.selectionStart;
      const m = c === ta.selectionEnd && v.slice(Math.max(0, c - 120), c).match(/\[\[([^\]\[\n|]*)$/);
      if (!m) { box.hidden = true; return; }
      if (!jNames) {
        jNames = [];
        const d = await call("/api/journal/names").catch(() => null);
        jNames = d && d.names || [];
      }
      const q = m[1].toLowerCase();
      const starts = [], has = [];
      for (const n of jNames) {
        const l = n.toLowerCase();
        if (l.startsWith(q)) starts.push(n); else if (q && l.includes(q)) has.push(n);
        if (starts.length >= 12) break;
      }
      const list = starts.concat(has).slice(0, 12);
      box.innerHTML = "";
      if (!list.length) { box.hidden = true; return; }
      for (const n of list) {
        const b = el("button", "", n); b.type = "button";
        jTap(b, () => {
          jSnap(true);
          const v = ta.value, c = ta.selectionStart, start = c - m[1].length;
          const after = v.slice(c).startsWith("]]") ? v.slice(c + 2) : v.slice(c);
          jSet(v.slice(0, start) + n + "]]" + after, start + n.length + 2);
          box.hidden = true;
        });
        box.appendChild(b);
      }
      box.hidden = false;
    }

    function jMode(on) {
      jPreview = on;
      const p = document.getElementById("jPreview");
      p.innerHTML = on ? (jRender(ta.value) || '<p class="empty">Nothing written yet.</p>') : "";
      p.hidden = !on; ta.hidden = on;
      document.getElementById("jSuggest").hidden = true;
      document.getElementById("jMode").style.opacity = on ? "1" : ".75";
      document.getElementById("jMode").setAttribute("aria-label", on ? "Edit" : "Preview");
    }
    document.getElementById("jMode").onclick = () => jMode(!jPreview);

    async function loadJournal(date) {
      const d = await call("/api/journal" + (date ? "?date=" + encodeURIComponent(date) : "")).catch(() => null);
      if (d && d.on) showJournal(d);
      else if (d && d.on === false) document.getElementById("jNote").innerHTML = '<p class="empty">No Obsidian vault found on your Mac.</p>';
    }
    function showJournal(d) {
      jDate = d.date;
      jShown = d;
      if (!jToday) jToday = d.date;
      jGrow();
      const day = new Date(d.date + "T12:00:00");
      const head = document.getElementById("jDay");
      head.textContent = d.date === jToday ? "Today" : day.toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short", year: "numeric" });
      document.getElementById("jFile").textContent = d.path.split("/").pop();
      const prev = document.getElementById("jPrev"), next = document.getElementById("jNext");
      prev.disabled = !d.prev; prev.onclick = () => loadJournal(d.prev);
      // Forward goes to the next day with a note, and from the last of those back to today.
      const fwd = d.next || (d.date !== jToday ? jToday : "");
      next.disabled = !fwd; next.onclick = () => loadJournal(fwd);
      document.getElementById("jNote").innerHTML = d.text.trim() ? jRender(d.text) : '<p class="empty">No entries yet' + (d.date === jToday ? " today." : " this day.") + "</p>";
    }
    document.getElementById("jSave").onclick = async () => {
      const text = ta.value.trim();
      if (!text && !jEditing) { say("Write something first"); return; }
      const b = document.getElementById("jSave");
      b.disabled = true;
      const d = await call("/api/journal", jEditing ? { date: jEditing.date, whole: ta.value, was: jEditing.was } : { text }).catch(() => null);
      b.disabled = false;
      if (!d || !d.said) { if (!d) say("Can’t reach your Mac. Your draft is kept."); return; }
      say(d.said);
      if (jEditing) { jEditing = null; document.getElementById("jSave").textContent = "Save"; }
      jHist = []; ta.value = ""; localStorage.removeItem("jDraft");
      if (jPreview) jMode(false);
      jChanged(); ta.blur();
      jToday = d.date; showJournal(d);
    };

    // While typing, the text is its own scrolling box that ends at the bottom of what is visible
    // above the keyboard (less the [[ suggestions when they show). The page behind it does not
    // move, and the box keeps the caret line clear of the bottom itself. Nothing of ours sits on
    // the keyboard; formatting is in the Aa row at the top.
    const vv = window.visualViewport, suggest = document.getElementById("jSuggest");
    const jBottom = () => vv ? vv.offsetTop + vv.height : window.innerHeight;
    function jFit() {
      if (!jFocused) return;
      if (window.scrollY) window.scrollTo(0, 0);
      const bottom = jBottom();
      dock.hidden = suggest.hidden;
      const below = dock.hidden ? 0 : dock.offsetHeight;
      if (!dock.hidden) dock.style.top = (bottom - below) + "px";
      const lh = parseFloat(getComputedStyle(ta).lineHeight) || 25;
      const top = ta.getBoundingClientRect().top;
      ta.style.minHeight = "0";
      ta.style.overflowY = "auto";
      ta.style.paddingBottom = lh + "px";
      ta.style.height = Math.max(3 * lh, bottom - below - top - 6) + "px";
      jShowCaret();
    }
    // Where the caret's line starts inside the text, measured on a copy laid out the same way.
    const mirror = document.createElement("div");
    function jCaretTop() {
      const cs = getComputedStyle(ta);
      mirror.style.cssText = "position:absolute;visibility:hidden;left:-9999px;top:0;white-space:pre-wrap;word-wrap:break-word;overflow-wrap:break-word;box-sizing:border-box;padding:0;border:0";
      mirror.style.width = ta.clientWidth + "px";
      for (const k of ["fontFamily", "fontSize", "fontWeight", "lineHeight", "letterSpacing", "tabSize", "paddingLeft", "paddingRight"]) mirror.style[k] = cs[k];
      if (!mirror.parentNode) document.body.appendChild(mirror);
      mirror.textContent = ta.value.slice(0, ta.selectionEnd);
      const mark = document.createElement("span"); mark.textContent = "​"; mirror.appendChild(mark);
      return mark.offsetTop;
    }
    function jShowCaret() {
      if (!jFocused) return;
      const lh = parseFloat(getComputedStyle(ta).lineHeight) || 25;
      // At the end of the text: simply the bottom.
      if (ta.selectionEnd >= ta.value.length - 1) { ta.scrollTop = ta.scrollHeight; return; }
      const y = jCaretTop(), view = ta.clientHeight - lh;   // one line of room above the strip
      if (y + lh > ta.scrollTop + view) ta.scrollTop = y + lh - view;
      else if (y < ta.scrollTop) ta.scrollTop = Math.max(0, y - lh);
    }
    const jLater = f => requestAnimationFrame(() => requestAnimationFrame(f));
    if (vv) { vv.addEventListener("resize", () => jLater(jFit)); vv.addEventListener("scroll", () => jLater(jFit)); }
    window.addEventListener("scroll", () => { if (jFocused) jLater(jFit); }, { passive: true });
    ta.addEventListener("focus", () => { jFocused = true; window.scrollTo(0, 0); jFit(); setTimeout(jFit, 300); setTimeout(jFit, 700); });
    ta.addEventListener("blur", () => {
      jFocused = false; dock.hidden = true; suggest.hidden = true;
      ta.style.height = ""; jGrow();
    });
    ta.addEventListener("input", () => jLater(jShowCaret));
    document.addEventListener("selectionchange", () => { if (document.activeElement === ta) jLater(jShowCaret); });
    const jObserver = new MutationObserver(() => jLater(jFit));
    jObserver.observe(suggest, { attributes: true, childList: true });

    // Aa opens the formatting row under the top row, and closes it. It does not take the
    // keyboard away: jTap acts without moving the focus.
    const jAa = document.getElementById("jAa"), jToolsRow = document.getElementById("jTools");
    function jShowTools(on) {
      jToolsRow.hidden = !on; jAa.classList.toggle("on", on);
      localStorage.setItem("jTools", on ? "1" : "0");
      if (jFocused) jLater(jFit); else jGrow();
    }
    jTap(jAa, () => jShowTools(jToolsRow.hidden));
    jShowTools(localStorage.getItem("jTools") === "1");

    // The day's note opens over the editor, like a sheet.
    document.getElementById("jOpen").onclick = () => {
      ta.blur();
      document.getElementById("jSheet").hidden = false;
      document.getElementById("jSheet").scrollTop = 0;
      loadJournal(jDate || undefined);
    };
    document.getElementById("jClose").onclick = () => { document.getElementById("jSheet").hidden = true; };
    // Saved entries stay editable: the shown day's whole note comes into the editor.
    document.getElementById("jEdit").onclick = () => {
      if (!jShown || !jShown.on) return;
      if (ta.value.trim() && !jEditing) { say("Save or clear your draft first"); return; }
      jEditing = { date: jShown.date, was: jShown.text };
      ta.value = jShown.text.trim();
      document.getElementById("jSave").textContent = "Save changes";
      document.getElementById("jSheet").hidden = true;
      jChanged(); ta.focus();
    };
    window.addEventListener("resize", jGrow);
    jChanged();

    function say(text) {
      const n = document.getElementById("note");
      n.textContent = text; n.classList.add("on");
      clearTimeout(say.t); say.t = setTimeout(() => n.classList.remove("on"), 2200);
    }

    async function call(path, body) {
      const res = await fetch(path, { method: body ? "POST" : "GET", cache: "no-store",
        headers: { "X-Point-Key": key, "Content-Type": "application/json" }, body: body ? JSON.stringify(body) : undefined });
      const data = await res.json().catch(() => ({}));
      if (res.status === 401) { say("Open the address from Point’s Settings again"); return; }
      if (data.error) say(data.error);
      if (data.lines) {
        lines = data.lines; today = data.today; labels = data.labels || {}; missions = data.missions || [];
        gitaOn = !!data.gita; chatOn = !!data.chat; journalOn = !!data.journal; loaded = true; drawTabs();
        now = data.now || null; next = data.next || null; asking = data.asking || null; presets = data.presets || [];
        // The Mac sends seconds left or gone; this phone's own clock counts from there.
        endsAt = now && now.left != null ? Date.now() + now.left * 1000 : 0;
        beganAt = now && now.gone != null ? Date.now() - now.gone * 1000 : 0;
        if (endsAt) rang = false;
        draw();
      }
      if (res.status === 409) load();
      return data;
    }
    const load = () => editing === null && call("/api/list").catch(() => say("Can’t reach your Mac. Is Tailscale on?"));

    function dayName(h) {
      if (h === today) return "Today";
      const d = new Date(h + "T12:00:00");
      if (isNaN(d)) return h;
      const y = new Date(today + "T12:00:00"); y.setDate(y.getDate() - 1);
      if (d.toDateString() === y.toDateString()) return "Yesterday";
      return d.toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short" });
    }

    const timer = (what, more) => call("/api/timer", Object.assign({ do: what }, more || {}));
    const clock = s => { s = Math.max(0, Math.round(s)); const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = s % 60;
      return (h ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(x).padStart(2, "0"); };
    const showing = () => endsAt ? clock((endsAt - Date.now()) / 1000) : clock((Date.now() - beganAt) / 1000);

    // Three short tones when the time runs out. Only with this page open and in front: a phone
    // lets a web page make sound after a tap, and not from the background.
    document.addEventListener("click", () => {
      try { audio = audio || new (window.AudioContext || window.webkitAudioContext)(); audio.resume(); } catch (e) {}
    });
    function ring() {
      if (!audio) return;
      [0, .4, .8, 1.8, 2.2, 2.6].forEach(d => {
        const o = audio.createOscillator(), g = audio.createGain(), t = audio.currentTime + d;
        o.frequency.value = 880; o.connect(g); g.connect(audio.destination);
        g.gain.setValueAtTime(.0001, t); g.gain.exponentialRampToValueAtTime(.5, t + .02); g.gain.exponentialRampToValueAtTime(.0001, t + .32);
        o.start(t); o.stop(t + .34);
      });
    }
    setInterval(() => {
      if (!now) return;
      const el = document.getElementById("clock");
      if (el) el.textContent = showing();
      if (endsAt && Date.now() >= endsAt && !rang) { rang = true; ring(); setTimeout(load, 1500); }
    }, 500);

    function drawNow() {
      const root = document.getElementById("now");
      root.innerHTML = "";
      const add = (cls, text) => { const d = document.createElement("div"); d.className = cls; d.textContent = text; root.appendChild(d); return d; };
      const row = () => { const d = document.createElement("div"); d.className = "row"; root.appendChild(d); return d; };
      const button = (into, text, cls, tap) => { const b = document.createElement("button"); b.className = "pill " + cls; b.textContent = text; b.onclick = tap; into.appendChild(b); };
      const mission = c => { if (!c.mission) return; const m = add("mission", c.mission); const dot = document.createElement("span"); dot.className = "dot"; if (c.color) dot.style.borderColor = c.color; m.prepend(dot); };
      if (now) {
        add("kind", "Now");
        add("task", now.task || (now.focusing ? "Focus session" : endsAt ? "Timer" : "Stopwatch"));
        mission(now);
        add("clock", showing()).id = "clock";
        const r = row();
        if (now.focusing) button(r, "Done", "strong", () => timer("done"));
        if (endsAt) button(r, "+10 min", "", () => timer("more"));
        button(r, "Stop", now.focusing ? "" : "strong", () => timer("stop"));
      } else if (asking) {
        add("kind", "Time’s up");
        add("task", asking.task || "Focus session");
        mission(asking);
        const r = row();
        button(r, "Done", "strong", () => timer("done"));
        button(r, "+10 min", "", () => timer("more"));
        button(r, "Not done", "", () => timer("stop"));
      } else {
        if (next) {
          add("kind", "Next up");
          add("task", next.task);
          mission(next);
          button(row(), "▶ Start 25 min", "strong", () => timer("start", { task: next.task, minutes: 25 }));
        }
        const r = row();
        const s = document.createElement("span"); s.textContent = "Timer"; r.appendChild(s);
        for (const m of presets) button(r, m >= 60 && m % 60 === 0 ? m / 60 + " h" : String(m), "small", () => timer("start", { minutes: m }));
        button(r, "Stopwatch", "small", () => timer("stopwatch"));
      }
      root.hidden = false;
    }

    function draw() {
      drawNow();
      const root = document.getElementById("list");
      root.innerHTML = "";
      document.getElementById("showDone").textContent = showDone ? "Hide done" : "Show done";
      const group = document.getElementById("group");
      group.hidden = !missions.length;
      group.textContent = byMission ? "By day" : "By mission";
      let section = null, any = false;
      let sections = [];
      lines.forEach((raw, i) => {
        const t = raw.trim();
        if (t.startsWith("#")) { section = { name: t.replace(/^#+\s*/, ""), items: [] }; sections.push(section); return; }
        const m = t.match(/^- \[( |x|X|-)\] (.*)$/);
        if (!m) return;
        if (!section) { section = { name: "", items: [] }; sections.push(section); }
        const state = m[1] === " " ? "open" : m[1] === "-" ? "dropped" : "done";
        section.items.push({ i, raw, state, text: m[2] });
      });
      if (byMission && missions.length) {
        const all = sections.flatMap(s => s.items);
        sections = missions.map(m => ({ name: m.name, color: m.color, mission: true, items: all.filter(it => labels[it.i] === m.name) }));
        sections.push({ name: "Not sorted yet", mission: true, items: all.filter(it => !missions.some(m => m.name === labels[it.i])) });
      }
      for (const s of sections) {
        const shown = s.items.filter(it => showDone || it.state === "open");
        if (!shown.length) continue;
        any = true;
        const h = document.createElement("h2"); h.textContent = s.mission ? s.name : dayName(s.name);
        if (s.mission) { const dot = document.createElement("span"); dot.className = "dot"; if (s.color) dot.style.borderColor = s.color; h.prepend(dot); }
        root.appendChild(h);
        const ul = document.createElement("ul");
        for (const it of shown) {
          const li = document.createElement("li"); li.className = it.state;
          const box = document.createElement("button"); box.className = "box"; box.setAttribute("aria-label", "Tick");
          box.onclick = () => { if (it.state !== "dropped") call("/api/tick", { line: it.i, was: it.raw }); };
          const text = document.createElement("div"); text.className = "text"; text.textContent = it.text;
          text.onclick = () => edit(text, it);
          li.append(box, text);
          if (it.state === "open" && !now) {
            const go = document.createElement("button"); go.className = "go"; go.textContent = "▶"; go.setAttribute("aria-label", "Start 25 minutes on this");
            go.onclick = () => timer("start", { task: it.text, minutes: 25 });
            li.append(go);
          }
          ul.appendChild(li);
        }
        root.appendChild(ul);
      }
      if (!any) { const p = document.createElement("p"); p.className = "empty"; p.textContent = "Nothing open. Add something below."; root.appendChild(p); }
    }

    function edit(el, it) {
      if (editing !== null) return;
      editing = it.i;
      const input = document.createElement("input");
      input.value = it.text; input.enterKeyHint = "done";
      el.textContent = ""; el.appendChild(input); input.focus();
      let finished = false;
      const finish = async (save) => {
        if (finished) return; finished = true;
        editing = null;
        const v = input.value.trim();
        if (!save || v === it.text) { draw(); return; }
        if (!v) {
          if (confirm("Delete “" + it.text + "”?")) await call("/api/delete", { line: it.i, was: it.raw }); else draw();
          return;
        }
        await call("/api/edit", { line: it.i, was: it.raw, text: v });
      };
      input.onkeydown = e => { if (e.key === "Enter") finish(true); if (e.key === "Escape") finish(false); };
      input.onblur = () => finish(true);
    }

    document.getElementById("add").onsubmit = async e => {
      e.preventDefault();
      const input = document.getElementById("addText"), v = input.value.trim();
      if (!v) return;
      input.value = "";
      if (tab !== "today") {
        // From the Geeta tab the question is about the chapter and verse open there, in a chat of its own.
        const about = tab === "gita" && g ? { chapter: g.chapter, verse: openVerse, new: true } : {};
        input.blur();
        const d = await call("/api/ask", Object.assign({ text: v }, about));
        if (d && d.turns) { asked = { q: v, had: d.turns.length, until: Date.now() + 60000 }; chats = null; tab = "chat"; localStorage.setItem("tab", tab); drawTabs(); gotChat(d, true); }
        return;
      }
      const r = await call("/api/add", { text: v });
      if (r && r.said) say(r.said);
    };
    document.getElementById("group").onclick = () => { byMission = !byMission; localStorage.setItem("byMission", byMission ? "1" : "0"); draw(); };
    document.getElementById("print").onclick = async () => {
      if (!confirm("Print the list on your Mac’s printer?")) return;
      say("Sending…");
      const r = await call("/api/print", {});
      if (r && r.said) say(r.said);
    };
    document.getElementById("showDone").onclick = () => { showDone = !showDone; localStorage.setItem("showDone", showDone ? "1" : "0"); draw(); };
    document.addEventListener("visibilitychange", () => {
      if (document.hidden) return;
      load(); if (tab === "chat") loadChat();
      // Read on the Mac meanwhile: come back to where they got to there. Not mid-note.
      if (tab === "gita" && document.activeElement.tagName !== "TEXTAREA") loadGita();
      // Only the note shown below is read again; what is being written stays as it is.
      if (tab === "journal") loadJournal(jDate);
    });
    setInterval(() => { if (!document.hidden) load(); }, 15000);
    drawTabs();
    load().then(() => { if (tab === "gita") loadGita(); else if (tab === "chat") loadChat(true); else if (tab === "journal") loadJournal(); });
    </script>
    </body></html>
    """#
}
