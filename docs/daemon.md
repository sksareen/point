# A companion for Point: what Clicky gives us and what it doesn't

An investigation, not a plan. Written Dec 5, 2026 against
[farzaa/clicky](https://github.com/farzaa/clicky) at `e71105c` and Point 0.1.5.

## The idea

A small creature that lives next to your cursor. It starts with almost nothing and becomes a
reflection of you, but only of the few parts where you keep having to repeat yourself. It can
see your screen, talk, and point at things.

## Short answer

Yes, and Point is a better base for it than Clicky is.

- **Clicky has the body.** A cursor-side character that follows the mouse, flies to a spot on
  screen and speaks. That part is about 600 lines of dependency-free SwiftUI and we can take it.
- **Clicky has no memory and no growth.** Its personality is one fixed system prompt. It keeps
  the last 10 exchanges in RAM and forgets them on quit. Nothing in it learns.
- **Point already has what the learning needs.** Every capture is saved with what you said, the
  app you were in, and what you circled. That folder is a log of the corrections you give AI
  agents. The things you say again and again in it are exactly the "parts you need signal
  reinforcement on".

So the new work is the learning loop. The body is mostly a port.

## What Clicky is

One loop: hold Control+Option, talk, release. It sends the transcript and a screenshot of each
display to Claude, speaks the reply, and optionally flies a blue triangle to a spot on screen.

| Part | How Clicky does it | Point today |
|---|---|---|
| Push-to-talk | listen-only `CGEvent` tap | has it (`Gesture.swift`) |
| Speech to text | AssemblyAI over a websocket (cloud) | has it, on-device (`Transcriber.swift`) |
| Screenshot | ScreenCaptureKit, JPEG, longest side 1280 px | has it |
| Brain | Claude Sonnet 4.6, streaming, one system prompt | none: Point hands off to your agent |
| Voice | ElevenLabs (cloud) | none |
| Pointing | the model ends its reply with `[POINT:x,y:label:screenN]`; the app scales that to the display and animates along a bezier arc | none in this direction |
| Character | blue triangle, waveform, spinner, text bubble (`OverlayWindow.swift`) | red loop overlay only |
| Memory | last 10 exchanges, in RAM | every capture on disk |
| Keys | a Cloudflare Worker holds three API keys | no server, no keys |
| Analytics | PostHog | none |

Other facts that matter:

- MIT license. Using the code means keeping the copyright notice. The name Clicky belongs to
  their product (HeyClicky), so ours needs its own name.
- The open repo is frozen. New work has been private since April 2026, so there is nothing
  upstream to track. We would copy files, not depend on it.
- It is an Xcode project with three Swift packages (PostHog, Sparkle, PLCrashReporter). The
  overlay files import only AppKit, AVFoundation and SwiftUI, so they fit Point's single
  `swiftc` build once the analytics calls and design-system colors are replaced.
- `ElementLocationDetector.swift` (a more accurate locator using Claude's computer-use tool) is
  in the repo but nothing calls it. Pointing in the shipped loop relies on the chat model
  guessing pixel coordinates. I found no measurement of how often it lands.

## What to take, what to leave

**Take**

- The follow-the-cursor overlay and bezier flight (`OverlayWindow.swift`, roughly lines 105-700).
- The `[POINT:...]` reply convention and its parser, including the multi-screen mapping
  (`CompanionManager.swift`, `parsePointingCoordinates` and the scaling after it).
- Its voice-prompt rules: write for the ear, one or two sentences, never read code aloud.

**Leave**

- The Worker, AssemblyAI, ElevenLabs as a requirement, PostHog, the Xcode project, onboarding
  video. Point already does capture and transcription locally and has its own onboarding.

## The part nobody has built: learning

Point and Clicky are the same gesture in opposite directions. In Point you point so the agent
understands you. In Clicky the agent points so you understand it. A companion does both, and
remembers.

### What it learns from

`captures/point_<id>.json` has `transcript`, `app`, `bundle_id`, `kind`, `created_at`, and a
screenshot with your mark. A person who has used Point for a few weeks has hundreds of these.
Repeats are the signal: "make it smaller", "no em dashes", "that's not what I circled",
the same product name misheard every time.

### What it becomes

One plain text file the user can read and edit, next to `vocab.txt`. A short list of traits,
each with the captures it came from:

```
- Wants UI changes small and reversible. Seen 9 times (point_1794..., point_1795..., ...)
- Says "the modal" for the settings sheet in justbuildapps.
- Dislikes filler in writing: cut "just", "simply".
```

Rules that keep it "only specific parts":

- Starts empty.
- A hard cap, say 12 traits. A new one has to displace a weak one.
- Nothing is added without you saying yes once. This is also the guard against it becoming a
  mirror of your worst habits: it reinforces what you chose, not everything you do.
- Unused traits fade.

### How it gets nudged

- **Out loud:** hold the key and say "remember, ...". Zero inference, works on day one.
- **By noticing:** when idle, read new captures and propose at most one trait
  ("you've asked for smaller buttons four times this week. keep that?").

### What it does with them

1. **Rides along.** Connected agents already call `last_capture`. Add the traits to that reply
   (or a second tool, `about_me`), and append a line on paste for apps without MCP. Every agent
   now starts with your standing preferences. This is the part that pays off without any
   character on screen.
2. **Speaks up.** When a new capture matches a trait, it says so instead of you saying it again.
3. **Answers and points back.** The Clicky loop: ask about your screen, it replies and marks
   the spot. It could draw the same red loop you do.

### The creature

It should start as close to nothing as possible (a dot beside the cursor) and change shape as
traits are accepted, so its form is a readout of what it knows. Our own design: the references
(Pokémon, Digimon, Pullman's dæmons) are a feeling to aim for, not something to borrow from.

## Hard questions

**Privacy.** Point's promise is "makes no network requests on its own". A companion needs a
model. Three ways to keep the promise, least to most new surface:

1. *The agent you already connected does the thinking.* A `/point:reflect` skill reads recent
   captures and proposes traits. No new network path: the same trust as `/point:last`.
2. *Apple's on-device model* (Foundation Models, macOS 26, which Point already requires) for
   the text-only job of spotting repeats. Untested by me: quality on this task is unknown.
3. *Your own API key* for the see-my-screen-and-point loop, which needs a vision model.
   Opt-in, off by default, and the privacy page says so plainly.

**Voice.** `AVSpeechSynthesizer` is local and free and sounds robotic. A good voice is most of
what makes a character feel alive, and the good ones are cloud services that cost money per use.

**Does pointing land?** Unknown. `bench/` already measures whether a marked screenshot helps an
agent hit the right element; the same harness can measure the reverse before we build on it.

**Is it annoying?** A character that talks unprompted gets turned off. Default should be
silent, visible, and speaking only when asked or when it has one proposal.

## Smallest test of the idea

In order. Each is useful alone, and the first two need no Clicky code and no new permissions.

1. **`/point:reflect`** in the plugin (built: `plugin/skills/reflect/SKILL.md`, not yet tried on real captures): read the last 200 capture JSONs, write proposed traits to
   a file. The question it answers: are the traits true, and would you want an agent to know them?
   If the answer is no, stop here.
2. **Serve the accepted traits** through MCP and on paste. Measure: do you repeat yourself less?
3. **The body.** Port the overlay as a dot that follows the cursor and shows a proposal bubble.
4. **Point back.** Bring-your-own-key vision loop with `[POINT:...]`, after a bench run says
   the coordinates are good enough.

## First question: how long do I focus on something?

Built as `/point:focus` (`plugin/skills/focus/`), not yet run on real captures.

**What Point can answer today.** Each capture has a time, an app, and words. Group captures that
follow each other closely and read what was said, and you get threads: how long you keep asking
about one subject before you move on, what time of day the long ones happen, and what ends them.

**What it can't.** Point only exists at the moments you speak. The time between two captures is
blank: forty minutes of reading looks the same as leaving the room. So this measures how long you
stay on a subject while working with an agent, and it is a lower bound, not attention.

**What would make it a real answer.** Two things macOS gives without any new permission:

- which app is in front, and when that changes (`NSWorkspace.didActivateApplicationNotification`);
- seconds since the last key or mouse event (`CGEventSource.secondsSinceLastEventType`).

A log of those two, kept locally, fills in the blanks between captures: unbroken time in one app,
how often you leave and how fast you come back, and real breaks. It records no content, only app
names and times. It is also a change in what Point is: today it acts only while you hold the key,
and this would run all day. That needs to be opt-in and stated on the privacy page. Sauron, where
installed, may already hold this.

## Open decisions

- Whether Point may keep an all-day log of the front app and idle time (see above).

- Name.
- Whether this is Point itself growing a character, or a second app that reads Point's captures.
- Which brain is the default (connected agent, on-device, or own key).
- Whether the companion ever speaks without being asked.
