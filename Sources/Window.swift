// The Point window: a time machine of every capture, plus Settings.
// Opened from the menu bar (Open Point… / Settings…). SwiftUI hosted in an NSWindow.

import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import ImageIO

// ─── Model ───────────────────────────────────────────────────────────────────

struct Capture: Identifiable, Hashable {
    let id: Int
    let date: Date
    let kind: String              // "dictation" | "circle" | "circle_failed" | "note" | "command"
    let transcript: String       // your correction if there is one, else what was heard
    let corrected: Bool
    let screenshot: URL?
    let audio: URL?
    let app: String?
    let timings: [String: Int]
    let metaURL: URL

    var icon: String {
        switch kind {
        case "circle": return "camera.viewfinder"
        case "circle_failed": return "exclamationmark.triangle"
        case "note": return "note.text"
        case "command": return "timer"
        default: return "waveform"
        }
    }
}

struct DayGroup: Identifiable {
    let day: Date
    let items: [Capture]
    var id: Date { day }
}

final class CaptureStore: ObservableObject {
    static let shared = CaptureStore()
    /// Post on the main queue after writing a capture to refresh any open window.
    static let didChange = Notification.Name("PointCapturesChanged")

    @Published private(set) var captures: [Capture] = []

    private init() {
        NotificationCenter.default.addObserver(forName: Self.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    func reload() {
        DispatchQueue.global(qos: .userInitiated).async {
            let out = Self.readAll()
            DispatchQueue.main.async { self.captures = out }
        }
    }

    /// Every capture in the folder, newest first. Any thread (the phone page reads it too).
    static func readAll() -> [Capture] {
            let dir = CAPTURES_DIR
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            let iso = ISO8601DateFormatter()
            var out: [Capture] = []
            // Only Point's own files: the folder can be one you chose, with other JSON in it.
            for f in files where f.pathExtension == "json" && f.lastPathComponent.hasPrefix("point_") {
                guard let data = try? Data(contentsOf: f),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = (obj["id"] as? NSNumber)?.intValue else { continue }
                let date = (obj["created_at"] as? String).flatMap(iso.date(from:))
                    ?? Date(timeIntervalSince1970: Double(id) / 1000)
                let shot = Self.resolve(obj["screenshot"] as? String, in: dir)
                let audio = Self.resolve(obj["audio"] as? String, in: dir)
                out.append(Capture(
                    id: id, date: date,
                    kind: (obj["kind"] as? String) ?? (shot != nil ? "circle" : "dictation"),
                    transcript: (obj["reference"] as? String) ?? (obj["transcript"] as? String) ?? "",
                    corrected: obj["reference"] is String,
                    screenshot: shot, audio: audio,
                    app: obj["app"] as? String,
                    timings: (obj["timings_ms"] as? [String: Int]) ?? [:],
                    metaURL: f))
            }
            out.sort { $0.date > $1.date }
            return out
    }

    /// Prefer the copy inside Point's captures folder (older entries were migrated
    /// from another location and still reference their original paths).
    private static func resolve(_ path: String?, in dir: URL) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        let name = (path as NSString).lastPathComponent.replacingOccurrences(of: "sauron_circle_", with: "point_")
        let local = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: local.path) { return local }
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    /// Moves a capture's files to the Trash (recoverable).
    func trash(_ c: Capture) {
        for url in [c.metaURL, c.screenshot, c.audio].compactMap({ $0 })
        where url.path.hasPrefix(CAPTURES_DIR.path) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        reload()
    }
}

// ─── Window ──────────────────────────────────────────────────────────────────

enum PointTab: Hashable { case captures, settings }

final class WindowModel: ObservableObject {
    @Published var tab: PointTab = .settings
}

final class PointWindowController {
    static let shared = PointWindowController()
    private var window: NSWindow?
    private let model = WindowModel()

    func close() { window?.performClose(nil) }

    /// The window as a PNG, drawn by the app itself, so agents can see it without screen recording.
    func snapshotPNG() -> (data: Data, size: NSSize)? {
        guard let view = window?.contentView, window?.isVisible == true,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return (png, view.bounds.size)
    }

    func show(_ tab: PointTab) {
        // Captures is a tab in Point's own window now; this window keeps Settings.
        if tab == .captures {
            StickyNoteController.shared.show(.captures)
            return
        }
        model.tab = tab
        if window == nil {
            let root = PointRootView()
                .environmentObject(model)
                .environmentObject(CaptureStore.shared)
            let w = NSWindow(contentViewController: NSHostingController(rootView: root))
            w.title = "Point"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 1000, height: 660))
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameAutosaveName("PointMainWindow")
            window = w
            paint(w)
            // The ground and the ink follow the hub's tint, as the hub does.
            NotificationCenter.default.addObserver(forName: StickyNoteController.changed, object: nil, queue: .main) { [weak self, weak w] _ in
                if let w { self?.paint(w) }
            }
        }
        CaptureStore.shared.reload()
        AppPresence.windowWillShow()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

extension PointWindowController {
    /// The hub's ground: its tint over the dark glass, or deep blue with no tint.
    static var ground: NSColor {
        StickyNoteController.ground ?? NSColor(srgbRed: 0x1a / 255, green: 0x29 / 255, blue: 0x47 / 255, alpha: 1)
    }

    fileprivate func paint(_ w: NSWindow) {
        w.backgroundColor = Self.ground
        w.appearance = NSAppearance(named: StickyNoteController.onLight ? .aqua : .darkAqua)
        w.titlebarAppearsTransparent = true
    }
}

struct PointRootView: View {
    @EnvironmentObject var model: WindowModel
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: HubLook.Space.xl) {
                tab("Settings", .settings)
                Spacer()
            }
            .padding(.horizontal, HubLook.margin).padding(.top, HubLook.Space.s).padding(.bottom, HubLook.Space.s)
            Group {
                switch model.tab {
                case .settings: SettingsView()
                default: CapturesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 780, minHeight: 480)
        .background(Color(nsColor: PointWindowController.ground))
        .tint(look.primary)
        .fontDesign(look.design)
        .foregroundStyle(look.ink)
    }

    /// A plain word; the one in front in full ink, with the tangerine underline under it.
    private func tab(_ title: String, _ which: PointTab) -> some View {
        let on = model.tab == which
        return Button { model.tab = which } label: {
            Text(title).font(.hub(size: HubLook.Size.body, weight: on ? HubLook.Weight.control : HubLook.Weight.body))
                .foregroundStyle(on ? look.ink : look.soft)
                .padding(.bottom, HubLook.Space.xs)
                .overlay(alignment: .bottom) { Rectangle().fill(on ? look.spark : .clear).frame(height: 1.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// ─── Captures (time machine) ─────────────────────────────────────────────────

private enum KindFilter: String, CaseIterable, Identifiable {
    case all = "All", screenshots = "Screenshots", dictation = "Dictation"
    var id: String { rawValue }
}

struct CapturesView: View {
    /// In Point's own window, a tab beside Today and the rest: too narrow for list and capture side by side.
    var compact = false
    @EnvironmentObject var store: CaptureStore
    /// Compact: a capture is open in the list's place.
    @State private var opened = false
    @ObservedObject private var look = HubLook.shared
    @State private var selection: Capture.ID?
    /// Set while Point picks the selection itself, so only a user's click or arrow key copies.
    @State private var autoSelecting = false
    @State private var query = ""
    @State private var filter: KindFilter = .all
    @FocusState private var listFocused: Bool

    /// ↑ or ↓: the capture before or after the selected one, in the order shown.
    private func step(_ by: Int) {
        let order = groups.flatMap(\.items).map(\.id)
        guard !order.isEmpty else { return }
        guard let now = selection, let i = order.firstIndex(of: now) else { selection = order.first; return }
        selection = order[min(max(i + by, 0), order.count - 1)]
    }

    private var filtered: [Capture] {
        store.captures.filter { c in
            switch filter {
            case .all: break
            case .screenshots: if c.screenshot == nil { return false }
            case .dictation: if c.screenshot != nil { return false }
            }
            return query.isEmpty
                || c.transcript.localizedCaseInsensitiveContains(query)
                || (c.app ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    private var groups: [DayGroup] {
        let cal = Calendar.current
        let byDay = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.date) }
        return byDay.keys.sorted(by: >).map { DayGroup(day: $0, items: byDay[$0] ?? []) }
    }

    private var selected: Capture? { store.captures.first { $0.id == selection } }

    /// The search, the filters and the captures by day.
    @ViewBuilder private var listColumn: some View {
        VStack(spacing: 0) {
            // Everything in this column lines up on the window's 20-point margin: 8 here and
            // 12 inside each field and row.
            VStack(alignment: .leading, spacing: HubLook.Space.s) {
                HStack(spacing: HubLook.Space.s) {
                    Image(systemName: "magnifyingglass").foregroundStyle(look.soft)
                    TextField("Search what you said, or an app", text: $query)
                        .textFieldStyle(.plain)
                }
                .font(.hub(size: HubLook.Size.body))
                .padding(.horizontal, HubLook.Space.m).frame(height: HubLook.field)
                .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.Corner.medium))
                HStack(spacing: HubLook.Space.xs) {
                    ForEach(KindFilter.allCases) { k in
                        let on = filter == k
                        Button { filter = k } label: {
                            Text(k.rawValue).font(.hub(size: HubLook.Size.secondary, weight: HubLook.Weight.control))
                                .foregroundStyle(on ? look.ink : look.soft)
                                .padding(.horizontal, HubLook.Space.m).frame(height: HubLook.control)
                                .background(on ? look.lift : .clear, in: RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
                        }
                        .buttonStyle(.hubCapsule)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .padding(HubLook.Space.s).padding(.top, HubLook.Space.xs)

            // A plain scrolling column rather than a List, so the selected row is the quiet
            // ink fill and not the system highlight. ↑ ↓ move the selection as before.
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { group in
                            HubLabel(dayTitle(group.day))
                                .padding(.horizontal, HubLook.Space.m).padding(.top, HubLook.Space.l).padding(.bottom, HubLook.Space.s)
                            ForEach(group.items) { c in
                                CaptureRow(capture: c)
                                    .padding(.horizontal, HubLook.Space.m).padding(.vertical, HubLook.rowPad)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selection == c.id ? look.fill : .clear,
                                                in: RoundedRectangle(cornerRadius: HubLook.Corner.medium))
                                    .contentShape(RoundedRectangle(cornerRadius: HubLook.Corner.medium))
                                    .onTapGesture { listFocused = true; selection = c.id; if compact { opened = true } }
                                    .contextMenu { contextMenu(for: c) }
                                    .id(c.id)
                            }
                        }
                    }
                    .padding(.horizontal, HubLook.Space.s).padding(.bottom, HubLook.Space.s)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(.upArrow) { step(-1); return .handled }
                .onKeyPress(.downArrow) { step(1); return .handled }
                .onChange(of: selection) { _, id in
                    guard let id else { return }
                    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { proxy.scrollTo(id) }
                    else { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
                }
            }
            .overlay {
                if filtered.isEmpty {
                    ContentUnavailableView(
                        store.captures.isEmpty ? "No captures yet" : "No matches",
                        systemImage: "hand.point.up.left",
                        description: Text(store.captures.isEmpty
                            ? "Hold \(TriggerKey.current.symbol) and talk. Draw a loop to add a screenshot."
                            : "Try a different search or filter."))
                }
            }
        }
    }

    @ViewBuilder private var detailColumn: some View {
        Group {
            if let c = selected {
                CaptureDetail(capture: c)
            } else {
                ContentUnavailableView("Select a capture", systemImage: "clock.arrow.circlepath",
                                       description: Text("Use ↑ ↓ to move through time."))
            }
        }
    }

    var body: some View {
        Group {
            if compact {
                // Point's window is narrow: the list, and a capture in its place once picked.
                if opened, let c = selected {
                    VStack(alignment: .leading, spacing: 0) {
                        Button { opened = false; listFocused = true } label: {
                            Label("All captures", systemImage: "chevron.left")
                                .font(.hub(size: HubLook.Size.secondary, weight: HubLook.Weight.control))
                                .foregroundStyle(look.soft)
                                .padding(.horizontal, HubLook.Space.m).frame(height: HubLook.control)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.hubCapsule)
                        .padding(.horizontal, HubLook.Space.s)
                        CaptureDetail(capture: c)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    listColumn
                }
            } else {
                HSplitView {
                    listColumn
                        .frame(minWidth: 300, idealWidth: 360, maxWidth: 520)
                    detailColumn
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear {
            listFocused = true
            if selection == nil, let first = filtered.first?.id { autoSelecting = true; selection = first }
        }
        .onChange(of: store.captures) { _, new in
            if let s = selection, !new.contains(where: { $0.id == s }) { autoSelecting = true; selection = new.first?.id }
        }
        .onChange(of: selection) { _, id in
            // Clicking (or arrowing to) a capture copies it, so it's ready to paste.
            if autoSelecting { autoSelecting = false; return }
            guard let id, let c = store.captures.first(where: { $0.id == id }) else { return }
            copyCapture(c)
            showToast(c.screenshot == nil ? "Copied" : "Copied words + screenshot")
        }
    }

    @ViewBuilder
    private func contextMenu(for c: Capture) -> some View {
        Button("Copy Transcript") { copy(c.transcript) }
        if let shot = c.screenshot {
            Button("Copy Screenshot Path") { copy(shot.path) }
            Button("Open Screenshot") { NSWorkspace.shared.open(shot) }
        }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([c.screenshot ?? c.metaURL]) }
        Divider()
        Button("Move to Trash", role: .destructive) { store.trash(c) }
    }

    private func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

/// A small decoded copy of a capture's screenshot, for list rows. Cached; decoded off the main thread.
enum CaptureThumb {
    private static let cache = NSCache<NSURL, NSImage>()

    /// `maxPixel` is the longest side. Reads only what it needs from the file, not the full image.
    static func make(_ url: URL, maxPixel: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    static func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    static func load(_ url: URL) async -> NSImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        let img = await Task.detached(priority: .userInitiated) { make(url, maxPixel: 240) }.value
        if let img { cache.setObject(img, forKey: url as NSURL) }
        return img
    }
}

/// The small screenshot at the end of a row. Its own view, so each row loads its own picture
/// whichever filter is showing: from the cache at once, else decoded off the main thread.
struct CaptureThumbView: View {
    let url: URL
    @State private var loaded: (url: URL, image: NSImage)?

    var body: some View {
        let image = loaded?.url == url ? loaded?.image : CaptureThumb.cached(url)
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: 64, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: HubLook.Corner.small))
        .overlay(RoundedRectangle(cornerRadius: HubLook.Corner.small).stroke(.quaternary))
        .task(id: url) {
            if let img = await CaptureThumb.load(url) { loaded = (url, img) }
        }
    }
}

struct CaptureRow: View {
    let capture: Capture

    var body: some View {
        HStack(alignment: .center, spacing: HubLook.Space.m) {
            Image(systemName: capture.icon)
                .foregroundStyle(capture.kind == "circle" ? HierarchicalShapeStyle.primary : .secondary)
                .frame(width: HubLook.Space.l)
            VStack(alignment: .leading, spacing: HubLook.Space.xs) {
                Text(capture.transcript.isEmpty ? "(no speech)" : capture.transcript)
                    .lineLimit(2)
                    .foregroundStyle(capture.transcript.isEmpty ? .secondary : .primary)
                Text([capture.date.formatted(date: .omitted, time: .shortened), capture.app]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.hub(size: HubLook.Size.secondary))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let shot = capture.screenshot { CaptureThumbView(url: shot) }
        }
        .font(.hub(size: HubLook.Size.body))
    }
}

final class AudioPlayback: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingURL: URL?
    private var player: AVAudioPlayer?

    func toggle(_ url: URL) {
        if playingURL == url { stop(); return }
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.delegate = self
        p.play()
        player = p
        playingURL = url
    }

    func stop() {
        player?.stop()
        player = nil
        playingURL = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { self.stop() }
    }
}

struct CaptureDetail: View {
    let capture: Capture
    @ObservedObject private var look = HubLook.shared
    @StateObject private var audio = AudioPlayback()
    @State private var image: NSImage?
    /// Non-nil while editing the transcript.
    @State private var draft: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HubLook.Space.l) {
                VStack(alignment: .leading, spacing: HubLook.Space.xs) {
                    Text(capture.date.formatted(date: .complete, time: .standard))
                        .font(.hubTitle(size: HubLook.Size.title, weight: HubLook.Weight.title))
                    if let app = capture.app {
                        Text("in \(app)").foregroundStyle(.secondary)
                    }
                }

                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: HubLook.radius))
                        .overlay(RoundedRectangle(cornerRadius: HubLook.radius).stroke(.quaternary))
                        .onDrag { capture.screenshot.map(screenshotDragProvider) ?? NSItemProvider() }
                        .onTapGesture { if let s = capture.screenshot { NSWorkspace.shared.open(s) } }
                        .help("Click to open full size. Drag to copy into another app.")
                } else if capture.kind == "circle_failed" {
                    Label("Screenshot failed (Screen Recording permission?)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }

                // The transcript on one card: 12 round it, body text at reading spacing.
                Group {
                    if let text = Binding($draft) {
                        TextEditor(text: text)
                            .font(.hub(size: HubLook.Size.body))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 90)
                    } else {
                        Text(capture.transcript.isEmpty ? "(no speech recognized)" : capture.transcript)
                            .font(.hub(size: HubLook.Size.body))
                            .lineSpacing(HubLook.leading(HubLook.Size.body))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(HubLook.Space.m)
                .background(look.fill, in: RoundedRectangle(cornerRadius: HubLook.Corner.large))

                HStack(spacing: HubLook.Space.s) {
                    if draft != nil {
                        Button("Save Correction") { saveCorrection() }
                        Button("Cancel") { draft = nil }
                    } else {
                        Button("Correct…") { draft = capture.transcript }
                        if capture.corrected {
                            Text("Corrected · kept during clean-up").font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: HubLook.Space.s) {
                    if let url = capture.audio {
                        Button {
                            audio.toggle(url)
                        } label: {
                            Label(audio.playingURL == url ? "Stop" : "Play recording",
                                  systemImage: audio.playingURL == url ? "stop.fill" : "play.fill")
                        }
                    }
                    Button("Copy Transcript") { copy(capture.transcript) }
                        .disabled(capture.transcript.isEmpty)
                    if let shot = capture.screenshot {
                        Button("Copy as Pasted") { copy(capture.transcript + "\n\n[Screenshot: \(shot.path)]") }
                    }
                    Spacer()
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([capture.screenshot ?? capture.metaURL])
                    }
                }

                if !timingSummary.isEmpty {
                    Text(timingSummary)
                        .font(.hub(size: HubLook.Size.secondary).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(HubLook.margin)
        }
        .task(id: capture.id) {
            audio.stop()
            image = nil
            draft = nil
            guard let url = capture.screenshot else { return }
            image = await Task.detached(priority: .userInitiated) { NSImage(contentsOf: url) }.value
        }
        .onDisappear { audio.stop() }
    }

    private func saveCorrection() {
        guard let text = draft else { return }
        guard let added = Correction.save(text, metaURL: capture.metaURL) else {
            showToast("Couldn't save the correction")
            return
        }
        draft = nil
        showToast(added.isEmpty ? "Saved" : "Saved · will replace " + added.map { "\($0.heard) → \($0.right)" }.joined(separator: ", "))
        NotificationCenter.default.post(name: CaptureStore.didChange, object: nil)
    }

    private var timingSummary: String {
        let t = capture.timings
        var parts: [String] = []
        if let mic = t["mic_first_audio"] { parts.append("mic live \(mic) ms") }
        if let up = t["key_up"] {
            parts.append(String(format: "held %.1f s", Double(up) / 1000))
            if let pasted = t["pasted"] { parts.append("release → paste \(pasted - up) ms") }
        }
        return parts.joined(separator: " · ")
    }
}

private func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// A capture as Point would have pasted it: the words, plus the screenshot when there is one.
/// Text-only apps (terminals) get the words and the screenshot's path; apps that take images get
/// the picture too.
private func copyCapture(_ c: Capture) {
    let pb = NSPasteboard.general
    pb.clearContents()
    let item = NSPasteboardItem()
    if let shot = c.screenshot {
        item.setString(c.transcript.isEmpty ? "[Screenshot: \(shot.path)]" : c.transcript + "\n\n[Screenshot: \(shot.path)]", forType: .string)
        if let png = try? Data(contentsOf: shot) { item.setData(png, forType: .png) }
    } else {
        item.setString(c.transcript, forType: .string)
    }
    pb.writeObjects([item])
}

/// Drag provider for a screenshot. Offers the PNG as image data (web chats and
/// rich-text fields take the image itself) and as a file (Finder and file drops).
private func screenshotDragProvider(_ url: URL) -> NSItemProvider {
    let provider = NSItemProvider()
    provider.suggestedName = url.deletingPathExtension().lastPathComponent
    provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
        completion(try? Data(contentsOf: url), nil)
        return nil
    }
    provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, fileOptions: [], visibility: .all) { completion in
        completion(url, false, nil)
        return nil
    }
    return provider
}

// ─── Settings ────────────────────────────────────────────────────────────────

/// Settings → Your list on your phone: the switch, and the address to open there (also as a
/// code for the phone's camera).
struct PhoneSettingsSection: View {
    @State private var on = Phone.enabled
    @State private var address = Phone.address

    var body: some View {
        Section {
            Toggle("Open my to-do list on my phone", isOn: $on)
                .onChange(of: on) { _, v in Phone.enabled = v; address = Phone.address }
            if on {
                if let address {
                    HStack(alignment: .top, spacing: HubLook.Space.l) {
                        if let code = Self.code(address) {
                            Image(nsImage: code).interpolation(.none).resizable().frame(width: 120, height: 120)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(address).font(.hub(size: HubLook.Size.secondary, design: .monospaced)).textSelection(.enabled)
                            HStack {
                                Button("Copy address") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(address, forType: .string)
                                }
                                Button("New key") { Phone.newToken(); self.address = Phone.address }
                            }
                        }
                    }
                } else {
                    HStack {
                        Text("Turn on Tailscale on this Mac to get the address.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Check again") { address = Phone.address }
                    }
                }
            }
        } header: {
            Text("Your list on your phone")
        } footer: {
            Text("With Tailscale on both, scan the code with your phone’s camera, then Share → Add to Home Screen. The phone reads and edits the same list. Only devices on your tailnet can reach it, with the key in the address. Your Mac has to be awake.")
                .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
        }
        .onAppear { on = Phone.enabled; address = Phone.address }
    }

    static func code(_ text: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        guard let out = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

struct SettingsView: View {
    /// A small round colour sample for the theme menu (the plain glass is drawn as an outline).
    static func swatch(_ c: NSColor?) -> NSImage {
        let img = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            let path = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1))
            if let c { c.setFill(); path.fill() } else { NSColor.secondaryLabelColor.setStroke(); path.lineWidth = 1; path.stroke() }
            return true
        }
        return img
    }
    static func design(_ face: StickyNoteController.Typeface) -> Font.Design {
        switch face { case .rounded: .rounded; case .plain, .pair: .default; case .serif: .serif; case .mono: .monospaced }
    }
    @EnvironmentObject var store: CaptureStore
    /// Which of the three groups is showing.
    @State private var group: SettingsGroup = .look
    @State private var trigger = TriggerKey.current
    @State private var markStyle = MarkStyle.current
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var muteWhileTalking = AudioMute.enabled
    @State private var voiceCommands = VoiceCommands.enabled
    @State private var askPoint = Ask.enabled
    @State private var askFloat = Ask.floats
    @State private var hubDocked = StickyNoteController.docked
    @State private var hubTinted = StickyNoteController.tint != nil
    @State private var hubTint = Color(nsColor: StickyNoteController.tint ?? NSColor(srgbRed: 0.2, green: 0.3, blue: 0.55, alpha: 1))
    @State private var hubOpacity = StickyNoteController.opacity
    @State private var hubTheme = StickyNoteController.theme ?? "Custom"
    @State private var hubFont = StickyNoteController.typeface
    @State private var askMemory = AskMemory.enabled
    @State private var askWeb = Ask.webOn
    @State private var micUID = Microphone.chosenUID ?? ""
    @State private var mics = Microphone.inputs()
    @State private var defaultMic = Microphone.defaultName
    @State private var keepAudio = Retention.get(Retention.audioKey)
    @State private var keepCaptures = Retention.get(Retention.captureKey)
    @State private var replacements = ""
    /// The file as last read or saved. Save is live when the editor differs from it.
    @State private var replacementsOnDisk = ""
    private var replacementsSaved: Bool { replacements == replacementsOnDisk }
    @State private var perms = PermissionStatus.current()
    @State private var capturesPath = CAPTURES_DIR.path

    private func chooseCapturesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = CAPTURES_DIR
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        CapturesFolder.set(url)
        capturesPath = url.path
        store.reload()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupPicker(group: $group)
                .padding(.horizontal, HubLook.margin).padding(.top, HubLook.Space.xs).padding(.bottom, HubLook.Space.xs)
            settingsForm
        }
    }

    private var settingsForm: some View {
        Form {
            switch group {
            case .look:
                Section {
                    Toggle("Floats above other windows", isOn: $askFloat)
                        .onChange(of: askFloat) { _, on in Ask.floats = on }
                    Toggle("Slide out from the right edge of the screen", isOn: $hubDocked)
                        .onChange(of: hubDocked) { _, on in StickyNoteController.docked = on }
                    Picker("Theme", selection: $hubTheme) {
                        ForEach(StickyNoteController.themes, id: \.name) { theme in
                            Label {
                                Text(theme.name)
                            } icon: {
                                Image(nsImage: Self.swatch(theme.tint))
                            }
                            .tag(theme.name)
                        }
                        Text("Custom").tag("Custom")
                    }
                    .onChange(of: hubTheme) { _, name in
                        if name == "Custom" { StickyNoteController.tint = NSColor(hubTint) } else { _ = StickyNoteController.setTheme(name) }
                        hubTinted = StickyNoteController.tint != nil
                        if let t = StickyNoteController.tint { hubTint = Color(nsColor: t) }
                    }
                    if hubTheme == "Custom" {
                        ColorPicker("Color", selection: $hubTint, supportsOpacity: false)
                            .onChange(of: hubTint) { _, c in if hubTheme == "Custom" { StickyNoteController.tint = NSColor(c) } }
                    }
                    Picker("Font", selection: $hubFont) {
                        ForEach(StickyNoteController.Typeface.allCases, id: \.self) { face in
                            Text(face.title).fontDesign(Self.design(face)).tag(face)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: hubFont) { _, face in StickyNoteController.typeface = face }
                    LabeledContent("Opacity") {
                        HStack(spacing: HubLook.Space.s) {
                            Slider(value: $hubOpacity, in: 0.4...1, step: 0.05).frame(width: 180)
                                .onChange(of: hubOpacity) { _, v in StickyNoteController.opacity = v }
                            Text("\(Int(hubOpacity * 100))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                        }
                    }
                } header: {
                    Text("Point’s window")
                } footer: {
                    Text("Double-tap \(TriggerKey.current.symbol) to open it. ⇧⇥ moves between Today, Week and Notes; ⌘, opens these settings.")
                        .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                }

                CompanionDotSettingsSection()

                TimerSettingsSection()

                Section("About") {
                    LabeledContent("Version", value: APP_VERSION)
                    Link("github.com/sksareen/point", destination: URL(string: "https://github.com/sksareen/point")!)
                }

            case .capture:
                Section("Trigger") {
                    Picker("Trigger key", selection: $trigger) {
                        ForEach(TriggerKey.allCases, id: \.self) { Text($0.menuTitle).tag($0) }
                    }
                    .onChange(of: trigger) { _, new in TriggerKey.current = new }
                    Picker("Mark", selection: $markStyle) {
                        ForEach(MarkStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .onChange(of: markStyle) { _, new in MarkStyle.current = new }
                    Text("Hold to talk · mark the screen while holding to add a screenshot · double-tap for Point’s window: today, the week and notes (⇧⇥ to switch).")
                        .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                }

                Section("General") {
                    Toggle("Launch at login", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, want in
                            if want != LoginItem.isEnabled { launchAtLogin = LoginItem.toggle() }
                        }
                    Picker("Microphone", selection: $micUID) {
                        Text("Same as the Mac" + (defaultMic.map { " (\($0))" } ?? "")).tag("")
                        ForEach(mics) { Text($0.name).tag($0.uid) }
                        if !micUID.isEmpty, !mics.contains(where: { $0.uid == micUID }) {
                            Text("Not connected" + (defaultMic.map { ", using \($0)" } ?? "")).tag(micUID)
                        }
                    }
                    .onChange(of: micUID) { _, new in Microphone.chosenUID = new }
                    .onAppear { mics = Microphone.inputs(); defaultMic = Microphone.defaultName }
                    Toggle("Mute other audio while talking", isOn: $muteWhileTalking)
                        .onChange(of: muteWhileTalking) { _, on in AudioMute.enabled = on }
                    Toggle("Spoken commands", isOn: $voiceCommands)
                        .onChange(of: voiceCommands) { _, on in VoiceCommands.enabled = on }
                        .help("Say “set a timer for two minutes” or “focus on the deck for 25 minutes” and Point does it. Esc right after pastes the words instead.")
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Ask Point about what's on screen", isOn: $askPoint)
                            .onChange(of: askPoint) { _, on in Ask.enabled = on }
                            .disabled(!voiceCommands || Agents.claudeBinary == nil)
                        Text(Agents.claudeBinary == nil
                             ? "Needs Claude Code on this Mac."
                             : "With a PDF in front, say “explain this paper”. Anywhere, start with “Point,”. The answer opens in a small window. This sends the document's text (or a picture of the window) to Claude along with your question.")
                            .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Remember my Claude Code chats", isOn: $askMemory)
                            .onChange(of: askMemory) { _, on in AskMemory.enabled = on }
                            .disabled(!askPoint || !voiceCommands || Agents.claudeBinary == nil)
                        Text("Ask Point “what did we decide about…” or “how did I fix…”. Point reads Claude Code's memory notes and chat history on this Mac, keeps a trimmed text copy in its cache, and sends Claude the memory index with a question that needs it, plus the past chats Claude looks up. Turning this off deletes the copy.")
                            .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Let Ask Point search the web", isOn: $askWeb)
                            .onChange(of: askWeb) { _, on in Ask.webOn = on }
                            .disabled(!askPoint)
                        Text("For anything current, or that Claude doesn't know. The searches go through Claude Code, like the questions do.")
                            .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                    }
                    LabeledContent("Welcome walkthrough") {
                        Button("Show again") { OnboardingController.shared.show() }
                    }
                    LabeledContent("Something broken or missing?") {
                        Button("Send feedback…") { FeedbackController.shared.show() }
                    }
                }

                FocusSettingsSection()

                Section("Replacements") {
                    TextEditor(text: $replacements)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 110)
                    HStack {
                        Text("One per line, as heard => right. Corrections in Captures add these.")
                            .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                        Spacer()
                        Button(replacementsSaved ? "Saved" : "Save") { saveReplacements() }
                            .disabled(replacementsSaved)
                    }
                }

                PhoneSettingsSection()

            case .privacy:
                SeenSettingsSection()

                AgentsSettingsSection()

                AgentControlSection()

                RememberedSettingsSection()

                Section("Permissions") {
                    PermissionRow(name: "Accessibility", detail: "to notice the trigger key",
                                  granted: perms.accessibility, pane: "Privacy_Accessibility")
                    PermissionRow(name: "Microphone", detail: "to hear you",
                                  granted: perms.microphone, pane: "Privacy_Microphone")
                    PermissionRow(name: "Screen Recording", detail: "for screenshots when you draw",
                                  granted: perms.screen, pane: "Privacy_ScreenCapture")
                    Button("Re-check") { perms = PermissionStatus.current() }
                }

                Section("Storage") {
                    LabeledContent("Captures", value: "\(store.captures.count)")
                    LabeledContent("Captures folder") {
                        Text((capturesPath as NSString).abbreviatingWithTildeInPath)
                            .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    HStack {
                        Button("Change…") { chooseCapturesFolder() }
                        if CapturesFolder.isCustom {
                            Button("Use Default") {
                                CapturesFolder.set(nil)
                                capturesPath = CAPTURES_DIR.path
                                store.reload()
                            }
                        }
                        Spacer()
                        Button("Open Folder") {
                            try? FileManager.default.createDirectory(at: CAPTURES_DIR, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(CAPTURES_DIR)
                        }
                    }
                    Picker("Keep recordings", selection: $keepAudio) {
                        ForEach(Retention.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .onChange(of: keepAudio) { old, new in
                        guard new != Retention.get(Retention.audioKey) else { return }
                        if confirmSweep(audio: new, captures: keepCaptures) { Retention.set(new, Retention.audioKey); Retention.sweepNow() }
                        else { keepAudio = old }
                    }
                    Picker("Keep captures", selection: $keepCaptures) {
                        ForEach(Retention.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .onChange(of: keepCaptures) { old, new in
                        guard new != Retention.get(Retention.captureKey) else { return }
                        if confirmSweep(audio: keepAudio, captures: new) { Retention.set(new, Retention.captureKey); Retention.sweepNow() }
                        else { keepCaptures = old }
                    }
                    Text("Older files move to the Trash when you choose a period; Point asks first. Corrected captures are kept.")
                        .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                    Text("New captures are saved here. Captures already in the old folder stay there.")
                        .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onReceive(NotificationCenter.default.publisher(for: CaptureStore.didChange)) { _ in
            loadReplacements()
        }
        .onReceive(NotificationCenter.default.publisher(for: MarkStyle.changed)) { _ in
            markStyle = MarkStyle.current
        }
        .onAppear {
            trigger = TriggerKey.current
            markStyle = MarkStyle.current
            launchAtLogin = LoginItem.isEnabled
            perms = PermissionStatus.current()
            loadReplacements()
        }
    }

    /// Counts what a new period would move to the Trash right now, and asks. True to go ahead.
    private func confirmSweep(audio: Retention, captures: Retention) -> Bool {
        var files = 0
        Retention.sweep(dir: CAPTURES_DIR, audio: audio, captures: captures, remove: { _ in files += 1 })
        guard files > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = "Move \(files) file\(files == 1 ? "" : "s") to the Trash now?"
        alert.informativeText = "That's every recording, screenshot and capture older than the period you chose. Captures you corrected are kept. You can put them back from the Trash."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func saveReplacements() {
        try? FileManager.default.createDirectory(at: POINT_DIR, withIntermediateDirectories: true)
        guard (try? replacements.write(to: Replacements.url, atomically: true, encoding: .utf8)) != nil else { return }
        replacementsOnDisk = replacements
    }

    /// Picks up replacements added elsewhere (a correction, Fix misheard words), unless you're
    /// in the middle of editing here.
    private func loadReplacements() {
        let disk = (try? String(contentsOf: Replacements.url, encoding: .utf8)) ?? ""
        if replacementsSaved { replacements = disk }
        replacementsOnDisk = disk
    }
}

enum SettingsGroup: String, CaseIterable, Identifiable {
    case look = "Look", capture = "Capture", privacy = "Privacy"
    var id: String { rawValue }
}

/// Look, Capture and Privacy as quiet pills: the one showing in the ink fill and full ink.
struct SettingsGroupPicker: View {
    @Binding var group: SettingsGroup
    @ObservedObject private var look = HubLook.shared

    var body: some View {
        HStack(spacing: HubLook.Space.xs) {
            ForEach(SettingsGroup.allCases) { g in
                let on = group == g
                Button { group = g } label: {
                    Text(g.rawValue).font(.hub(size: HubLook.Size.secondary, weight: HubLook.Weight.control))
                        .foregroundStyle(on ? look.ink : look.soft)
                        .padding(.horizontal, HubLook.Space.m).frame(height: HubLook.control)
                        .background(on ? look.lift : .clear, in: RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: HubLook.pill, style: .continuous))
                }
                .buttonStyle(.hubCapsule)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct PermissionStatus {
    var accessibility: Bool
    var microphone: Bool
    var screen: Bool

    static func current() -> PermissionStatus {
        PermissionStatus(
            accessibility: AXIsProcessTrusted(),
            microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            screen: CGPreflightScreenCaptureAccess())
    }
}

struct PermissionRow: View {
    let name: String
    let detail: String
    let granted: Bool
    let pane: String

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading) {
                Text(name)
                Text(detail).font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
                }
            }
        }
    }
}

/// Settings → Companion dot. The sliders live in a collapsed "Fine-tune" group.
struct CompanionDotSettingsSection: View {
    @State private var on = CompanionDot.enabled
    @State private var color = Color(nsColor: CompanionDot.color)
    @State private var open = false
    @State private var clock = CompanionDot.clock.value
    @State private var distance = CompanionDot.distance.value
    @State private var size = CompanionDot.size.value
    @State private var pulse = CompanionDot.pulse.value
    @State private var follow = CompanionDot.follow.value
    @State private var glow = CompanionDot.glow.value
    @State private var textSize = CompanionDot.textSize.value
    @State private var drifts = CompanionDot.drifts
    @State private var swimAfter = CompanionDot.swimAfter.value
    @State private var reaches = Reachout.enabled
    @State private var offers = Offers.enabled

    private func load() {
        clock = CompanionDot.clock.value; distance = CompanionDot.distance.value; size = CompanionDot.size.value
        pulse = CompanionDot.pulse.value; follow = CompanionDot.follow.value; glow = CompanionDot.glow.value
        textSize = CompanionDot.textSize.value
    }

    private func swimLabel(_ s: Int) -> String {
        if s == 0 { return "off" }
        if s < 60 { return "\(s) s" }
        return s % 60 == 0 ? "\(s / 60) min" : "\(s / 60)m \(s % 60)s"
    }

    private func clockLabel(_ v: Double) -> String {
        let h = v.truncatingRemainder(dividingBy: 12)
        let whole = Int(h.rounded(.down)), half = h - Double(whole) >= 0.5
        return "\(whole == 0 ? 12 : whole)\(half ? ":30" : "") o\u{2019}clock"
    }

    private func row(_ title: String, _ value: Binding<Double>, _ setting: DotSetting, step: Double,
                     label: String, onChange: (() -> Void)? = nil) -> some View {
        LabeledContent(title) {
            HStack(spacing: HubLook.Space.s) {
                Slider(value: value, in: setting.range, step: step)
                    .frame(width: 180)
                    .onChange(of: value.wrappedValue) { _, new in setting.value = new; onChange?() }
                Text(label).monospacedDigit().foregroundStyle(.secondary).frame(width: 84, alignment: .trailing)
            }
        }
    }

    var body: some View {
        Section {
            Toggle("Show a dot beside the cursor", isOn: $on)
                .onChange(of: on) { _, new in if new != CompanionDot.enabled { CompanionDot.enabled = new } }
            ColorPicker("Color", selection: $color, supportsOpacity: false)
                .onChange(of: color) { _, new in CompanionDot.color = NSColor(new) }
                .disabled(!on)
            // These two were in the menu bar's dot submenu.
            row("Swim when the mouse rests", $swimAfter, CompanionDot.swimAfter, step: 15,
                label: swimLabel(Int(swimAfter))) {
                    CompanionDot.shared.refresh()
                }
                .disabled(!on)
            Toggle("Let Point start a conversation now and then", isOn: $reaches)
                .onChange(of: reaches) { _, new in Reachout.enabled = new }
            Toggle("Let the dot suggest a to-do", isOn: $offers)
                .onChange(of: offers) { _, new in Offers.enabled = new }
            DisclosureGroup("Fine-tune", isExpanded: $open) {
                Toggle("Drift and breathe on its own", isOn: $drifts)
                    .onChange(of: drifts) { _, on in CompanionDot.drifts = on }
                row("Position", $clock, CompanionDot.clock, step: 0.5, label: clockLabel(clock))
                row("Distance from cursor", $distance, CompanionDot.distance, step: 1, label: "\(Int(distance)) pt")
                row("Size", $size, CompanionDot.size, step: 1, label: "\(Int(size)) pt")
                row("Growth while listening", $pulse, CompanionDot.pulse, step: 0.1,
                    label: String(format: "%.1f\u{00D7}", pulse)) { CompanionDot.shared.previewPulse() }
                row("How closely it follows", $follow, CompanionDot.follow, step: 0.02,
                    label: follow >= 0.9 ? "glued" : follow <= 0.1 ? "floaty" : "\(Int(follow * 100))%")
                row("Glow", $glow, CompanionDot.glow, step: 0.05, label: "\(Int(glow * 100))%")
                row("Text size", $textSize, CompanionDot.textSize, step: 1, label: "\(Int(textSize)) pt") {
                    CompanionDot.shared.say("This is how my words look.", seconds: 3)
                }
                LabeledContent("") {
                    Button("Reset to defaults") { CompanionDot.resetFineTune(); load() }
                }
            }
            .disabled(!on)
        } header: {
            Text("Companion dot")
        } footer: {
            Text("It follows your cursor and pulses while Point is listening. It stays out of your screenshots.")
                .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
        }
        .onReceive(NotificationCenter.default.publisher(for: CompanionDot.changed)) { _ in on = CompanionDot.enabled }
    }
}

struct TimerSettingsSection: View {
    @State private var text = Countdown.presets.map(String.init).joined(separator: ", ")
    @State private var saved = true
    @State private var problem: String?
    @FocusState private var editing: Bool

    private func save() {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let minutes = parts.map { Countdown.parseMinutes($0) }
        if let i = minutes.firstIndex(where: { $0 == nil }) {
            problem = "“\(parts[i])” isn't a length. Use minutes (20) or hours:minutes (1:30)."
            return
        }
        guard !minutes.isEmpty else { problem = "Add at least one length."; return }
        // Sorted and without repeats, so the menu reads shortest first.
        Countdown.presets = Array(Set(minutes.compactMap { $0 })).sorted()
        text = Countdown.presets.map(String.init).joined(separator: ", ")
        problem = nil
        editing = false   // let go of the field once saved
        DispatchQueue.main.async { saved = true }   // after the text rewrite above marks it changed
    }

    var body: some View {
        Section {
            LabeledContent("Menu lengths") {
                HStack {
                    TextField("", text: $text, prompt: Text("5, 10, 25"))
                        .frame(width: 220)
                        .focused($editing)
                        .onChange(of: text) { _, _ in saved = false }
                        .onSubmit(save)
                    Button(saved ? "Saved" : "Save", action: save)
                        .disabled(saved)
                    Button("Reset") {
                        text = Countdown.defaultPresets.map(String.init).joined(separator: ", ")
                        save()
                    }
                }
            }
            if let problem {
                Text(problem).font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.red)
            }
        } header: {
            Text("Timer")
        } footer: {
            Text("Minutes, separated by commas. Press Return or Save. These show in the menu bar under Timer, with Custom… and the stopwatch.")
                .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
        }
    }
}

struct FocusSettingsSection: View {
    @State private var away = FocusSession.awaySeconds
    @State private var stalled = FocusSession.stalledSeconds
    @State private var offers = Offers.enabled
    @State private var reachOut = Reachout.enabled
    @State private var offerEvery = Offers.everyMinutes

    private func options(_ minutes: [Int], current: Int) -> [Int] {
        Array(Set(minutes.map { $0 * 60 } + [current])).sorted()
    }
    private func title(_ seconds: Int) -> String {
        seconds % 60 == 0 ? Countdown.menuTitle(minutes: seconds / 60) : "\(seconds) seconds"
    }

    var body: some View {
        Section {
            Picker("Nudge when away from the task app for", selection: $away) {
                ForEach(options([1, 2, 3, 5, 10, 15], current: away), id: \.self) { Text(title($0)).tag($0) }
            }
            .onChange(of: away) { _, new in FocusSession.awaySeconds = new }
            Picker("Nudge when not typing in it for", selection: $stalled) {
                Text("Never").tag(0)
                ForEach(options([2, 3, 5, 8, 10, 15, 20], current: stalled).filter { $0 > 0 }, id: \.self) { Text(title($0)).tag($0) }
            }
            .onChange(of: stalled) { _, new in FocusSession.stalledSeconds = new }
            Toggle("Let Point start a conversation now and then", isOn: $reachOut)
                .onChange(of: reachOut) { _, on in Reachout.enabled = on }
                .help("First thing in the day, after 20 minutes on one PDF, or when you're switching apps a lot. Answer out loud, or ignore it and Point waits longer next time.")
            Toggle("Let the dot suggest a to-do", isOn: $offers)
                .onChange(of: offers) { _, on in Offers.enabled = on }
            if offers {
                Picker("At most every", selection: $offerEvery) {
                    ForEach(Array(Set([20, 30, 45, 60, 90, 120, offerEvery])).sorted(), id: \.self) { Text(Countdown.menuTitle(minutes: $0)).tag($0) }
                }
                .onChange(of: offerEvery) { _, new in Offers.everyMinutes = new }
            }
        } header: {
            Text("Focus")
        } footer: {
            Text("Start a focus session from the menu bar (Focus), with Start on Today in Point’s window, or by right-clicking a list item there. The first app you type in becomes the task app. Away: the dot asks, then bounces, then flies to the app's window. Not typing: one quiet line. No input at all for 3 minutes: nothing, so it won't nudge an empty chair. Suggestions: when nothing is running, the dot offers \(Offers.tryMinutes) minutes on the next unticked list item. Hold the key and say “yes”, or “not now”. It stays quiet while you dictate or are on a call, and stops for the day after two go unanswered. Say “what should I do?” to ask it yourself.")
                .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
        }
    }
}

struct SeenSettingsSection: View {
    @State private var on = StayLog.enabled
    @State private var titles = StayLog.titlesOn
    @State private var summary = ""
    @State private var confirmDelete = false

    private func refresh() {
        summary = on ? StayLog.stats(days: 7).sentence(period: "this week") : ""
    }

    var body: some View {
        Section {
            Toggle("Keep an activity log", isOn: $on)
                .onChange(of: on) { _, new in StayLog.enabled = new; refresh() }
            if on {
                Text(summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Also note window titles", isOn: $titles)
                    .onChange(of: titles) { _, new in StayLog.titlesOn = new }
                Text("Each stay then keeps the title of the window in front (for the Claude app and terminals, the project of the Claude Code chat in use). The titles are stored on this Mac. To sort your time under your missions, Point sends the distinct titles to Claude, through Claude Code.")
                    .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                LabeledContent("The log") {
                    HStack {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([StayLog.url]) }
                        Button("Delete…") { confirmDelete = true }
                    }
                }
            }
        } header: {
            Text("What Point sees")
        } footer: {
            Text("Off by default. When on, Point notes which app is in front and for how long: the app's name and two times, one line per stay, in stays.jsonl on this Mac. No keys, nothing from your screen, and no window titles unless you turn on the second switch. Time away from the keyboard isn't counted, and lines older than 90 days are removed. Menu bar: What do you see? also reads your last two weeks of captures through Claude Code, with or without this log.")
                .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
        }
        .onAppear(perform: refresh)
        .confirmationDialog("Delete the activity log?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { StayLog.shared.deleteAll(); refresh() }
        } message: { Text("This removes every stay Point has noted. It can't be undone.") }
    }
}

struct AgentControlSection: View {
    @State private var on = AgentControl.enabled

    var body: some View {
        Section {
            Toggle("Let agents control Point", isOn: $on)
                .onChange(of: on) { _, new in AgentControl.enabled = new }
        } footer: {
            Text("Connected agents can read Point's state, open its windows, change these settings, start timers, test a saved recording, and move the dot to point at things. They can't type into other apps or use the microphone. Every request is logged in agent-actions.log.")
                .font(.hub(size: HubLook.Size.secondary)).foregroundStyle(.secondary)
        }
    }
}
