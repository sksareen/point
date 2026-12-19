// Transcription seam. Everything else talks to `Transcriber`; swap the
// implementation (whisper.cpp, Parakeet/CoreML, …) without touching the gesture code.

import AVFoundation
import Speech

protocol Transcriber: AnyObject {
    /// Identifies the engine in saved session metadata (for engine comparisons).
    var engineName: String { get }
    /// Live text (finalized + volatile) while recording. Called on the main queue.
    var onPartial: ((String) -> Void)? { get set }
    /// Fired once, on the main queue, when the first mic buffer arrives (start-latency probe).
    var onFirstAudio: (() -> Void)? { get set }
    /// Why nothing will be transcribed, in words for the user. Nil when it's working.
    var unavailable: String? { get }
    /// Begin capturing mic audio immediately; if `recordingTo` is set, also write it as WAV.
    func start(recordingTo url: URL?)
    /// Stop capturing and return the final transcript.
    func stop() async -> String
    /// Abort without producing text.
    func cancel()
}

// ─── Apple on-device (macOS 26 SpeechAnalyzer) ──────────────────────────────

final class AppleTranscriber: Transcriber {
    // Resolved once at launch by prewarm(); a session before that skips transcription.
    private static var locale: Locale?
    private static var format: AVAudioFormat?

    private static var warming = false

    static func prewarm() {
        ParakeetLive.start()
        guard !warming, locale == nil else { return }
        warming = true
        Task {
            defer { warming = false }
            let loc = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
                ?? Locale(identifier: "en-US")
            let module = SpeechTranscriber(locale: loc, preset: .progressiveTranscription)
            if await AssetInventory.status(forModules: [module]) != .installed {
                NSLog("Point: downloading speech model for %@", loc.identifier)
                do {
                    try await AssetInventory.assetInstallationRequest(supporting: [module])?
                        .downloadAndInstall()
                } catch {
                    NSLog("Point: speech model install failed: \(error)")
                    return
                }
            }
            format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
            locale = loc
            NSLog("Point: ✅ speech ready (%@)", loc.identifier)
        }
    }

    /// Transcribes a saved recording the same way a live one is, without the mic. Used by agent tests.
    static func transcribeFile(_ url: URL) async throws -> String {
        let module = SpeechTranscriber(locale: locale ?? Locale(identifier: "en-US"), preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [module])
        let reading = Task { () -> String in
            var text = ""
            for try await r in module.results where r.isFinal { text += String(r.text.characters) }
            return text
        }
        if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: url)) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await reading.value
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A saved recording's words, each stretch with when it was said.
    static func timed(_ url: URL) async throws -> [(at: TimeInterval, text: String)] {
        let module = SpeechTranscriber(locale: locale ?? Locale(identifier: "en-US"), preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [module])
        let reading = Task { () -> [(at: TimeInterval, text: String)] in
            var out: [(at: TimeInterval, text: String)] = []
            for try await r in module.results where r.isFinal {
                let text = String(r.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { out.append((r.range.start.seconds, Replacements.apply(text))) }
            }
            return out
        }
        if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: url)) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await reading.value
    }

    /// Which model wrote the final words: Parakeet when it answered, else Apple's.
    private(set) var engineName = "apple-speechtranscriber"
    var onPartial: ((String) -> Void)?
    var onFirstAudio: (() -> Void)?

    private let engine = AVAudioEngine()
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<String, Never>?
    private var recordFile: AVAudioFile?
    private var recordURL: URL?
    private var running = false
    private(set) var unavailable: String?

    func start(recordingTo url: URL?) {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            unavailable = "Point can't hear you: microphone access is off (Settings → Permissions)"
            NSLog("Point: transcription unavailable (mic permission)")
            return
        }
        guard let locale = Self.locale, let target = Self.format else {
            unavailable = "The speech model is still getting ready. Try again in a minute."
            NSLog("Point: transcription unavailable (model not ready)")
            Self.prewarm()   // a failed download isn't final: try again
            return
        }

        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)
        continuation = cont
        recordURL = url

        // Record exactly what the model hears (its native format, usually 16 kHz mono)
        // so any engine can be re-scored later on identical audio.
        if let url {
            do {
                recordFile = try AVAudioFile(forWriting: url, settings: target.settings,
                                             commonFormat: target.commonFormat,
                                             interleaved: target.isInterleaved)
            } catch {
                NSLog("Point: can't record audio to \(url.path): \(error)")
            }
        }
        let file = recordFile

        Microphone.apply(to: engine)
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: inFormat, to: target) else {
            unavailable = "Point couldn't use this microphone. Pick another in Settings → General."
            return
        }

        var sawAudio = false
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            if !sawAudio {
                sawAudio = true
                DispatchQueue.main.async { self?.onFirstAudio?() }
            }
            let ratio = target.sampleRate / inFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var fed = false
            var err: NSError?
            converter.convert(to: out, error: &err) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            if err == nil, out.frameLength > 0 {
                try? file?.write(from: out)
                cont.yield(AnalyzerInput(buffer: out))
            }
        }

        do {
            try engine.start()
        } catch {
            NSLog("Point: audio engine failed: \(error)")
            unavailable = "Point couldn't start the microphone. Pick another in Settings → General."
            input.removeTap(onBus: 0)
            cont.finish()
            return
        }
        running = true

        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(
            modules: [module],
            options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        self.analyzer = analyzer

        resultsTask = Task { [weak self] in
            var finalized = ""
            do {
                for try await result in module.results {
                    let text = String(result.text.characters)
                    if result.isFinal {
                        finalized += text
                        self?.emit(finalized)
                    } else {
                        self?.emit(finalized + text)
                    }
                }
            } catch {
                NSLog("Point: transcription error: \(error)")
            }
            return finalized
        }

        Task {
            do {
                try await analyzer.start(inputSequence: stream)
            } catch {
                NSLog("Point: analyzer start failed: \(error)")
            }
        }
    }

    private func emit(_ text: String) {
        let t = text
        DispatchQueue.main.async { [weak self] in self?.onPartial?(t) }
    }

    private func stopAudio() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation?.finish()
        recordFile?.close()
        recordFile = nil
    }

    func stop() async -> String {
        guard running else { return "" }
        stopAudio()
        let analyzer = self.analyzer
        let results = self.resultsTask

        // Never hang the gesture on the model: give finalization 4s max.
        let finalize = Task { try? await analyzer?.finalizeAndFinishThroughEndOfInput() }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            finalize.cancel()
            await analyzer?.cancelAndFinishNow()
        }
        _ = await finalize.value
        timeout.cancel()

        // Finishing the analyzer ends the results; if it somehow doesn't, don't wait forever.
        let giveUp = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            results?.cancel()
        }
        let text = await results?.value ?? ""
        giveUp.cancel()
        let apple = text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // The final words come from Parakeet, boosted toward your vocabulary, when it's ready.
        // The recording file was closed by stopAudio(), so it's complete on disk.
        guard let url = recordURL else { return apple }
        let started = Date()
        let parakeet = await ParakeetLive.transcribe(url)
        ParakeetLive.log(audio: url, apple: apple, parakeet: parakeet, ms: Int(Date().timeIntervalSince(started) * 1000))
        guard let parakeet, !parakeet.isEmpty else { return apple }
        engineName = ParakeetLive.engineName
        return parakeet
    }

    func cancel() {
        stopAudio()
        resultsTask?.cancel()
        let analyzer = self.analyzer
        Task { await analyzer?.cancelAndFinishNow() }
    }
}
