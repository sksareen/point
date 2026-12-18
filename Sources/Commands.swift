// Spoken commands: a dictation that is, in full, an instruction to Point ("set a timer for two
// minutes", "I'm going to focus on the deck for 25 minutes") runs here and isn't pasted.
// This file is only the reading of the words; CommandRunner.swift acts on them.
//
// The whole utterance has to match. "Tell it to set a timer for two minutes in the test" is
// dictation, and so is anything this doesn't recognise: a miss pastes, which is the safe way to fail.

import Foundation

enum VoiceCommand: Equatable {
    case timer(seconds: Int)
    case stopTimer
    /// `label` nil with `here` true means "this": whatever app is in front.
    case focus(label: String?, minutes: Int, here: Bool)
    case done
    /// Answers to the dot's offer ("3 minutes on …?"), and asking it for one.
    case acceptOffer, declineOffer, suggest
    /// "Save a note: …": the words after it go on the note in Point's window.
    case note(String)
    /// An answer to "Done, another 10, or stop?" after a focus session: done, more_time or stopped.
    case focusAnswer(String)
    /// Yes to the line Point started a conversation with, when that yes does something.
    case reachYes
    /// "What's going on?": the list of your Claude Code chats and which are working.
    case chats
    /// "Take notes" / "stop notes": meeting notes (Meetings.swift). true starts, false stops.
    case meetingNotes(Bool)

    static let yesWords = #"^(yes|yeah|yep|yup|ok|okay|sure|alright|fine|go|do it|lets go|lets do it|lets do that|start|start it|yes please|sounds good)$"#

    /// "Save a note: buy stamps", "note to self, call the bank", "take a note that the demo moved".
    /// "Make a note of the changes" is an instruction to someone else, and stays dictation.
    static func noteBody(_ text: String) -> String? {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard said.count <= 2000 else { return nil }
        let patterns = [
            #"^(?:(?:hey |ok |okay )?point[,.:]? )?(?:please |can you |could you )?(?:save|take|make|add|write|jot|leave)(?: down)? (?:a |this as a |this )?(?:quick |new )?note(?: to self)?(?: that| saying)?\s*[:,.;—-]*\s+(.+)$"#,
            #"^(?:(?:hey |ok |okay )?point[,.:]? )?(?:new )?note to self\s*[:,.;—-]*\s+(.+)$"#,
            #"^(?:(?:hey |ok |okay )?point[,.:]? )?note\s*[:;—-]+\s*(.+)$"#,
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                  let m = re.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)),
                  let r = Range(m.range(at: 1), in: said) else { continue }
            var body = String(said[r]).trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'‘’"))
            if body.lowercased().hasPrefix("of ") || body.lowercased().hasPrefix("in ") || body.lowercased().hasPrefix("on the ") { return nil }
            guard body.count >= 2 else { return nil }
            body = body.prefix(1).uppercased() + body.dropFirst()
            return body
        }
        return nil
    }

    /// Stopping and finishing are only commands while there is something to stop; with nothing
    /// running, "I'm done" is just something you said.
    static func parse(_ text: String, timerRunning: Bool, focusActive: Bool,
                      offerPending: Bool = false, canSuggest: Bool = false,
                      focusAsking: Bool = false, reachYes: Bool = false, meetingRecording: Bool = false) -> VoiceCommand? {
        if let body = noteBody(text) { return .note(body) }
        if focusAsking || reachYes {
            let w = normalize(text)
            if focusAsking {
                if match(w, #"^((i am|im|yes|yeah|yep) )?(done|finished|all done|i finished it|finished it)$"#) != nil { return .focusAnswer("done") }
                if match(w, #"^((yes|yeah|ok|okay|sure) )?(another( round| ten| 10)?|one more( round)?|more( time)?|keep going|ten more( minutes)?|10 more( minutes)?|another 10 minutes|go again)$"#) != nil { return .focusAnswer("more_time") }
                if match(w, #"^(stop|no|nope|thats it|im stopping|stop here|not done|no more)$"#) != nil { return .focusAnswer("stopped") }
            }
            if reachYes, match(w, yesWords) != nil { return .reachYes }
        }
        var s = normalize(text)
        guard !s.isEmpty, s.count <= 160 else { return nil }
        let whole = s   // before "now" and "please" come off the end: "not now" is an answer
        s = strip(s, leading: ["hey point ", "ok point ", "okay point ", "point ", "ok ", "okay ", "please ",
                               "can you ", "could you "],
                  trailing: [" please", " for me", " now", " thanks", " thank you"])

        // Only while the dot is asking: otherwise "yes" is a word you said to someone else.
        if offerPending {
            if match(s, #"^(yes|yeah|yep|yup|ok|okay|sure|alright|fine|go|start|start it|do it|lets go|lets do it|lets start|yes lets go|yes start)$"#) != nil {
                return .acceptOffer
            }
            if match(whole, #"^(no|nope|nah|not now|later|maybe later|not right now|no thanks|no thank you|skip|skip it)$"#) != nil {
                return .declineOffer
            }
        }
        // "take notes", "start taking meeting notes", "take notes for this call"; "stop notes" while recording
        if match(s, #"^(?:start |begin )?(?:taking|take) (?:meeting |the |call )?notes(?: (?:for|on) (?:this|the) (?:call|meeting))?$"#) != nil {
            return meetingRecording ? nil : .meetingNotes(true)
        }
        if match(s, #"^(?:stop|end|finish)(?: taking)? (?:the |my )?(?:meeting |call )?notes$"#) != nil {
            return meetingRecording ? .meetingNotes(false) : nil
        }
        // "what's going on", "show me my conversations", "what are my agents doing"
        let chatsWord = #"(?:conversations|chats|sessions|agents|claude code(?: chats| sessions)?)"#
        if match(s, #"^(?:hey )?(?:whats|what is) (?:going on|happening)(?: with)?(?: (?:all )?(?:of )?my \#(chatsWord))?(?: right(?: now)?)?$"#) != nil
            || match(s, #"^(?:show|open|list)(?: me)?(?: all)? my \#(chatsWord)$"#) != nil
            || match(s, #"^(?:hey )?what are (?:all )?my \#(chatsWord) doing(?: right(?: now)?)?$"#) != nil
            || match(s, #"^(?:my )?\#(chatsWord)$"#) != nil {
            return .chats
        }
        if canSuggest, !focusActive,
           match(s, #"^(what should i (do|work on|start)( next| now)?|give me something( to do)?|suggest something|pick something for me)$"#) != nil {
            return .suggest
        }

        if match(s, #"^(stop|cancel|end|kill|clear) (the |my )?timer$"#) != nil {
            return timerRunning ? .stopTimer : nil
        }
        if match(s, #"^(i am|im) (done|finished)( focusing)?$"#) != nil
            || match(s, #"^done focusing$"#) != nil
            || match(s, #"^(stop|end) (the |my )?focus( session)?$"#) != nil {
            return focusActive ? .done : nil
        }

        let me = #"(?:i am |im |i will |ill |i )?(?:going to |want to |need to |have to )?"#
        let tail = #"(?: (?:and )?(?:set|start) (?:a |the )?timer)?(?: (?:and )?(?:track|watch) me)?"#
        let tracked = #" (?:and )?(?:track|watch) me"#

        // "… focus on <thing> for <time> [set a timer] [and track me]"
        if let g = match(s, "^\(me)(?:focus|focusing|work|working) on (.+) for (.+?)\(tail)$"),
           let secs = duration(g[1]) {
            return focus(g[0], secs)
        }
        // "focus for 25 minutes", "start a focus session for 25 minutes", "track me for 10 minutes"
        if let g = match(s, "^\(me)(?:start |begin )?(?:a )?(?:focus|focusing)(?: session)? for (.+?)\(tail)$")
            ?? match(s, #"^(?:track|watch) me for (.+)$"#)
            ?? match(s, "^(?:set|start) (?:a |the )?timer (?:for|of) (.+?)\(tracked)$"),
           let secs = duration(g[0]) {
            return focus(nil, secs, here: false)
        }

        // "set a timer for two minutes", "start a 5 minute timer", "timer 90 seconds", "10 minute timer"
        for pattern in [
            #"^(?:set|start|begin|give me|put on) (?:a |an |the )?timer (?:for|of) (.+)$"#,
            #"^(?:set|start|begin|give me|put on) (?:a |an )?(.+) timer$"#,
            #"^timer (?:for |of )?(.+)$"#,
            #"^(.+) timer$"#,
        ] {
            if let g = match(s, pattern), let secs = duration(g[0]) { return .timer(seconds: secs) }
        }
        return nil
    }

    // ─── Questions for Point ─────────────────────────────────────────────────

    /// Where a question could be continuing a conversation with Point.
    enum FollowUp { case none, inAnswerWindow, atItsSource, reply }

    private static let askWords = "what|whats|why|how|who|whos|when|where|which|explain|summarize|summarise|tell|give|show|"
        + "translate|define|compare|list|find|describe|walk|break|simplify|rewrite|read|check|critique|outline"

    /// The question, if this dictation is one for Point and not text to paste. Three ways in:
    ///  - it's addressed to Point: "Point, what is this chart saying?" (anywhere);
    ///  - a PDF is in front and it opens like a request about it: "explain this paper";
    ///  - a conversation with Point is open: anything said in its window, or anything
    ///    question-shaped said in the app it's about.
    /// `pdfInFront` is only called when the words look like such a request.
    static func question(_ text: String, pdfInFront: () -> Bool, followUp: FollowUp = .none) -> String? {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = normalize(said)
        let words = s.split(separator: " ").count
        // Hello on its own starts a conversation with Point.
        if match(s, #"^(hello|hi|hey|yo|good morning|morning|good afternoon|good evening)( there)?( point)?$"#) != nil
            || match(s, #"^(hello|hi|hey|ok|okay) point$"#) != nil { return said }
        guard words >= 2 || followUp == .inAnswerWindow || followUp == .reply, !s.isEmpty, said.count <= 600 else { return nil }

        // "Point, …": a comma (or other mark) after the name, or a question word straight after it.
        // "Point is a Mac app" is neither, and stays dictation.
        if let r = said.range(of: #"^(hey |ok |okay )?point\b"#, options: [.regularExpression, .caseInsensitive]) {
            let rest = said[r.upperBound...]
            let marked = rest.range(of: #"^\s*[,.:;!?—-]+\s*"#, options: .regularExpression)
            let q = (marked.map { String(rest[$0.upperBound...]) } ?? String(rest)).trimmingCharacters(in: .whitespaces)
            let qWords = normalize(q).split(separator: " ")
            let first = qWords.first.map(String.init) ?? ""
            let oneWordQuestion = marked != nil && qWords.count == 1 && (q.hasSuffix("?") || first == "tldr" || match(first, "^(\(askWords))$") != nil)
            if !q.isEmpty, qWords.count >= 2 || oneWordQuestion,
               marked != nil || match(first, "^(\(askWords))$") != nil {
                return q.prefix(1).uppercased() + q.dropFirst()
            }
        }

        let thing = "(?: (?:paper|pdf|document|doc|article|page|study|report|chapter|section))?"
        let openers = [
            "^(?:can you |could you |please )?(?:explain|summari[sz]e|break down|simplify|outline|critique|describe|walk me through) (?:this|the)\(thing)(?: .*)?$",
            "^(?:whats|what is|what does) (?:this|the)\(thing) (?:about|mean|say|saying|claim|claiming|show|showing|conclude|concluding|find|finding|prove|proving|propose|proposing|argue|arguing)(?: .*)?$",
            "^(?:give me|whats|what is) (?:a |the )?(?:summary|tldr|gist|short version)(?: of (?:this|the)\(thing))?$",
            "^what (?:are|is) the (?:key|main|big) (?:points|point|takeaways|takeaway|findings|finding|results|result|contributions|contribution|ideas|idea|claims|claim|conclusion|method)(?: (?:of|in|from) (?:this|the)\(thing))?$",
            "^tldr$",
        ]
        if (words >= 2 || s == "tldr"), openers.contains(where: { match(s, $0) != nil }), pdfInFront() { return said }

        // "What's this?" on its own is a question for Point wherever it's said: nobody dictates it.
        let anywhere = [
            "^(?:hey |ok |okay |so |wait )?(?:whats|what is|what the hell is|what the heck is) (?:this|that)(?: thing)?(?: here)?$",
            "^what am i (?:looking at|seeing)(?: here)?$",
            "^what does (?:this|that) (?:mean|say|do)$",
        ]
        if anywhere.contains(where: { match(s, $0) != nil }) { return said }

        switch followUp {
        case .inAnswerWindow: return said
        case .atItsSource:
            let first = s.split(separator: " ").first.map(String.init) ?? ""
            if said.hasSuffix("?") || match(first, "^(\(askWords)|and|so|but|is|are|does|do|did|can|could|should|would)$") != nil { return said }
        case .reply: return said
        case .none: break
        }
        return nil
    }

    private static func focus(_ thing: String?, _ seconds: Int, here: Bool? = nil) -> VoiceCommand {
        let minutes = max(1, Int((Double(seconds) / 60).rounded(.up)))
        let vague: Set<String> = ["this", "that", "it", "this thing", "this task", "this one", "this now", "this right now"]
        guard let thing, !vague.contains(thing) else {
            return .focus(label: nil, minutes: minutes, here: here ?? true)
        }
        return .focus(label: thing.prefix(1).uppercased() + thing.dropFirst(), minutes: minutes, here: false)
    }

    // ─── Words ───────────────────────────────────────────────────────────────

    /// Lowercase, apostrophes dropped ("I'm" → "im"), every other mark a space, "gonna" spelled out.
    static func normalize(_ text: String) -> String {
        var out = ""
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber { out.append(ch) }
            else if ch == "'" || ch == "’" { continue }
            else if ch == "." && out.last?.isNumber == true { out.append(ch) }   // 1.5
            else { out.append(" ") }
        }
        let words = out.split(separator: " ").map { w -> String in
            let w = w.hasSuffix(".") ? String(w.dropLast()) : String(w)
            switch w {
            case "gonna": return "going to"
            case "wanna": return "want to"
            case "gotta": return "have to"
            default: return w
            }
        }
        return words.joined(separator: " ")
    }

    private static func strip(_ s: String, leading: [String], trailing: [String]) -> String {
        var s = s, changed = true
        while changed {
            changed = false
            for p in leading where s.hasPrefix(p) { s = String(s.dropFirst(p.count)); changed = true }
            for p in trailing where s.hasSuffix(p) { s = String(s.dropLast(p.count)); changed = true }
        }
        return s
    }

    /// The capture groups if `pattern` matches all of `s`.
    private static func match(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }

    // ─── Durations ───────────────────────────────────────────────────────────

    private static let small: [String: Double] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "a": 1, "an": 1,
    ]
    private static let tens: [String: Double] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let units: [String: Double] = [
        "second": 1, "seconds": 1, "sec": 1, "secs": 1,
        "minute": 60, "minutes": 60, "min": 60, "mins": 60,
        "hour": 3600, "hours": 3600, "hr": 3600, "hrs": 3600,
    ]

    /// "two minutes", "90 seconds", "an hour and a half", "half an hour", "1 hour 30 minutes",
    /// "two and a half minutes", "twenty five min". Seconds, or nil unless every word is part of it.
    static func duration(_ phrase: String) -> Int? {
        var t = phrase.split(separator: " ").map(String.init)
        var total = 0.0, sawUnit = false, lastUnit = 0.0

        /// A number at the front of `t`: digits, a number word, or tens + ones.
        func number() -> Double? {
            guard let first = t.first else { return nil }
            if let n = Double(first), n >= 0 { t.removeFirst(); return n }
            if let n = tens[first] {
                t.removeFirst()
                if let next = t.first, let ones = small[next], ones > 0, ones < 10, next != "a", next != "an" {
                    t.removeFirst(); return n + ones
                }
                return n
            }
            if let n = small[first] { t.removeFirst(); return n }
            return nil
        }

        while !t.isEmpty {
            if t.first == "and" { t.removeFirst(); continue }
            // "half an hour", "half a minute"
            if t.count >= 3, t[0] == "half", t[1] == "a" || t[1] == "an", let u = units[t[2]] {
                total += u / 2; sawUnit = true; lastUnit = u; t.removeFirst(3); continue
            }
            // "… and a half" after a unit: half of that unit
            if t.count >= 2, t[0] == "a", t[1] == "half", sawUnit, t.count == 2 {
                total += lastUnit / 2; t.removeFirst(2); continue
            }
            guard var n = number() else { return nil }
            // "two and a half minutes"
            if t.count >= 4, t[0] == "and", t[1] == "a", t[2] == "half", units[t[3]] != nil {
                n += 0.5; t.removeFirst(3)
            }
            guard let word = t.first, let u = units[word] else { return nil }
            t.removeFirst()
            total += n * u; sawUnit = true; lastUnit = u
        }
        let secs = Int(total.rounded())
        return sawUnit && (5...86_400).contains(secs) ? secs : nil
    }

    /// "2 minutes", "90 seconds", "1 hour 30 minutes": for the toast.
    static func spoken(seconds: Int) -> String {
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        if seconds < 60 || (seconds % 60 != 0 && seconds < 120) { return unit(seconds, "second") }
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return [h > 0 ? unit(h, "hour") : nil, m > 0 ? unit(m, "minute") : nil, s > 0 ? unit(s, "second") : nil]
            .compactMap { $0 }.joined(separator: " ")
    }
}
