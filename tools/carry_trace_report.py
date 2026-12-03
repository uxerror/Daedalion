#!/usr/bin/env python3
"""Summarise rendered carry and release motion in a COGITO_CARRY_TRACE directory.

For positive grants, correlate the largest single owner-frame backward increment with
corrections and body observations. The legacy windows also report cumulative excursion.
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


def next_excursion(excursion, along):
    return min(0.0, excursion + along) if along < 0 else 0.0


def pickup_steps(rows):
    """Attribute a single rendered increment to events strictly between its two frames."""
    for grant in rows:
        if grant.get("kind") != "owner_grant" or grant["token"] <= 0:
            continue
        start = grant["us"]
        body = grant["id"]
        frames = [r for r in rows if r["t"] == "frame" and r["id"] == body
                  and start <= r["us"] <= start + 600000]
        if not frames:
            continue
        # Same reference look as the grant section of the legacy report.
        look = norm(next((f["look"] for f in reversed(frames) if f["us"] <= start + 20000),
                         frames[0]["look"]))
        steps = [(dot(sub(b["disp"], a["disp"]), look), a, b) for a, b in zip(frames, frames[1:])
                 if b["f"] == a["f"] + 1 and a["src"] == b["src"] == "owner"
                 and a.get("token") == b.get("token") == grant["token"]]
        if not steps:
            continue
        along, before, after = min(steps, key=lambda step: step[0])
        corrections = [r for r in rows if r.get("kind") == "correction"
                       and before["us"] < r["us"] <= after["us"]]
        received = [r for r in rows if r.get("kind") == "receive" and r["id"] == body
                    and r["us"] <= after["us"]]
        print(f"   grant +{grant['token']} {body}: worst owner step {min(0, along)*100:.2f} cm"
              f" at +{(after['us']-start)/1000:.1f} ms, frames {before['f']}->{after['f']},"
              f" disp {before['disp']} -> {after['disp']},"
              f" flight {before.get('flight')} -> {after.get('flight')}")
        for event in corrections:
            print(f"      correction us={event['us']} tick={event['tick']} ack={event['ack']}"
                  f" newest={event['newest']} actor_err={event['err']}")
            # begin_tick logs newest before consuming this tick's live command.
            if before["pf"] + 1 == event["pf"]:
                tick = event["tick"] + event["newest"] - event["ack"]
                matched = next((r for r in rows if r.get("kind") == "receive"
                                and r["id"] == body and r["tick"] == tick
                                and start <= r["us"] <= start + 1000000), None)
                if matched:
                    print(f"      pre-replay command {event['newest']}, mapped tick {tick}:"
                          f" owner {before['disp']}, server {matched['pos']}"
                          f" (receive us={matched['us']})")
        if received:
            event = received[-1]
            print(f"      last receive us={event['us']} tick={event['tick']} pos={event['pos']}")


def analyse(path):
    rows = load(path)
    frames = [r for r in rows if r["t"] == "frame"]
    events = [r for r in rows if r["t"] == "event"]
    print(f"== {path.name}: {len(frames)} frame rows, {len(events)} events")
    pickup_steps(rows)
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
                    excursion = next_excursion(excursion, along)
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
