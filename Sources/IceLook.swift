// Ice tangerine: Point's default look. Navy ink with baby blue and a tangerine spark, one set of
// colours for night (dark appearance) and one for day, following the Mac's appearance. Titles in
// Newsreader Light, everything else in Hanken Grotesk, both bundled (Fonts/, OFL) and registered
// at launch for this process only. If they fail to register, the system font stands in.
//
// The tokens: ground (the window), field (inputs and cards), hairline, ink, soft ink, primary
// (buttons, checked boxes, selection, links, what needs attention) with its own text colour, and
// spark, used sparingly: the selected tab's underline, the voice circle, the recording dot, a
// chat waiting on you, and one primary action.

import AppKit
import SwiftUI
import CoreText

enum Ice {
    struct Set {
        let ground, field, lift, hairline, ink, soft, faint, primary, onPrimary, spark: NSColor
    }

    private static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: a)
    }

    /// A surface: the main colour at a strength over the ground, worked out to one solid colour so
    /// a card over a card, or a popover over text, never lets what is under it through.
    private static func tint(_ main: UInt32, _ a: CGFloat, over ground: UInt32) -> NSColor {
        func c(_ v: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((v >> shift) & 0xff) / 255 }
        func mix(_ shift: UInt32) -> CGFloat { c(main, shift) * a + c(ground, shift) * (1 - a) }
        return NSColor(srgbRed: mix(16), green: mix(8), blue: mix(0), alpha: 1)
    }

    // The approved mock-up's tokens: night ground #0e2a47, text #f2f8fd, main #bfe3fa; day ground
    // #f7fafc, text and main #0e2a47; the spark #ff8a3d in both. Surfaces are the main colour at
    // 7% and 13% (day 4.5% and 9%), hairlines at 14% (day 12%); secondary text is the text colour
    // at 62% (day 66%), receding marks at 40% (day 42%).
    static let night = Set(ground: hex(0x0e2a47), field: tint(0xbfe3fa, 0.07, over: 0x0e2a47), lift: tint(0xbfe3fa, 0.13, over: 0x0e2a47),
                           hairline: tint(0xbfe3fa, 0.14, over: 0x0e2a47), ink: hex(0xf2f8fd), soft: hex(0xf2f8fd, 0.62),
                           faint: hex(0xf2f8fd, 0.4), primary: hex(0xbfe3fa), onPrimary: hex(0x0e2a47), spark: hex(0xff8a3d))
    static let day = Set(ground: hex(0xf7fafc), field: tint(0x0e2a47, 0.045, over: 0xf7fafc), lift: tint(0x0e2a47, 0.09, over: 0xf7fafc),
                         hairline: tint(0x0e2a47, 0.12, over: 0xf7fafc), ink: hex(0x0e2a47), soft: hex(0x0e2a47, 0.66),
                         faint: hex(0x0e2a47, 0.42), primary: hex(0x0e2a47), onPrimary: hex(0xf7fafc), spark: hex(0xff8a3d))

    /// The palette is on (the default). Picking another theme or colour in Settings turns it off.
    static var on: Bool {
        get { forced != nil || UserDefaults.standard.string(forKey: "hubPalette") == "ice" }
        set {
            if newValue { UserDefaults.standard.set("ice", forKey: "hubPalette") }
            else { UserDefaults.standard.removeObject(forKey: "hubPalette") }
        }
    }

    /// For the off-screen pictures: draw day or night whatever the Mac is set to.
    static var forced: Bool?

    static var isNight: Bool {
        if let forced { return forced }
        return NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .aqua
    }

    static var now: Set { isNight ? night : day }

    private static var watch: NSKeyValueObservation?

    /// Once at launch: the fonts, the one-time move to this look, and redraw when the Mac flips
    /// between light and dark.
    static func atLaunch() {
        HubFonts.register()
        let d = UserDefaults.standard
        if !d.bool(forKey: "iceTangerineMigrated") {
            d.set(true, forKey: "iceTangerineMigrated")
            on = true
            // A saved Rounded or plain choice moves to the new pair, once; serif and mono stay.
            let saved = d.string(forKey: "hubFont")
            if saved == nil || saved == "rounded" || saved == "plain" { d.set("pair", forKey: "hubFont") }
        }
        watch = NSApp.observe(\.effectiveAppearance, options: [.new]) { _, _ in
            DispatchQueue.main.async { if on { StickyNoteController.shared.applyLook() } }
        }
    }
}

/// The two bundled faces. Both are variable fonts (weight, and optical size for Newsreader); each
/// weight is one of the file's named instances, so Regular, Medium and SemiBold come from one file.
enum HubFonts {
    static let sansFamily = "Hanken Grotesk"
    static let titleFamily = "Newsreader"
    private(set) static var ready = false
    private static var cache: [String: NSFont] = [:]

    /// Where the font files are: the app bundle's Resources/Fonts, or Fonts/ beside the build.
    private static var folders: [URL] {
        var out: [URL] = []
        if let r = Bundle.main.resourceURL { out.append(r.appendingPathComponent("Fonts")) }
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            out.append(exe.deletingLastPathComponent().appendingPathComponent("../Resources/Fonts").standardized)
            out.append(exe.deletingLastPathComponent().appendingPathComponent("Fonts"))
        }
        return out
    }

    static func register() {
        guard !ready else { return }
        let fm = FileManager.default
        for dir in folders {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            let fonts = files.filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
            guard !fonts.isEmpty else { continue }
            for url in fonts {
                var error: Unmanaged<CFError>?
                if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                    // Already registered (a second call) is fine; anything else is logged.
                    let e = error?.takeRetainedValue()
                    if let e, CFErrorGetCode(e) != CTFontManagerError.alreadyRegistered.rawValue {
                        NSLog("Point: could not register font \(url.lastPathComponent): \(e)")
                    }
                }
            }
            break
        }
        ready = make(sansFamily, 12, 400, opsz: false) != nil && make(titleFamily, 12, 300, opsz: true) != nil
        if !ready { NSLog("Point: bundled fonts not found; using the system font") }
    }

    /// The pair is the chosen typeface and the files registered.
    static var active: Bool { ready && StickyNoteController.typeface == .pair }

    /// The named instances inside the variable files, by weight. SwiftUI keeps a font asked for by
    /// one of these names; a font built from axis values it quietly swaps for the system's.
    private static let sansNames: [CGFloat: String] = [
        300: "HankenGrotesk-Regular_Light", 400: "HankenGrotesk-Regular", 500: "HankenGrotesk-Regular_Medium",
        600: "HankenGrotesk-Regular_SemiBold", 700: "HankenGrotesk-Regular_Bold",
    ]
    private static let titleNames: [CGFloat: String] = [
        300: "NewsreaderRoman-Light", 400: "Newsreader16pt-Regular", 500: "NewsreaderRoman-Medium",
        600: "NewsreaderRoman-SemiBold", 700: "NewsreaderRoman-Bold",
    ]

    static func name(title: Bool, _ weight: CGFloat) -> String? { (title ? titleNames : sansNames)[weight] }

    private static func make(_ family: String, _ size: CGFloat, _ weight: CGFloat, opsz: Bool) -> NSFont? {
        let key = "\(family)|\(size)|\(weight)"
        if let f = cache[key] { return f }
        guard let name = name(title: family == titleFamily, weight), let f = NSFont(name: name, size: size), f.familyName == family else { return nil }
        cache[key] = f
        return f
    }

    static func number(_ w: NSFont.Weight) -> CGFloat {
        let r = w.rawValue
        if r < NSFont.Weight.regular.rawValue - 0.01 { return 300 }
        if r < NSFont.Weight.medium.rawValue - 0.01 { return 400 }
        if r < NSFont.Weight.semibold.rawValue - 0.01 { return 500 }
        if r < NSFont.Weight.bold.rawValue - 0.01 { return 600 }
        return 700
    }

    static func number(_ w: Font.Weight) -> CGFloat {
        switch w {
        case .ultraLight, .thin, .light: 300
        case .medium: 500
        case .semibold: 600
        case .bold, .heavy, .black: 700
        default: 400
        }
    }

    /// Hanken Grotesk at a weight, or nil when the pair is off.
    static func sans(_ size: CGFloat, _ weight: CGFloat) -> NSFont? { active ? make(sansFamily, size, weight, opsz: false) : nil }
    /// Newsreader Light (or Regular for weight above light), or nil when the pair is off.
    static func title(_ size: CGFloat, _ weight: CGFloat = 300) -> NSFont? { active ? make(titleFamily, size, weight, opsz: true) : nil }
}

extension Font {
    /// The window's body face: Hanken Grotesk when the pair is on, else the system font. A
    /// design asked for by name (mono for code, serif, rounded) stays the system's.
    static func hub(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil) -> Font {
        if design == nil || design == .default, HubFonts.active, let name = HubFonts.name(title: false, HubFonts.number(weight)) {
            return .custom(name, fixedSize: size)
        }
        if let design { return .system(size: size, weight: weight, design: design) }
        return .system(size: size, weight: weight)
    }

    /// Titles: Newsreader Light when the pair is on, else the system font at the given weight.
    static func hubTitle(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        if HubFonts.active, let name = HubFonts.name(title: true, 300) { return .custom(name, fixedSize: size) }
        return .system(size: size, weight: weight)
    }
}
