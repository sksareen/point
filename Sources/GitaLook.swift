// How the Geeta tab reads: a page like Apple Books, whatever Point's window looks like. A
// theme (Paper, Sepia, Night), a serif, a text size, line spacing and a reading width, each
// kept in UserDefaults and picked from the "Aa" button in the chapter header. ⌘I swaps Night
// for the last light theme and back while the tab is in front.

import SwiftUI

enum GitaTheme: String, CaseIterable, Identifiable {
    case paper, sepia, night
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    /// The page under the text.
    var page: Color { Self.rgb(self == .paper ? 0xFBF7EE : self == .sepia ? 0xF4ECD8 : 0x121212) }
    /// The reading text.
    var ink: Color { Self.rgb(self == .paper ? 0x2B2A26 : self == .sepia ? 0x5B4636 : 0xCFCAC0) }
    /// Transliteration, the chapter's Sanskrit name, commentary.
    var soft: Color { Self.rgb(self == .paper ? 0x6E675C : self == .sepia ? 0x86705A : 0x9A958B) }
    /// Verse numbers and small labels: a quiet warm brown, or old gold at night.
    var accent: Color { Self.rgb(self == .paper ? 0x9A6B3A : self == .sepia ? 0x96643A : 0xC2A06A) }
    /// The picked verse, a note's card, buttons: a slight tint of the page.
    var tint: Color { ink.opacity(self == .night ? 0.07 : 0.055) }
    var rule: Color { ink.opacity(0.1) }
    var faint: Color { ink.opacity(0.35) }
}

enum GitaFace: String, CaseIterable, Identifiable {
    case newYork, georgia, palatino, iowan, system
    var id: String { rawValue }
    var title: String {
        switch self { case .newYork: "New York"; case .georgia: "Georgia"; case .palatino: "Palatino"; case .iowan: "Iowan"; case .system: "San Francisco" }
    }
    /// Devanagari isn't in these faces: the system falls back to its own for the Sanskrit.
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        switch self {
        case .newYork: .system(size: size, weight: weight, design: .serif)
        case .system: .system(size: size, weight: weight)
        case .georgia: .custom("Georgia", size: size).weight(weight)
        case .palatino: .custom("Palatino", size: size).weight(weight)
        case .iowan: .custom("Iowan Old Style", size: size).weight(weight)
        }
    }
}

enum GitaSpacing: String, CaseIterable, Identifiable {
    case compact, normal, loose
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// Extra space between lines, as a share of the text size.
    var lines: CGFloat { self == .compact ? 0.18 : self == .normal ? 0.4 : 0.65 }
}

enum GitaWidth: String, CaseIterable, Identifiable {
    case narrow, medium, wide
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// The longest a line gets, and the margin it keeps from the tab's edges.
    var column: CGFloat { self == .narrow ? 520 : self == .medium ? 660 : 860 }
    var margin: CGFloat { self == .narrow ? 34 : self == .medium ? 26 : 18 }
}

enum GitaLook {
    static let themeKey = "gitaTheme"
    static let lightKey = "gitaLightTheme"   // where ⌘I goes back to from Night
    static let faceKey = "gitaFace"
    static let sizeKey = "gitaSize"
    static let spacingKey = "gitaSpacing"
    static let widthKey = "gitaWidth"

    static var theme: GitaTheme { GitaTheme(rawValue: UserDefaults.standard.string(forKey: themeKey) ?? "") ?? .paper }

    static func set(_ theme: GitaTheme) {
        UserDefaults.standard.set(theme.rawValue, forKey: themeKey)
        if theme != .night { UserDefaults.standard.set(theme.rawValue, forKey: lightKey) }
    }

    /// ⌘I: Night, or back to the light theme they had.
    static func toggleNight() {
        if theme == .night {
            set(GitaTheme(rawValue: UserDefaults.standard.string(forKey: lightKey) ?? "") ?? .paper)
        } else {
            set(.night)
        }
    }

    static let sizes: [Double] = [0.8, 0.9, 1.0, 1.1, 1.25, 1.4, 1.6, 1.8]
}

/// The "Aa" popover: size, theme, typeface, spacing and width, like Books.
struct GitaLookMenu: View {
    @AppStorage(GitaLook.themeKey) private var themeRaw = GitaTheme.paper.rawValue
    @AppStorage(GitaLook.faceKey) private var faceRaw = GitaFace.newYork.rawValue
    @AppStorage(GitaLook.sizeKey) private var size = 1.0
    @AppStorage(GitaLook.spacingKey) private var spacingRaw = GitaSpacing.normal.rawValue
    @AppStorage(GitaLook.widthKey) private var widthRaw = GitaWidth.medium.rawValue

    private var theme: GitaTheme { GitaTheme(rawValue: themeRaw) ?? .paper }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // A A: smaller, larger.
            HStack(spacing: 0) {
                sizeButton("A", 13, step: -1)
                Rectangle().fill(theme.rule).frame(width: 1, height: 22)
                sizeButton("A", 20, step: 1)
            }
            .background(theme.tint, in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 14) {
                ForEach(GitaTheme.allCases) { t in
                    Button { GitaLook.set(t) } label: {
                        VStack(spacing: 5) {
                            Circle().fill(t.page)
                                .overlay(Text("Aa").font(.system(size: 12, weight: .medium, design: .serif)).foregroundStyle(t.ink))
                                .overlay(Circle().strokeBorder(t == theme ? theme.accent : theme.rule, lineWidth: t == theme ? 2 : 1))
                                .frame(width: 38, height: 38)
                            Text(t.title).font(.system(size: 11)).foregroundStyle(theme.soft)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 0) {
                ForEach(GitaFace.allCases) { f in
                    Button { faceRaw = f.rawValue } label: {
                        HStack {
                            Text(f.title).font(f.font(15))
                            Spacer()
                            if f.rawValue == faceRaw { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.accent) }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(theme.tint, in: RoundedRectangle(cornerRadius: 10))

            row("Line spacing") {
                Picker("", selection: $spacingRaw) { ForEach(GitaSpacing.allCases) { Text($0.title).tag($0.rawValue) } }
            }
            row("Page width") {
                Picker("", selection: $widthRaw) { ForEach(GitaWidth.allCases) { Text($0.title).tag($0.rawValue) } }
            }
            Text("⌘I turns Night on and off").font(.system(size: 11)).foregroundStyle(theme.faint)
        }
        .padding(14)
        .frame(width: 260)
        .foregroundStyle(theme.ink)
        .background(theme.page)
        .environment(\.colorScheme, theme == .night ? .dark : .light)
    }

    private func sizeButton(_ label: String, _ points: CGFloat, step: Int) -> some View {
        let i = GitaLook.sizes.firstIndex { $0 >= size - 0.001 } ?? 2
        let to = min(max(i + step, 0), GitaLook.sizes.count - 1)
        return Button { size = GitaLook.sizes[to] } label: {
            Text(label).font(.system(size: points, design: .serif)).frame(maxWidth: .infinity, minHeight: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(to == i)
        .opacity(to == i ? 0.35 : 1)
        .help(step < 0 ? "Smaller text" : "Larger text")
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ picker: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.soft)
            picker().pickerStyle(.segmented).labelsHidden()
        }
    }
}
