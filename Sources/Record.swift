// The record circle at the top left of the window: your screen and your voice while you use the
// app, for feedback you can show instead of describe. Each recording is a folder with the video,
// still pictures from the moments you clicked (and every few seconds), and your words with their
// times, so a person or an AI agent can follow along. Nothing leaves this Mac.

import AVFoundation
import Cocoa
import ScreenCaptureKit
import Speech

final class ScreenRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    static let shared = ScreenRecorder()
    static let changed = Notification.Name("PointRecorderChanged")
    static let folder = POINT_DIR.appendingPathComponent("recordings", isDirectory: true)
    static let limit: TimeInterval = 300

    enum State { case idle, starting, recording, saving }
    private(set) var state = State.idle { didSet { NotificationCenter.default.post(name: Self.changed, object: nil) } }
    private(set) var began = Date()
    private(set) var last: URL?          // the newest finished recording's folder

    private var stream: SCStream?
    private var into: URL?
    private var clicks: [TimeInterval] = []
    private var monitors: [Any] = []
    private var finished: CheckedContinuation<Void, Never>?
    private var ticker: Timer?

    func toggle() {
        switch state {
        case .idle: start()
        case .recording: stop()
        default: break
        }
    }

    // All of these run on the main thread.
    func start() {
        guard state == .idle else { return }
        state = .starting
        let screen = (NSScreen.screens.first { $0.frame.intersects(StickyNoteController.shared.frame) } ?? NSScreen.main)?
            .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == screen }) ?? content.displays.first else {
                    throw CocoaError(.featureUnsupported)
                }
                let stamp = DateFormatter()
                stamp.locale = Locale(identifier: "en_US_POSIX")
                stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                let dir = Self.folder.appendingPathComponent(stamp.string(from: Date()), isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

                let cfg = SCStreamConfiguration()
                cfg.width = display.width
                cfg.height = display.height
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 10)
                cfg.showsCursor = true
                cfg.showMouseClicks = true
                cfg.captureMicrophone = true
                cfg.microphoneCaptureDeviceID = Microphone.chosenUID
                let file = SCRecordingOutputConfiguration()
                file.outputURL = dir.appendingPathComponent("screen.mp4")
                file.outputFileType = .mp4
                let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []),
                                      configuration: cfg, delegate: self)
                try stream.addRecordingOutput(SCRecordingOutput(configuration: file, delegate: self))
                try await stream.startCapture()
                self.stream = stream
                into = dir
                began = Date()
                clicks = []
                watchClicks()
                state = .recording
                ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    guard let self, self.state == .recording else { return }
                    if Date().timeIntervalSince(self.began) >= Self.limit { self.stop() }
                    else { NotificationCenter.default.post(name: Self.changed, object: nil) }
                }
            } catch {
                NSLog("Point: recording didn't start: \(error)")
                state = .idle
                CompanionDot.shared.say("Couldn't record. Check Screen Recording and Microphone in System Settings.")
            }
        }
    }

    func stop() {
        guard state == .recording, let stream, let dir = into else { return }
        state = .saving
        ticker?.invalidate()
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        let clicked = clicks
        Task { @MainActor in
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                finished = done
                Task { @MainActor in
                    try? await stream.stopCapture()
                    try? await Task.sleep(for: .seconds(5))   // never wait for ever on the file
                    self.fileDone()
                }
            }
            self.stream = nil
            await Self.writeUp(dir, clicks: clicked)
            last = dir
            state = .idle
            CompanionDot.shared.say("Recording saved. Tell Claude to watch it.")
        }
    }

    private func fileDone() {
        finished?.resume()
        finished = nil
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { self.fileDone() }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { if self.state == .recording { self.stop() } }
    }

    private func watchClicks() {
        let note = { [weak self] in
            guard let self else { return }
            self.clicks.append(Date().timeIntervalSince(self.began))
        }
        // The global monitor hears other apps, the local one Point's own windows.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in note() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { note(); return $0 }) { monitors.append(m) }
    }

    // ─── After ───────────────────────────────────────────────────────────────

    /// Pictures and words out of the video, and notes.md that puts them in order.
    private static func writeUp(_ dir: URL, clicks: [TimeInterval]) async {
        let asset = AVURLAsset(url: dir.appendingPathComponent("screen.mp4"))
        let length = (try? await asset.load(.duration).seconds) ?? 0

        var words: [(at: TimeInterval, text: String)] = []
        let audio = dir.appendingPathComponent("voice.m4a")
        if let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) {
            do {
                try await export.export(to: audio, as: .m4a)
                words = try await AppleTranscriber.timed(audio)
            } catch { NSLog("Point: recording's words: \(error)") }
        }

        // A picture just after each click (what it did), and every 4 seconds; 60 at most.
        var times: [(at: TimeInterval, click: Bool)] = clicks.map { (min($0 + 0.7, max(0, length - 0.1)), true) }
        for t in stride(from: 0.5, to: length, by: 4) where !times.contains(where: { abs($0.at - t) < 1.5 }) {
            times.append((t, false))
        }
        times.sort { $0.at < $1.at }
        if times.count > 60 { times = stride(from: 0.0, to: Double(times.count), by: Double(times.count) / 60).map { times[Int($0)] } }

        let pictures = AVAssetImageGenerator(asset: asset)
        pictures.maximumSize = CGSize(width: 1512, height: 1512)
        pictures.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        pictures.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        var lines: [(at: TimeInterval, text: String)] = words.map { ($0.at, "said: \($0.text)") }
        for (i, t) in times.enumerated() {
            guard let image = try? await pictures.image(at: CMTime(seconds: t.at, preferredTimescale: 600)).image,
                  let jpg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6])
            else { continue }
            let name = String(format: "frame-%02d.jpg", i + 1)
            try? jpg.write(to: dir.appendingPathComponent(name))
            lines.append((t.at, t.click ? "\(name) (after a click)" : name))
        }
        lines.sort { $0.at < $1.at }
        let clock = { (s: TimeInterval) in String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
        let notes = "# Recording, \(Int(length)) seconds\n\nThe pictures are in this folder; screen.mp4 is the whole thing.\n\n"
            + lines.map { "- \(clock($0.at)) \($0.text)" }.joined(separator: "\n") + "\n"
        try? notes.write(to: dir.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
    }
}
