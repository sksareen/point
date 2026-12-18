// The to-do list on paper: what's open, with a box to tick by hand, then what was finished in the
// last few days. Sent to the Brother printer if there is one, else the Mac's default printer.

import Cocoa
import CoreText

enum ListPrint {
    /// Finished items stay on the sheet for today and this many days before it.
    static let recentDays = 2

    // ─── What goes on the sheet ────────────────────────────────────────────────

    struct Sheet {
        /// What's open, then what was finished lately; each by mission (by day with no missions).
        var todo: [(name: String, items: [String])] = []
        var done: [(name: String, items: [String])] = []
    }

    static func sheet(from text: String, now: Date = Date()) -> Sheet {
        let ticks = Reps.tickDays()
        let entries = Reps.entries(in: text)
        let since = ListPlan.heading(for: Calendar.current.date(byAdding: .day, value: -recentDays, to: now) ?? now)
        // Finished: by the day Point saw the tick; an item it never saw ticked goes by its heading.
        let finished = entries.filter { e in
            guard e.ticked else { return false }
            let tick = ticks[Reps.id(e.text, page: e.page)] ?? ""
            let day = tick.isEmpty ? e.page : tick
            return day.count == 10 && day >= since
        }
        return Sheet(todo: grouped(entries.filter(\.open), now: now), done: grouped(finished, now: now))
    }

    private static func grouped(_ entries: [Reps.Entry], now: Date) -> [(name: String, items: [String])] {
        var out: [(name: String, items: [String])] = []
        let missions = Missions.all()
        if !missions.isEmpty {
            let names = Missions.labelNames(missions)
            var rest = entries
            for name in names {
                let mine = rest.filter { Missions.label(for: $0.text, names: names) == name }
                rest.removeAll { Missions.label(for: $0.text, names: names) == name }
                if !mine.isEmpty { out.append((name, mine.map(\.text))) }
            }
            if !rest.isEmpty { out.append(("Not sorted yet", rest.map(\.text))) }
        } else {
            for e in entries {
                let name = dayName(e.page, now: now)
                if out.last?.name == name { out[out.count - 1].items.append(e.text) }
                else { out.append((name, [e.text])) }
            }
        }
        return out
    }

    private static func dayName(_ heading: String, now: Date) -> String {
        if heading == ListPlan.heading(for: now) { return "Today" }
        if let y = Calendar.current.date(byAdding: .day, value: -1, to: now), heading == ListPlan.heading(for: y) { return "Yesterday" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: heading) else { return heading }
        f.dateFormat = "EEE, MMM d"
        return f.string(from: d)
    }

    // ─── The page ──────────────────────────────────────────────────────────────

    private static func attributed(_ sheet: Sheet, now: Date, scale: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func line(_ s: String, size: CGFloat, bold: Bool = false, grey: Bool = false, before: CGFloat = 0, after: CGFloat = 4, hang: CGFloat = 0) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = before * scale
            p.paragraphSpacing = after * scale
            p.headIndent = hang * scale
            p.tabStops = [NSTextTab(textAlignment: .left, location: hang * scale)]
            out.append(NSAttributedString(string: s + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: size * scale, weight: bold ? .bold : .regular),
                .foregroundColor: grey ? NSColor(white: 0.4, alpha: 1) : NSColor.black,
                .paragraphStyle: p]))
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE, MMMM d"
        line("To-do", size: 26, bold: true, after: 0)
        line(f.string(from: now), size: 12, grey: true, after: 4)
        func part(_ title: String, _ groups: [(name: String, items: [String])], box: String, size: CGFloat, grey: Bool) {
            line(title, size: 15, bold: true, before: 14, after: 0)
            for group in groups {
                line(group.name.uppercased(), size: 10, bold: true, grey: grey, before: 9, after: 3)
                for item in group.items { line(box + "\t" + item, size: size, grey: grey, after: 3.5, hang: 21) }
            }
        }
        if sheet.todo.isEmpty { line("Nothing open.", size: 13, before: 14) }
        else { part("To do", sheet.todo, box: "☐", size: 13, grey: false) }
        if !sheet.done.isEmpty { part("Finished", sheet.done, box: "☑", size: 11.5, grey: true) }
        return out
    }

    // ─── Fitting one page ──────────────────────────────────────────────────────

    /// Draws into one or two columns (or only measures, with no context). True if all of it went in.
    @discardableResult
    private static func lay(_ words: NSAttributedString, columns: Int, in area: CGRect, on context: CGContext?) -> Bool {
        let framesetter = CTFramesetterCreateWithAttributedString(words)
        let gap: CGFloat = 24
        let width = (area.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        var at = 0
        for i in 0..<columns where at < words.length {
            let rect = CGRect(x: area.minX + CGFloat(i) * (width + gap), y: area.minY, width: width, height: area.height)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: at, length: 0), CGPath(rect: rect, transform: nil), nil)
            if let context { CTFrameDraw(frame, context) }
            at += CTFrameGetVisibleStringRange(frame).length
        }
        return at >= words.length
    }

    /// The sheet as a PDF of exactly one page. A longer list gets two columns, then smaller type.
    /// Main thread.
    static func pdf(now: Date = Date()) -> Data? {
        guard let text = ListPlan.readForEdit() else { return nil }
        let content = sheet(from: text, now: now)
        var box = CGRect(origin: .zero, size: NSPrintInfo.shared.paperSize)
        let area = box.insetBy(dx: 48, dy: 44)

        let tries: [(columns: Int, scale: CGFloat)] = [(1, 1), (1, 0.92), (1, 0.85), (2, 0.92), (2, 0.85), (2, 0.78), (2, 0.7),
                                                       (2, 0.62), (2, 0.54), (2, 0.46), (2, 0.38), (2, 0.3), (2, 0.22)]
        var pick = (words: attributed(content, now: now, scale: 1), columns: 1)
        for t in tries {
            pick = (attributed(content, now: now, scale: t.scale), t.columns)
            if lay(pick.words, columns: pick.columns, in: area, on: nil) { break }
        }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        lay(pick.words, columns: pick.columns, in: area, on: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    // ─── Printing ──────────────────────────────────────────────────────────────

    private static func run(_ tool: String, _ arguments: [String]) -> (ok: Bool, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.environment = ["LANG": "C"]
        let out = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (false, "") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(data: data, encoding: .utf8) ?? "")
    }

    /// The queue named like a Brother printer; nil leaves it to the Mac's default.
    static var brother: String? {
        run("/usr/bin/lpstat", ["-e"]).out.split(separator: "\n").map(String.init)
            .first { $0.lowercased().contains("brother") }
    }

    /// Hands the PDF to the Mac's print queue. Returns what to tell the user. Blocks briefly.
    static func send(_ pdf: Data) -> (ok: Bool, said: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("point-to-do.pdf")
        do { try pdf.write(to: file, options: .atomic) } catch { return (false, "Couldn’t make the page") }
        let queue = brother
        let sent = run("/usr/bin/lp", (queue.map { ["-d", $0] } ?? []) + ["-t", "To-do list", file.path])
        guard sent.ok else { return (false, "Couldn’t send it to the printer") }
        return (true, "Sent to \(queue ?? "your printer")")
    }

    /// From the Mac: make the sheet, send it, and say what happened.
    static func now(said: @escaping (String) -> Void) {
        guard let page = pdf() else { said("Couldn’t read the list"); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = send(page)
            DispatchQueue.main.async { said(result.said) }
        }
    }
}
