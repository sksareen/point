// Easy read: a switch in Chat's composer. On, Point's answers come back easy to scan:
// the answer first in bold, then a few short bullets, then the one next step.
// Sent with every turn, so flipping it mid-chat changes the very next answer.

import Foundation

enum EasyRead {
    static let key = "askEasyRead"
    private static let usedKey = "askEasyReadUsed"

    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            if newValue { UserDefaults.standard.set(true, forKey: usedKey) }
        }
    }

    static func promptSection() -> String {
        if on {
            return """

            Easy read is ON (the user switched it on; they have ADHD and skim). Format every answer like this, \
            whatever the question, overriding the length and markdown guidance above:
            - First line: the answer itself, in **bold**, under 12 words.
            - Then at most 5 bullets, one idea each, under 10 words each. Plain words, no jargon, no sub-bullets.
            - Last line, only when there is something to do: "Next: " and one concrete step.
            - No paragraphs, no headings, no preamble, no recap. Leave out anything they don't need right now.

            """
        }
        // Once it has been on, say so when it's off, or the chat keeps copying its own earlier style.
        if UserDefaults.standard.bool(forKey: usedKey) {
            return "\nEasy read is off: answer in your normal style, even if earlier answers here used short bullets.\n"
        }
        return ""
    }
}
