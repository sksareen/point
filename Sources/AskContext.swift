// What Point can hand to Claude when you ask about "this": the document behind the front window
// (a PDF's text), the text you have selected, or a picture of the window.
// Ask.swift decides which to send; this file only finds them.
//
// The document comes from macOS's Accessibility API (a window says which file or address it is
// showing), under the Accessibility permission Point already holds. The PDF is read on this Mac.

import Cocoa
import PDFKit

struct AskContext {
    var app: String?
    var bundleID: String?
    var title = ""
    var document: URL?          // file or web address the front window is showing
    var text: String?           // the document's text, when it's a PDF with a text layer
    var pages: Int?
    var truncated = false
    var selection: String?
    var screenshot: String?     // path to a picture of the window, when there's no text to send

    /// Something of the window could be read: its document, the selection, or a picture.
    var hasMaterial: Bool { text != nil || selection != nil || screenshot != nil }

    /// One line for the answer window: what the answer is about.
    var sourceLine: String {
        let name = document.map { $0.isFileURL ? $0.lastPathComponent : ($0.host ?? $0.absoluteString) }
            ?? (title.isEmpty ? (app ?? "your screen") : title)
        if let pages { return "\(name) · \(pages) page\(pages == 1 ? "" : "s")\(truncated ? " (first part)" : "")" }
        if selection != nil { return "\(name) · selected text" }
        if screenshot != nil { return "\(name) · what's on screen" }
        return name
    }
}

enum FrontDocument {
    /// Most of a long book still fits; past this the rest is left out and the answer says so.
    static let maxChars = 350_000

    // ─── Accessibility ───────────────────────────────────────────────────────

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func frontWindow(of app: NSRunningApplication) -> AXUIElement? {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 1.0)
        guard let w = attribute(ax, kAXFocusedWindowAttribute) ?? attribute(ax, kAXMainWindowAttribute) else { return nil }
        return (w as! AXUIElement)
    }

    private static func url(from value: AnyObject?) -> URL? {
        if let u = value as? URL { return u }
        guard let s = value as? String, !s.isEmpty else { return nil }
        return URL(string: s) ?? URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
    }

    /// The file or address the app's front window is showing. Native apps say so on the window;
    /// browsers say it on the page inside (a short, bounded look through the window's contents).
    static func document(of app: NSRunningApplication) -> (url: URL?, title: String) {
        guard let window = frontWindow(of: app) else { return (nil, "") }
        let title = attribute(window, kAXTitleAttribute) as? String ?? ""
        if let u = url(from: attribute(window, kAXDocumentAttribute)) { return (u, title) }
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var seen = 0
        while !queue.isEmpty, seen < 400 {
            let (node, depth) = queue.removeFirst()
            seen += 1
            if attribute(node, kAXRoleAttribute) as? String == "AXWebArea", let u = url(from: attribute(node, "AXURL")) {
                return (u, title)
            }
            guard depth < 10, let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            queue.append(contentsOf: children.prefix(40).map { ($0, depth + 1) })
        }
        return (nil, title)
    }

    static func selection(of app: NSRunningApplication) -> String? {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 1.0)
        guard let focused = attribute(ax, kAXFocusedUIElementAttribute),
              let s = attribute(focused as! AXUIElement, kAXSelectedTextAttribute) as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 3 ? String(t.prefix(40_000)) : nil
    }

    // ─── PDFs ────────────────────────────────────────────────────────────────

    /// Where to get the PDF for this address, if it is one. An arXiv abstract page counts: the
    /// paper is one step away.
    static func pdfSource(_ url: URL) -> URL? {
        if url.pathExtension.lowercased() == "pdf" { return url }
        guard let host = url.host?.lowercased(), url.scheme?.hasPrefix("http") == true else { return nil }
        if host == "arxiv.org" || host.hasSuffix(".arxiv.org") {
            let parts = url.path.split(separator: "/").map(String.init)
            if parts.count >= 2, parts[0] == "pdf" { return url }
            if parts.count >= 2, parts[0] == "abs" {
                return URL(string: "https://arxiv.org/pdf/" + parts.dropFirst().joined(separator: "/"))
            }
        }
        return nil
    }

    /// A PDF's text. Nil for one with no text layer (a scan): there is nothing to read.
    static func pdfText(at file: URL) -> (text: String, pages: Int, truncated: Bool)? {
        guard let doc = PDFDocument(url: file), doc.pageCount > 0 else { return nil }
        var out = ""
        var truncated = false
        for i in 0..<doc.pageCount {
            guard let s = doc.page(at: i)?.string, !s.isEmpty else { continue }
            out += "\n\n[page \(i + 1)]\n" + s
            if out.count > maxChars { out = String(out.prefix(maxChars)); truncated = true; break }
        }
        let letters = out.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= 200 else { return nil }
        return (out, doc.pageCount, truncated)
    }

    /// Download a PDF the browser is showing. Call off the main thread. Nil if it isn't a PDF,
    /// needs a sign-in, or is too big.
    static func fetch(_ url: URL) -> URL? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (Macintosh) Point", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        var data: Data?
        URLSession(configuration: .ephemeral).dataTask(with: request) { d, _, _ in data = d; done.signal() }.resume()
        _ = done.wait(timeout: .now() + 25)
        guard let data, data.count < 60_000_000, data.prefix(5) == Data("%PDF-".utf8) else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("point-ask-\(UUID().uuidString).pdf")
        return (try? data.write(to: file)) != nil ? file : nil
    }

    // ─── A picture of the window ─────────────────────────────────────────────

    /// The app's front window as a PNG in `folder` (Screen Recording permission). Nil if it can't.
    static func screenshot(of app: NSRunningApplication, into folder: URL) -> String? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let id = list.first(where: {
                  ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0
              })?[kCGWindowNumber as String] as? Int else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cutoff = Date().addingTimeInterval(-3600)
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where old.pathExtension == "png" {
            let modified = (try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantFuture
            if modified < cutoff { try? FileManager.default.removeItem(at: old) }
        }
        let path = folder.appendingPathComponent("window-\(Int(Date().timeIntervalSince1970)).png").path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(id)", path]
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int ?? 0
        return size > 2_000 ? path : nil
    }

    // ─── Everything, in order of usefulness ──────────────────────────────────

    /// True when the app's front window is showing a PDF. Cheap: no file is read.
    static func showsPDF(_ app: NSRunningApplication?) -> Bool {
        guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return false }
        return document(of: app).url.flatMap(pdfSource) != nil
    }

    /// What to send for a question about `app`'s front window: the PDF's text if it is one, else
    /// the selected text, else a picture. Call off the main thread (it may download and read a file).
    static func gather(_ app: NSRunningApplication?, pictures folder: URL) -> AskContext {
        var c = AskContext(app: app?.localizedName, bundleID: app?.bundleIdentifier)
        guard let app else { return c }
        let doc = document(of: app)
        c.title = doc.title
        c.document = doc.url
        c.selection = selection(of: app)
        if let source = doc.url.flatMap(pdfSource) {
            let file = source.isFileURL ? source : fetch(source)
            if let file, let read = pdfText(at: file) {
                c.text = read.text; c.pages = read.pages; c.truncated = read.truncated
            }
            if let file, !source.isFileURL { try? FileManager.default.removeItem(at: file) }
        }
        // Nothing to read as text: a picture of the window.
        if c.text == nil && c.selection == nil { c.screenshot = screenshot(of: app, into: folder) }
        return c
    }

    /// The same, for a file given directly (testing, and agents).
    static func gather(file: URL) -> AskContext {
        var c = AskContext(app: nil, bundleID: nil)
        c.title = file.lastPathComponent
        c.document = file
        if let read = pdfText(at: file) { c.text = read.text; c.pages = read.pages; c.truncated = read.truncated }
        return c
    }
}
