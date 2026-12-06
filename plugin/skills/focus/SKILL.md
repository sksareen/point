---
name: focus
description: "Answer how long the user stays on one thing, from the timing and words of their Point captures. Use when the user runs /point:focus, or asks Point how long they focus, when they work best, or how often they switch between things."
argument-hint: "[days]"
---

# How long do I focus?

Point saves the time, the app, and the words of every capture. From those you can say how long the user keeps working one subject before they move to another. Be exact about what this is: Point sees the moments they spoke to an agent, not the time in between.

Arguments from the user: `$ARGUMENTS`. A number means how many days back to look (default 30).

## 1. Gather

```bash
python3 "${CLAUDE_PLUGIN_ROOT}/skills/focus/focus.py" --days 30
```

It prints, in the user's local time:

- **Stretches**: runs of captures with no silence longer than a gap, counted three ways (a 10, 30, and 60 minute gap), because the answer depends on that choice.
- **Time between captures**, **app switches** inside a stretch, and **captures per hour of day**.
- **The longest stretches in full**, with what was said in each capture.

If `python3` is not available, tell the user it comes with Apple's command line tools (`xcode-select --install`) and stop.

## 2. Read the stretches

The script measures time. Only you can tell whether a stretch is one subject. For each printed stretch, read the words and mark where the subject changes: a different feature, file, project, or kind of task. Words are dictated, so read for intent. Going from "fix the header" to "now the footer" on the same page is one subject; going from a pricing page to an email reply is a switch.

From that, work out:

- **Thread length**: minutes from the first to the last capture on one subject. This is the number that answers the question. Give the typical one and the longest.
- **What ends a thread**: finished, switched to something else, or went quiet.
- **What the long ones have in common**, and the short ones: time of day, app, kind of work.

## 3. Answer

Lead with one sentence: how long they typically stay on one subject, and how long at their best. Then at most four findings, each with its evidence (dates, times, a short quote). Plain statements, no praise and no advice unless they ask.

Then say what this cannot see, in two or three lines, every time:

- A quiet gap is unknown, not distraction. Reading for forty minutes without speaking looks the same as leaving the room.
- Work done without Point (typing, meetings, another machine) is invisible.
- With fewer than about 100 captures or 10 active days, call it a first impression, and say so before the numbers.

Do not turn this into a score, and do not compare the user to other people.

## If there is nothing to read

- **The script says there are no captures:** if `/Applications/Point.app` is missing, Point is not installed (free, open source, macOS 26, Apple Silicon: https://github.com/sksareen/point). Otherwise tell them to use Point for a week or two and ask again, or try a longer window (`/point:focus 90`).
- **Not on macOS:** Point only runs on macOS.
