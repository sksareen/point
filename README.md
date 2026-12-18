# <img src="Resources/icon-512.png" alt="" width="44" align="top"> Point

![Point in action: circle part of the screen, and the agent gets your words and a screenshot of what you circled.](site/point-demo.gif)


## Talk less. Point more.

Hold a key, talk, and circle the thing on your screen. Point hands Claude Code, Cursor, ChatGPT, or any chat your words plus a screenshot of exactly what you pointed at. Without drawing, it's fast on-device dictation.

**[pointandtell.app](https://www.pointandtell.app)** · **[⬇ Download Point.dmg](https://github.com/sksareen/point/releases/latest/download/Point.dmg)** · macOS 26, Apple Silicon · free and open source · voice never leaves your Mac

## What you do, what your agent gets

| You do | Your agent gets |
|---|---|
| **Hold Fn and talk** | Your words, pasted at the text cursor of whatever app you're in. Plain dictation. |
| **…and circle something while holding**, in a terminal or code editor (Claude Code, Cursor, VS Code, Ghostty, iTerm, Warp, Zed) | Your words plus `[Screenshot: /path/to/point_….png]`, a full-screen screenshot with your circle drawn on it. The agent reads the file from disk. |
| **…and circle something**, in a chat app or browser (claude.ai, ChatGPT, the Claude app, Slack, Messages) | Your words, then the screenshot itself as an image. It stays on your clipboard to paste again. |
| **…and drag a box** instead (Settings → Mark → Rectangle) | The same, with a red rectangle instead of a loop. |
| **Circle several things** in one hold | One screenshot with every mark on it. |
| **Tap Space while holding**, then let go | Hands-free: Point keeps listening while you use your Mac. Press the key again to paste, or Esc to cancel. |
| **Say a command**: "set a timer for two minutes", "I'm going to focus on the deck for 25 minutes" | Point does it and pastes nothing. The whole sentence has to be the command; anything else is dictation as usual. Esc within five seconds pastes the words instead. Also "stop the timer" and, in a focus session, "I'm done". "Save a note: call the bank" puts the words at the top of Notes. Turn it off in *Settings → General*. |
| **Ask Point** (off by default; *Settings → General*): with a PDF in front, "explain this paper"; anywhere, "what's this?" or "Point, what is this chart saying?" | A short answer appears beside the pointer, by the dot. A longer one opens a small window beside your work, written as it comes. Hold the key again to ask a follow-up. ⌘+ and ⌘− change the text size. Point sends your question with the PDF's text (or your selected text, or a picture of the window) to Claude Code on your Mac. Esc within five seconds pastes the words instead. Needs Claude Code. With *Remember my Claude Code chats* on (off by default, under it), you can also ask about your own past work: "Point, what did we decide about the release?" Point keeps a trimmed text copy of your Claude Code chats in its cache folder and lets Claude read it and your memory notes for questions like that; turning it off deletes the copy. It sees your to-do list too ("what's on my list?"). Tell it how to behave ("from now on, keep answers to one line") and it saves that as a rule in `ask-rules.md` in Point's folder, read before every question; "forget the one-line rule" drops it. |
| "What's going on?" or "show me my chats" | Point's window shows your Claude Code chats from the last day: which are working, which are waiting for you, which are idle, each with its last line. Menu bar → What’s going on… opens it too. Read from Claude Code's own chat files; nothing is sent. |
| **Let the dot suggest a to-do** (off by default; *Settings → Focus*) | Once in a while, when nothing is running, the dot offers 3 minutes on the next unticked item in your list. Hold the key and say "yes" or "not now". It stays quiet while you dictate or are on a call, and stops for the day after two go unanswered. Say "what should I do?" to ask it yourself. |
| **Double-tap Fn** (or ⌃⇧N) | Point's window: **Today** (your to-do list), **Week** (time, reps, lessons) and **Notes** (a pad, autosaved, 1,440 characters). ⇧⇥ moves between them. The **Ask or add** box under each takes a to-do or a question: a to-do goes on your list, a question is answered in a panel over the window. Long answers to questions you ask anywhere land there too. With a `missions.md` in Point's folder, Today also shows the time on each mission and what to do next. With a `gita.md` there, a **Geeta** tab shows the Bhagavad Gita a chapter at a time (Sanskrit, transliteration, Annie Besant's 1905 translation), with your notes per verse and, when you click a verse, a commentary Claude writes once and keeps; its box asks about the chapter you're reading, in the way of the teacher named on a `Teacher:` line in that file. *Settings → Point’s window* picks a theme and a font (rounded, plain, serif, mono). Esc hides it. |

Since 0.1.6:

- **Mute while talking.** Your Mac's sound goes quiet while you hold the key, so music or a call doesn't end up in the recording. On by default; *Settings → General*.
- **Fix it once.** Correct a transcript in Captures and Point learns the swap ("Valenor" → "Valinor") and applies it from then on. The list is in *Settings → Replacements*.
- **Clean-up.** Point can move old recordings or captures to the Trash after a number of days. Off by default; *Settings → Storage*.
- **Timer and stopwatch.** Menu bar icon → *Timer*. The dot shows the time left (the menu bar does, when the dot is off); your own lengths go in *Settings → Timer*.
- **Focus sessions (experimental).** Menu bar icon → *Focus*, or right-click an item on your list → *Focus on this for…*. It's a timer that Point watches: the first app you type in becomes the task app, and if you leave it for a few minutes the dot asks you back (your task's words, then a bounce, then it flies to the app's window). In the app but not typing for a while gets one quiet line. No input at all gets nothing. Both waits are set in *Settings → Focus*; answer a nudge from the Focus menu (*Give me 10 minutes*, *this app counts too*, *Done*, *Stop watching*). While it runs, the dot shows the share of the session spent on task. When the timer ends, the dot says how it went and the Focus menu asks: *Done*, *More time* or *Stopped*. Each session is kept as one line in `focus-sessions.jsonl` (time on task, where you went when you left, how it ended).
- **What do you see? (experimental).** Menu bar icon → *What do you see?* and the dot tells you how long you stay on one thing. From your captures (read through Claude Code, like Reflect): how long you stay on one subject before moving, your longest stretch, and how often you come back to something you left. With *Settings → What Point sees → Keep an activity log* on (name of the app in front and times only, on your Mac), it also tells you how long you usually stay in one app and how much of your time is in blocks of 30 minutes or more.
- **Fix misheard words.** Menu bar icon → *Fix misheard words…* finds the words dictation probably got wrong and asks you about each one in turn: you see the sentence, can play the recording, and type what you said. A fix becomes a replacement; "It was right" is remembered so it isn't asked again.
- **Reflect, in the app.** Menu bar icon → *Reflect…* finds what you keep telling your agents and lets you tick what to keep.

## Experimental: the companion dot

A small dot that follows your cursor, off by default (menu bar icon → *Companion dot*). It pulses while Point listens and shows a running timer as a ring that winds down, with the time beside it when your cursor rests. With [agent control](#agent-control-experimental) on, agents can speak through it, point it at things on your screen, and get your attention when they're waiting for you. It's hidden from screenshots and screen sharing.

## Why not just paste a screenshot?

You can, and you should mark it. A screenshot with no mark tells the agent what you're looking at, not what you mean: on a busy page that's dozens of candidates, and the agent picks one confidently. The fix is to circle the thing and say one sentence about it.

By hand that's six or seven steps: take the screenshot, open it, draw on it, save or copy it, switch back, paste it, type the request. Most people skip the drawing, which is the step that matters. Point does all of it in one gesture, while you talk. More on why this works: [why it's so hard to explain things to your AI agent](https://www.pointandtell.app/blog/why-its-hard-to-explain-things-to-your-ai-agent.html).

## How is this different from…

- **Dictation apps** (Wispr Flow, superwhisper, VoiceInk, macOS Dictation) turn speech into text. Point does that too, and adds the screenshot with your mark, because words carry *what's* wrong well and *where* it is badly.
- **[Point and Yap](https://pointandyap.com)** records your voice and cursor position into a local queue that agents read over MCP. Point pastes straight into the app you're already in, so it also works with tools that don't speak MCP (claude.ai, ChatGPT, Slack) and needs no setup in the agent.
- **[Assist](https://www.producthunt.com/r/HRQNZUNMW6OS3A)** turns your annotations and speech into a prompt with a local model, for you to copy into Codex or Claude Code. It's a one-time purchase. Point keeps your exact words, pastes for you, and is free and open source.

Prefer another key? Pick **Fn**, **Left ⌃**, **Right ⌥**, or **Right ⌘** in *Settings → Trigger*. Fn is the default; if macOS opens emoji or dictation on that key, set *System Settings → Keyboard → Press 🌐 key to* to *Do Nothing*. Right Option never clashes with shortcuts.

The first time you open Point, a short welcome walks you through permissions and one practice run. It's in the menu bar icon → *Help → Welcome to Point…* any time.

Prefer boxes to loops? *Settings → Mark → Rectangle* lets you drag a red box instead of drawing a circle.

Transcription runs **on-device** with Apple's `SpeechAnalyzer` (macOS 26). No audio leaves your Mac.

[Watch the full video](site/point-demo.mp4).

[![Listed on JustBuildApps](https://justbuildapps.com/badge/7173.svg?theme=dark)](https://justbuildapps.com/u/savar/point)

## Install

Requires **macOS 26 on Apple Silicon**.

### Let your agent install it (recommended)

Paste this into Claude Code, Cursor, Codex, or any agent that can run commands:

> Install Point: read https://raw.githubusercontent.com/sksareen/point/master/INSTALL.md and follow it.

[INSTALL.md](INSTALL.md) is written for agents. It checks your Mac, installs or updates Point, adds the Claude Code plugin if you're in Claude Code, and ends with one short report: what was installed, the three permissions macOS will ask for, and how to use it.

### Or install it yourself

**Download:** [Point.dmg](https://github.com/sksareen/point/releases/latest/download/Point.dmg), open it, and drag Point to Applications. Point isn't notarized by Apple yet, so the first launch is blocked: open **System Settings → Privacy & Security** and click **Open Anyway**.

**Or paste this into Terminal**, which skips that block:

```sh
curl -fsSL https://raw.githubusercontent.com/sksareen/point/master/get.sh | bash
```

It downloads the latest release into Applications and opens it ([read the script](get.sh)). Then grant **Accessibility** and **Microphone** when asked, and **Screen Recording** the first time you draw a loop.

A notarized download and a Homebrew cask are coming.

## Connect your AI agents

Point can connect to the agents on your Mac so they can read your latest capture without you pasting anything: **Settings → AI agents** (also a step in the welcome). It works with Claude Code, Claude Desktop, Cursor, Codex, Gemini CLI, and opencode.

The tool they use is `last_capture`: your words, the app you were in, and the screenshot with your mark (your latest capture, or up to five recent ones). Point runs it as a small local MCP server (`Point.app/Contents/MacOS/Point --mcp`) that the agent starts itself, so Point doesn't need to be open. Connecting adds one entry named `point` to that agent's settings and keeps a backup of the file (`<file>.point-backup`; Claude Code is connected through its own `claude mcp` command, with no backup); Disconnect removes the entry and leaves the backup. Restart an agent after connecting it.

## Agent control (experimental)

Off by default: **Settings → AI agents → Let agents control Point**. With it on, the `point_*` tools below work, so an agent can test Point and use the dot as a body on your screen. (Agents always see them listed; with the setting off each one answers that control is off.)

| Tool | What it does |
|---|---|
| `point_state` | Point's version, settings, trigger key, timer and focus session, open windows, whether it's listening, recent crash report names |
| `point_open` | Open Captures, Settings, Point's window or the misheard-words review (which starts a Claude Code reading of recent captures), or close them |
| `point_window_screenshot` | A picture of Point's own window, not your screen. On Captures that window shows a past capture's screenshot and words |
| `point_set` | Dot on/off, mute while talking, mark style, timer lengths |
| `point_seen` | How long you stay on one thing: by subject from your captures (it can start a new Claude Code reading), your last 30 focus sessions, and, only if you turned the activity log on, by app, with the list of stays on request |
| `point_timer` | Start a timer (optionally named, optionally as a focus session), cancel it, run the stopwatch |
| `point_transcribe` | Run an audio file on this Mac (any path Point can read) through dictation and your replacements |
| `point_score` | Word error rate on your own voice: replays the captures you corrected through the speech engine |
| `point_point_at` | Fly the dot to a spot on screen with a short label |
| `point_say` | Show a few words beside the dot |

The agent's `Point --mcp` process talks to the running app through a socket in Point's folder that only your user account can open. Agent control listens on nothing but that socket. That means any program running as you can use it while agent control is on, not only the agents you connected. Agents can't type into other apps or start the microphone, and there is no command that turns agent control on; Point reads the setting once at launch and after that only the switch in Settings changes it. While control is on, every request is written to `agent-actions.log` (kept to about 2 MB, with the previous file as `agent-actions.old.log`).

### Know when Claude Code is waiting for you

With agent control on, the dot can tell you when a Claude Code session finishes a turn or needs a permission: it bounces, flies to that app's window with a line like "myproject: Run the migration?", and, if the companion dot is on, keeps a pulsing ring until you switch to it. Add this to the `hooks` in `~/.claude/settings.json`:

```json
"Stop":         [{ "hooks": [{ "type": "command", "command": "/Applications/Point.app/Contents/MacOS/Point --nudge", "timeout": 5 }] }],
"Notification": [{ "hooks": [{ "type": "command", "command": "/Applications/Point.app/Contents/MacOS/Point --nudge", "timeout": 5 }] }]
```

If Point isn't running or agent control is off, the hook does nothing.

### Your list on your phone

*Settings → Your list on your phone* (off by default) serves your to-do list to your phone over [Tailscale](https://tailscale.com): scan the code, add the page to your home screen, and see, tick, add, edit, delete or print items. It is the same `list.md`, so there is nothing to sync. Your Mac has to be awake.

### Your to-do list

**Print** it from the menu bar (*Print to-do list*), a right-click on the list, by typing "print my list" in the box, or from the phone page: one page, what's open with boxes to tick and then what you finished in the last few days, each grouped by mission. It goes to a printer with Brother in its name, else your default printer.

Today shows `list.md` from Point's folder, and any tool can write it: `## ` headings and `- [ ]`, `- [x]`, `- [-]` items. Click an item to tick it; right-click to edit, drop or delete it, or to start a timer named after it. The button by **Plan today** changes the order: next up, by day or by mission. By day, drag an item onto another day to move it there (there is always a Today heading to drop on). To add an item, type it in the box and press Return: it goes under today's date. **Plan today** builds today's section: tick the open items from earlier days to carry over, add what's new, and they go under a heading with today's date at the top. A carried item moves; what you leave stays where it was. Point writes your changes back to the same file.

## Claude Code plugin

Point works in Claude Code with nothing extra: it pastes your words and the screenshot's path. The plugin adds three things on top.

```
/plugin install point --marketplace sksareen/point
```

- **Claude reads captures properly.** It opens the screenshot first, treats your red loop or rectangle as "this", and allows for dictation mishearings.
- **`/point:last`** pulls in your most recent capture without pasting. Circle something in any app, switch to Claude Code, and type `/point:last fix this`. `/point:last 3` reads the last three.
- **`/point:reflect`** reads back over your captures and finds what you keep having to tell your agents ("make it smaller", "no emojis"). It proposes a few standing preferences with the quotes they came from, and saves the ones you approve to `traits.md`. An early experiment: see [docs/daemon.md](docs/daemon.md).

On Claude Code older than 2.1.275, run `/plugin marketplace add sksareen/point` and then `/plugin install point@point-mac`.

## Build from source

Requires macOS 26 and Xcode command-line tools.

```sh
git clone https://github.com/sksareen/point && cd point
./make-signing-cert.sh   # once: stable signing so macOS remembers permissions
./install.sh             # builds, installs to /Applications, launches
```

On first run, grant **Accessibility** (to see the key), **Microphone**, and, the first time you draw a loop, **Screen Recording**. Turn on **Launch at login** in *Settings → General*.

**Why the signing cert?** macOS ties privacy permissions to an app's code signature. Ad-hoc signatures change on every build, so macOS silently forgets Point's permissions after each rebuild. A self-signed certificate keeps the identity stable. If `codesign` keeps asking for your keychain password, run the `security set-key-partition-list` command that `make-signing-cert.sh` prints.

## The Point window

Menu bar icon → **Open Point…** shows every capture as a time machine: newest first, grouped by day, searchable, with ↑/↓ to move through time. Each capture shows the screenshot (click for full size), the transcript, and the recording you can play back. **Settings…** has the trigger key and mark style, launch at login, the microphone, mute while talking, permission status with one-click fixes, replacements, where captures are kept and clean-up, the timer's lengths, the companion dot, focus nudges, the activity log, your connected agents and agent control, and what Point remembers.

## Your data

Everything lives in `~/Library/Application Support/Point/` (captures go to another folder if you chose one in *Settings → Storage*):

- `captures/point_<id>.png`: screenshots (only when you drew a loop)
- `captures/point_<id>.wav`: exactly what the speech model heard (16 kHz mono)
- `captures/point_<id>.json`: transcript, timings per stage, `heard` (the engine's own words, when a replacement changed them) and `reference` (what you really said, once you've used *Correct…* on it).
- `sticky.txt`: Notes
- `list.md`: your to-do list, shown on Today; another tool can write it too
- `missions.md`: optional, what you're working toward. `mission-labels.json`, `mission-examples.json`, `mission-activity.json` and `mission-activity-rules.json` keep how to-dos and time were sorted under it.
- `gita.md`: optional, turns on the Geeta tab; a `Teacher:` line, then your notes under `## 6.5`-style headings.
- `gita-commentary.json`: the commentary written for each verse you opened, by verse and teacher.
- `rep-kinds.json`, `rep-examples.json`, `rep-ticks.json`, `reps.jsonl`, `lessons.md`: the reps you ticked and what you learned from them.
- `agent-actions.log`, `agent-actions.old.log`: what agents asked Point to do, if agent control is on
- `control.sock`: the socket agents talk to Point through
- `focus-sessions.jsonl`: one line per focus session: the task, how long you were on it and away, which apps you drifted to, and your answer at the end.
- `stays.jsonl`, `stays-open.json`: the activity log (app in front and times), only if you turned it on.
- `subjects.json`: the subject Claude gave each recent capture, for *What do you see?*.
- `traits.md`: standing preferences you approved in `/point:reflect` (only if you've run it). Plain text; edit or delete it freely.
- `replacements.txt`: mishearings to swap after transcription, one `heard => right` per line. Corrections in Captures add them; edit it in *Settings → Replacements*.
- `words-reviewed.txt`: words you told *Fix misheard words* were heard right, so it doesn't ask again. Delete it to be asked again.

## Layout

```
Sources/
  main.swift          app entry, menu bar, Accessibility, ⌃⇧N
  TriggerKey.swift    which modifier key drives Point, and the mark style
  Gesture.swift       trigger hold/double-tap, overlay, screenshot, paste
  Transcriber.swift   Transcriber protocol + Apple on-device implementation
  Sticky.swift        Point's window: Today, Week, Notes and the box
  HubData.swift       what Today and Week show, and what their buttons do
  HubLook.swift       their shared look
  TodayTop.swift      Today: missions and what's next
  TodayBottom.swift   Today: chats waiting and this week's reps
  WeekView.swift      Week: time, reps, lessons
  Judge.swift         the box: to-do or question, decided on your Mac
  Missions.swift      missions, and which one a to-do serves
  MissionTime.swift   time per mission
  Reps.swift          ships, bold claims and feedback asks
  PanelPreview.swift  draws the panels to pictures, for checking
  Gita.swift          the Geeta tab: chapters, verse notes, what Ask knows of them
  Phone.swift         your list on your phone, over Tailscale
  Print.swift         the list on paper
  Record.swift        record your screen and voice, to show what isn't working
  ChatHistory.swift   earlier conversations, to read and carry on
  CodeChats.swift     "what's going on": your Claude Code chats and which are working
  Reachout.swift      Point starting a conversation: when, and the line it says
  Companion.swift     the companion dot: follow, timer ring, messages, nudges
  Countdown.swift     timer and stopwatch
  Commands.swift      spoken commands: reading the words
  CommandRunner.swift spoken commands: doing them, and Esc to paste instead
  AskContext.swift    Ask Point: finding the front document, reading a PDF, picturing a window
  Ask.swift           Ask Point: the question to Claude Code, and the answer window
  ChatMemory.swift    Ask Point's memory: a Claude Code transcript as short text, what fits in the prompt, what a question needs (rules only)
  AskMemory.swift     Ask Point's memory: the copy of your chats in the cache folder, and the memory notes
  Offer.swift         when the dot may suggest a to-do (rules only)
  OfferRunner.swift   the dot's suggestions: reading the Mac, speaking, starting the session
  Seen.swift          the activity log (which app, how long) and "What do you see?"
  SeenStats.swift     what the log says about your stretches (no AppKit, testable)
  Focus.swift         focus sessions: watches the front app and typing, nudges through the dot
  FocusBrain.swift    when to nudge (no AppKit, testable)
  Microphone.swift    which mic Point listens to
  Control.swift       agent control: the socket, its commands, `--nudge`
  MCP.swift           `Point --mcp`: last_capture and the control tools
  Reflect.swift       Reflect: find what you repeat, save approved traits
  Words.swift         Fix misheard words: find them, review one by one
  Score.swift         Word error rate against your corrections
  Correction.swift    learn replacements from a corrected transcript
  Replacements.swift  apply them after transcription
  Retention.swift     clean-up of old recordings and captures
  AudioMute.swift     mute while talking
  Onboarding.swift    first-launch welcome: permissions and a practice run
  Window.swift        the Point window: captures time machine + Settings (SwiftUI)
  LoginItem.swift     launch at login, and the version line in the menu
  SauronHook.swift    optional: logs screenshots to Sauron if it's installed
```

`plugin/` is the Claude Code plugin (three skills); `.claude-plugin/marketplace.json` lists it.

The speech engine sits behind the `Transcriber` protocol, so swapping in whisper.cpp or Parakeet is one new file.

## Roadmap

Next: a notarized download and Homebrew, a faster start, voice commands ("search Porter Robinson on YouTube"), and recording a bug repro with zoom on clicks. Later: older Macs via Whisper or Parakeet, and agents that ask you to point.

Far out, a wand: aim at any screen, click to select, hold to draw, and talk while you point.

![Concept sketch of the Point wand: stacked steel rings, one button, a mic in the handle, and a weighted gyroscope in the tip, aiming at a screen and drawing a red line.](docs/wand.png)

Ideas welcome in [issues](https://github.com/sksareen/point/issues).

## Status

Early preview (0.1.7). Known: about 300–370 ms from key-down until the mic is live, so your first syllable can be clipped if you start talking instantly.
