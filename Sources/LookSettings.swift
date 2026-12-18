// The look settings Point's chat may change itself ("make the dot green", "bigger text"):
// cosmetic only. Nothing here touches privacy, keys, what is recorded or sent.
// Ask Point lists them in its prompt with their current values; an answer changes one with a
// line ⟦set: name = value⟧, which AskController hands to `apply`.

import Cocoa

enum LookSettings {
    struct Setting {
        let name: String
        let help: String          // what the value means, for the prompt
        let get: () -> String
        let set: (String) -> Bool // false: the value made no sense
    }

    private static func number(_ v: String) -> Double? {
        Double(v.trimmingCharacters(in: CharacterSet(charactersIn: " %xpt×")).replacingOccurrences(of: ",", with: "."))
    }
    private static func bool(_ v: String) -> Bool? {
        switch v.lowercased().trimmingCharacters(in: .whitespaces) {
        case "on", "true", "yes", "1": return true
        case "off", "false", "no", "0": return false
        default: return nil
        }
    }
    /// "#22aa88", "34,170,136", or a plain colour name.
    static func color(_ v: String) -> NSColor? {
        let s = v.lowercased().trimmingCharacters(in: .whitespaces)
        let names: [String: (Double, Double, Double)] = [
            "red": (1, 0.23, 0.19), "orange": (1, 0.58, 0), "amber": (1, 0.71, 0.12), "yellow": (1, 0.84, 0.04),
            "green": (0.2, 0.78, 0.35), "teal": (0.19, 0.69, 0.6), "mint": (0, 0.78, 0.75), "cyan": (0.2, 0.68, 0.9),
            "blue": (0.33, 0.56, 1), "indigo": (0.35, 0.34, 0.84), "purple": (0.69, 0.32, 0.87), "pink": (1, 0.18, 0.33),
            "white": (1, 1, 1), "gray": (0.56, 0.56, 0.58), "grey": (0.56, 0.56, 0.58), "black": (0.08, 0.08, 0.09),
            "navy": (0.1, 0.16, 0.36), "brown": (0.64, 0.52, 0.37),
        ]
        if let c = names[s] { return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1) }
        var hex = s.hasPrefix("#") ? String(s.dropFirst()) : s
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        if hex.count == 6, let n = UInt32(hex, radix: 16) {
            return NSColor(srgbRed: Double((n >> 16) & 0xff) / 255, green: Double((n >> 8) & 0xff) / 255, blue: Double(n & 0xff) / 255, alpha: 1)
        }
        let parts = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 3 {
            let k = parts.contains { $0 > 1 } ? 255.0 : 1.0
            return NSColor(srgbRed: parts[0] / k, green: parts[1] / k, blue: parts[2] / k, alpha: 1)
        }
        return nil
    }
    static func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        return String(format: "#%02x%02x%02x", Int(s.redComponent * 255), Int(s.greenComponent * 255), Int(s.blueComponent * 255))
    }

    private static func slider(_ name: String, _ d: DotSetting, _ help: String) -> Setting {
        Setting(name: name, help: "\(help) (\(d.range.lowerBound)…\(d.range.upperBound))",
                get: { String(format: "%g", (d.value * 100).rounded() / 100) },
                set: { v in guard let n = number(v) else { return false }; d.value = n; return true })
    }

    static let all: [Setting] = [
        Setting(name: "weather_place", help: "the city Point checks the weather for",
                get: { LiveFacts.place?.name ?? "not set" },
                set: { v in
                    DispatchQueue.global().async { if let p = LiveFacts.geocode(v) { LiveFacts.place = p } }
                    return true }),
        Setting(name: "dot_shown", help: "show the dot beside the cursor: on/off",
                get: { CompanionDot.enabled ? "on" : "off" },
                set: { v in guard let b = bool(v) else { return false }; CompanionDot.enabled = b; return true }),
        Setting(name: "dot_color", help: "the dot's colour: a name or #hex",
                get: { hex(CompanionDot.color) },
                set: { v in guard let c = color(v) else { return false }; CompanionDot.color = c; return true }),
        slider("dot_size", CompanionDot.size, "dot diameter in points"),
        slider("dot_text_size", CompanionDot.textSize, "size of the words beside the dot, points"),
        slider("dot_follow", CompanionDot.follow, "how closely it follows the pointer: low floaty, 1 glued"),
        slider("dot_distance", CompanionDot.distance, "points from the pointer tip"),
        slider("dot_position", CompanionDot.clock, "where it sits around the pointer, as on a clock face"),
        slider("dot_glow", CompanionDot.glow, "glow strength"),
        slider("dot_pulse", CompanionDot.pulse, "how much it grows while listening"),
        slider("dot_swim_after", CompanionDot.swimAfter, "seconds the mouse rests before the dot swims to get your attention; 0 is off"),
        Setting(name: "dot_drifts", help: "drift and breathe on its own: on/off",
                get: { CompanionDot.drifts ? "on" : "off" },
                set: { v in guard let b = bool(v) else { return false }; CompanionDot.drifts = b; return true }),
        Setting(name: "window_color", help: "colour washed over Point's window: a name, #hex, or none",
                get: { StickyNoteController.tint.map(hex) ?? "none" },
                set: { v in
                    if ["none", "off", "clear", "glass", "default"].contains(v.lowercased().trimmingCharacters(in: .whitespaces)) {
                        StickyNoteController.tint = nil; return true
                    }
                    guard let c = color(v) else { return false }; StickyNoteController.tint = c; return true }),
        Setting(name: "window_theme", help: "a named look for Point's window: " + StickyNoteController.themes.map(\.name).joined(separator: ", "),
                get: { StickyNoteController.theme ?? "custom" },
                set: { v in StickyNoteController.setTheme(v) }),
        Setting(name: "window_font", help: "the typeface in Point's window: newsreader (Newsreader titles, Hanken Grotesk text), rounded, plain, serif or mono",
                get: { StickyNoteController.typeface.rawValue },
                set: { v in
                    let s = v.lowercased()
                    let pick: StickyNoteController.Typeface? = s.contains("newsreader") || s.contains("hanken") || s.contains("pair") ? .pair
                        : s.contains("serif") && !s.contains("sans") ? .serif
                        : s.contains("mono") || s.contains("code") ? .mono
                        : s.contains("round") ? .rounded
                        : s.contains("plain") || s.contains("system") || s.contains("sans") ? .plain : s.contains("default") ? .pair : nil
                    guard let pick else { return false }
                    StickyNoteController.typeface = pick; return true }),
        Setting(name: "tab_order", help: "the order of the tab words in Point's window, names separated by commas (any left out keep their order after them)",
                get: { StickyNoteController.jumpOrder.map(\.name).joined(separator: ", ") },
                set: { v in StickyNoteController.setTabOrder(v.components(separatedBy: ",")) }),
        Setting(name: "window_opacity", help: "how solid Point's window is (0.4…1)",
                get: { String(format: "%g", StickyNoteController.opacity) },
                set: { v in guard var n = number(v) else { return false }; if n > 1 { n /= 100 }
                    StickyNoteController.opacity = min(max(n, 0.4), 1); return true }),
        Setting(name: "window_docked", help: "Point's window slides out from the right edge: on/off",
                get: { StickyNoteController.docked ? "on" : "off" },
                set: { v in guard let b = bool(v) else { return false }; StickyNoteController.docked = b; return true }),
        Setting(name: "window_floats", help: "Point's window floats above other windows: on/off",
                get: { Ask.floats ? "on" : "off" },
                set: { v in guard let b = bool(v) else { return false }; Ask.floats = b; return true }),
        Setting(name: "list_view", help: "how Today's list is ordered: next (what to do next on top), day or mission",
                get: { StickyNoteController.listOrder.rawValue },
                set: { v in
                    let s = v.lowercased()
                    if s.contains("next") { StickyNoteController.listOrder = .next }
                    else if s.contains("mission") { StickyNoteController.listOrder = .mission }
                    else if s.contains("day") || s.contains("date") { StickyNoteController.listOrder = .day }
                    else { return false }
                    return true }),
        Setting(name: "list_filter", help: "which to-dos Today's list shows: all, or one label (a mission, Maintenance or Misc)",
                get: { StickyNoteController.missionFilter ?? "all" },
                set: { v in
                    if ["all", "everything", "none", "off"].contains(v.lowercased().trimmingCharacters(in: .whitespaces)) {
                        StickyNoteController.missionFilter = nil; return true
                    }
                    guard let name = Missions.resolve(v) else { return false }
                    StickyNoteController.missionFilter = name; return true }),
        Setting(name: "text_size", help: "text size in Point's window, as a multiple (0.7…2.2)",
                get: { String(format: "%g", Ask.textScale) },
                set: { v in guard let n = number(v) else { return false }
                    UserDefaults.standard.set(min(max(n, 0.7), 2.2), forKey: Ask.textScaleKey)
                    NotificationCenter.default.post(name: Ask.textScaleChanged, object: nil); return true }),
    ]

    /// For the prompt: every setting with its value now.
    static func promptSection() -> String {
        "\nPoint's look, which you may change when they ask (one line each, exactly like ⟦set: name = value⟧, " +
        "then say in a few words what you changed):\n" +
        all.map { "- \($0.name) = \($0.get()): \($0.help)" }.joined(separator: "\n") + "\n"
    }

    /// ⟦set: name = value⟧ lines in an answer.
    static func directives(_ answer: String) -> [(String, String)] {
        guard answer.contains("⟦") else { return [] }
        let re = try! NSRegularExpression(pattern: #"⟦\s*set\s*:\s*([a-z_]+)\s*[=:]\s*([^⟧]+?)\s*⟧"#, options: .caseInsensitive)
        let ns = answer as NSString
        return re.matches(in: answer, range: NSRange(location: 0, length: ns.length)).map {
            (ns.substring(with: $0.range(at: 1)).lowercased(), ns.substring(with: $0.range(at: 2)))
        }
    }

    /// Apply them; the names of the ones that didn't take.
    @discardableResult
    static func apply(_ changes: [(String, String)]) -> [String] {
        changes.compactMap { name, value in
            guard let s = all.first(where: { $0.name == name }), s.set(value) else { return name }
            return nil
        }
    }
}
