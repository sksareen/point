// `Point --render-panels=<folder>`: draws the Today and Week panels from made-up data
// (HubData.samples) into PNG files, without starting the app. For looking at a panel while
// working on it. The pictures use this Mac's text size and window tint.

import SwiftUI

enum PanelPreview {
    static func render(to folder: String) {
        _ = NSApplication.shared
        // Run outside the app bundle, the settings live under the app's name: borrow the look.
        if Bundle.main.bundleIdentifier != "com.sksareen.point", let real = UserDefaults(suiteName: "com.sksareen.point") {
            for key in ["hubTint", Ask.textScaleKey] {
                if let value = real.object(forKey: key) { UserDefaults.standard.set(value, forKey: key) }
            }
        }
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
        }
    }

    @MainActor
    private static func shot<V: View>(_ name: String, _ view: V, width: CGFloat, in dir: URL) {
        let tint = StickyNoteController.tint ?? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1)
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
