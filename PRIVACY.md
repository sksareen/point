# Privacy

Point is a local app. It has no account, no server, and no analytics.

## The Point app

- **Your voice is transcribed on your Mac** by Apple's on-device speech recognizer. Audio is not sent to us or to anyone else. The first time you use it, macOS may download Apple's speech model from Apple.
- **Everything Point saves stays on your Mac**, in `~/Library/Application Support/Point/` or the captures folder you choose: screenshots, the audio of each capture, transcripts, and your sticky pad.
- **Clean-up** (off by default, Settings → Storage): Point can move old recordings or captures to the Trash.
- **Point makes no network requests on its own.** It contains no telemetry, crash reporting, or update checks. The exceptions are things you start: feedback you choose to send, and the three readings that go through Claude Code (Reflect, Fix misheard words, What do you see?), all below.
- **What leaves Point is what you paste.** Point puts your words and screenshot on the clipboard and pastes them into the app you were using. That app, and any AI service behind it, then handles them under its own privacy policy.
- **Optional:** if you have separately installed Sauron, a local tool by the same author, Point registers each screenshot with it on your Mac. Nothing happens if Sauron is not installed.

To delete your data, delete the folder above, and the captures folder if you chose a different one. Two things live outside it: the `<file>.point-backup` copies beside the settings of agents you connected, and Point's preferences (`defaults delete com.sksareen.point`), which include the names of tasks you've run focus sessions on.

## Feedback you send

The menu bar icon has **Help → Send feedback…**. Nothing is sent until you press Send. When you do, Point sends one request to pointandtell.app with:

- your message, and your email address if you typed one;
- Point's version, your macOS version, and which trigger key you use.

If you click **Attach my last capture**, it also sends what Point heard, the app you were in, when, how long the recording was and how long each step took, whether it was dictation or a circle, and the speech engine and language. The screenshot is included only if its checkbox is ticked, and it is your whole screen as it was at that moment. **The audio recording is never sent.**

Feedback is stored as an issue in a private GitHub repository that only the author can read. To have yours deleted, open an issue or say so in a new feedback message.

## AI agents you connect

In Settings → AI agents you can connect agents on your Mac (Claude Code, Claude Desktop, Cursor, Codex, Gemini CLI, opencode). Connecting adds one entry named "point" to that agent's settings file, and keeps a copy of the original beside it (`<file>.point-backup`). That copy is made once, stays after Disconnect, and holds whatever the settings file held, including other tools' keys; delete it if you don't want it. Claude Code is connected through its own `claude mcp` command instead, with no copy. Disconnect removes the entry.

**Reflect** (menu bar → Reflect…, or `/point:reflect` in Claude Code) reads the words of your recent captures to find what you keep repeating. It runs through Claude Code on your Mac, so those words go to Claude the same way they do when you paste them. Screenshots and audio are not read. Only the preferences you tick are saved.

**Fix misheard words** (menu bar → Fix misheard words…) reads the words of your recent captures to find ones that were probably misheard. Like Reflect, it runs through Claude Code on your Mac. Screenshots and audio are not read; the recording only plays on your Mac when you press Play. Only the fixes you make are saved.

If you've approved traits, connected agents also receive that short list when they start, so they can follow your preferences. It contains only what you approved; delete `~/Library/Application Support/Point/traits.md` to stop it.

A connected agent can ask Point for your latest capture, or up to five recent ones: what you said, the app you were in, when, and the screenshot. Point answers from files on your Mac and sends nothing itself. The agent then handles that capture like anything else you give it, which usually means sending it to its AI provider, under that provider's privacy policy. Agents only get a capture when they ask for one, typically because you said "this" or "what I circled".

**Agent control** (off by default, Settings → AI agents → Let agents control Point): an agent can also read Point's state, open its windows and take a picture of Point's own window (which, on Captures, shows a past screenshot and its words), change a few of its settings, start timers and focus sessions, run an audio file on your Mac through dictation, replay the captures you corrected to score accuracy, read your focus sessions and subject statistics, show text beside the dot, and move the dot to point at things on your screen. Two of these start a reading through Claude Code without you choosing it from the menu: opening the misheard-words review, and asking for a fresh subject reading. Both send the words of recent captures to Claude, as Reflect does. Control goes through a file in Point's folder that only your user account can open, never over the network; while it is on, any program running as you can use it, not only the agents you connected. It can't type into other apps or use the microphone. Requests are logged in `agent-actions.log` while control is on; the log is kept to about 2 MB, with the previous one as `agent-actions.old.log`.

**Nudges** (only if you add the `Point --nudge` hook to Claude Code, and only with agent control on): when a Claude Code session finishes a turn or asks for a permission, Point reads the last line of that session's reply from its transcript file on your Mac and shows it beside the dot, with the project folder's name. That line is also written to `agent-actions.log`. Nothing is sent anywhere. The dot is hidden from screenshots and screen sharing.

**Focus sessions** (only while one you started is running): Point checks every few seconds which app is in front and how long it has been since you last pressed a key or moved the mouse. macOS gives Point those as a name and a number of seconds. Point does not see which keys you press, what you type, window titles, or what is on your screen for this. When a session ends, Point writes one line to `focus-sessions.jsonl` in its folder: the task's name, its planned and actual length, how it ended and what you answered, the task app, the seconds on task, away and idle, when you first drifted, each trip away of a minute or more with the names of the apps you went to, and the nudges it sent. It also remembers which app you used for a task, to watch the same one next time. Nothing is sent anywhere. With agent control on, a connected agent can read these lines. When no session is running, none of this runs.

**The activity log** (off unless you turn it on in Settings → What Point sees): Point notes which app is in front and for how long. Each stay is one line in `stays.jsonl` in Point's folder: the app's name, when you arrived, when you left. No keys, nothing from your screen, and no window titles unless you turn on the second switch below. Time away from the keyboard isn't counted. Lines older than 90 days are removed, and Settings has a button that deletes the file. Nothing is sent anywhere. With agent control on, a connected agent can read the log's summary and the list of stays.

**Window titles in the activity log** (a second switch under the first, also off unless you turn it on): each stay also keeps the title of the window in front, or for the Claude app and terminals the name of the project of the Claude Code chat in use. Point reads the title through macOS Accessibility. The titles are stored in `stays.jsonl` on this Mac. If you also have a `missions.md`, Point sorts your time under your missions: it sends the distinct app names and window titles (tidied, each once), along with your missions and a few of your sorted to-dos, to Claude through Claude Code on this Mac, and keeps the answers in `mission-activity.json`. Rules you set by hand are in `mission-activity-rules.json`. Ask Point is told the totals and the biggest unsorted titles, and with agent control on a connected agent can read them. With the switch off, no title is read, stored or sent.

**What do you see?** (when you choose it from the menu): Point also reads the last two weeks of your captures' words to work out which subject each was about, the same way Reflect does: through Claude Code on your Mac, under your own Claude account. The subject names are kept in `subjects.json` in Point's folder so each capture is read once. This part works with the activity log off.

**Spoken commands** (on by default, Settings → General): when a whole dictation is an instruction to Point, such as "set a timer for two minutes", Point runs it and pastes nothing. The words are matched on your Mac against a short fixed list of phrasings. Nothing is sent anywhere, and the dictation is saved as a capture like any other.

**Ask Point** (off by default, Settings → General): when you ask Point about what's in front of you ("explain this paper", "Point, what is this chart saying?"), Point sends Claude your question together with one of these, in this order: the text of the PDF the front window is showing; the text you have selected; or a picture of the front window. This is the one feature where what you are looking at leaves your Mac, not only what you said. It goes to Claude through Claude Code on your Mac, like anything you paste to it. To find the document, Point asks macOS which file or address the front window is showing (the Accessibility permission). If that is a PDF on the web, Point downloads it itself to read it. Point keeps none of it once the conversation is over: no copy of the document, the question or the answer is written to Point's folder. While a conversation is open, Claude Code keeps it as a chat on your Mac so follow-ups can continue it; Point deletes that chat when you close the answer window or start another conversation, and clears any left behind the next time it starts. The picture, when one is taken, is a temporary file. For a harder question, Claude may hand part of the work to a helper run of its own, which sees the same material. An optional first step (off unless you turn it on) asks Claude in a short separate run what the question needs, sending the question, the question and answer before it, and the name of the app in front. With **Remember my Claude Code chats** on as well (off by default, under Ask Point), Point reads Claude Code's memory files and chat history on this Mac (`~/.claude/CLAUDE.md` and `~/.claude/projects`). It keeps a trimmed text copy of the chats, what you typed and what Claude replied, in its cache folder (`~/Library/Caches/com.sksareen.point/chat-memory`). With a question that needs it, Point sends Claude your `CLAUDE.md` and each project's memory index, and Claude can read the full memory notes and the copied chats it looks up to answer; those go to Claude too. Claude can only read there, in those folders. Turning the switch off deletes the copy. With agent control on as well, a connected agent can ask Point these questions itself and can see which file or address your front window is showing.

**The dot's suggestions** (off by default, Settings → Focus): while this is on and nothing is running, Point checks every 30 seconds how long it has been since your last key press or mouse move, whether another app is using the microphone, and whether the screen is asleep, so it can stay quiet when you're away or on a call. It reads your unticked list items to pick one to offer. None of this is written to disk or sent anywhere.

**Your list on your phone** (off unless you turn it on in Settings): Point serves a small page with your to-do list on port 8473. It answers only this Mac and devices on your Tailscale network, and only with the key in the page's address. The phone reads and changes `list.md` itself; nothing is copied to any server of ours or anyone else's. Tailscale encrypts the traffic between your devices. The page's Print button prints the list on your Mac's printer.

**The to-do list** (Today, in Point's window) is `list.md` in Point's folder, whether Point or another tool wrote it. Point reads and edits that file and nothing else.

**Missions and reps** (only if you have a `missions.md` in Point's folder): Point sends the words of your to-dos, with your missions, to Claude through Claude Code on this Mac, to sort each to-do under a mission. The same to-dos are also sent to Claude to be tagged as a ship, a bold claim, a feedback ask, or none of those, so Point can count the week's reps. The answers are kept in `mission-labels.json` and `rep-kinds.json`, and the last few you corrected go along as examples. A ticked rep is one line in `reps.jsonl`, and what you tell Ask Point you learned from it is kept in `lessons.md`. With no `missions.md`, none of this runs.

**The box at the bottom of Point's window** ("Ask or add"): a line you type there is first read on your Mac, by the model built into macOS, to tell a to-do from a question. That reading sends nothing anywhere. A to-do goes on your list and is then a to-do like any other. Only a line that is a question leaves your Mac: it goes to Ask Point, as above, if you have Ask Point on. On a Mac without the built-in model, fixed rules in Point decide instead, also on your Mac, and more lines count as questions.

## The Claude Code plugin

The plugin only reads capture files Point already saved on your Mac, when you ask it to. It sends nothing to us.

`/point:reflect` reads the words of your recent captures (200 unless you ask for more) to find what you keep repeating. It writes one file, `~/Library/Application Support/Point/traits.md`, with only the preferences you approve. Delete that file to remove them. What Claude reads becomes part of your conversation with Claude, under Anthropic's privacy policy.

## Contact

Questions: open an issue at https://github.com/sksareen/point/issues.

## Screen recordings

The circle at the top left of the window records that screen and your microphone, only between your two presses (five minutes at most). Everything on the screen is in it. It is saved, with still pictures and your words, in `~/Library/Application Support/Point/recordings` and stays there until you delete it. Point sends it nowhere; if you ask an AI agent to watch one, what it reads goes to that agent.
