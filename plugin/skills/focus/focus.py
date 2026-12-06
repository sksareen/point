#!/usr/bin/env python3
"""How long does the user stay on one thing, as far as Point's captures can tell?

Reads point_<id>.json files and prints the time structure of the user's captures: stretches of
continuous asking, when they happen, and what was said in each. It only reads; nothing is written.

    python3 focus.py [captures_dir] [--days 30] [--gap 30]

A "stretch" is a run of captures where no two neighbours are more than --gap minutes apart.
Point only knows the moments the user spoke to an agent, so a stretch is a lower bound on a
work session, and a gap is unknown time (thinking, reading, or lunch), not proof of distraction.
"""
import argparse
import glob
import json
import os
import statistics
import subprocess
import sys
from datetime import datetime, timedelta

GAPS_TO_COMPARE = [10, 30, 60]


def captures_dir():
    try:
        out = subprocess.run(["defaults", "read", "com.sksareen.point", "capturesFolderPath"],
                             capture_output=True, text=True).stdout.strip()
        if out:
            return out
    except OSError:
        pass
    return os.path.expanduser("~/Library/Application Support/Point/captures")


def load(directory, days):
    cutoff = datetime.now().astimezone() - timedelta(days=days)
    rows = []
    for path in glob.glob(os.path.join(directory, "point_*.json")):
        try:
            with open(path) as f:
                meta = json.load(f)
            start = datetime.fromisoformat(meta["created_at"].replace("Z", "+00:00")).astimezone()
        except (OSError, ValueError, KeyError, AttributeError):
            continue
        if start < cutoff:
            continue
        words = " ".join((meta.get("transcript") or "").split())
        if not words:
            continue
        rows.append({
            "id": meta.get("id"),
            "start": start,
            "end": start + timedelta(seconds=meta.get("audio_seconds") or 0),
            "app": meta.get("app") or "-",
            "kind": meta.get("kind") or "-",
            "words": words,
        })
    rows.sort(key=lambda r: r["start"])
    return rows


def stretches(rows, gap_minutes):
    out = []
    for row in rows:
        if out and (row["start"] - out[-1][-1]["end"]) <= timedelta(minutes=gap_minutes):
            out[-1].append(row)
        else:
            out.append([row])
    return out


def minutes(stretch):
    return (stretch[-1]["end"] - stretch[0]["start"]).total_seconds() / 60


def fmt(mins):
    mins = round(mins)
    return f"{mins // 60}h{mins % 60:02d}m" if mins >= 60 else f"{mins}m"


def summary(rows, gap):
    groups = stretches(rows, gap)
    multi = [g for g in groups if len(g) > 1]
    lengths = sorted(minutes(g) for g in multi)
    if not lengths:
        return groups, f"gap {gap:>3}m: {len(groups)} stretches, all single captures"
    upper = lengths[min(len(lengths) - 1, int(len(lengths) * 0.9))]
    return groups, (f"gap {gap:>3}m: {len(multi)} stretches of 2+ captures "
                    f"(+{len(groups) - len(multi)} single) | median {fmt(statistics.median(lengths))}"
                    f" | 9 in 10 are under {fmt(upper)} | longest {fmt(lengths[-1])}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir", nargs="?")
    ap.add_argument("--days", type=int, default=30)
    ap.add_argument("--gap", type=int, default=30)
    ap.add_argument("--show", type=int, default=25, help="how many stretches to print in full")
    args = ap.parse_args()

    directory = args.dir or captures_dir()
    rows = load(directory, args.days)
    if not rows:
        print(f"No captures with words in the last {args.days} days in {directory}")
        return 1

    days_active = len({r["start"].date() for r in rows})
    print(f"{len(rows)} captures on {days_active} days, "
          f"{rows[0]['start']:%b %-d} to {rows[-1]['start']:%b %-d} (local time), from {directory}\n")

    print("STRETCHES OF CONTINUOUS ASKING, by how long a silence ends one")
    groups = None
    for gap in sorted(set(GAPS_TO_COMPARE + [args.gap])):
        g, line = summary(rows, gap)
        print("  " + line)
        if gap == args.gap:
            groups = g

    print("\nTIME BETWEEN ONE CAPTURE AND THE NEXT, same day")
    waits = [(b["start"] - a["end"]).total_seconds() / 60 for a, b in zip(rows, rows[1:])
             if a["start"].date() == b["start"].date()]
    if waits:
        buckets = [("under 2m", 0, 2), ("2-10m", 2, 10), ("10-30m", 10, 30), ("30-60m", 30, 60), ("over 1h", 60, 1e9)]
        print("  " + " | ".join(f"{name}: {sum(lo <= w < hi for w in waits)}" for name, lo, hi in buckets))
        print(f"  median {fmt(statistics.median(waits))}")

    print("\nSWITCHES BETWEEN APPS inside a stretch (the app the words were pasted into)")
    multi = [g for g in groups if len(g) > 1]
    switches = [sum(a["app"] != b["app"] for a, b in zip(g, g[1:])) for g in multi]
    if multi:
        print(f"  {sum(s == 0 for s in switches)} of {len(multi)} stretches stay in one app; "
              f"{sum(switches)} switches in all")

    print("\nWHEN (captures per hour of day)")
    by_hour = {}
    for r in rows:
        by_hour[r["start"].hour] = by_hour.get(r["start"].hour, 0) + 1
    peak = max(by_hour.values())
    for hour in range(min(by_hour), max(by_hour) + 1):
        n = by_hour.get(hour, 0)
        print(f"  {hour:02d}:00 {'#' * round(n / peak * 30):<30} {n}")

    longest = sorted(multi, key=minutes, reverse=True)[:args.show]
    print(f"\nTHE {len(longest)} LONGEST STRETCHES (gap {args.gap}m), with what was said. "
          "Read these to judge whether each one is a single subject.")
    for g in sorted(longest, key=lambda g: g[0]["start"]):
        apps = sorted({r["app"] for r in g})
        print(f"\n== {g[0]['start']:%a %b %-d %H:%M}-{g[-1]['end']:%H:%M} | {fmt(minutes(g))} | "
              f"{len(g)} captures | {', '.join(apps)}")
        for r in g:
            words = r["words"] if len(r["words"]) <= 220 else r["words"][:217] + "..."
            print(f"   {r['start']:%H:%M} [{r['app']}] {words}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
