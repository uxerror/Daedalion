#!/usr/bin/env python3
"""Summarise a COGITO_CARRY_TRACE directory: per release, how the displayed body moved.

For every release_sent event, take the client's displayed positions of the focused body for
the next 0.6 s and project each per-frame step on the throw direction (camera look at
release). Report backward steps, the largest backward excursion and the source switches.
"""
import json
import sys
from pathlib import Path


def load(path):
    rows = []
    for line in path.read_text().splitlines():
        try:
            rows.append(json.loads(line))
        except json.JSONDecodeError:
            pass
    return rows


def sub(a, b):
    return [a[i] - b[i] for i in range(3)]


def dot(a, b):
    return sum(a[i] * b[i] for i in range(3))


def norm(a):
    length = dot(a, a) ** 0.5 or 1.0
    return [x / length for x in a]


def analyse(path):
    rows = load(path)
    frames = [r for r in rows if r["t"] == "frame"]
    events = [r for r in rows if r["t"] == "event"]
    print(f"== {path.name}: {len(frames)} frame rows, {len(events)} events")
    kinds = {}
    for e in events:
        kinds[e["kind"]] = kinds.get(e["kind"], 0) + 1
    print("   events:", kinds)
    for kind, window in (("release_sent", 600000), ("owner_grant", 600000), ("pickup_preview", 600000)):
        for e in (x for x in events if x["kind"] == kind):
            start = e["us"]
            span = [f for f in frames if start - 50000 <= f["us"] <= start + window]
            if not span:
                continue
            body = span[-1]["id"]
            span = [f for f in span if f["id"] == body]
            looks = [f["look"] for f in span if "look" in f and f["us"] <= start + 20000]
            direction = norm(looks[-1]) if looks else None
            back = []
            worst = 0.0
            excursion = 0.0
            sources = []
            for a, b in zip(span, span[1:]):
                step = sub(b["disp"], a["disp"])
                if b["src"] != (sources[-1][1] if sources else None):
                    sources.append(((b["us"] - start) // 1000, b["src"]))
                if direction and b["us"] >= start:
                    along = dot(step, direction)
                    excursion = min(0.0, excursion + along) if along < 0 else 0.0
                    if along < -0.005:
                        back.append(((b["us"] - start) // 1000, round(along * 100, 2), b["src"]))
                    worst = min(worst, excursion)
            print(
                f"   {kind} @{e['us']} seq={e.get('seq', e.get('token'))} body={body}: "
                f"{len(span)} frames, sources {sources[:8]}"
            )
            if direction:
                print(f"      backward steps >0.5 cm (ms, cm, src): {back[:12]}")
                print(f"      worst backward excursion: {round(worst * 100, 2)} cm")


def main():
    target = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    files = sorted(target.glob("*.jsonl")) if target.is_dir() else [target]
    for path in files:
        analyse(path)


if __name__ == "__main__":
    main()
