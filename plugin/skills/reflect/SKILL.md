---
name: reflect
description: "Read the user's recent Point captures, find what they keep having to tell their AI agents, and propose a few standing preferences to save. Use when the user runs /point:reflect, or asks what Point has learned about them or what they keep repeating."
argument-hint: "[how many captures]"
---

# Reflect on Point captures

Every Point capture saves what the user said to an AI agent. Read back over them, find what they say again and again, and propose a short list of traits: standing preferences an agent should know so the user can stop repeating them. Nothing is saved until the user says yes to it.

Arguments from the user: `$ARGUMENTS`. A number means how many recent captures to read (default 200, at most 1000).

## 1. Gather

Run this, with `N` set to the number of captures:

```bash
N=200
DIR="$(defaults read com.sksareen.point capturesFolderPath 2>/dev/null)"; [ -n "$DIR" ] || DIR="$HOME/Library/Application Support/Point/captures"
TRAITS="$HOME/Library/Application Support/Point/traits.md"
/bin/ls -d /Applications/Point.app 2>/dev/null
echo "captures: $(/bin/ls "$DIR"/point_*.json 2>/dev/null | wc -l | tr -d ' ') in $DIR"
/bin/ls "$DIR"/point_*.json 2>/dev/null | sort -r | head -n "$N" | tr '\n' '\0' \
  | xargs -0 jq -r 'select((.transcript // "") != "") | [(.id|tostring), (.created_at // "")[0:10], (.app // "-"), (.kind // "-"), (.transcript | gsub("\\s+"; " "))] | @tsv'
echo "--- traits file: $TRAITS"; cat "$TRAITS" 2>/dev/null
```

Each line is one capture: id, date, the app it was pasted into, kind (`circle` has a screenshot, `dictation` does not), and what the user said. If `jq` is missing, read the JSON files with the Read tool instead, newest first.

Do not open the screenshots for this. The words are enough, and hundreds of images are not worth reading. Open one only if a transcript you want to cite makes no sense without it.

If there are fewer than 20 captures with words, say so: there is not enough to find a pattern yet. Offer to look anyway, and expect to find nothing.

## 2. Find the repeats

A trait is something the user has had to say **at least three times, on at least two different days**. Look for:

- **How they want work done.** "Make it smaller", "don't touch the header", "keep it to one line", "no emojis". Corrections count double: "no, I meant…", "again", "like I said".
- **Their names for things.** A word they always use for a component, page, person, or project that an agent would not know ("the modal" for the settings sheet).
- **What they care about checking.** Mobile layout every time, dark mode every time, spacing every time.

What is not a trait:

- **What they were working on.** "Fix the login bug" five times in one afternoon is a task, not a preference. One day or one project is not a pattern unless the trait is about that project and says so.
- **Anything said once or twice.** Leave it out, however interesting.
- **Dictation noise.** The words are transcribed speech and mishear names. Read for sound and intent, and treat "Versel" and "Vercel" as the same word.
- **Private matters.** Health, money, relationships, passwords, keys, other people's personal details. Never write these down, even if repeated.
- **Things already in the traits file**, under Traits or Declined. If a saved trait has new evidence, you may mention it in one line; do not propose it again.

Be strict. Three true traits are worth more than ten guesses, and "I found nothing that repeats enough" is a good answer.

Also note any **word Point keeps mishearing** (the same name spelled three different ways). That is not a trait; report it at the end so the user can add the right spelling in Point's Settings → Vocabulary.

## 3. Propose

Show at most five proposals, strongest first. For each:

- The trait, as one plain sentence an agent could act on. Say "Wants…", "Calls…", "Always checks…". No hedging and no flattery.
- How many times and over what dates.
- Two or three short quotes of what they actually said, so they can judge whether you read them right.

Then ask which to keep. Do not write anything before they answer.

**Ask with a checklist when you can.** If you have a tool for asking the user multiple-choice questions (in Claude Code, `AskUserQuestion`), use it instead of asking them to type:

- One multi-select question, "Which of these should Point remember?", with one option per proposal. The label is the trait in a few words; the description is the full sentence. If the tool takes at most four options per question, split the proposals across two questions.
- Ticked means keep. Not ticked means declined. If they type something in the free-text option, treat it as a rewording or an instruction and follow it.
- If there are misheard words to report, add one more question: "Add these replacements to Point?" with options "Add them" and "Not now", and list each as `heard => right` in the description.

If you have no such tool, ask in plain text: for each one, keep, drop, or reword.

## 4. Save

Write the result to `~/Library/Application Support/Point/traits.md` (create it if missing; keep everything already in it that you were not asked to change):

```markdown
# What Point has learned about me

Standing preferences, found in my Point captures and approved by me. Edit freely.

## Traits

- Wants UI changes small and reversible; asks to undo anything larger. (9 times, Nov 3 to Dec 2: point_1794656051204, point_1794700112233, point_1795003344556)

## Declined

- Prefers dark mode.
```

- **Traits** holds what the user kept, in their wording if they reworded it, each with the count, date range, and up to three capture ids.
- **Declined** holds what they dropped, one line each, so it is not proposed again.
- **At most 12 traits.** If keeping a new one would make 13, show the list and ask which one it replaces.

**Replacements.** If the user agreed, append one `heard => right` line per mishearing to `~/Library/Application Support/Point/replacements.txt`, skipping any already there (create the file if missing). Never use an ordinary English word as the `heard` side: Point swaps it every time. Point applies them from the next recording.

Finish with one or two lines: what was saved and where, and which replacements were added (or that they can add them in Point's Settings → Replacements). Tell them that agents connected to Point (Settings → AI agents) will see the saved traits the next time each one starts. Then follow the saved traits yourself for the rest of this conversation.

## If there is nothing to read

- **The folder is missing and `/Applications/Point.app` is not there:** Point is not installed. Tell the user it is a free, open-source macOS app (macOS 26, Apple Silicon) at https://github.com/sksareen/point.
- **Point is installed but there are no captures:** tell them to hold their trigger key (Left Control by default) and talk, and to come back after a week or two of use.
- **Not on macOS:** Point only runs on macOS.
