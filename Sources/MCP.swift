// A small MCP server (JSON-RPC 2.0 over stdio) that lets AI agents read the user's Point captures.
// Agents launch it themselves as `Point.app/Contents/MacOS/Point --mcp`, so Point doesn't need to
// be running. It only reads capture files on this Mac and never touches the network.

import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PointMCP {
    static let fallbackProtocol = "2025-06-18"

    static let instructions = """
        Point is a Mac app: the user holds a key, talks, and circles something on their screen. \
        Call last_capture when the user refers to something on their screen that you can't see \
        ("this", "here", "what I circled", "what I'm pointing at", "look at my screen", "my last capture"). \
        The red loop or rectangle on the screenshot marks what they mean.
        """

    static let tool: [String: Any] = [
        "name": "last_capture",
        "description": """
            The user's most recent Point captures: what they said while pointing at their screen, and a \
            screenshot with their red loop or rectangle marking what they mean. Use it when the user says \
            "this", "what I circled", "what I'm pointing at", or refers to something on screen you can't see. \
            Returns the newest capture with a screenshot unless asked otherwise.
            """,
        "inputSchema": [
            "type": "object",
            "properties": [
                "count": [
                    "type": "integer", "minimum": 1, "maximum": 5,
                    "description": "How many recent captures to return, newest first. Default 1.",
                ],
                "include_dictation": [
                    "type": "boolean",
                    "description": "Also include captures without a screenshot (plain dictation). Default false.",
                ],
            ],
        ],
    ]

    /// Control tools: forwarded to the running app (Control.swift). They work only when the user has
    /// turned on Settings → AI agents → Let agents control Point.
    static let controlTools: [[String: Any]] = [
        ["name": "point_state",
         "description": "Point's current state: version and build, whether it's listening, the dot, timer or stopwatch, settings, open windows, recent crash reports. Use it to check a change took effect.",
         "inputSchema": ["type": "object", "properties": [String: Any]()]],
        ["name": "point_open",
         "description": "Open a Point window so you can look at it or test it: captures, settings, sticky (the sticky pad), words (the one-by-one review of misheard words; it starts a Claude Code reading of recent captures), or close (closes them).",
         "inputSchema": ["type": "object", "required": ["what"], "properties": [
            "what": ["type": "string", "enum": ["captures", "settings", "sticky", "words", "close"]]]]],
        ["name": "point_window_screenshot",
         "description": "A picture of Point's open Captures/Settings window, drawn by Point itself. Open it first with point_open.",
         "inputSchema": ["type": "object", "properties": [String: Any]()]],
        ["name": "point_set",
         "description": "Change a Point setting. key: dot (true/false, the companion dot), mute_while_talking (true/false), mark (loop or rectangle), timer_presets (list of minutes for the Timer menu).",
         "inputSchema": ["type": "object", "required": ["key", "value"], "properties": [
            "key": ["type": "string", "enum": ["dot", "mute_while_talking", "mark", "timer_presets"]],
            "value": ["description": "true/false, \"loop\"/\"rectangle\", or a list of minutes"]]]],
        ["name": "point_timer",
         "description": "Start or stop the timer or stopwatch shown on the dot. action: start (needs minutes), cancel, stopwatch_start, stopwatch_stop.",
         "inputSchema": ["type": "object", "required": ["action"], "properties": [
            "action": ["type": "string", "enum": ["start", "cancel", "stopwatch_start", "stopwatch_stop"]],
            "minutes": ["type": "integer", "minimum": 1, "maximum": 1440],
            "label": ["type": "string", "description": "What the timer is for; shown on the dot and when it ends"],
            "focus": ["type": "boolean", "description": "With start: a focus session. Point watches which app is in front and whether the user is typing, and the dot nudges them back if they drift."]]]],
        ["name": "point_transcribe",
         "description": "Run a saved audio file (e.g. a capture's .wav) through Point's dictation as if the user had spoken it. Returns what the engine heard and what Point would paste after replacements. Pastes nothing. Use it to test transcription changes.",
         "inputSchema": ["type": "object", "required": ["path"], "properties": [
            "path": ["type": "string", "description": "Absolute path to an audio file"]]]],
        ["name": "point_point_at",
         "description": "Move Point's dot to a spot on the user's screen with a short label, to show them something. x and y are screen points from the top-left of the main display. It returns to the cursor after `seconds`.",
         "inputSchema": ["type": "object", "required": ["x", "y"], "properties": [
            "x": ["type": "number"], "y": ["type": "number"],
            "label": ["type": "string", "maxLength": 28],
            "seconds": ["type": "number", "minimum": 1, "maximum": 30]]]],
        ["name": "point_seen",
         "description": "How long the user stays on one thing, as Point sees it. by_subject_14_days: from what they said in their captures (typical stretch on one subject, longest, how often they return to an earlier subject). by_app: from the activity log, only if the user has turned it on (typical stay in one app, longest, share of time in blocks of 30 minutes or more, switches per hour; glances under a minute are folded in, time away from the keyboard isn't counted).",
         "inputSchema": ["type": "object", "properties": [
            "days": ["type": "integer", "minimum": 1, "maximum": 90, "description": "For by_app. 1 = today. Default 7."],
            "read": ["type": "boolean", "description": "Label captures made since the last reading before answering. Slow (up to a minute or two)."],
            "stays": ["type": "boolean", "description": "Also return the list of stays (app, start, end as Unix seconds), latest 500."]]]],
        ["name": "point_score",
         "description": "How accurate dictation is on the user's own voice. Plays every capture the user has corrected (and still has a recording for) back through the speech engine and scores it against their correction. Returns word error rate for the engine alone, with their replacements applied, and as first heard at the time, plus the words still misheard most. Takes a second or two per clip. Captures the user hasn't corrected aren't scored.",
         "inputSchema": ["type": "object", "properties": [
            "limit": ["type": "integer", "minimum": 1, "maximum": 200, "description": "Most recent corrected captures to score. Default 60."]]]],
        ["name": "point_say",
         "description": "Say something to the user: the words show beside the companion dot, by their cursor, for a few seconds.",
         "inputSchema": ["type": "object", "required": ["text"], "properties": [
            "text": ["type": "string", "maxLength": 140]]]],
    ]

    static func callControl(_ name: String, _ args: [String: Any]) -> [[String: Any]] {
        let cmd = String(name.dropFirst("point_".count))
        let reply = AgentControl.request(cmd, args)
        var out: [[String: Any]] = []
        let text = (try? JSONSerialization.data(withJSONObject: reply, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        out.append(["type": "text", "text": text])
        if cmd == "window_screenshot", let path = reply["path"] as? String, let png = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            out.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"])
        }
        return out
    }

    static func run() -> Never {
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty, let data = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let reply = handle(msg) { send(reply) }
        }
        exit(0)
    }

    private static func send(_ obj: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    private static func ok(_ id: Any, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func fail(_ id: Any, _ code: Int, _ message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    static func handle(_ msg: [String: Any]) -> [String: Any]? {
        guard let id = msg["id"], !(id is NSNull) else { return nil }  // notifications get no reply
        let method = msg["method"] as? String ?? ""
        let params = msg["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            return ok(id, [
                "protocolVersion": params["protocolVersion"] as? String ?? fallbackProtocol,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "point", "version": version],
                "instructions": instructions + traitsNote(),
            ])
        case "ping":
            return ok(id, [:])
        case "tools/list":
            return ok(id, ["tools": [tool] + controlTools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            if controlTools.contains(where: { ($0["name"] as? String) == name }) {
                return ok(id, ["content": callControl(name, args)])
            }
            guard name == "last_capture" else {
                return fail(id, -32602, "Unknown tool: \(name)")
            }
            let count = max(1, min(5, (args["count"] as? NSNumber)?.intValue ?? 1))
            let dictation = (args["include_dictation"] as? NSNumber)?.boolValue ?? false
            return ok(id, ["content": lastCaptures(count: count, includeDictation: dictation)])
        default:
            return fail(id, -32601, "Method not found: \(method)")
        }
    }

    // ─── Traits the user approved (/point:reflect) ───────────────────────────

    /// The "## Traits" bullets from traits.md, without the evidence in trailing parentheses.
    /// Only what the user approved is in that file. Capped so it stays a short note.
    static func approvedTraits() -> [String] {
        let url = POINT_DIR.appendingPathComponent("traits.md")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var inTraits = false
        var out: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") { inTraits = line.lowercased() == "## traits"; continue }
            guard inTraits, line.hasPrefix("- ") else { continue }
            var trait = String(line.dropFirst(2))
            if trait.hasSuffix(")"), let open = trait.range(of: " (", options: .backwards) {
                trait = String(trait[..<open.lowerBound])
            }
            trait = trait.trimmingCharacters(in: .whitespaces)
            if !trait.isEmpty { out.append(String(trait.prefix(300))) }
            if out.count == 12 { break }
        }
        return out
    }

    static func traitsNote() -> String {
        let traits = approvedTraits()
        guard !traits.isEmpty else { return "" }
        return "\n\nStanding preferences this user approved in Point. Follow them unless they say otherwise:\n"
            + traits.map { "- " + $0 }.joined(separator: "\n")
    }

    // ─── Reading captures ─────────────────────────────────────────────────────

    static func lastCaptures(count: Int, includeDictation: Bool) -> [[String: Any]] {
        let dir = CAPTURES_DIR
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("point_") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }   // ids are timestamps

        var content: [[String: Any]] = []
        var found = 0
        for f in files.prefix(200) where found < count {
            guard let data = try? Data(contentsOf: f),
                  let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            var shot: URL?
            if let p = meta["screenshot"] as? String, !p.isEmpty {
                let local = dir.appendingPathComponent((p as NSString).lastPathComponent)
                if FileManager.default.fileExists(atPath: local.path) { shot = local }
            }
            if shot == nil && !includeDictation { continue }
            found += 1
            content.append(["type": "text", "text": describe(meta, screenshot: shot, index: found, of: count)])
            if let shot, let jpeg = jpeg(shot, maxSide: 1568) {
                content.append(["type": "image", "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"])
            }
        }
        if found == 0 {
            content.append(["type": "text", "text": includeDictation
                ? "The user has no Point captures yet. To make one, they hold their trigger key (Left Control by default) and talk."
                : "The user has no Point captures with a screenshot yet. To make one, they hold their trigger key (Left Control by default), talk, and draw a loop around something on screen."])
        }
        return content
    }

    private static func describe(_ meta: [String: Any], screenshot: URL?, index: Int, of total: Int) -> String {
        let said = (meta["reference"] as? String ?? meta["transcript"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = [total > 1 ? "Point capture \(index) (newest first)" : "Point capture"]
        lines.append(said.isEmpty ? "Said: (nothing, just the mark)" : "Said: \"\(said)\"")
        if let app = meta["app"] as? String, !app.isEmpty { lines.append("App in front: \(app)") }
        if let iso = meta["created_at"] as? String, let date = ISO8601DateFormatter().date(from: iso) {
            let abs = DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
            let rel = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
            lines.append("When: \(abs) (\(rel))")
        }
        if let screenshot {
            lines.append("Screenshot file: \(screenshot.path)")
            lines.append("The red loop or rectangle on the screenshot marks what the user means by \"this\". The words may contain dictation mistakes, especially in product and code names.")
        } else {
            lines.append("No screenshot: this was plain dictation.")
        }
        return lines.joined(separator: "\n")
    }

    /// A downscaled JPEG of the screenshot, small enough to pass to a model.
    private static func jpeg(_ url: URL, maxSide: Int) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
