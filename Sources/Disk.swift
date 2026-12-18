import Cocoa

// ─── Disk space watch ────────────────────────────────────────────────────────
// Checks free space every few minutes. While it's plenty, nothing shows. Once it drops under the
// warning line (20 GB unless `diskWarnGB` says otherwise) a small drive icon with the free space
// appears in the menu bar, orange, then red under 5 GB, and the dot says so each time it crosses
// a line. Clicking the icon measures the usual space hogs and lists the biggest, each with Show in
// Finder and, where there is one, a cleanup command to copy. Point never deletes anything itself.

final class DiskWatch: NSObject, NSMenuDelegate {
    static let shared = DiskWatch()

    private var item: NSStatusItem?
    private var timer: Timer?
    private var lastLevel = 0          // 0 fine, 1 under warn, 2 under 10 GB, 3 under 5 GB
    private var hogs: [(Hog, Int64)] = []
    private var measuredAt: Date?
    private var measuring = false

    private static let gb: Double = 1_000_000_000
    static var warnGB: Double {
        let v = UserDefaults.standard.double(forKey: "diskWarnGB")
        return v > 0 ? v : 20
    }

    struct Hog {
        let name: String
        let path: String
        let hint: String
        let command: String?
    }

    private static func hogList() -> [Hog] {
        let home = NSHomeDirectory()
        var list: [Hog] = [
            Hog(name: "Simulator runtimes", path: "/Library/Developer/CoreSimulator",
                hint: "Old iOS runtimes; delete ones you don't test on.", command: "xcrun simctl runtime list"),
            Hog(name: "Claude desktop VM", path: "\(home)/Library/Application Support/Claude/vm_bundles",
                hint: "Claude's sandbox VM image; Claude manages it.", command: nil),
            Hog(name: "Cursor data", path: "\(home)/Library/Application Support/Cursor",
                hint: "Workspace history and snapshots.", command: nil),
            Hog(name: "Cap recordings", path: "\(home)/Library/Application Support/so.cap.desktop",
                hint: "Screen recordings kept by Cap.", command: nil),
            Hog(name: "Xcode build cache", path: "\(home)/Library/Developer/Xcode/DerivedData",
                hint: "Safe to clear; Xcode rebuilds it.", command: "rm -rf ~/Library/Developer/Xcode/DerivedData/*"),
            Hog(name: "iOS simulators", path: "\(home)/Library/Developer/CoreSimulator",
                hint: "Removes simulators for runtimes you no longer have.", command: "xcrun simctl delete unavailable"),
            Hog(name: "iOS device support", path: "\(home)/Library/Developer/Xcode/iOS DeviceSupport",
                hint: "Old iOS versions; Xcode refetches on next connect.", command: nil),
            Hog(name: "Homebrew downloads", path: "\(home)/Library/Caches/Homebrew",
                hint: "Old bottles and downloads.", command: "brew cleanup --prune=all"),
            Hog(name: "App caches", path: "\(home)/Library/Caches",
                hint: "Mostly safe; apps rebuild what they need.", command: nil),
            Hog(name: "Docker", path: "\(home)/Library/Containers/com.docker.docker",
                hint: "Unused images, containers and build cache.", command: "docker system prune -a"),
            Hog(name: "Ollama models", path: "\(home)/.ollama/models",
                hint: "Remove models you don't run.", command: "ollama list"),
            Hog(name: "Hugging Face models", path: "\(home)/.cache/huggingface",
                hint: "Downloaded model weights.", command: "huggingface-cli delete-cache"),
            Hog(name: "LM Studio models", path: "\(home)/.lmstudio",
                hint: "Downloaded model weights.", command: nil),
            Hog(name: "npm cache", path: "\(home)/.npm", hint: "Package download cache.", command: "npm cache clean --force"),
            Hog(name: "Bun cache", path: "\(home)/.bun/install/cache", hint: "Package download cache.", command: "bun pm cache rm"),
            Hog(name: "pnpm store", path: "\(home)/Library/pnpm", hint: "Package store.", command: "pnpm store prune"),
            Hog(name: "uv cache", path: "\(home)/.cache/uv", hint: "Python package cache.", command: "uv cache clean"),
            Hog(name: "Rust toolchains", path: "\(home)/.rustup", hint: "Old toolchains.", command: "rustup toolchain list"),
            Hog(name: "Cargo registry", path: "\(home)/.cargo/registry", hint: "Crate download cache.", command: nil),
            Hog(name: "iPhone backups", path: "\(home)/Library/Application Support/MobileSync/Backup",
                hint: "Old device backups; manage in Finder.", command: nil),
            Hog(name: "Trash", path: "\(home)/.Trash", hint: "Already deleted; empty it to get the space.", command: nil),
            Hog(name: "Downloads", path: "\(home)/Downloads", hint: "Sort by size and clear old installers.", command: nil),
            Hog(name: "Movies", path: "\(home)/Movies", hint: "Screen recordings pile up here.", command: nil),
        ]
        // Claude worktrees: each holds its own build products and node_modules.
        let coding = "\(home)/coding"
        if let projects = try? FileManager.default.contentsOfDirectory(atPath: coding) {
            for p in projects.sorted() {
                let wt = "\(coding)/\(p)/.claude/worktrees"
                if FileManager.default.fileExists(atPath: wt) {
                    list.append(Hog(name: "\(p) worktrees", path: wt,
                                    hint: "Old Claude worktrees and their builds.", command: "git -C ~/coding/\(p) worktree list"))
                }
            }
        }
        return list.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    // ─── Checking ────────────────────────────────────────────────────────────

    func start() {
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 5 * 60, repeats: true) { [weak self] _ in self?.check() }
    }

    static func freeBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else { return nil }
        return v.volumeAvailableCapacityForImportantUsage
    }

    private static func short(_ bytes: Int64) -> String {
        let g = Double(bytes) / gb
        return g >= 10 ? String(format: "%.0f GB", g) : String(format: "%.1f GB", g)
    }

    func check() {
        guard let free = Self.freeBytes() else { return }
        let g = Double(free) / Self.gb
        let level = g < 5 ? 3 : g < 10 ? 2 : g < Self.warnGB ? 1 : 0
        if level == 0 {
            if let item { NSStatusBar.system.removeStatusItem(item); self.item = nil }
        } else {
            show(free: free, level: level)
        }
        if level > lastLevel {
            let line = level == 3 ? "Disk nearly full: \(Self.short(free)) left. Click the drive icon to see what's big."
                                  : "Disk getting low: \(Self.short(free)) free."
            CompanionDot.shared.say(line, mood: level == 3 ? .alarm : .remind)
        }
        lastLevel = level
    }

    private func show(free: Int64, level: Int) {
        if item == nil {
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let img = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "Disk space") {
                img.isTemplate = true
                it.button?.image = img
                it.button?.imagePosition = .imageLeading
            }
            let menu = NSMenu()
            menu.delegate = self
            it.menu = menu
            item = it
        }
        guard let button = item?.button else { return }
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        button.title = " " + Self.short(free)
        button.contentTintColor = level == 3 ? CompanionDot.alarmColor : CompanionDot.remindColor
        button.toolTip = "\(Self.short(free)) free on your disk"
    }

    // ─── Menu ────────────────────────────────────────────────────────────────

    func menuNeedsUpdate(_ menu: NSMenu) {
        check()
        if measuredAt.map({ Date().timeIntervalSince($0) > 10 * 60 }) ?? true { measure() }
        rebuild(menu)
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        let free = Self.freeBytes() ?? 0
        let head = NSMenuItem(title: "\(Self.short(free)) free", action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        menu.addItem(.separator())
        if measuring && hogs.isEmpty {
            let m = NSMenuItem(title: "Measuring what's big…", action: nil, keyEquivalent: "")
            m.isEnabled = false
            menu.addItem(m)
        } else {
            let label = NSMenuItem(title: "Biggest places to look", action: nil, keyEquivalent: "")
            label.isEnabled = false
            menu.addItem(label)
            for (hog, bytes) in hogs.prefix(12) where bytes > 200_000_000 {
                let row = NSMenuItem(title: "\(Self.short(bytes))  \(hog.name)", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                let hint = NSMenuItem(title: hog.hint, action: nil, keyEquivalent: "")
                hint.isEnabled = false
                sub.addItem(hint)
                let reveal = NSMenuItem(title: "Show in Finder", action: #selector(reveal(_:)), keyEquivalent: "")
                reveal.target = self
                reveal.representedObject = hog.path
                sub.addItem(reveal)
                if let cmd = hog.command {
                    let copy = NSMenuItem(title: "Copy command: \(cmd)", action: #selector(copyCommand(_:)), keyEquivalent: "")
                    copy.target = self
                    copy.representedObject = cmd
                    sub.addItem(copy)
                }
                row.submenu = sub
                menu.addItem(row)
            }
            if measuring {
                let m = NSMenuItem(title: "Updating…", action: nil, keyEquivalent: "")
                m.isEnabled = false
                menu.addItem(m)
            }
        }
        menu.addItem(.separator())
        let storage = NSMenuItem(title: "Open Storage settings…", action: #selector(openStorage), keyEquivalent: "")
        storage.target = self
        menu.addItem(storage)
        let note = NSMenuItem(title: "Point never deletes anything itself.", action: nil, keyEquivalent: "")
        note.isEnabled = false
        menu.addItem(note)
    }

    private func measure() {
        guard !measuring else { return }
        measuring = true
        let list = Self.hogList()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sized = list.map { ($0, Self.size(of: $0.path)) }.sorted { $0.1 > $1.1 }
            DispatchQueue.main.async {
                guard let self else { return }
                self.hogs = sized
                self.measuredAt = Date()
                self.measuring = false
                if let menu = self.item?.menu { self.rebuild(menu) }
            }
        }
    }

    /// `du -sk`, which is far quicker than walking the tree in Swift. Capped at 60 s per folder.
    private static func size(of path: String) -> Int64 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        p.arguments = ["-sk", path]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return 0 }
        let deadline = DispatchTime.now() + 60
        DispatchQueue.global().asyncAfter(deadline: deadline) { if p.isRunning { p.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let kb = String(data: data, encoding: .utf8)?.split(separator: "\t").first.flatMap { Int64($0) } ?? 0
        return kb * 1024
    }

    @objc private func reveal(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    @objc private func copyCommand(_ sender: NSMenuItem) {
        guard let cmd = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        CompanionDot.shared.say("Copied. Paste it in Terminal when you're ready.")
    }

    @objc private func openStorage() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") {
            NSWorkspace.shared.open(url)
        }
    }
}
