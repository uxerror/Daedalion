"""One persistent authority and owner. Each visitor rejoins from a fresh process."""
import json
import math
import time

if __package__:
    from .check_multiplayer import CheckFailed, available_port
else:
    from check_multiplayer import CheckFailed, available_port

LOBBY = "res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn"
LAB = "res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn"


FIXTURE = ("--travel", "ns9-soak")


def start_server(s):
    s.port = 17777 if s.file_transport else available_port()
    if s.file_transport:
        s.bus = s.directory / "bus"
        s.bus.mkdir()
    s.server = s.fixture("Server", "authority", extra=FIXTURE)
    s.wait_line(s.server, lambda line: line.startswith("NET READY"))


def visit_lab(s, visitor):
    s.order(s.server, op="cross", who="Ben")
    s.sample(visitor, lambda row: row["local"] == LAB and row["predicting"])
    s.sample(s.server, lambda row: row["actors"].get("Ben", [""])[0] == LAB and row["grounded"].get("Ben"))


def fire(s, visitor):
    s.order(s.server, op="soak_fire", who="Ben")
    s.sample(visitor, lambda row: row["soak"]["armed"])
    before = s.server.samples[-1]["soak"]["shots"]
    s.order(visitor, op="volume_input", phase="soak_fire")
    accepted = s.sample(s.server, lambda row: row["soak"]["shots"] > before)
    s.order(visitor, op="volume_input", phase="idle")
    return before, accepted["soak"]


def room_fire(s):
    """Repeated live shots against the same historical room binding, with no travel between shots."""
    start_server(s)
    visitor = s.fixture("Ben", "client", extra=FIXTURE)
    s.sample(visitor, lambda row: row["local"] == LOBBY and row["predicting"])
    visit_lab(s, visitor)
    counts = {}
    shots = 0
    try:
        while shots < 32:
            s.deadline = time.monotonic() + 30
            previous, accepted = fire(s, visitor)
            shots = accepted["shots"]
            label = accepted["last_blocker"]
            counts[label] = counts.get(label, 0) + shots - previous
    except CheckFailed as error:
        return {"rc": 1, "detail": str(error), "shots": shots, "blockers": counts}
    return {"rc": 0, "shots": shots, "blockers": counts}


def run(s, minutes, inject_desync=False):
    start_server(s)
    owner = s.fixture("Ada", "client", extra=FIXTURE)
    s.sample(owner, lambda row: row["local"] == LOBBY and row["predicting"])
    for role in (s.server, owner):
        s.order(role, op="lane")
    start = time.monotonic()
    laps = []
    visitor = identity = None
    try:
        while time.monotonic() - start < minutes * 60 or len(laps) < 3:
            s.deadline = time.monotonic() + 90
            visitor = s.fixture("Ben", "client", copy_from=visitor, extra=FIXTURE)
            current, _ = s.state(visitor, ["Ada", "Ben"])
            if identity and current != identity:
                raise CheckFailed("fresh visitor lost its saved identity")
            identity = current
            s.sample(visitor, lambda row: row["local"] == LOBBY and row["predicting"])
            s._use_lobby_chair(owner, True)
            visit_lab(s, visitor)
            before, _ = fire(s, visitor)
            s.order(s.server, op="soak_prop", who="Ben")
            s.order(s.server, op="soak_carry", who="Ben")
            grant = s.wait_line(s.server, lambda line: line.startswith("NET SOAK GRANT "))
            if not json.loads(grant.removeprefix("NET SOAK GRANT "))["ok"]:
                raise CheckFailed(grant)
            s.sample(visitor, lambda row: row["soak"]["carrying"])
            # Exercise the held spring through a turn before travel retires the grant.
            s.order(visitor, op="volume_input", phase="soak_carry")
            hold_start = time.monotonic()
            while time.monotonic() - hold_start < 3:
                s.next_line()
                if not visitor.samples[-1]["soak"]["carrying"]:
                    raise CheckFailed("lost grant while turning the held barrel")
            held_s = time.monotonic() - hold_start
            s.order(visitor, op="volume_input", phase="idle")
            s.order(s.server, op="cross", who="Ben")
            s.sample(visitor, lambda row: row["local"] == LOBBY and not row["soak"]["carrying"]
                     and row["predicting"] and row["soak"]["rest"])
            view = s.sample(owner, lambda row: "Ben" in row["actors"] and row["soak"]["rest"])
            if inject_desync:
                s.order(owner, op="soak_desync")
            # Drain the observer's delayed pose buffer at the stationary arrival.
            for _ in range(5):
                view = s.order(owner, op="volume_input", phase="idle")
            host = s.server.samples[-1]
            point = list(view["actors"]["Ben"][1:])
            error = math.dist(point, host["actors"]["Ben"][1:])
            reasons = visitor.samples[-1]["soak"]["suspensions"]
            s.stop(visitor)
            clean = s.sample(s.server, lambda row: set(row["actors"]) == {"Ada"}
                             and row["soak"]["counts"]["grants"] == 0)
            s.sample(owner, lambda row: set(row["actors"]) == {"Ada"})
            clean_owner = s.order(owner, op="soak_audit")
            census = s.wait_line(owner, lambda line: line.startswith("NET SOAK PROFILES "))
            visitor.events.clear()
            visitor.samples.clear()
            laps.append({"owner_profile_classes": json.loads(census.removeprefix("NET SOAK PROFILES ")),
                         "memory_B": clean["soak"]["bytes"], "counts": clean["soak"]["counts"],
                         "owner_memory_B": clean_owner["soak"]["bytes"], "owner_counts": clean_owner["soak"]["counts"],
                         "desync_m": error, "shots": clean["soak"]["shots"] - before,
                         "last_blocker": clean["soak"]["last_blocker"], "held_s": held_s,
                         "suspensions": reasons, "owner_suspensions": view["soak"]["suspensions"],
                         "elapsed_s": time.monotonic() - start})
            print(f"Soak cycle {len(laps)}: {laps[-1]}", flush=True)
    except CheckFailed as error:
        return {"error": str(error), "laps": laps, "elapsed_s": time.monotonic() - start,
                "tails": {p.directory.name: list(p.tail)[-5:] for p in (s.server, owner, visitor) if p}}
    return {"laps": laps, "elapsed_s": time.monotonic() - start}
