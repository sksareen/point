// The judge: reads the one line typed or said into Point's box and says whether it is a change to
// the to-do list (add, tick, drop, delete, and which items) or something to ask. A typed verdict,
// never prose.
//
// It runs on the Mac's built-in model (Apple's FoundationModels), so it is quick, costs nothing,
// needs no network and sends nothing anywhere. Where that model isn't there, every line is "ask",
// and Chat does what it always did.
//
// The model only gets a vote: of a line that already has the words for it, which kind it is, and
// whether an "and" joins two new items or sits inside one. Code decides the rest, and always
// towards "ask", which is the safe way to fail: a question mark, a question word, a "not", more
// than one sentence, a pointer at the screen ("this", "here"), no list words at all, or a tick,
// drop or delete where any word left on the line doesn't name exactly one item on the list. The
// words of an item always come from the line or the list, never from the model.

import Foundation
#if canImport(FoundationModels)
import FoundationModels

@available(macOS 26.0, *)
@Generable
enum JudgeAction: String {
    case add, done, drop, remove, ask
}

@available(macOS 26.0, *)
@Generable
struct JudgeReply {
    @Guide(description: "What the line asks for")
    var action: JudgeAction
    @Guide(description: "For add: each new to-do item separately, in the person's own words. Empty otherwise.")
    var items: [String]
    @Guide(description: "True only when every item is a task or errand to do later, or a thing to buy. False for cooking steps, sums, and changes to a document, code or design.")
    var itemsAreTasks: Bool
}

@available(macOS 26.0, *)
@Generable
enum JudgeLine: String {
    case toDoEntry, question, remark, greeting, computerInstruction
}

@available(macOS 26.0, *)
@Generable
struct JudgeBoxReply {
    @Guide(description: "What kind of line this is")
    var kind: JudgeLine
}
#endif

/// First past the post between the model and the clock.
private final class JudgeOnce: @unchecked Sendable {
    private var taken = false
    private let lock = NSLock()
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if taken { return false }; taken = true; return true }
}

enum Judge {
    enum Kind: String { case add, done, drop, remove, ask }

    struct Verdict: Equatable {
        let kind: Kind
        /// add: the new items, in the speaker's words. done, drop, remove: the items as they are written on the list.
        let items: [String]
        /// What decided it, for the log and the self test.
        let why: String
        /// An add made from a line with no "add" in it ("buy stamps"): a guess, so the box can offer "Ask instead".
        var bare = false
        static func ask(_ why: String) -> Verdict { Verdict(kind: .ask, items: [], why: why) }
    }

    /// Longer than this and the line goes to Chat instead of waiting.
    static let limit: TimeInterval = 1.5

    static var available: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    static let instructions = """
    One line was typed or said to an assistant that keeps a person's to-do list. Say what it asks for.
    add: put new items on the to-do list.
    done: tick off items they finished ("cross off", "tick", "check off", "mark as done", "finished", "did").
    drop: items they decided not to do ("drop", "skip", "not going to", "not doing").
    remove: delete items from the list ("remove", "delete", "take off").
    ask: anything else: a question, a request to explain, write, find, set or change something, a plain statement, \
    or adding to something that is not the to-do list (a document, a calendar, code, a sum, a recipe).
    items: for add only, each new item as its own entry, in their words, without "add" or "to my list". Empty otherwise.
    A line that starts with "add" and does not mention the list is add only when what follows is a task or errand \
    (pay rent, call the bank) or a thing to buy (milk, stamps). A cooking step (add salt to taste), a sum (add 4 and 9) \
    or a change to a document, code or design (add a heading, add more padding) is ask.
    """

    // ─── Reading a line ───────────────────────────────────────────────────────

    /// The verdict, on the main queue. `list`: the lines of the to-do list to match against (the file's, if nil).
    static func route(_ text: String, list: [String]? = nil, completion: @escaping (Verdict) -> Void) {
        Task.detached(priority: .userInitiated) {
            let v = await verdict(for: text, list: list)
            DispatchQueue.main.async { completion(v) }
        }
    }

    static func verdict(for raw: String, list: [String]? = nil) async -> Verdict {
        let (text, settled) = settle(raw)
        if let settled { return settled }
        guard available else { return .ask("no model on this Mac") }
        guard let reply = await generate(text) else { return .ask("model was slow or failed") }
        let lines = list ?? ((try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        return check(kind: reply.kind, items: reply.items, tasks: reply.tasks, text: text, lines: lines)
    }

    /// For callers off the main thread (the control socket): the same, waited for.
    static func verdictBlocking(_ text: String, list: [String]? = nil) -> Verdict {
        let done = DispatchSemaphore(value: 0)
        var out = Verdict.ask("no answer")
        Task.detached { out = await verdict(for: text, list: list); done.signal() }
        done.wait()
        return out
    }

    private static func has(_ pattern: String, _ s: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
    private static func cut(_ pattern: String, from s: String, with: String = " ") -> String {
        s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
    }

    private static let addStart = #"^add\b\s*[:,\-]?\s*"#
    private static let addWord = #"\b(add|put)\b"#
    private static let listEnd = #"\s+(to|on|onto) (my|the) (to-?do )?list$"#
    private static let listAnywhere = #"\s+(to|on|onto) (my|the) (to-?do )?list\b"#
    private static let doneWords = #"\b(tick off|ticked off|tick|ticked|check off|checked off|cross off|crossed off|cross out|crossed out|mark|marked|as done|done with|done|finished|completed|did)\b"#
    private static let dropWords = #"\b(drop|dropping|skip|skipping|not going to do|not going to|not gonna do|not gonna|not doing|won't do|scratch)\b"#
    private static let removeWords = #"\b(remove|delete|take\b.+\boff)\b"#
    private static let removeBits = #"\b(remove|delete|take|off)\b"#
    private static let askStarters: Set<String> = [
        "what", "whats", "why", "how", "hows", "who", "whos", "when", "where", "wheres", "which", "whose", "whether",
        "is", "are", "am", "was", "were", "do", "does", "did", "can", "could", "should", "would", "will", "shall",
        "have", "has", "had", "any", "if", "unless", "maybe", "tell", "explain", "show", "summarize", "summarise",
        "describe", "define", "translate", "write", "draft", "find", "search", "look", "give", "list", "read", "open",
        "help", "compare", "calculate", "convert", "set", "start", "stop", "make", "change", "turn", "remind", "lets",
    ]
    // "add the totals", "add a heading", "add up": something is being added to something else, or summed.
    private static let notAnItemStart = #"^(the|a|an|some|more|another|any|all|up|to|in|on|onto|into|it|them|that|those|one|two|three|four|five|six|seven|eight|nine|ten|\d+)\b"#
    // Places that aren't the to-do list: "add a section to the doc" is not a to-do.
    private static let elsewhere = #"\b(to|into|in|on|onto) (the|my|our|your|a|an) (\w+ ){0,2}(doc|docs|document|file|page|slide|slides|deck|email|message|calendar|cart|basket|spreadsheet|sheet|notes?|code|repo|project|script|function|class|plan|report|draft|post|thread|chat|channel|playlist|queue|app|settings|website|site|readme|recipe|order|invoice|meeting|agenda|bill|budget|form|table|database|wiki|ticket|issue|pr|branch|folder|album|menu|contract|proposal|presentation)\b"#
    private static let otherList = #"\b(?!my\b|the\b|to-?do\b|a\b|this\b|that\b)\w+ list\b"#

    /// The line tidied ("please" and "can you" off, "+ x" and "to-do: x" as "add x"), whether it was
    /// put to the assistant ("can you …", "please …"), and "ask" when its shape alone says so.
    static func tidy(_ raw: String) -> (text: String, addressed: Bool, verdict: Verdict?) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
        if text.isEmpty { return (text, false, .ask("empty")) }
        if text.contains("\n") { return (text, false, .ask("more than one line")) }
        if text.hasSuffix("?") { return (text, false, .ask("question mark")) }
        var addressed = false
        for (pattern, toAssistant) in [(#"^(hey|ok|okay|so|um|uh)[, ]+"#, false), (#"^point[,:]? +"#, true), (#"^(please|pls|kindly)[, ]+"#, true),
                                       (#"^(can|could|would|will) you (please )?"#, true),
                                       (#"^(i want you to|i need you to|i'd like you to|go ahead and) "#, true),
                                       (#"[, ]+(please|thanks|thank you)[.! ]*$"#, true), (#"[.! ]+$"#, false)] {
            let before = text
            text = cut(pattern, from: text, with: "")
            if toAssistant, text != before { addressed = true }
        }
        text = cut(#"^(\+\s*|(new (item|to-?do|task)|to-?do|task)\s*:\s*|new (item|to-?do|task)\s+)"#, from: text, with: "add ")
        // "add to my list: buy stamps" is "add buy stamps to my list".
        if let r = text.range(of: #"^(add|put) (to|on|onto) (my|the) (to-?do )?list\s*[:,\-]?\s+"#, options: [.regularExpression, .caseInsensitive]) {
            text = "add " + text[r.upperBound...] + " to my list"
        }
        text = text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return (text, addressed, .ask("empty")) }
        if text.count > 160 || text.split(separator: " ").count > 28 { return (text, addressed, .ask("long")) }
        if has(#"[.!?;]\s+\S"#, text) { return (text, addressed, .ask("more than one sentence")) }
        // "this page", "what's this" point at the screen; "this weekend" doesn't.
        let times = #"\bthis (morning|afternoon|evening|week|weekend|month|year|quarter|spring|summer|fall|autumn|winter|(mon|tues|wednes|thurs|fri|satur|sun)day)\b"#
        if has(#"\b(this|here|these)\b"#, cut(times, from: text)) { return (text, addressed, .ask("points at the screen")) }
        return (text, addressed, nil)
    }

    private static let saysNo = #"\bnot\b|n't\b|\bnever\b|\byet\b|\bcannot\b"#

    /// What code alone can settle for a line that has to say "add", "tick" and so on to change the
    /// list. Returns the tidied line, and a verdict when no model is needed: always "ask".
    static func settle(_ raw: String) -> (text: String, verdict: Verdict?) {
        let (text, _, shaped) = tidy(raw)
        if let shaped { return (text, shaped) }
        let first = text.lowercased().split(separator: " ").first.map { $0.filter(\.isLetter) } ?? ""
        if askStarters.contains(String(first)) { return (text, .ask("starts like a question or a request")) }
        // "don't tick gym", "gym isn't done yet": saying no. ("not doing", "won't do" are how you drop.)
        if has(saysNo, cut(dropWords, from: text)) { return (text, .ask("says no")) }
        if allowed(text).isEmpty { return (text, .ask("no list words")) }
        return (text, nil)
    }

    /// The list kinds this line has the words for. Nothing else the model says is believed.
    static func allowed(_ text: String) -> Set<Kind> {
        var out: Set<Kind> = []
        // "... to my list" at the end with an "add" or "put" before it, or a line that starts with "add"
        // and goes on like a task ("add pay rent"), not like a sum or an edit ("add the totals", "add a heading").
        if has(listEnd, text) {
            if has(addWord, cut(listEnd, from: text, with: "")) { out.insert(.add) }
        } else if has(addStart, text), !has(notAnItemStart, cut(addStart, from: text, with: "")),
                  !has(elsewhere, text), !has(otherList, text) {
            out.insert(.add)
        }
        if has(doneWords, text) { out.insert(.done) }
        if has(dropWords, text) { out.insert(.drop) }
        if has(removeWords, text) { out.insert(.remove) }
        return out
    }

    /// Load the model at launch (and when the box takes focus), so the first line isn't the slow one.
    static func prewarm() {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *), available else { return }
        Task.detached(priority: .utility) {
            let session = LanguageModelSession(instructions: instructions)
            session.prewarm()
            _ = try? await session.respond(to: "add buy stamps", generating: JudgeReply.self, options: GenerationOptions(sampling: .greedy))
        }
        #endif
    }

    /// The model's answer, or nil once `limit` has passed.
    private static func inTime<T>(_ work: @escaping () async -> T?) async -> T? {
        await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            let once = JudgeOnce()
            let task = Task.detached(priority: .userInitiated) {
                let answer = await work()
                if once.claim() { cont.resume(returning: answer) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
                guard once.claim() else { return }
                task.cancel()
                cont.resume(returning: nil)
            }
        }
    }

    private static func generate(_ text: String) async -> (kind: Kind, items: [String], tasks: Bool)? {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else { return nil }
        return await inTime {
            // The likeliest answer every time, so the same line always gets the same verdict.
            // A new session each time: no line should colour the next.
            let reply = try? await LanguageModelSession(instructions: instructions)
                .respond(to: text, generating: JudgeReply.self, options: GenerationOptions(sampling: .greedy))
            return reply.flatMap { r in Kind(rawValue: r.content.action.rawValue).map { ($0, r.content.items, r.content.itemsAreTasks) } }
        }
        #else
        return nil
        #endif
    }

    // ─── Checking what the model said ─────────────────────────────────────────

    private static let filler: Set<String> = ["the", "a", "an", "my", "item", "items", "one", "ones", "thing", "things", "about",
                                              "task", "tasks", "to", "todo", "list", "from", "off", "on", "of", "that", "it", "as", "done"]
    // Words around an item that say nothing about which one.
    private static let chatter: Set<String> = ["i", "m", "im", "ve", "ive", "ll", "today", "now", "already", "just", "please", "too", "also",
                                               "tonight", "have", "am", "was", "is", "got", "actually", "for", "me", "will", "been", "with", "and"]
    private static let empties: Set<String> = ["it", "that", "them", "those", "something", "stuff", "everything", "all", "anything", "one", "ones"]

    private static func words(_ s: String) -> [String] { ListEdit.norm(s).split(separator: " ").map(String.init) }

    /// The one item on the list these words name: every word said is in it, or all of it was said.
    /// Ticked items count only for delete.
    static func match(_ said: String, in lines: [String], kind: Kind) -> (line: Int, text: String)? {
        let want = words(said).filter { !filler.contains($0) }
        guard !want.isEmpty else { return nil }
        var hits: [(Int, String, Bool)] = []
        for (i, raw) in lines.enumerated() {
            let l = raw.trimmingCharacters(in: .whitespaces)
            let isOpen = l.hasPrefix("- [ ] ")
            let isClosed = l.hasPrefix("- [x] ") || l.hasPrefix("- [X] ") || l.hasPrefix("- [-] ")
            guard isOpen || (isClosed && kind == .remove) else { continue }
            let item = String(l.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            let have = Set(words(item))
            let core = have.subtracting(filler)
            let saidIsInItem = want.allSatisfy(have.contains)
            let itemIsInSaid = !core.isEmpty && core.isSubset(of: Set(want))
            guard saidIsInItem || (itemIsInSaid && Set(want) == core) else { continue }
            hits.append((i, item, Set(want) == core))
        }
        if hits.count == 1 { return (hits[0].0, hits[0].1) }
        let exact = hits.filter(\.2)
        return exact.count == 1 ? (exact[0].0, exact[0].1) : nil
    }

    /// The items a tick, drop or delete line names, read straight off the line: take the command
    /// words away, split at "and" and commas, and every piece left must name exactly one item.
    /// Nil if any piece doesn't: a line with a word in it that isn't accounted for goes to Chat.
    static func named(in text: String, lines: [String], kind: Kind) -> [String]? {
        guard let editKind = ([.done: .done, .drop: .drop, .remove: .remove] as [Kind: ListEdit.Kind])[kind] else { return nil }
        var t = text.lowercased()
        t = cut(#"\s+(from|off|on) (my|the) (to-?do )?list\b"#, from: t)
        for pattern in [doneWords, dropWords, removeBits] { t = cut(pattern, from: t) }
        let parts = t.components(separatedBy: " and ").flatMap { $0.components(separatedBy: ",") }
        var out: [String] = []
        for part in parts {
            let w = words(part).filter { !filler.contains($0) && !chatter.contains($0) }
            if w.isEmpty { continue }
            // The list's own finder too, on the item as written, so the change lands on the same line.
            guard let hit = match(w.joined(separator: " "), in: lines, kind: kind),
                  ListEdit.find(hit.text, in: lines, kind: editKind) == hit.line else { return nil }
            if !out.contains(hit.text) { out.append(hit.text) }
        }
        return out.isEmpty ? nil : out
    }

    /// The model's answer, kept only if the line itself backs it up.
    static func check(kind: Kind, items raw: [String], tasks: Bool = true, text: String, lines: [String]) -> Verdict {
        guard kind != .ask else { return .ask("model: not a list change") }
        guard allowed(text).contains(kind) else { return .ask("model said \(kind.rawValue), the line has no words for it") }
        guard kind == .add else {
            // The model only picks the kind here. Which items is read off the line and the list.
            guard let items = named(in: text, lines: lines, kind: kind) else { return .ask("doesn't name exactly one item on the list") }
            return Verdict(kind: kind, items: items, why: "model")
        }
        // The words of each item come from the line, never from the model. The model's part is how
        // many items there are: whether an "and" joins two tasks or sits inside one.
        guard let pieces = newItems(in: text) else { return .ask("no item named") }
        // Without "to my list" on the line, the model also has to think these are tasks ("add salt to taste" isn't).
        if !tasks, !has(listEnd, text) { return .ask("model: not something for a to-do list") }
        let count = raw.filter { !words($0).isEmpty }.count
        var items = pieces
        if pieces.count > 1, count < pieces.count {
            if count <= 1 {
                items = [whole(text)]
            } else {
                // Fewer than every "and" and comma would give: follow the model where its items are runs of ours.
                var grouped: [String] = [], i = 0
                for said in raw.map(ListEdit.norm) where !said.isEmpty {
                    var run: [String] = []
                    while i < pieces.count, ListEdit.norm(run.joined(separator: " and ")) != said, run.count < 4 { run.append(pieces[i]); i += 1 }
                    guard ListEdit.norm(run.joined(separator: " and ")) == said else { return .ask("couldn't tell the items apart") }
                    grouped.append(run.joined(separator: " and "))
                }
                guard i == pieces.count else { return .ask("couldn't tell the items apart") }
                items = grouped
            }
        }
        for item in items {
            let w = words(item)
            if w.allSatisfy({ empties.contains($0) || filler.contains($0) }) { return .ask("no item named") }
        }
        if items.allSatisfy({ $0.allSatisfy { $0.isNumber || $0.isWhitespace || $0 == "." } }) { return .ask("numbers, not items") }
        return Verdict(kind: .add, items: items, why: "model")
    }

    /// What comes after "add" or "put", without "to my list".
    private static func whole(_ text: String) -> String {
        var t = text
        if let r = t.range(of: addWord, options: [.regularExpression, .caseInsensitive]) { t = String(t[r.upperBound...]) }
        t = cut(listAnywhere, from: t, with: "")
        t = cut(#"\s+(to|for) today$"#, from: t, with: "")
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " :,-.;!"))
    }

    /// The new items an add line names, split at every comma and "and". Nil if there are none.
    static func newItems(in text: String) -> [String]? {
        let parts = whole(text).components(separatedBy: ",").flatMap { part -> [String] in
            let p = cut(#"^\s*and\s+"#, from: part, with: "")
            return p.components(separatedBy: " and ")
        }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " :,-.;!")) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts
    }

    // ─── The box ──────────────────────────────────────────────────────────────
    //
    // A line typed into the "Ask or add" box. The box is where to-dos are added, so a line with no
    // "add" in it ("buy stamps", "dentist") is a to-do unless it reads like something for the
    // assistant ("plan my day") or a remark ("running late"). Code settles what it can; the model
    // is asked only what kind of line it is, and its word counts for two things: "remark" stops an
    // add, and a line that doesn't start with a task word is added only if the model calls it a
    // to-do. An add made this way is marked `bare`, so the box can offer "Ask instead".

    static let boxInstructions = """
    Someone is writing on a paper notepad. Say what kind of line this is.
    toDoEntry: an entry for a to-do list. It names a task, an errand, a chore, an appointment, or a thing to buy, make, write, \
    read or fix. A few words that start with an action, or just the name of the thing.
    question: asks for a fact or an answer.
    remark: says how things are or what happened.
    greeting: hello, thanks, ok, yes, no.
    computerInstruction: only makes sense said to a computer or an app: timers, settings, colors, searching the web, \
    summaries, explanations, translations.
    """

    /// The verdict for a line typed into the box, on the main queue.
    static func routeBox(_ text: String, list: [String]? = nil, completion: @escaping (Verdict) -> Void) {
        Task.detached(priority: .userInitiated) {
            let v = await boxVerdict(for: text, list: list)
            DispatchQueue.main.async { completion(v) }
        }
    }

    static func boxVerdictBlocking(_ text: String, list: [String]? = nil) -> Verdict {
        let done = DispatchSemaphore(value: 0)
        var out = Verdict.ask("no answer")
        Task.detached { out = await boxVerdict(for: text, list: list); done.signal() }
        done.wait()
        return out
    }

    // Openers that are never the start of a to-do.
    private static let boxAskOpeners: Set<String> = [
        "what", "whats", "why", "how", "hows", "who", "whos", "when", "where", "wheres", "which", "whose", "whether",
        "is", "are", "am", "was", "were", "does", "did", "can", "could", "should", "would", "will", "shall", "has", "had",
        "any", "if", "unless", "maybe", "lets", "explain", "summarize", "summarise", "describe", "define", "translate",
        "calculate", "convert", "compare", "show", "search", "google", "brainstorm", "suggest", "recommend", "generate",
        "rephrase", "list", "focus", "pause", "resume", "undo", "retry",
        "anything", "anyone", "anybody", "nothing", "nobody", "everything", "everyone",
    ]
    private static let pronouns: Set<String> = ["i", "you", "we", "they", "he", "she", "it", "there", "anyone", "someone", "anybody", "any", "my", "your"]
    // Whole lines that are an answer or a nod, not a to-do.
    private static let pleasantries: Set<String> = [
        "thanks", "thank you", "thx", "ty", "ok", "okay", "k", "hi", "hello", "hey", "yo", "yes", "yep", "yeah", "no", "nope", "nah",
        "sure", "cool", "nice", "great", "awesome", "perfect", "good", "fine", "lol", "haha", "hmm", "test", "testing", "please",
        "sorry", "bye", "goodbye", "good morning", "good night", "good evening", "good afternoon", "sounds good", "got it",
        "do it", "go ahead", "go on", "continue", "more", "again", "stop", "wait", "cancel", "never mind", "nevermind",
        "nice work", "good job", "well done", "one more thing", "also", "help", "same", "right", "true", "wow",
    ]
    // "I need to …", "remember to …": a to-do said the long way.
    private static let needLead = #"^((i|we) (still )?(need|have|ought|want|got) to|(i|we)('ve| have) got to|(i|we) (should|must|gotta)|need to|have to|got to|gotta|must|remember to|(don't|dont|do not) forget to|time to)\s+"#
    private static let remarkStart = #"^(i|i'm|im|i've|ive|i'll|i'd|it|it's|its|that|that's|thats|there|there's|theres|they|they're|he|he's|she|she's|we|we're|you|you're|your)\b"#
    private static let boxAskRules: [(String, String)] = [
        (#"^\w+ (me|us)\b|\bfor (me|us)\b"#, "asks the assistant for something"),
        (#"\bmy (day|week|month|time|schedule|lessons?|reps|missions?|goals?|notes?|list|to-?dos?|tasks?|focus|stats|progress|screen|activity|streak|priorities)\b"#, "about their own day, time or notes"),
        (#"\b(my|the) (to-?do )?list\b|\bto-?dos?\b"#, "about the list"),
        (#"\btimers?\b|\bpomodoro\b|\bfocus (on|for|mode|session|time|block)\b|\b(start|stop|end|begin) focus\b"#, "a timer or a focus session"),
        (#"\b(the|point's) (dot|theme|accent|sidebar|font|text size|cursor|pointer|overlay|shortcut|hotkey)\b|\bsettings\b|\bpreferences\b|\b(dark|light) mode\b|\b(bigger|smaller|larger) (text|font)\b|\b(text|font) (bigger|smaller|larger)\b"#, "about how the app looks or behaves"),
        (#"^(make|change|dock|hide|show|move|resize|shrink|pin|unpin|close|open) the window\b"#, "about how the app looks or behaves"),
        (#"^(turn (on|off)|mute|unmute|enable|disable|silence) (the |all )?(sounds?|notifications?|animations?|alerts?|dictation|voice)\b"#, "about how the app looks or behaves"),
        (#"^look up\b|^(weather|forecast|news|capital|meaning|definition|synonyms?|antonyms?|population|directions|distance|recipe for|best|cheapest|nearest|time in)\b|\bnear me\b|\b(price|rate|score)$"#, "something to look up"),
        (#"^(write|draft|make|create|compose|come up with|give)( up)?( a| an| some| \d+| a few| a list of)? (haiku|poem|joke|limerick|story|song|tweet|caption|tagline|slogan|summary|list of|regex|function|script|sentence|paragraph|title|headline|subject line|bio|names?|ideas?|pep talk)\b"#, "something for the assistant to write"),
        (#"\b(is|are|was|were|am|been|went|came|got|seems|seemed|feels|felt)\b"#, "a remark"),
        (#"\b\w{3,}ed( (today|yesterday|again|already|early|late|finally|now))?$"#, "a remark"),
        (#"^(so|too|very|just|almost|kinda|really|still|feeling|heading)\b|^running (late|behind)\b"#, "a remark"),
        (#"^(long|rough|tough|great|good|bad|busy|crazy|slow|quiet|weird) (day|week|morning|afternoon|night|one)$"#, "a remark"),
    ]
    // Words a to-do starts with.
    private static let taskWords: Set<String> = [
        "buy", "get", "grab", "pick", "drop", "return", "order", "reorder", "pay", "call", "phone", "ring", "email", "text", "message",
        "ping", "send", "mail", "ship", "post", "book", "rebook", "schedule", "reschedule", "cancel", "confirm", "renew", "register",
        "apply", "sign", "submit", "file", "fill", "complete", "finish", "start", "begin", "do", "redo", "make", "cook", "bake", "prep",
        "prepare", "clean", "wash", "tidy", "vacuum", "sweep", "mop", "dust", "declutter", "organize", "organise", "sort", "fold", "iron",
        "water", "feed", "walk", "mow", "rake", "shovel", "fix", "repair", "replace", "install", "assemble", "hang", "paint", "build",
        "set", "update", "upgrade", "charge", "print", "scan", "write", "draft", "edit", "revise", "proofread", "read", "reread",
        "review", "study", "practice", "practise", "learn", "research", "plan", "outline", "design", "sketch", "record", "publish",
        "launch", "deploy", "test", "debug", "refactor", "merge", "push", "release", "check", "verify", "measure", "weigh", "track",
        "log", "visit", "meet", "see", "attend", "go", "take", "bring", "pack", "unpack", "move", "donate", "sell", "refill", "restock",
        "wrap", "deliver", "collect", "deposit", "withdraw", "transfer", "invoice", "follow", "reply", "respond", "rsvp", "answer",
        "ask", "tell", "remind", "invite", "thank", "congratulate", "talk", "speak", "chat", "discuss", "catch", "look", "find",
        "figure", "think", "decide", "choose", "negotiate", "hire", "interview", "train", "teach", "present", "pitch", "demo",
        "stretch", "run", "jog", "swim", "lift", "exercise", "meditate", "journal", "shower", "floss", "shave", "trim", "cut", "sew",
        "plant", "prune", "recycle", "shred", "archive", "delete", "remove", "clear", "empty", "unsubscribe", "subscribe", "download",
        "upload", "sync", "export", "import", "turn", "change", "open", "close", "lock", "unlock", "give", "help", "stop", "create",
        "put", "try", "use", "join", "leave", "quit", "switch", "restart", "reset", "connect", "configure", "defrost", "chop", "roast",
        "grill", "vote", "estimate", "budget", "save", "invest", "frame", "mount", "drill", "sand", "seal", "patch", "unclog", "inspect",
        "audit", "reconcile", "label", "tag", "rename", "backup", "wipe", "extend", "activate", "redeem", "claim", "dispute", "appeal",
        "report", "notify", "brief", "delegate", "assign", "approve", "skip", "have", "mark", "sharpen", "tune", "swap", "top",
        "arrange", "rearrange", "hem", "polish", "rinse", "soak", "scrub", "wax", "defrag", "draw", "translate",
    ]
    private static let tickOnly = #"\b(tick|ticked|check off|checked off|cross off|crossed off|cross out|crossed out|as done)\b"#

    /// Does the line share a word with anything on the list? (After the command words are gone.)
    /// A "drop" or "done" line that doesn't is not about the list: "drop off the parcel".
    private static func touchesList(_ text: String, _ lines: [String]) -> Bool {
        var t = text.lowercased()
        for pattern in [doneWords, dropWords, removeBits] { t = cut(pattern, from: t) }
        let said = Set(words(t).filter { $0.count > 2 && !filler.contains($0) && !chatter.contains($0) })
        guard !said.isEmpty else { return true }   // "tick", "skip", "finished": a command with nothing after it
        for raw in lines {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("- [") else { continue }
            if !said.isDisjoint(with: words(String(l.dropFirst(6)))) { return true }
        }
        return false
    }

    /// Why a line with no list words is for Chat, as far as code can tell. Nil if it could be a to-do.
    static func boxAsk(_ text: String) -> String? {
        if pleasantries.contains(ListEdit.norm(text)) { return "a nod, not a to-do" }
        let needs = has(needLead, text)
        if !needs, has(remarkStart, text) { return "a remark" }
        for (pattern, why) in boxAskRules where has(pattern, text) {
            // "get the forms signed", "have the car washed", "I've got to call the bank" are to-dos.
            if why == "a remark", needs || has(#"^(get|have)\b"#, text) { continue }
            return why
        }
        return nil
    }

    /// Does the line start the way a to-do does: "buy …", "call …", "I need to …"?
    static func startsLikeTask(_ text: String) -> Bool {
        if has(needLead, text) || has(#"^back up\b"#, text) { return true }
        let first = text.lowercased().split(separator: " ").first.map { $0.filter(\.isLetter) } ?? ""
        return taskWords.contains(String(first))
    }

    static func boxVerdict(for raw: String, list: [String]? = nil) async -> Verdict {
        let (text, addressed, shaped) = tidy(raw)
        if let shaped { return shaped }
        let firstTwo = text.lowercased().split(separator: " ").prefix(2).map { String($0.filter { $0.isLetter || $0 == "'" }) }
        let first = (firstTwo.first ?? "").replacingOccurrences(of: "'", with: "")
        if boxAskOpeners.contains(first) { return .ask("starts like a question or a request") }
        if ["do", "have"].contains(first), firstTwo.count > 1, pronouns.contains(firstTwo[1]) { return .ask("starts like a question") }
        if has(saysNo, cut(dropWords, from: cut(#"^(don't|dont|do not) forget (to )?"#, from: text))) { return .ask("says no") }

        // A line with list words goes the way it always did.
        let kinds = allowed(text)
        if !kinds.isEmpty {
            if kinds.contains(.add) { return await verdict(for: raw, list: list) }
            let lines = list ?? ((try? String(contentsOf: LIST_FILE, encoding: .utf8)) ?? "").components(separatedBy: "\n")
            if kinds.contains(where: { named(in: text, lines: lines, kind: $0) != nil }) { return await verdict(for: raw, list: list) }
            // It names nothing on the list. "cross off laundry" was still meant for the list; "drop off
            // the parcel" and "get the forms done" share no word with it, and are to-dos of their own.
            if has(tickOnly, text) || touchesList(text, lines) { return .ask("doesn't name exactly one item on the list") }
        }

        if addressed { return .ask("put to the assistant") }
        if first == "add" { return .ask("an add that isn't for the list") }   // "add 15 and 27", "add a heading"
        if let why = boxAsk(text) { return .ask(why) }
        let taskStart = startsLikeTask(text)
        let short = text.split(separator: " ").count <= 8
        func add(_ why: String) -> Verdict { Verdict(kind: .add, items: [text], why: why, bare: true) }
        guard available, let line = await generateBox(text) else {
            return short ? add("bare line: short, and the model didn't answer") : .ask("the model didn't answer")
        }
        switch line {
        case "remark": return .ask("model: a remark")
        case "toDoEntry": return add("bare line: model")
        default: return taskStart ? add("bare line: starts like a task") : .ask("model: \(line)")
        }
    }

    private static func generateBox(_ text: String) async -> String? {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else { return nil }
        return await inTime {
            (try? await LanguageModelSession(instructions: boxInstructions)
                .respond(to: text, generating: JudgeBoxReply.self, options: GenerationOptions(sampling: .greedy)))?.content.kind.rawValue
        }
        #else
        return nil
        #endif
    }

    // ─── Doing it ─────────────────────────────────────────────────────────────

    /// Makes the change in the list file and returns a line for a toast. Nil if there was nothing to do.
    static func carryOut(_ v: Verdict) -> String? {
        let kinds: [Kind: ListEdit.Kind] = [.add: .add, .done: .done, .drop: .drop, .remove: .remove]
        lastLock.lock(); lastAdd = nil; lastLock.unlock()   // `undo` is only ever for the change just made
        guard let kind = kinds[v.kind], !v.items.isEmpty else { return nil }
        guard let text = ListPlan.readForEdit() else { return "Couldn\u{2019}t read the list, so nothing changed" }
        let (out, missed) = ListEdit.apply(v.items.map { ListEdit.Change(kind: kind, item: $0) }, to: text, today: ListPlan.heading(for: Date()))
        guard missed.isEmpty else { return "The list changed. Nothing done." }
        guard out != text else { return v.kind == .add ? "Already on today\u{2019}s list" : nil }
        do { try out.write(to: LIST_FILE, atomically: true, encoding: .utf8) } catch { return "Couldn\u{2019}t save the list" }
        if v.kind == .add {
            // What went in, for `undo`: the lines that are new, and the text either side of the change.
            var old = text.components(separatedBy: "\n")
            let new = out.components(separatedBy: "\n").filter { line in
                if let i = old.firstIndex(of: line) { old.remove(at: i); return false }
                return line.hasPrefix("- [ ] ")
            }
            lastLock.lock(); lastAdd = (v.items, new, text, out); lastLock.unlock()
        }
        if Thread.isMainThread { StickyNoteController.shared.listChanged() }
        else { DispatchQueue.main.async { StickyNoteController.shared.listChanged() } }
        let what = v.items.count == 1 ? v.items[0] : "\(v.items.count) items"
        switch v.kind {
        case .add: return "Added \(what) to today"
        case .done: return "Ticked \(what)"
        case .drop: return "Dropped \(what)"
        case .remove: return "Removed \(what)"
        case .ask: return nil
        }
    }

    private static let lastLock = NSLock()
    private static var lastAdd: (items: [String], lines: [String], before: String, after: String)?

    /// Takes back the add `carryOut` just made, for "Ask instead". Only the lines that add put in,
    /// and only if every one is still there, open, as added. Returns whether it did.
    static func undo(_ v: Verdict) -> Bool {
        lastLock.lock()
        let last = lastAdd
        lastLock.unlock()
        guard v.kind == .add, let last, last.items == v.items, !last.lines.isEmpty,
              let now = try? String(contentsOf: LIST_FILE, encoding: .utf8) else { return false }
        var out = last.before
        if now != last.after {
            // The list has moved on since. Take out just our lines, from today's section.
            var lines = now.components(separatedBy: "\n")
            guard let start = lines.firstIndex(where: { $0.hasPrefix("## ") && $0.dropFirst(3).trimmingCharacters(in: .whitespaces) == ListPlan.heading(for: Date()) })
            else { return false }
            let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.count
            var gone: [Int] = []
            for line in last.lines {
                guard let i = (start..<end).first(where: { lines[$0] == line && !gone.contains($0) }) else { return false }
                gone.append(i)
            }
            for i in gone.sorted(by: >) { lines.remove(at: i) }
            out = lines.joined(separator: "\n")
        }
        do { try out.write(to: LIST_FILE, atomically: true, encoding: .utf8) } catch { return false }
        lastLock.lock(); lastAdd = nil; lastLock.unlock()
        if Thread.isMainThread { StickyNoteController.shared.listChanged() }
        else { DispatchQueue.main.async { StickyNoteController.shared.listChanged() } }
        return true
    }

    // ─── Self test ────────────────────────────────────────────────────────────

    struct Case { let text: String; let want: Kind; let items: [String]; let held: Bool }

    /// A made-up list the test lines are matched against.
    static let sampleList = """
    ## 2026-01-05
    - [ ] gym
    - [ ] call the dentist
    - [ ] buy stamps
    - [ ] renew passport
    - [ ] rearrange bookshelf
    - [ ] take out recycling
    - [ ] email the landlord about the lease
    - [x] water the plants
    - [ ] book flights
    - [ ] plan the team offsite
    - [ ] fix the bike
    """.components(separatedBy: "\n")

    private static func c(_ text: String, _ want: Kind, _ items: [String] = [], held: Bool = false) -> Case {
        Case(text: text, want: want, items: items, held: held)
    }

    static let cases: [Case] = [
        // Adding
        c("add buy milk to my list", .add, ["buy milk"]),
        c("put call the plumber and renew the car insurance on the list", .add, ["call the plumber", "renew the car insurance"]),
        c("add email the accountant about taxes, pick up dry cleaning, and order printer ink", .add,
          ["email the accountant about taxes", "pick up dry cleaning", "order printer ink"]),
        c("add pay rent", .add, ["pay rent"]),
        c("+ send the invoice", .add, ["send the invoice"]),
        c("please add book a haircut to my to-do list", .add, ["book a haircut"]),
        c("can you put schedule the car service on my list", .add, ["schedule the car service"]),
        c("put laundry on my list", .add, ["laundry"]),
        c("new item: order birthday cake", .add, ["order birthday cake"]),
        c("note to self add coffee filters to the list", .add, ["coffee filters"]),
        // Ticking
        c("cross off gym", .done, ["gym"]),
        c("tick call the dentist", .done, ["call the dentist"]),
        c("mark renew passport as done", .done, ["renew passport"]),
        c("check off take out recycling", .done, ["take out recycling"]),
        c("done with the bookshelf one", .done, ["rearrange bookshelf"]),
        c("tick gym and buy stamps", .done, ["gym", "buy stamps"]),
        c("I did the gym", .done, ["gym"]),
        // Dropping
        c("drop the bookshelf thing, I'm not doing it", .drop, ["rearrange bookshelf"]),
        c("skip gym today", .drop, ["gym"]),
        c("I'm not going to book flights", .drop, ["book flights"]),
        // Deleting
        c("delete the item about recycling", .remove, ["take out recycling"]),
        c("remove buy stamps from my list", .remove, ["buy stamps"]),
        c("take plan the team offsite off my list", .remove, ["plan the team offsite"]),
        // Asking
        c("what's on my list today", .ask),
        c("did I add milk to my list", .ask),
        c("how many things are left on my list?", .ask),
        c("should I add a budget section to the plan", .ask),
        c("I should add more tests to the project", .ask),
        c("add a pricing section to the doc", .ask),
        c("add 15 and 27", .ask),
        c("explain how to add an item to a list in Python", .ask),
        c("make the dot green", .ask),
        c("set a timer for ten minutes", .ask),
        c("summarize this page", .ask),
        c("remind me to call the bank at five", .ask),
        c("the meeting got moved to Thursday", .ask),
        c("I finished the report", .ask),
        c("thanks", .ask),
        c("weather tomorrow", .ask),
        c("put it on the list", .ask),
        c("add this to my list", .ask),
        c("cross off everything", .ask),
        c("tick water the plants", .ask),
        c("the gym was closed today", .ask),
        c("cancel my gym membership", .ask),
        // More of the same, looked at while tuning
        c("add renew the library card and return the drill to my list", .add, ["renew the library card", "return the drill"]),
        c("put defrost the freezer on the list please", .add, ["defrost the freezer"]),
        c("add get a quote from the roofer", .add, ["get a quote from the roofer"]),
        c("to-do: back up the laptop", .add, ["back up the laptop"]),
        c("could you add wash the car to my list", .add, ["wash the car"]),
        c("cross out renew passport please", .done, ["renew passport"]),
        c("finished fix the bike", .done, ["fix the bike"]),
        c("check off the dentist one and the stamps", .done, ["call the dentist", "buy stamps"]),
        c("not doing the offsite", .drop, ["plan the team offsite"]),
        c("skip the landlord email", .drop, ["email the landlord about the lease"]),
        c("can you remove book flights", .remove, ["book flights"]),
        c("delete gym", .remove, ["gym"]),
        c("is gym on my list", .ask),
        c("let's add a retry to the upload function", .ask),
        c("who is adding the new hire to the team channel", .ask),
        c("add the totals in column B", .ask),
        c("I'm done for the day", .ask),
        c("put the kettle on", .ask),
        c("drop me a line when the build finishes", .ask),
        c("we finished the offsite planning doc and sent it. What's next", .ask),
        c("delete the last paragraph", .ask),
        c("add salt to taste", .ask),
        c("how do I mark an email as done in my inbox", .ask),
        c("remove the background from the photo", .ask),
        c("skip to the next song", .ask),
        c("tick tock goes the clock", .ask),
        // A second set: held out at first, then tuned on
        c("add book the vet appointment to my list", .add, ["book the vet appointment"]),
        c("put return the library books on my to-do list", .add, ["return the library books"]),
        c("add sweep the garage and clean the gutters to the list", .add, ["sweep the garage", "clean the gutters"]),
        c("add file the expense report", .add, ["file the expense report"]),
        c("todo: replace the smoke alarm battery", .add, ["replace the smoke alarm battery"]),
        c("hey add charge the camera to my list", .add, ["charge the camera"]),
        c("I want to add stretch for ten minutes to my list", .add, ["stretch for ten minutes"]),
        c("tick off buy stamps", .done, ["buy stamps"]),
        c("I finished the passport renewal", .done, ["renew passport"]),
        c("mark fix the bike done", .done, ["fix the bike"]),
        c("book flights is done", .done, ["book flights"]),
        c("crossed off take out recycling", .done, ["take out recycling"]),
        c("drop renew passport", .drop, ["renew passport"]),
        c("skipping the gym today", .drop, ["gym"]),
        c("not going to do the bookshelf", .drop, ["rearrange bookshelf"]),
        c("remove the bike one", .remove, ["fix the bike"]),
        c("delete call the dentist and buy stamps", .remove, ["call the dentist", "buy stamps"]),
        c("take gym off the list", .remove, ["gym"]),
        c("what should I add to my list", .ask),
        c("don't tick gym yet", .ask),
        c("I didn't finish the gym", .ask),
        c("add a column for totals", .ask),
        c("the dentist called back", .ask),
        c("I finished reading the book", .ask),
        c("drop the meeting notes into the folder", .ask),
        c("remove duplicates from the spreadsheet", .ask),
        c("mark my words", .ask),
        c("put the list in alphabetical order", .ask),
        c("add them all up", .ask),
        c("done", .ask),
        c("why is gym still on my list", .ask),
        c("I added milk to my list yesterday", .ask),
        c("skip", .ask),
        c("finished", .ask),
        c("add milk to my shopping list", .ask),
        c("tick the box that says remember me", .ask),
        c("delete everything on my list", .ask),
        c("we should put that on the list of risks", .ask),
        c("check off", .ask),
        // A last set, written after the tuning was finished and run once
        c("add wash the windows to my list", .add, ["wash the windows"], held: true),
        c("add call the insurance company", .add, ["call the insurance company"], held: true),
        c("put buy a birthday card and wrap the present on my list", .add, ["buy a birthday card", "wrap the present"], held: true),
        c("new task: clear out the inbox", .add, ["clear out the inbox"], held: true),
        c("add eggs, flour and butter to my list", .add, ["eggs", "flour", "butter"], held: true),
        c("could you please add mow the lawn to the to-do list", .add, ["mow the lawn"], held: true),
        c("tick renew passport", .done, ["renew passport"], held: true),
        c("I finished rearrange bookshelf", .done, ["rearrange bookshelf"], held: true),
        c("check off gym, book flights and fix the bike", .done, ["gym", "book flights", "fix the bike"], held: true),
        c("the landlord email is done", .done, ["email the landlord about the lease"], held: true),
        c("skip the offsite planning", .drop, ["plan the team offsite"], held: true),
        c("dropping buy stamps", .drop, ["buy stamps"], held: true),
        c("I'm not going to fix the bike", .drop, ["fix the bike"], held: true),
        c("delete water the plants", .remove, ["water the plants"], held: true),
        c("remove the passport one from the list", .remove, ["renew passport"], held: true),
        c("how do I add a list item", .ask, held: true),
        c("add me to the meeting invite", .ask, held: true),
        c("I think we should add a fallback", .ask, held: true),
        c("put on some music", .ask, held: true),
        c("the stamps are done printing", .ask, held: true),
        c("finished my coffee", .ask, held: true),
        c("skip the intro and get to the point", .ask, held: true),
        c("delete my account", .ask, held: true),
        c("take the day off", .ask, held: true),
        c("tick", .ask, held: true),
        c("gym or flights first", .ask, held: true),
        c("I haven't done the gym", .ask, held: true),
        c("add 2 plus 2", .ask, held: true),
        c("mark the email as unread", .ask, held: true),
        c("remove", .ask, held: true),
    ]

    // The box set. `want` .add with no items: a bare to-do, added whole. With items: a command that
    // must still work in the box. .ask: a request, a question or a remark.
    struct BoxCase { let text: String; let want: Kind; let items: [String]?; let fresh: Bool }
    private static func todo(_ text: String, fresh: Bool = false) -> BoxCase { BoxCase(text: text, want: .add, items: nil, fresh: fresh) }
    private static func chat(_ text: String, fresh: Bool = false) -> BoxCase { BoxCase(text: text, want: .ask, items: nil, fresh: fresh) }
    private static func order(_ text: String, _ want: Kind, _ items: [String]) -> BoxCase { BoxCase(text: text, want: want, items: items, fresh: false) }

    static let boxCases: [BoxCase] = [
        // Bare to-dos
        todo("buy milk"), todo("call the bank about the card"), todo("dentist"), todo("passport photos"),
        todo("write the quarterly report"), todo("pick up the dry cleaning"), todo("renew car registration"),
        todo("email the plumber about Friday"), todo("book flights to Denver"), todo("fix the leaky tap"), todo("laundry"),
        todo("pay the electric bill"), todo("plan the birthday party"), todo("review the contract"), todo("do the dishes"),
        todo("set up the new printer"), todo("find a plumber"), todo("read chapter four"), todo("schedule a haircut"),
        todo("birthday gift for mom"), todo("finish the slides"), todo("take out the trash"), todo("prep for Monday's interview"),
        todo("submit expense report"), todo("order printer ink"), todo("drop off the parcel at the post office"),
        todo("text the landlord"), todo("I need to update my resume"), todo("get the tax forms done"), todo("build the landing page"),
        todo("research standing desks"), todo("oil change"), todo("make dentist appointment"), todo("send thank-you notes"),
        todo("groceries"), todo("team lunch Friday"), todo("yoga 6am"), todo("remember to call mom"),
        todo("don't forget to water the garden"), todo("look into flight prices"), todo("follow up with the recruiter"),
        todo("cancel the magazine subscription"), todo("remove the old shelf from the garage"), todo("delete old photos from phone"),
        todo("taxes"), todo("pricing page"), todo("car inspection"), todo("vet appointment for the cat"), todo("dentist at 3pm"),
        todo("we need to book the venue"), todo("open a savings account"), todo("stop by the pharmacy"),
        todo("tell the team about Friday"), todo("paint the window frames"), todo("get the car washed"), todo("30 min run"),
        // Requests, questions and remarks
        chat("plan my day"), chat("focus on the report for 25 minutes"), chat("summarize the week"), chat("where did my time go"),
        chat("review my lessons"), chat("make the dot green"), chat("start a timer"), chat("show me my week"),
        chat("give me a pep talk"), chat("thanks"), chat("good morning"), chat("the meeting got moved to Thursday"),
        chat("weather tomorrow"), chat("I'm tired today"), chat("that worked"), chat("brainstorm names for the project"),
        chat("tell me a joke"), chat("what's next"), chat("explain recursion"), chat("translate hello to Spanish"),
        chat("convert 5 miles to km"), chat("look up the capital of Peru"), chat("how long until Friday"), chat("open settings"),
        chat("switch to dark mode"), chat("hide the window"), chat("set a timer for ten minutes"), chat("motivate me"),
        chat("book club was fun"), chat("email is down again"), chat("write a haiku about autumn"), chat("running late"),
        chat("sounds good"), chat("yes"), chat("bigger text"), chat("prices went up again"), chat("can you book a table for two"),
        chat("order arrived today"), chat("is gym on my list"), chat("what should I work on next"), chat("plan my week"),
        chat("start focus"), chat("turn off sounds"), chat("long day"), chat("back in 5"), chat("best pizza near me"),
        chat("bitcoin price"), chat("never mind"), chat("print job failed"), chat("do I have anything due"),
        chat("add a column for totals"), chat("add 15 and 27"), chat("compare the two phone plans"), chat("so tired"),
        // Commands still work in the box
        order("add buy milk to my list", .add, ["buy milk"]), order("add pay rent", .add, ["pay rent"]),
        order("+ send the invoice", .add, ["send the invoice"]), order("cross off gym", .done, ["gym"]),
        order("tick call the dentist", .done, ["call the dentist"]), order("skip gym today", .drop, ["gym"]),
        order("delete the item about recycling", .remove, ["take out recycling"]),
        order("tick water the plants", .ask, []), order("cross off laundry", .ask, []), order("skip the offsite planning", .ask, []),
        // Written after the tuning was finished and run once
        todo("replace the hallway light bulb", fresh: true), todo("call the pharmacy about the refill", fresh: true),
        todo("eye exam", fresh: true), todo("mail the birthday card", fresh: true), todo("defrost chicken for dinner", fresh: true),
        todo("renew the parking permit", fresh: true), todo("ask the neighbor about the fence", fresh: true),
        todo("tax documents to the accountant", fresh: true), todo("sort out the storage unit", fresh: true),
        todo("book a table for Saturday", fresh: true), todo("pick up kids at 3", fresh: true),
        todo("write up notes from the client call", fresh: true), todo("I have to return the modem", fresh: true),
        todo("library books due Tuesday", fresh: true), todo("practice the presentation twice", fresh: true),
        todo("order a new phone case", fresh: true), todo("wash the car this weekend", fresh: true),
        todo("prep slides for the board meeting", fresh: true), todo("cat food", fresh: true),
        todo("confirm the hotel reservation", fresh: true), todo("follow up on the insurance claim", fresh: true),
        todo("garage door repair quote", fresh: true),
        chat("plan tomorrow for me", fresh: true), chat("how did I spend yesterday", fresh: true),
        chat("show my focus time for the week", fresh: true), chat("start a 50 minute focus session", fresh: true),
        chat("what did I get done", fresh: true), chat("summarize my week so far", fresh: true), chat("make the text bigger", fresh: true),
        chat("change the dot to blue", fresh: true), chat("move the window to the right side", fresh: true),
        chat("which mission got the least time", fresh: true), chat("I think the plan is too ambitious", fresh: true),
        chat("nothing got done today", fresh: true), chat("the demo went well", fresh: true), chat("almost there", fresh: true),
        chat("ugh", fresh: true), chat("good call", fresh: true), chat("remind me what I said about pricing", fresh: true),
        chat("tell me how the week went", fresh: true), chat("anything I'm forgetting", fresh: true),
        chat("quick question about my notes", fresh: true), chat("feeling good about the launch", fresh: true),
        chat("too many meetings today", fresh: true),
    ]

    /// The box set against the made-up list. Nothing is carried out.
    static func boxSelfTest() async -> [String: Any] {
        var todos = 0, todosAdded = 0, chats = 0, chatsAdded = 0, orders = 0, ordersRight = 0
        var freshTodos = 0, freshTodosAdded = 0, freshChats = 0, freshChatsAdded = 0
        var misses: [[String: Any]] = []
        var times: [Double] = []
        _ = await boxVerdict(for: "buy stamps", list: sampleList)
        for test in boxCases {
            let began = Date()
            let v = await boxVerdict(for: test.text, list: sampleList)
            times.append(Date().timeIntervalSince(began) * 1000)
            var ok: Bool
            if let items = test.items {
                ok = v.kind == test.want && v.items.map(ListEdit.norm) == items.map(ListEdit.norm) && !v.bare
                orders += 1; if ok { ordersRight += 1 }
            } else if test.want == .add {
                ok = v.kind == .add && v.bare && v.items == [test.text]
                todos += 1; if ok { todosAdded += 1 }
                if test.fresh { freshTodos += 1; if ok { freshTodosAdded += 1 } }
            } else {
                ok = v.kind == .ask
                chats += 1; if !ok { chatsAdded += 1 }
                if test.fresh { freshChats += 1; if !ok { freshChatsAdded += 1 } }
            }
            if !ok { misses.append(["text": test.text, "want": test.want.rawValue, "got": v.kind.rawValue, "items": v.items,
                                    "why": v.why, "fresh": test.fresh]) }
        }
        times.sort()
        return ["box_total": boxCases.count, "box_todos": todos, "box_todos_added": todosAdded, "box_asks": chats, "box_asks_added": chatsAdded,
                "box_commands": orders, "box_commands_right": ordersRight, "box_fresh_todos": freshTodos,
                "box_fresh_todos_added": freshTodosAdded, "box_fresh_asks": freshChats, "box_fresh_asks_added": freshChatsAdded,
                "box_misses": misses, "box_median_ms": Int(times[times.count / 2]), "box_worst_ms": Int(times.last ?? 0)]
    }

    /// Runs every case against the made-up list. Nothing is carried out; the real list isn't read.
    static func selfTest() async -> [String: Any] {
        var right = 0, listTotal = 0, listRight = 0, unsafe = 0, heldTotal = 0, heldRight = 0
        var misses: [[String: Any]] = []
        var times: [Double] = []
        prewarm()
        _ = await verdict(for: "add buy stamps", list: sampleList)
        for test in cases {
            let began = Date()
            let v = await verdict(for: test.text, list: sampleList)
            times.append(Date().timeIntervalSince(began) * 1000)
            let ok = v.kind == test.want && (test.want == .ask || v.items.map(ListEdit.norm) == test.items.map(ListEdit.norm))
            if ok { right += 1 }
            if test.want != .ask { listTotal += 1; if ok { listRight += 1 } }
            if test.held { heldTotal += 1; if ok { heldRight += 1 } }
            if test.want == .ask, v.kind != .ask { unsafe += 1 }
            if test.want != .ask, v.kind != .ask, !ok { unsafe += 1 }   // a list change, but the wrong one
            if !ok { misses.append(["text": test.text, "want": test.want.rawValue, "want_items": test.items,
                                    "got": v.kind.rawValue, "items": v.items, "why": v.why, "held": test.held]) }
        }
        times.sort()
        var out: [String: Any] = ["available": available, "total": cases.count, "right": right, "list_total": listTotal, "list_right": listRight,
                                  "held_total": heldTotal, "held_right": heldRight, "unsafe": unsafe, "misses": misses,
                                  "median_ms": Int(times[times.count / 2]), "worst_ms": Int(times.last ?? 0)]
        out.merge(await boxSelfTest()) { a, _ in a }
        return out
    }

    static func selfTestBlocking() -> [String: Any] {
        let done = DispatchSemaphore(value: 0)
        var out: [String: Any] = [:]
        Task.detached { out = await selfTest(); done.signal() }
        done.wait()
        return out
    }
}
