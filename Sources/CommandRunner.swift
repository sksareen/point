// Acts on a spoken command (Commands.swift reads the words). For a few seconds afterwards Esc
// undoes it and pastes the words as ordinary dictation: Point guessed, so the guess must be cheap to refuse.

import Cocoa

enum VoiceCommands {
    private static let settingKey = "voiceCommands"
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: settingKey) }
    }

    private static let graceSeconds: TimeInterval = 5
    private static var pending: (text: String, target: NSRunningApplication?, undo: () -> Void, until: Date)?

    /// Esc right now means "that was dictation". The key tap asks, and swallows the Esc if so.
    static var escArmed: Bool { pending.map { $0.until > Date() } ?? false }

    /// Runs `text` if all of it is a command. False means it's dictation: paste it.
    static func run(_ text: String, target: NSRunningApplication?) -> Bool {
        // "mantra …": a spell (Spells.swift). Said after the trigger word, nothing is ever pasted.
        if Spells.run(text, target: target) { return true }
        guard enabled else { return false }
        guard let command = VoiceCommand.parse(
            text, timerRunning: Countdown.shared.running, focusActive: FocusSession.shared.active,
            offerPending: Offers.shared.pending != nil, canSuggest: Offers.enabled,
            focusAsking: FocusSession.shared.asking != nil, reachYes: Reachout.shared.hasYes,
            meetingRecording: MeetingsModel.shared.recording) else { return ask(text, target: target) }
        var undo: () -> Void = {}
        let did: String
        switch command {
        case .timer(let seconds):
            Countdown.shared.start(seconds: seconds)
            undo = { Countdown.shared.cancel() }
            did = "Timer · \(VoiceCommand.spoken(seconds: seconds))"
        case .stopTimer:
            Countdown.shared.isStopwatch ? Countdown.shared.stopStopwatch() : Countdown.shared.cancel()
            did = "Timer stopped"
        case .focus(let label, let minutes, let here):
            let app = here ? target?.bundleIdentifier : nil
            FocusSession.shared.start(label: label, minutes: minutes, apps: app.map { [$0] } ?? [])
            undo = { Countdown.shared.cancel() }
            let on = label ?? (here ? target?.localizedName : nil)
            did = "Focus\(on.map { ": \($0)" } ?? "") · \(Countdown.menuTitle(minutes: minutes))"
        case .done:
            FocusSession.shared.done()
            did = "Focus done"
        case .acceptOffer:
            let starts = Offers.shared.pending.map { if case .item = $0 { return true } else { return false } } ?? false
            guard let what = Offers.shared.accept() else { return false }
            if starts { undo = { Countdown.shared.cancel() } }
            did = what
        case .declineOffer:
            guard Offers.shared.decline() else { return false }
            did = "Not now"
        case .suggest:
            Offers.shared.suggest()
            did = "Asking the dot"
        case .focusAnswer(let outcome):
            FocusSession.shared.answer(outcome)
            did = outcome == "done" ? "Marked done" : outcome == "more_time" ? "Another 10 minutes" : "Stopped there"
        case .reachYes:
            guard let what = Reachout.shared.takeYes() else { return false }
            undo = { Countdown.shared.cancel() }
            did = what
        case .chats:
            CodeChatsController.shared.show()
            undo = { CodeChatsController.shared.close() }
            did = "Your chats"
        case .meetingNotes(let start):
            if start {
                MeetingsModel.shared.start()
                StickyNoteController.shared.show(.meetings, activate: false)
                undo = { MeetingsModel.shared.discardCurrent() }
                did = "Taking notes"
            } else {
                MeetingsModel.shared.stop()
                did = "Notes stopped · writing them up"
            }
        case .note(let body):
            guard let take = StickyNoteController.shared.addNote(body) else { return false }
            undo = take
            did = "Note saved"
        }
        pending = (text, target, undo, Date().addingTimeInterval(graceSeconds))
        showToast("\(did)  ·  esc to paste instead", seconds: graceSeconds)
        return true
    }

    /// A question for Point ("Point, …", "explain this paper" with a PDF in front, or a follow-up
    /// while its answer window is open): ask it, paste nothing.
    private static func ask(_ text: String, target: NSRunningApplication?) -> Bool {
        guard Ask.available else { return false }
        let window = AskController.shared
        let own = target?.bundleIdentifier == Bundle.main.bundleIdentifier
        // In Point's window on the conversation, anything said is for it, even the first question.
        let followUp: VoiceCommand.FollowUp = window.awaitingReply ? .reply : (own && window.isKey) ? .inAnswerWindow
            : !window.isLive ? .none
            : (target?.bundleIdentifier != nil && target?.bundleIdentifier == window.session?.bundleID) ? .atItsSource : .none
        guard let question = VoiceCommand.question(text, pdfInFront: { FrontDocument.showsPDF(target) }, followUp: followUp)
        else { return false }
        window.ask(question, about: target)
        pending = (text, target, { AskController.shared.retractLast() }, Date().addingTimeInterval(graceSeconds))
        showToast("Asking Point  ·  esc to paste instead", seconds: graceSeconds)
        return true
    }

    /// Esc inside the grace period: take the command back and paste what was said.
    static func pasteInstead() {
        guard let p = pending else { return }
        pending = nil
        p.undo()
        pasteText(p.text, target: p.target) {}
    }
}
