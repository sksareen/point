**Fix it once.** Correct a transcript in Captures and Point learns the swap ("Valenor" → "Valinor"), then applies it to everything you dictate. Or let Point find them: menu bar icon → *Fix misheard words…* picks out the words it probably got wrong and asks about each one in turn, with the sentence, the recording, and a guess to edit. The list lives in *Settings → Replacements*. This replaces the vocabulary box, which the speech engine ignored.

**Mute while talking.** Your Mac's sound goes quiet while you hold the key, so music or a call doesn't end up in the recording. It comes back when you let go. On by default; *Settings → General*.

**Choose your microphone.** *Settings → General → Microphone* shows which mic Point is using and lets you pin one, so plugging in a headset doesn't change it.

**Also new**
- *Reflect…* in the menu bar: find what you keep telling your agents and tick what to keep. Connected agents receive the approved list.
- Timer and stopwatch: menu bar icon → *Timer*. Set your own lengths in *Settings → Timer*. The end chimes three times, twice.
- Clean-up: move old recordings or captures to the Trash after a number of days. Off by default, and it asks before trashing; *Settings → Storage*.
- The sticky pad can be resized and remembers its size.
- A shorter menu: trigger key, mark style and launch at login are in Settings; the welcome and feedback are under *Help*.
- "Didn't catch anything" now says why when the cause isn't silence: microphone access is off, or the speech model is still getting ready.

**Fixed**
- A new install now opens the welcome. Builds since agent control was added skipped it.
- Dictating again straight after a capture no longer drops the second one.
- The microphone no longer opens for keyboard shortcuts that use the trigger key (⌃C with Left Control). To tell the two apart, the mic now goes live about a tenth of a second later than before.
- Hands-free mode no longer swallows the next Space.
- A dev build or a copy run from the disk image no longer repoints your connected agents at itself.

**Experimental**
- **Companion dot.** A small dot that follows your cursor, pulses while Point listens, and shows a running timer as a ring. Off by default; menu bar icon → *Companion dot*.
- **Focus sessions.** Menu bar icon → *Focus*, or right-click a list item → *Focus on this for…*. A timer Point watches: it nudges you through the dot when you've left the task's app or stopped typing, shows how much of the session has been on task, and asks how it went at the end. Each session is kept in `focus-sessions.jsonl` on your Mac. Nudge timing is in *Settings → Focus*.
- **What do you see?** Menu bar icon → *What do you see?* and the dot tells you how long you stay on one thing, by subject, from what you've said in your captures (read through Claude Code on your Mac, like Reflect). Turn on *Settings → What Point sees → Keep an activity log* and it also answers by app. The log is off by default and holds app names and times only.
- **Agent control.** *Settings → AI agents → Let agents control Point* gives agents tools to read Point's state, open its windows, run timers and focus sessions, transcribe a file, score dictation accuracy against your corrections, and speak or point through the dot. Off by default, local only, and logged. While it's on, any program running as you can use it.
- **Know when Claude Code is waiting.** With agent control on, a `Point --nudge` hook makes the dot fly to the session that finished or needs a permission. Setup is in the README.
- **A list in the sticky pad.** Put a `list.md` in Point's folder and the pad gains a List tab: click to tick, ⌘N to add, right-click to edit, drop, delete, set a reminder or start a focus session.

**Install** (macOS 26, Apple Silicon). Download `Point.dmg` below and drag Point to Applications, or paste into Terminal:
```
curl -fsSL https://raw.githubusercontent.com/sksareen/point/master/get.sh | bash
```

Not notarized by Apple yet. If macOS blocks the first launch of the DMG download, open System Settings → Privacy & Security and click **Open Anyway**. The Terminal install avoids the block.

Website: https://www.pointandtell.app
