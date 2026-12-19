"""Score Point's speech engines on your own recordings.

Reads ~/Library/Application Support/Point/asr-testset.json: clips from captures/, each with the
words that must come out right. Compares
  - apple:       what Apple's model wrote at the time (the capture's saved text, before fixes)
  - apple+fixes: that, with today's replacements.txt applied (what Point pasted before Parakeet)
  - parakeet:    point-asr with your vocabulary, then your capitals and fixes (what Point pastes now)

  uv run python -I Helpers/point-asr/eval.py [path/to/point-asr]
"""

import json
import re
import subprocess
import sys
from pathlib import Path

POINT = Path.home() / "Library/Application Support/Point"
CAPTURES = POINT / "captures"
HELPER = sys.argv[1] if len(sys.argv) > 1 else "/Applications/Point.app/Contents/MacOS/point-asr"


def replacements():
    pairs = []
    for line in (POINT / "replacements.txt").read_text().splitlines():
        parts = [p.strip() for p in line.split("=>")]
        if not line.startswith("#") and len(parts) == 2 and all(parts):
            pairs.append(parts)
    return sorted(pairs, key=lambda p: -len(p[0]))


def apply(text, pairs):
    for heard, right in pairs:
        words = [re.escape(w) for w in heard.split()]
        text = re.sub(r"(?<!\w)" + r"[\s,]+".join(words) + r"(?!\w)", right, text, flags=re.I)
    return text


def casefix(text):
    text = re.sub(r"(?i)\s+dot\s+(com|ai|io|app|org|net|dev)\b", r".\1", text)
    text = re.sub(r"(\.[A-Za-z]{2,4})(\1)+\b", r"\1", text)
    # Point gives your terms their own capitals after Parakeet (Parakeet.tidy); approximate it here.
    for line in (POINT / "asr-vocab.txt").read_text().splitlines():
        term = line.split(":")[0].strip()
        if term and not line.startswith("#") and len(term) >= 3:
            text = re.sub(r"(?<!\w)" + re.escape(term) + r"(?!\w)", term, text, flags=re.I)
    return text


def has(text, phrase):
    # Case matters for names ("Raycast" not "raycast"), not for a lowercase phrase ("guest link").
    # Punctuation between words doesn't.
    words = [re.escape(w) for w in phrase.split()]
    flags = re.I if phrase == phrase.lower() else 0
    return re.search(r"(?<!\w)" + r"[\s,.]+".join(words) + r"(?!\w)", text, flags) is not None


def main():
    clips = json.loads((POINT / "asr-testset.json").read_text())["clips"]
    pairs = replacements()
    helper = subprocess.Popen([HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, text=True)
    assert json.loads(helper.stdout.readline()).get("ready"), "point-asr didn't start"
    vocab = str(POINT / "asr-vocab.txt")

    totals = {"apple": 0, "apple+fixes": 0, "parakeet": 0}
    need = 0
    for c in clips:
        meta = json.loads((CAPTURES / c["audio"]).with_suffix(".json").read_text())
        apple = meta.get("heard") or meta.get("transcript") or ""
        helper.stdin.write(json.dumps({"wav": str(CAPTURES / c["audio"]), "vocab": vocab}) + "\n")
        helper.stdin.flush()
        out = json.loads(helper.stdout.readline())
        texts = {"apple": apple, "apple+fixes": apply(apple, pairs), "parakeet": apply(casefix(out.get("text", "")), pairs)}
        need += len(c["must"])
        print(f"\n{c['audio']}  must: {', '.join(c['must'])}")
        for name, text in texts.items():
            got = sum(has(text, m) for m in c["must"])
            totals[name] += got
            print(f"  {name:12} {got}/{len(c['must'])}  {text[:110]}")

    print(f"\nWords right out of {need}:")
    for name, got in totals.items():
        print(f"  {name:12} {got}  ({100 * got // need}%)")


main()
