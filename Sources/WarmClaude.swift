// A Claude Code process started before the question, so talking to Point skips Claude Code's
// start-up (about a second). It reads questions on stdin as stream-json and keeps the chat in
// memory, so a follow-up in the same conversation goes to the same process.
//
// One spare waits for the next new conversation. It is started when Point launches and again
// when the talk keys go down, so it is ready by the time you finish speaking. An AskSession that
// takes it keeps it for its follow-ups while it is answering from the words alone (Haiku); a
// question that reads the screen runs cold on Sonnet as before.

import Foundation

final class WarmClaude {
    let process: Process
    let sessionID: String
    let arguments: [String]          // everything but the session flag, to check it fits
    let born = Date()
    private let input: FileHandle
    private let output: FileHandle

    var alive: Bool { process.isRunning }

    /// `resume`: continue that saved chat; otherwise a new one under `sessionID`.
    init?(arguments: [String], sessionID: String, resume: Bool) {
        guard let bin = Agents.claudeBinary else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = arguments + (resume ? ["--resume", sessionID] : ["--session-id", sessionID])
        try? FileManager.default.createDirectory(at: Ask.pictures, withIntermediateDirectories: true)
        p.currentDirectoryURL = Ask.pictures
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        process = p
        self.sessionID = sessionID
        self.arguments = arguments
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
    }

    /// Send one question. False if the process has gone.
    func send(_ prompt: String) -> Bool {
        guard alive else { return false }
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": prompt]]
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return false }
        data.append(0x0A)
        do { try input.write(contentsOf: data) } catch { return false }
        return true
    }

    /// The reply's stream-json lines, one at a time, until its result line (or the process ends).
    func read(_ line: ([String: Any]) -> Void) {
        var buffer = Data()
        while true {
            let chunk = output.availableData
            if chunk.isEmpty { return }
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let raw = buffer.subdata(in: buffer.startIndex..<nl)
                buffer.removeSubrange(buffer.startIndex...nl)
                guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { continue }
                line(obj)
                if obj["type"] as? String == "result" { return }
            }
        }
    }

    func stop() {
        try? input.close()
        if process.isRunning { process.terminate() }
    }

    // ─── The spare ───────────────────────────────────────────────────────────

    /// What a quick, words-only answer runs with (AskSession.stream builds the same).
    static func quickArguments(memory: Bool) -> [String] {
        ["-p", "--safe-mode", "--model", "haiku", "--input-format", "stream-json", "--output-format", "stream-json",
         "--verbose", "--include-partial-messages"]
            + Ask.toolArguments(picture: false, memoryFolders: memory ? AskMemory.readableFolders() : [], subagents: false)
    }

    /// A spare older than this is let go and a fresh one started, so settings and sign-in stay current.
    static let maxAge: TimeInterval = 20 * 60

    private static let lock = NSLock()
    private static var spare: WarmClaude?

    /// Have a spare ready for the next new conversation. Cheap if one is already waiting.
    static func prepare() {
        guard Ask.available, Ask.quickTalk else { return }
        DispatchQueue.global(qos: .utility).async {
            let args = quickArguments(memory: AskMemory.active)
            lock.lock()
            defer { lock.unlock() }
            if let s = spare, s.alive, s.arguments == args, Date().timeIntervalSince(s.born) < maxAge { return }
            spare?.stop()
            spare = WarmClaude(arguments: args, sessionID: UUID().uuidString.lowercased(), resume: false)
        }
    }

    /// The spare, if it was started with these arguments and is still running. A new one starts behind it.
    static func take(_ arguments: [String]) -> WarmClaude? {
        lock.lock()
        let s = spare
        spare = nil
        lock.unlock()
        defer { prepare() }
        guard let s, s.alive, s.arguments == arguments, Date().timeIntervalSince(s.born) < maxAge else {
            s?.stop()
            return nil
        }
        return s
    }

    /// Point is quitting or Ask was turned off.
    static func discard() {
        lock.lock()
        spare?.stop()
        spare = nil
        lock.unlock()
    }
}
