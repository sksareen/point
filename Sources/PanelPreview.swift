// `Point --render-panels=<folder>`: draws the Today and Week panels from made-up data
// (HubData.samples) into PNG files, without starting the app. For looking at a panel while
// working on it. The pictures use this Mac's text size and window tint.

import SwiftUI

enum PanelPreview {
    static func render(to folder: String) {
        _ = NSApplication.shared
        // Run outside the app bundle, the settings live under the app's name: borrow the look.
        if Bundle.main.bundleIdentifier != "com.sksareen.point", let real = UserDefaults(suiteName: "com.sksareen.point") {
            for key in ["hubTint", Ask.textScaleKey, "hubFont", "hubPalette"] {
                if let value = real.object(forKey: key) { UserDefaults.standard.set(value, forKey: key) }
            }
        }
        HubFonts.register()
        // `--appearance=light` or `dark`: draw Ice tangerine's day or night look.
        if let a = CommandLine.arguments.first(where: { $0.hasPrefix("--appearance=") }) { Ice.forced = a.hasSuffix("dark") }
        let dir = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let width = CGFloat(UserDefaults.standard.object(forKey: "previewWidth") as? Double ?? 604)
        MainActor.assumeIsolated {
            for (name, data) in HubData.samples {
                shot("today-top-\(name)", TodayTop(data: data), width: width, in: dir)
                shot("today-bottom-\(name)", TodayBottom(data: data), width: width, in: dir)
                shot("sheet-strip-\(name)", SheetStrip(data: data), width: width, in: dir)
                shot("week-\(name)", WeekView(data: data).frame(height: 1100), width: width, in: dir)
            }
            chat(in: dir, width: width)
            if UserDefaults.standard.object(forKey: "previewWindow") as? Bool ?? true { window(in: dir) }
        }
    }

    /// The whole window as it is built for real (header, box, each tab, the chat sheet), and the
    /// Captures and Settings window, at a typical and a wide size. Point's real list and notes show.
    @MainActor
    private static func window(in dir: URL) {
        let hub = StickyNoteController.shared
        let sizes: [(String, NSSize)] = [("narrow", NSSize(width: 440, height: 700)), ("wide", NSSize(width: 760, height: 820))]
        var tabs: [(String, StickyNoteController.Tab)] = [("today", .list), ("week", .week), ("notes", .note)]
        if Journal.on { tabs.append(("journal", .journal)) }
        if Gita.on { tabs.append(("geeta", .gita)) }
        if ProjectsModel.attic != nil { tabs.append(("projects", .projects)) }
        tabs.append(("captures", .captures))
        tabs.append(("chats", .status))
        for (sizeName, size) in sizes {
            for (name, t) in tabs {
                let path = dir.appendingPathComponent("window-\(name)-\(sizeName).png").path
                print("window-\(name)-\(sizeName): \(hub.renderOffscreen(t, size: size, to: path) ? "ok" : "failed")")
            }
            let path = dir.appendingPathComponent("window-chat-\(sizeName).png").path
            print("window-chat-\(sizeName): \(hub.renderOffscreen(.chat, size: size, chat: AnyView(AskView(session: sampleSession(), close: {})), to: path) ? "ok" : "failed")")
            let empty = dir.appendingPathComponent("window-chat-empty-\(sizeName).png").path
            print("window-chat-empty-\(sizeName): \(hub.renderOffscreen(.chat, size: size, chat: AnyView(AskStartView()), to: empty) ? "ok" : "failed")")
        }
        for (name, tab) in [("captures", PointTab.captures), ("settings", PointTab.settings)] {
            let model = WindowModel()
            model.tab = tab
            snap("window-\(name)", AnyView(PointRootView().environmentObject(model).environmentObject({ CaptureStore.shared.reload(); return CaptureStore.shared }())), size: NSSize(width: 860, height: 640), in: dir)
        }
    }

    /// The chat sheet with made-up turns, and the empty new chat, drawn in an off-screen window
    /// (a scroll view and a text field don't draw in a plain picture).
    @MainActor
    private static func chat(in dir: URL, width: CGFloat) {
        snap("chat", AnyView(AskView(session: sampleSession(), close: {})), size: NSSize(width: width, height: 1000), in: dir)
        snap("chat-empty", AnyView(AskStartView()), size: NSSize(width: width, height: 620), in: dir)
    }

    @MainActor
    private static func sampleSession() -> AskSession {
        let s = AskSession(app: nil)
        var one = Ask.Turn(question: "How should I plan tomorrow so the long run and the deck both get done?")
        one.answer = """
        ## A plan for tomorrow

        Put the **long run** first, while the day is quiet, then give the deck one *protected* block.

        1. Run at 7:00, back by 8:30.
        2. Deck from 9:30 to 11:30, notifications off.
           - Outline first
           - Then the three charts
        3. Calls after lunch.

        > Keep the afternoon light: you said last week that two deep blocks in a day never happen.

        | Block | Time | Mission |
        |---|---|---|
        | Run | 7:00 | Marathon |
        | Deck | 9:30 | Day job |

        Start the timer with `focus: deck | 120`:

        ```swift
        let plan = ["run", "deck", "calls"]
        ```

        Sources:
        - [Training plan](https://example.com/plan)
        - [Calendar](https://example.com/cal)
        """
        one.done = true
        var two = Ask.Turn(question: "And if it rains?")
        two.status = "Looking at the forecast…"
        s.turns = [one, two]
        return s
    }

    @MainActor
    private static func snap(_ name: String, _ view: AnyView, size: NSSize, in dir: URL) {
        let ground = StickyNoteController.ground ?? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1)
        let host = NSHostingView(rootView: view.background(Color(nsColor: ground)))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("\(name): nothing to draw"); return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: dir.appendingPathComponent(name + ".png"))
        print("\(name): \(Int(size.width)) x \(Int(size.height))")
    }

    @MainActor
    private static func shot<V: View>(_ name: String, _ view: V, width: CGFloat, in dir: URL) {
        let tint = StickyNoteController.ground ?? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1)
        let framed = view.frame(width: width, alignment: .topLeading).background(Color(nsColor: tint))
        let renderer = ImageRenderer(content: framed)
        renderer.scale = 2
        guard let image = renderer.nsImage, image.size.height >= 1, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
            print("\(name): nothing to draw")
            return
        }
        try? png.write(to: dir.appendingPathComponent(name + ".png"))
        print("\(name): \(Int(image.size.width)) x \(Int(image.size.height))")
    }
}
