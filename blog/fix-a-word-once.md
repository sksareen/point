---
title: Fix a word once, and Point stops mishearing it
description: What's new in Point 0.1.6. Correct a misheard word once and it stays fixed, your Mac goes quiet while you talk, you choose the microphone, and there's a timer in the menu bar. Plus three experiments, and what a full review of the app turned up.
date: 2026-12-06
slug: fix-a-word-once
draft: false
---

Dictation gets the ordinary words right. It's the words that matter most to you that it gets wrong: the name of your product, your teammate, the tool you use forty times a day. "Claude Code" comes out as "cloud code". Every time.

Point 0.1.6 is mostly about that.

## Fix it once

Open a capture, press **Correct…**, and type what you said. Point works out which words changed and remembers the swap. Fix "KitHub" to "GitHub" once, and it's pasted as "GitHub" everywhere you dictate from then on.

It only learns the swaps that look like mishearings: a word or three replaced by a word or three. If you rewrote the whole sentence, it leaves that alone. And it won't learn a swap made only of everyday words, because turning every "cloud" into "Claude" would wreck a sentence about the weather. Those go through the review below, where you say yes to each one.

The list is plain text, in **Settings → Replacements**, one `heard => right` per line. Edit it however you like.

This replaces the vocabulary box from earlier versions. We found out the speech engine ignored it.

## Or let Point find them

Correcting captures one at a time works, but you have to notice the mistake first. So there's a second way in: menu bar icon → **Fix misheard words…**

Point reads back over what you've dictated lately and picks out the words it probably got wrong: a name spelled three different ways, a word that makes no sense where it sits, something that isn't a word at all. Then it asks you about them one at a time.

Each one shows the sentence it came from, with the word marked, a button to play the recording, and a guess at what you meant. Fix the guess if it's off and press **Fix**. If Point heard it right after all, say so, and it won't ask about that word again.

![The word review: "Niddy ship" marked in its sentence, a button to play the recording, the guess "Need you to ship", and Skip, It was right, and Fix](/blog-images/fix-misheard-words.png)

This is where "cloud code" gets fixed. It's two ordinary words, so Point asks for the pair and not for "cloud" alone, and it warns you when a fix would change an everyday word every time you say it.

On our own captures the first run found sixteen. Going through them took a minute or two.

The reading runs through Claude Code on your Mac, the same way Reflect does, so the words go to Claude like anything else you paste to it. Screenshots and audio aren't read. If you don't have Claude Code, correcting captures by hand still works.

## Your Mac goes quiet while you talk

If music or a video was playing when you held the key, the microphone heard it too, and the transcript came out with someone else's words in it.

Now your Mac's sound mutes while the key is down and comes back when you let go. It only undoes a mute it made, so if you were already muted, you stay muted. It's on by default; the switch is in **Settings → General**.

## Choose the microphone

Point used whatever microphone the Mac was using, and didn't tell you which. Plug in a headset and it changed without a word.

**Settings → General → Microphone** now shows the one in use and lets you pin one. If the pinned mic isn't connected, Point says so and uses the Mac's default until it's back.

## A timer in the menu bar

Menu bar icon → **Timer**, with a stopwatch beside it. Set your own lengths in **Settings → Timer**. When it ends it chimes three times, then three more, because one chime is easy to miss with your head down.

## Three experiments

These are early, and two of them are off unless you turn them on.

**The companion dot.** A small dot that follows your cursor. It pulses while Point is listening and shows a running timer as a ring that winds down. Off by default; menu bar icon → **Companion dot**.

**Focus sessions.** Menu bar icon → **Focus**, pick a length, and start working. The first app you type in becomes the task. If you wander off for a few minutes, or stop typing, the dot comes and asks. When the time's up it tells you how much of the session you spent on the task and where you went instead, then asks how it went. How long it waits before nudging is yours to set, in **Settings → Focus**.

**What do you see?** Ask from the menu bar and the dot tells you how long you stay on one thing before you move to the next, worked out from the subjects of your own captures. There's also an activity log you can turn on, which notes which app is in front and for how long, and nothing else: no window titles, no keys, nothing from your screen. It's off until you switch it on, and it stays on your Mac.

## What a full review turned up

Before this release we went through the whole app looking for what was broken, and then ran it the way a new user would, with no settings and nothing saved. About thirty things came out of it. The ones you might notice:

- Dictating again straight after a capture used to drop the second one. It doesn't now.
- The microphone used to open for a moment on every keyboard shortcut that used your trigger key. It now waits a tenth of a second to see whether you're holding or just pressing Control-C.
- "Didn't catch anything" now tells you why when the reason isn't silence: microphone access is off, or the speech model is still getting ready.
- Tapping Space to go hands-free no longer swallows the next Space you type.
- Cleaning up old captures asks before it moves anything to the Trash.
- The menu is shorter. Trigger key, mark style and launch at login live in Settings; the welcome and feedback are under **Help**.

One we caught before it reached anyone: a change made during this release meant a brand-new install skipped the welcome and went straight to a permission prompt. Two lines were in the wrong order. Nobody building Point would ever have seen it, because we all had it installed already, which is the argument for testing as a stranger.

## Get it

All of this is in [Point 0.1.6](https://github.com/sksareen/point/releases/latest). If a word still comes out wrong, you know what to do with it now.
