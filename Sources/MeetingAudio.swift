// A meeting's sound on two tracks, the way the open-source Yogurt records calls (MIT,
// github.com/FrigadeHQ/yogurt, app/native/yogurt-audio): "me" is the microphone, through an
// AVAudioEngine with no voice processing (that silences the call app's own use of the mic), and
// "them" is everything the Mac plays, through a Core Audio process tap on every process but Point,
// inside a private aggregate device clocked by the speakers. No bot joins the call, and who said
// what comes from which track it is on. macOS asks once for "System Audio Recording".
//
// Each track is turned into the speech model's format (16 kHz mono), written to a WAV in the
// meeting's folder, and fed to Apple's SpeechTranscriber for the rough live text. The clean
// transcript comes later, from the files (Meetings.swift).

import AVFoundation
import CoreAudio
import Speech

/// One stretch of speech with when it was said, in seconds from the start of the meeting.
struct MeetingLine: Codable, Equatable, Identifiable {
    enum Who: String, Codable { case me, them }
    var who: Who
    var start: Double
    var end: Double
    var text: String
    var id: String { "\(who.rawValue)-\(Int(start * 100))" }
}

final class MeetingTrack {
    let who: MeetingLine.Who
    private let file: AVAudioFile?
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?
    private var from: AVAudioFormat?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?
    private var results: Task<Void, Never>?
    /// Seconds from the meeting's start to this track's first sample: added to every time it reports.
    private var offset: Double?
    private let began: Date
    private let queue: DispatchQueue
    /// The loudest sample since it was last read, 0…1, for the level meter.
    private var peak: Float = 0
    private let peakLock = NSLock()

    var onFinal: ((MeetingLine) -> Void)?
    var onVolatile: ((String) -> Void)?

    init(who: MeetingLine.Who, url: URL, format: AVAudioFormat, locale: Locale?, began: Date) {
        self.who = who
        self.target = format
        self.began = began
        self.queue = DispatchQueue(label: "point.meeting.\(who.rawValue)")
        file = try? AVAudioFile(forWriting: url, settings: format.settings, commonFormat: format.commonFormat,
                                interleaved: format.isInterleaved)
        guard let locale else { return }
        let (stream, cont) = AsyncStream.makeStream(of: AnalyzerInput.self)
        continuation = cont
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        self.analyzer = analyzer
        results = Task { [weak self] in
            do {
                for try await r in module.results {
                    guard let self else { return }
                    let text = String(r.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if r.isFinal {
                        guard !text.isEmpty else { continue }
                        let o = self.offset ?? 0
                        let line = MeetingLine(who: self.who, start: o + r.range.start.seconds,
                                               end: o + r.range.end.seconds, text: Replacements.apply(text))
                        DispatchQueue.main.async { self.onVolatile?(""); self.onFinal?(line) }
                    } else {
                        DispatchQueue.main.async { self.onVolatile?(text) }
                    }
                }
            } catch { NSLog("Point: meeting live text (\(who.rawValue)) stopped: \(error)") }
        }
        Task { try? await analyzer.start(inputSequence: stream) }
    }

    /// Any format, any thread. The buffer is copied before this returns.
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, let copy = Self.copy(buffer) else { return }
        let at = Date()
        queue.async { [weak self] in self?.convertAndUse(copy, at: at) }
    }

    /// Seconds from the meeting's start to this track's first sample.
    var startOffset: Double { queue.sync { offset ?? 0 } }

    func level() -> Float {
        peakLock.lock(); defer { peakLock.unlock() }
        let p = peak; peak = 0
        return p
    }

    private func convertAndUse(_ buffer: AVAudioPCMBuffer, at: Date) {
        if offset == nil {
            offset = max(0, at.timeIntervalSince(began) - Double(buffer.frameLength) / buffer.format.sampleRate)
        }
        if from != buffer.format {
            from = buffer.format
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.downmix = true
        }
        guard let converter else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard err == nil, out.frameLength > 0 else { return }
        measure(buffer)
        try? file?.write(from: out)
        continuation?.yield(AnalyzerInput(buffer: out))
    }

    private func measure(_ b: AVAudioPCMBuffer) {
        guard let ch = b.floatChannelData else { return }
        var m: Float = 0
        let n = Int(b.frameLength)
        for i in stride(from: 0, to: n, by: 4) { m = max(m, abs(ch[0][i])) }
        peakLock.lock(); peak = max(peak, m); peakLock.unlock()
    }

    /// Ends the live text, waiting up to 5 s for the last words.
    func finish() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { c.resume() } }
        continuation?.finish()
        let analyzer = self.analyzer
        let done = Task { try? await analyzer?.finalizeAndFinishThroughEndOfInput() }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            done.cancel()
            await analyzer?.cancelAndFinishNow()
        }
        _ = await done.value
        timeout.cancel()
        results?.cancel()
        queue.sync { file?.close() }
    }

    func close() { queue.sync { file?.close() } }

    /// Float copy of a buffer whose memory the system takes back when the callback returns.
    static func copy(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength) else { return nil }
        out.frameLength = b.frameLength
        let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: b.audioBufferList))
        let dst = UnsafeMutableAudioBufferListPointer(out.mutableAudioBufferList)
        for i in 0..<min(src.count, dst.count) {
            guard let s = src[i].mData, let d = dst[i].mData else { continue }
            memcpy(d, s, Int(min(src[i].mDataByteSize, dst[i].mDataByteSize)))
        }
        return out
    }
}

// ─── The Mac's sound: a process tap ──────────────────────────────────────────

final class SystemAudioTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let onBuffer: (AVAudioPCMBuffer) -> Void

    init(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) { self.onBuffer = onBuffer }

    private static func address(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    /// Point's own sound (its chimes, read-aloud) is left out of the tap.
    private static func ownProcesses() -> [AudioObjectID] {
        var a = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid(), obj = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<pid_t>.size), &pid,
                                         &size, &obj) == noErr, obj != kAudioObjectUnknown else { return [] }
        return [obj]
    }

    private static func defaultOutputUID() -> String? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        var dev = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr,
              dev != kAudioObjectUnknown else { return nil }
        var ua = address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        var us = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(dev, &ua, 0, nil, &us, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    /// Nil when it's running, else what went wrong in words.
    func start() -> String? {
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcesses())
        desc.uuid = UUID()
        desc.name = "Point meeting"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var err = AudioHardwareCreateProcessTap(desc, &tap)
        guard err == noErr else { tap = AudioObjectID(kAudioObjectUnknown); return "Couldn't listen to the Mac's sound (\(err))." }

        var fa = Self.address(kAudioTapPropertyFormat)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        err = AudioObjectGetPropertyData(tap, &fa, 0, nil, &size, &asbd)
        guard err == noErr else { stop(); return "Couldn't read the Mac's sound format (\(err))." }
        // Clocked by the speakers so it runs the whole time, playing or not; private, so no other app sees it.
        guard let out = Self.defaultOutputUID() else { stop(); return "No speakers or headphones to listen to." }
        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Point meeting", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: out, kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: out]],
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        err = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &aggregate)
        guard err == noErr else { aggregate = AudioObjectID(kAudioObjectUnknown); stop(); return "Couldn't set up the sound tap (\(err))." }
        // A Bluetooth headset in call mode runs the device at 16 kHz while the tap still says 48: trust the device.
        var ra = Self.address(kAudioDevicePropertyNominalSampleRate)
        var rate = Float64(0)
        var rs = UInt32(MemoryLayout<Float64>.size)
        if AudioObjectGetPropertyData(aggregate, &ra, 0, nil, &rs, &rate) == noErr, rate > 0 { asbd.mSampleRate = rate }
        guard let format = AVAudioFormat(streamDescription: &asbd) else { stop(); return "The Mac's sound came in a format Point can't read." }

        let onBuffer = self.onBuffer
        err = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, inData, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            guard let tapBuffer = list.last(where: { $0.mNumberChannels == format.channelCount }) else { return }
            var one = AudioBufferList(mNumberBuffers: 1, mBuffers: tapBuffer)
            guard let b = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: &one, deallocator: nil) else { return }
            onBuffer(b)   // copies before it returns
        }
        guard err == noErr else { stop(); return "Couldn't start the sound tap (\(err))." }
        err = AudioDeviceStart(aggregate, proc)
        guard err == noErr else { stop(); return "Couldn't start the sound tap (\(err))." }
        return nil
    }

    func stop() {
        if aggregate != kAudioObjectUnknown {
            if let proc { AudioDeviceStop(aggregate, proc); AudioDeviceDestroyIOProcID(aggregate, proc) }
            AudioHardwareDestroyAggregateDevice(aggregate)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        proc = nil
        aggregate = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }
}

// ─── Both tracks together ────────────────────────────────────────────────────

final class MeetingRecorder {
    let began = Date()
    private let mic = AVAudioEngine()
    private var micOn = false
    private var system: SystemAudioTap?
    let me: MeetingTrack
    let them: MeetingTrack
    /// What isn't working, in words; nil when both tracks run.
    private(set) var problem: String?

    /// The speech model's format and language, read once.
    private static var setup: (AVAudioFormat, Locale)?

    static func prepare() async -> (AVAudioFormat, Locale?) {
        if let s = setup { return (s.0, s.1) }
        let fallback = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false)!
        let loc = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        let module = SpeechTranscriber(locale: loc, preset: .progressiveTranscription)
        if await AssetInventory.status(forModules: [module]) != .installed {
            do { try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall() }
            catch { NSLog("Point: speech model for meetings didn't install: \(error)"); return (fallback, nil) }
        }
        let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) ?? fallback
        setup = (f, loc)
        return (f, loc)
    }

    init(folder: URL, format: AVAudioFormat, locale: Locale?) {
        me = MeetingTrack(who: .me, url: folder.appendingPathComponent("me.wav"), format: format, locale: locale, began: began)
        them = MeetingTrack(who: .them, url: folder.appendingPathComponent("them.wav"), format: format, locale: locale, began: began)
    }

    func start() {
        var problems: [String] = []
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            Microphone.apply(to: mic)
            let input = mic.inputNode
            let fmt = input.outputFormat(forBus: 0)
            if fmt.sampleRate > 0, fmt.channelCount > 0 {
                let track = me
                input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(fmt.sampleRate / 10), format: nil) { b, _ in track.feed(b) }
                do { try mic.start(); micOn = true } catch {
                    input.removeTap(onBus: 0)
                    problems.append("The microphone wouldn't start.")
                }
            } else { problems.append("No microphone.") }
        } else { problems.append("Microphone access is off (System Settings → Privacy → Microphone).") }

        let track = them
        let tap = SystemAudioTap { track.feed($0) }
        if let p = tap.start() { problems.append(p) } else { system = tap }
        problem = problems.isEmpty ? nil : problems.joined(separator: " ")
    }

    /// Stops at once, closing the files; for quitting.
    func abandon() {
        if micOn { mic.inputNode.removeTap(onBus: 0); mic.stop(); micOn = false }
        system?.stop()
        system = nil
        me.close()
        them.close()
    }

    func stop() async {
        if micOn { mic.inputNode.removeTap(onBus: 0); mic.stop(); micOn = false }
        system?.stop()
        system = nil
        async let a: Void = me.finish()
        async let b: Void = them.finish()
        _ = await (a, b)
    }
}
