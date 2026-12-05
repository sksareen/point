**Fix it once.** Correct a transcript in Captures and Point learns the swap ("Valenor" → "Valinor"), then applies it to everything you dictate. The list lives in *Settings → Replacements*. This replaces the vocabulary box, which the speech engine ignored.

**Mute while talking.** Your Mac's sound goes quiet while you hold the key, so music or a call doesn't end up in the recording. It comes back when you let go. On by default; *Settings → General*.

**Also new**
- *Reflect…* in the menu bar: find what you keep telling your agents and tick what to keep. Connected agents receive the approved list.
- Timer and stopwatch: menu bar icon → *Timer*. Set your own lengths in *Settings → Timer*.
- Clean-up: move old recordings or captures to the Trash after a number of days. Off by default; *Settings → Storage*.
- The sticky pad can be resized and remembers its size.

**Experimental, all off by default**
- **Companion dot.** A small dot that follows your cursor, pulses while Point listens, and shows a running timer as a ring. Menu bar icon → *Companion dot*.
- **Agent control.** *Settings → AI agents → Let agents control Point* gives connected agents tools to read Point's state, open its windows, run timers, transcribe a file, and speak or point through the dot. Local only, logged, and agents can't switch it on themselves.
- **Know when Claude Code is waiting.** With agent control on, a `Point --nudge` hook makes the dot fly to the session that finished or needs a permission. Setup is in the README.
- **A list in the sticky pad.** Put a `list.md` in Point's folder and the pad gains a List tab: click to tick, right-click to edit, drop, delete or set a reminder.

**Install** (macOS 26, Apple Silicon). Download `Point.dmg` below and drag Point to Applications, or paste into Terminal:
```
curl -fsSL https://raw.githubusercontent.com/sksareen/point/master/get.sh | bash
```

Not notarized by Apple yet. If macOS blocks the first launch of the DMG download, open System Settings → Privacy & Security and click **Open Anyway**. The Terminal install avoids the block.

Website: https://www.pointandtell.app
