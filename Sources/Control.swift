// Agent control: lets an AI agent on this Mac see, test and drive the running Point, so it can
// check its own changes and use the dot as a body. Off by default (Settings → AI agents).
//
// The agent's MCP server (`Point --mcp`, a separate process) forwards each request to the running
// app over a Unix socket in Point's folder, readable only by this user. Nothing listens on the
// network. Every request is logged to agent-actions.log. Agents can't type or paste into other
// apps or start the microphone through this.

import Cocoa
import AVFoundation

enum AgentControl {
    static let settingKey = "agentControl"
    static var socketPath: String { POINT_DIR.appendingPathComponent("control.sock").path }
    static var logURL: URL { POINT_DIR.appendingPathComponent("agent-actions.log") }

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: settingKey) }
        set { UserDefaults.standard.set(newValue, forKey: settingKey) }
    }

    private static var recording = false

    // ─── App side: the server ────────────────────────────────────────────────

    static func startServer() {
        NotificationCenter.default.addObserver(forName: RECORDING_CHANGED, object: nil, queue: .main) { note in
            recording = (note.object as? Bool) ?? false
        }
        try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
        let path = socketPath
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, bind(fd, path) == 0 else { NSLog("Point: control socket unavailable"); return }
        chmod(path, 0o600)
        guard listen(fd, 8) == 0 else { return }
        Thread.detachNewThread {
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { continue }
                DispatchQueue.global(qos: .userInitiated).async { serve(client) }
            }
        }
    }

    private static func serve(_ client: Int32) {
        defer { close(client) }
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
                case "close": PointWindowController.shared.close(); StickyNoteController.shared.hide()
                default: throw Failure(description: "what must be captures, settings, sticky or close")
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
                    c.start(minutes: m, label: a["label"] as? String)
                case "cancel": c.cancel()
                case "stopwatch_start": c.startStopwatch()
                case "stopwatch_stop": c.stopStopwatch()
                default: throw Failure(description: "action must be start, cancel, stopwatch_start or stopwatch_stop")
                }
            }
            return ["ok": true, "timer": onMain { timerState() }]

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

        case "say":
            let text = String((a["text"] as? String ?? "").prefix(140))
            guard !text.isEmpty else { throw Failure(description: "text is required") }
            onMain { CompanionDot.shared.say(text) }
            return ["ok": true]

        case "transcribe":
            guard let path = a["path"] as? String, FileManager.default.fileExists(atPath: path) else {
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
                "display": c.running ? c.displayText : "", "label": c.label ?? "", "presets": Countdown.presets]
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
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    // ─── Agent side: the client the MCP server uses ──────────────────────────

    static func request(_ cmd: String, _ args: [String: Any]) -> [String: Any] {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return ["error": "socket failed"] }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 100, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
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
