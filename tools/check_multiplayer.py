#!/usr/bin/env python3
"""Exercise CogitoNet over loopback ENet in fresh Godot processes, after project import."""

import argparse
from bisect import bisect_right
import contextlib
import errno
import hashlib
import heapq
import json
import math
import os
import queue
import random
import select
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
from collections import OrderedDict, deque
from pathlib import Path
from typing import NamedTuple

if __package__:
    from .verification_source import fingerprint
    from .carry_trace_report import dot, next_excursion, norm, sub
else:
    from verification_source import fingerprint
    from carry_trace_report import dot, next_excursion, norm, sub

ROOT = Path(__file__).resolve().parent.parent
FIXTURE = "res://tests/net/process_peer.tscn"
SCENARIO_SECONDS = 103
PROP_ROUTES = ("plate_walk", "plate_jump", "barrel_push", "barrel_graze", "barrel_sprint")

FLICK = "flick"
GUI_FLICK = "flick_gui"
PICKUP_ROUTES = ("pickup_rod", "pickup_bar")
RENDER_ROUTES = (GUI_FLICK, *PICKUP_ROUTES)
RELEASE_ROUTES = ("carry", "flick_release", "throw_barrel", "throw_battery")
FLICK_MAX_STEP_CM = 25.0  # Solo peaks at 24.63 cm per 60 Hz frame.
NS0_ROUTES = ("carry", "shield", "sofa")

SCENARIOS = (
    "dedicated", "listen", "friendly_fire_off", "npc_dedicated", "npc_listen",
    "persistent_dedicated", "persistent_listen", "travel_dedicated", "travel_listen",
    "residency_dedicated", "menus", "latency", "prediction", "prediction_boundaries",
    "measure", FLICK, "flick_lab", "fast_throw", "ns0", "ns1", "ns3", "ns4a", "ns4b", "ns5", "ns6", "ns7", "ns8",
)
TARGETED_SCENARIOS = (GUI_FLICK, "pickup", "heavy_pickup")

# Estimated desktop wall seconds. Use the same costs for worker order and CI shards.
SCENARIO_COSTS = {
    "dedicated": 73, "listen": 49, "friendly_fire_off": 21,
    "npc_dedicated": 28, "npc_listen": 24,
    "persistent_dedicated": 44, "persistent_listen": 19,
    "travel_dedicated": 77, "travel_listen": 66, "residency_dedicated": 19,
    "menus": 27, "latency": 26, "measure": 30, "ns1": 40, "ns3": 26,
    "ns4a": 14, "ns7": 14, "ns8": 25,
    "flick_lab": 18, GUI_FLICK: 15, "pickup": 120, "heavy_pickup": 12,
}


class ScenarioCase(NamedTuple):
    seconds: int
    method: str
    args: tuple = ()
    roles: int = 0
    prediction_roles: int = 0


# Keep the original order within each group. File-transport seeds depend on peer IDs,
# which depend on how many roles the earlier parts would have started in the same run.
SCENARIO_PARTS = {
    "prediction": {
        "dedicated_arena": ScenarioCase(17, "prediction_arena", (True,), roles=3),
        "listen_arena": ScenarioCase(13, "prediction_arena", (False,), roles=2),
        "dedicated_plate_walk": ScenarioCase(11, "prediction_route", ("dedicated", "plate_walk"), roles=2),
        "dedicated_barrel_graze": ScenarioCase(11, "prediction_route", ("dedicated", "barrel_graze"), roles=2),
        "listen_client_plate_walk": ScenarioCase(11, "prediction_route", ("listen-client", "plate_walk"), roles=2),
        "listen_client_barrel_graze": ScenarioCase(11, "prediction_route", ("listen-client", "barrel_graze"), roles=2),
        "listen_host_plate_walk": ScenarioCase(11, "prediction_route", ("listen-host", "plate_walk"), roles=2),
        "listen_host_barrel_graze": ScenarioCase(11, "prediction_route", ("listen-host", "barrel_graze"), roles=2),
    },
    "prediction_boundaries": {
        "dedicated": ScenarioCase(32, "prediction_boundaries", (True,), roles=3),
        "listen": ScenarioCase(28, "prediction_boundaries", (False,), roles=2),
    },
    FLICK: {
        "16_dedicated": ScenarioCase(46, FLICK, (16, "dedicated"), roles=4, prediction_roles=2),
        "16_listen_client": ScenarioCase(46, FLICK, (16, "listen-client"), roles=4, prediction_roles=2),
        "150_dedicated": ScenarioCase(49, FLICK, (150, "dedicated"), roles=4, prediction_roles=2),
        "150_listen_client": ScenarioCase(48, FLICK, (150, "listen-client"), roles=4, prediction_roles=2),
    },
    "fast_throw": {
        "16_dedicated_barrel": ScenarioCase(12, "measure", (1, 16, 7, "throw_barrel", "dedicated"), roles=2),
        "16_dedicated_battery": ScenarioCase(12, "measure", (1, 16, 7, "throw_battery", "dedicated"), roles=2),
        "150_dedicated_barrel": ScenarioCase(12, "measure", (1, 150, 7, "throw_barrel", "dedicated"), roles=2),
        "150_dedicated_battery": ScenarioCase(12, "measure", (1, 150, 7, "throw_battery", "dedicated"), roles=2),
        "16_listen_client_barrel": ScenarioCase(12, "measure", (1, 16, 7, "throw_barrel", "listen-client"), roles=2),
        "16_listen_client_battery": ScenarioCase(12, "measure", (1, 16, 7, "throw_battery", "listen-client"), roles=2),
        "150_listen_client_barrel": ScenarioCase(12, "measure", (1, 150, 7, "throw_barrel", "listen-client"), roles=2),
        "150_listen_client_battery": ScenarioCase(12, "measure", (1, 150, 7, "throw_battery", "listen-client"), roles=2),
    },
    "ns0": {
        "16_carry": ScenarioCase(17, "ns0", (16, ("carry",)), roles=2),
        "16_shield": ScenarioCase(21, "ns0", (16, ("shield",)), roles=3),
        "16_sofa": ScenarioCase(10, "ns0", (16, ("sofa",)), roles=2),
        "16_plate": ScenarioCase(22, "ns0", (16, ("plate_walk", "plate_jump")), roles=4),
        "16_barrel": ScenarioCase(40, "ns0", (16, ("barrel_push", "barrel_graze", "barrel_sprint")), roles=6),
        "150_carry": ScenarioCase(18, "ns0", (150, ("carry",)), roles=2),
        "150_shield": ScenarioCase(22, "ns0", (150, ("shield",)), roles=3),
        "150_sofa": ScenarioCase(10, "ns0", (150, ("sofa",)), roles=2),
        "150_plate": ScenarioCase(22, "ns0", (150, ("plate_walk", "plate_jump")), roles=4),
        "150_barrel": ScenarioCase(40, "ns0", (150, ("barrel_push", "barrel_graze", "barrel_sprint")), roles=6),
    },
    "ns4b": {
        "16": ScenarioCase(26, "ns4b", (16,), roles=3),
        "150": ScenarioCase(30, "ns4b", (150,), roles=3),
    },
    "ns5": {
        "corpse": ScenarioCase(22, "ns5_corpse", (), roles=3),
        "16_dedicated": ScenarioCase(18, "measure", (1, 16, 7, "carry", "dedicated"), roles=2),
        "150_dedicated": ScenarioCase(18, "measure", (1, 150, 7, "carry", "dedicated"), roles=2),
        "16_listen_client": ScenarioCase(18, "measure", (1, 16, 7, "carry", "listen-client"), roles=2),
        "150_listen_client": ScenarioCase(18, "measure", (1, 150, 7, "carry", "listen-client"), roles=2),
    },
    "ns6": {
        "purchase": ScenarioCase(24, "ns6_purchase", (), roles=3),
        "fire_16": ScenarioCase(12, "measure", (1, 16, 5, "fire"), roles=2),
        "fire_150": ScenarioCase(12, "measure", (1, 150, 5, "fire"), roles=2),
    },
}

SCENARIO_CASES = {
    **{name: ScenarioCase(cost, name) for name, cost in SCENARIO_COSTS.items()},
    **{f"{group}.{part}": case for group, parts in SCENARIO_PARTS.items() for part, case in parts.items()},
}
QUICK_SCENARIOS = (
    "prediction.dedicated_arena", "prediction.listen_arena", "prediction.dedicated_plate_walk",
    "fast_throw.16_dedicated_barrel", "persistent_dedicated", "travel_listen", "npc_listen",
)


def scenario_names(group):
    if group not in SCENARIO_PARTS:
        return (group,)
    return tuple(f"{group}.{part}" for part in SCENARIO_PARTS[group])


def scenario_role_offset(name, prediction_enabled):
    group, _, selected = name.partition(".")
    offset = 0
    for part, case in SCENARIO_PARTS.get(group, {}).items():
        if part == selected:
            break
        offset += case.roles + (case.prediction_roles if prediction_enabled else 0)
    return offset


def longest_first(names):
    return sorted(names, key=lambda name: (-SCENARIO_CASES[name].seconds, name))


def assign_shards(names, count):
    shards = [[] for _ in range(count)]
    costs = [0] * count
    for name in longest_first(names):
        index = min(range(count), key=costs.__getitem__)
        shards[index].append(name)
        costs[index] += SCENARIO_CASES[name].seconds
    return list(zip(shards, costs))


def shard_index(value):
    try:
        index, count = map(int, value.split("/"))
        if 1 <= index <= count:
            return index, count
    except ValueError:
        pass
    raise argparse.ArgumentTypeError("expected i/n with 1 <= i <= n")


class CheckFailed(Exception):
    pass


class RegisteredFailure(CheckFailed):
    def __init__(self, assertion, report, entry):
        super().__init__(assertion)
        self.report = report
        self.entry = entry


def flaky_entry(run, assertion):
    metrics = run["clients"][0].get("flick_metrics", {})
    for entry in json.loads((ROOT / "tools/flaky.json").read_text()):
        low, high = entry["range_cm"]
        value = metrics.get(entry["metric"])
        if (isinstance(value, (float, int)) and run["route"] == entry["subroute"] and run["topology"] == entry["topology"]
                and run["rtt_ms"] == entry["rtt_ms"] and assertion == entry["assertion"]
                and metrics.get("ack") == entry["ack"]
                and low <= value < high):
            return entry
    return None


class ReleaseFailed(CheckFailed):
    pass


class BindFailed(CheckFailed):
    pass


# Each scenario worker starts one authority at a time. Keep a second, exclusive
# bind across the gap between the UDP probe and Godot's bind (including restarts).
_port_lease = threading.local()


def available_port():
    # Keep authority ports out of the ephemeral range used by ENet clients and relays.
    ephemeral = Path("/proc/sys/net/ipv4/ip_local_port_range")
    low, high = map(int, ephemeral.read_text().split()) if ephemeral.exists() else (49152, 65535)
    candidates = [p for p in range(10240, 65536) if not low <= p <= high]
    random.SystemRandom().shuffle(candidates)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        for port in candidates:
            lease = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            try:
                lease.bind(("127.0.0.1", port))
                probe.bind(("127.0.0.1", port))
            except OSError as exc:
                lease.close()
                if exc.errno == errno.EADDRINUSE:
                    continue
                raise
            previous = getattr(_port_lease, "socket", None)
            _port_lease.socket = lease
            if previous:
                previous.close()
            return port
    raise BindFailed("No free loopback authority port outside the ephemeral range")


def physical_cores():
    info = Path("/proc/cpuinfo")
    if not info.exists():
        return None
    cores = set()
    for stanza in info.read_text().split("\n\n"):
        fields = dict(line.split(":", 1) for line in stanza.splitlines() if ":" in line)
        fields = {key.strip(): value.strip() for key, value in fields.items()}
        if "core id" in fields:
            cores.add((fields.get("physical id"), fields["core id"]))
    return len(cores) or None


def percentiles(values, digits=3):
    """Nearest rank. Empty correction windows retain null percentiles."""
    values = sorted(values)
    return {"n": len(values), **{
        name: round(values[math.ceil(len(values) * q) - 1], digits) if values else None
        for name, q in (("p50", .5), ("p95", .95), ("p99", .99), ("max", 1))
    }}


def contact_membership(server, name):
    runs = server["membership"][name]
    totals = {"touched": {}, "stood": {}, "push_targets": {}, "pushed": {}}
    for run in runs:
        ticks = run["end"] - run["start"] + 1
        for kind, paths in run["members"].items():
            for path in paths:
                totals[kind][path] = totals[kind].get(path, 0) + ticks
    return {"membership": runs, "contact_ticks": totals}


def grip_summary(rows, phases, first_sequence, server_rows=None, origin=0):
    """Rows come from one role. Only grant validity needs a cross-process time join."""
    server_stamps = [row[0] for row in server_rows or ()]
    excluded = {"no_local_grant": 0, "outside_server_grant": 0}
    frames, phases_cm = [], {}
    for stamp, sequence, token, *sample in rows:
        if not token:
            excluded["no_local_grant"] += 1
            continue
        if server_rows is not None:
            index = bisect_right(server_stamps, stamp) - 1
            if index < 0 or stamp > server_stamps[-1] or server_rows[index][2] != token:
                excluded["outside_server_grant"] += 1
                continue
        tick = sequence - first_sequence
        if not 0 <= tick < len(phases):
            raise CheckFailed(f"held grip at unmapped command {sequence}")
        point, hand, cm = sample
        phase = phases[tick]
        phases_cm.setdefault(phase, []).append(cm)
        frames.append([round(stamp - origin, 6), phase, point, hand, tick, cm])
    return {
        "frames": frames, "excluded": excluded,
        "phases_cm": {phase: percentiles(values) for phase, values in phases_cm.items()},
    }


def offline_grip(route, seconds, directory, barrel=None):
    ticks = seconds * 60
    scene = "res://tests/player/offline_grip_runner.tscn"
    cmd = [*shlex.split(os.getenv("NICE", "nice -n 19")),
           os.getenv("GODOT_BIN", "godot"), "--headless", "--path", str(ROOT),
           "--fixed-fps", "60", "--quit-after", str(ticks + 60), scene, "--", route, str(ticks)]
    if route in RENDER_ROUTES:
        cmd[cmd.index("--fixed-fps") + 1] = "180"
        cmd[cmd.index("--quit-after") + 1] = str((ticks + 60) * 3)
    if barrel:
        cmd.append(barrel)
    proc = subprocess.run(cmd, env={**os.environ, "XDG_DATA_HOME": str(directory / "solo")},
                          capture_output=True, text=True, timeout=40 + seconds)
    rows = [line for line in proc.stdout.splitlines() if line.startswith("OFFLINE GRIP ")]
    if proc.returncode or "SCRIPT ERROR" in proc.stderr or len(rows) != 1:
        raise CheckFailed(f"offline {route}: {proc.stderr[-2000:]} {proc.stdout[-500:]}")
    data = json.loads(rows[0].removeprefix("OFFLINE GRIP "))
    summary = grip_summary(data["grip"], data["phases"], data["first_sequence"])
    if route in RELEASE_ROUTES:
        summary["release"] = data["release"]
    if route in (FLICK, *RENDER_ROUTES):
        summary["turns"] = data["turns"]
        summary["trace"] = flick_trace(data["flick"], data["first_sequence"])
    return summary


def flick_trace(rows, first):
    return [[seq - first, *sample] for seq, *sample in rows]


def trace_gate(frames, reference, distance=math.dist, measured=None, required=None, role="owner"):
    """Compare submitted attachment positions at the same input sequence in two processes."""
    offline = {frame[4]: frame[2] for frame in reference}
    phases = {}
    samples = {}
    for _, phase, shown, _, tick, _ in frames:
        if tick not in offline:
            raise CheckFailed(f"role={role} phase={phase} missing offline reference at command {tick}")
        actual = offline[tick]
        error = 100 * distance(shown, actual)
        if not math.isfinite(error):
            raise CheckFailed(f"role={role} phase={phase} non-finite grip at command {tick}")
        phases.setdefault(phase, []).append(error)
        samples.setdefault(phase, []).append((error, tick, shown, actual))
    if required is None:
        required = {"pickup", "walk", "turn", "crouch", "rest", "wall"}
    failures = []
    if set(phases) != required:
        failures.append(f"role={role} incomplete carry trace: missing={sorted(required - phases.keys())} "
                        f"unexpected={sorted(phases.keys() - required)}")
    stats = {phase: percentiles(values, 6) for phase, values in phases.items()}
    if measured is not None:
        measured.update(stats)
    for phase, values in phases.items():
        p95 = sorted(values)[math.ceil(.95 * len(values)) - 1]
        if max(values) <= 5 and p95 <= 2:
            continue
        def describe(sample):
            error, command, point, ref = sample
            return f"cmd={command} actual={point} offline={ref} delta_cm={error:.6f}"
        first = next(s for s in samples[phase] if s[0] > (2 if p95 > 2 else 5))
        worst = max(samples[phase], key=lambda s: s[0])
        failures.append(f"role={role} phase={phase} p95_cm={p95:.6f}/2 max_cm={worst[0]:.6f}/5 "
                        f"first {describe(first)} worst {describe(worst)}")
    if failures:
        raise CheckFailed("\n".join(failures))
    # Inject a displaced display only. A mesh-to-itself metric would also accept this probe.
    point = next(iter(offline.values()))
    probe = [point[0] + 1, *point[1:]]
    if not math.isclose(distance(probe, point), 1.0, abs_tol=1e-6):
        raise CheckFailed(f"role={role} phase=calibration grip metric failed displaced-display calibration")
    return stats


def qualify_carry(frames, reference, measured=None):
    stats = trace_gate(frames, reference, measured=measured)
    frozen = [[stamp, phase, frames[0][2], hand, tick, cm]
              for stamp, phase, _, hand, tick, cm in frames]
    for label, rows, metric in (("frozen", frozen, math.dist),
                                ("self", frames, lambda shown, _: math.dist(shown, shown))):
        try:
            trace_gate(rows, reference, metric)
        except CheckFailed:
            continue
        raise CheckFailed(f"negative control passed: {label}")
    return stats


def joined_samples(server, owner, name):
    clock = server["clock"]
    stamps = [row[0] for row in clock]
    authority_rows = server["grip"] if name == "P1" else []
    def summarize(rows, window=None):
        return grip_summary(rows, owner["phases"], owner["first_sequence"], window, stamps[0])
    local_display = summarize(owner["grip"])
    display = summarize(owner["grip"], authority_rows)
    authority = summarize(authority_rows)
    frames = display["frames"]
    excursion = max((math.dist(row[2], frames[0][2]) for row in frames), default=0)
    ages, ticks = {}, {}
    for entity, samples in owner["observations"].items():
        age, pairs = [], []
        column = 2 if entity.startswith("body/") else 1
        for stamp, observed, latest, _bracketed in samples:
            i = bisect_right(stamps, stamp) - 1
            if i >= 0 and stamp <= stamps[-1]:
                age.append(clock[i][column] - observed)
                pairs.append([clock[i][1], clock[i][column], round(observed, 3), latest])
        if age:
            ages[entity] = percentiles(age)
            ticks[entity] = pairs
    # Match independently sampled poses in the same rendered frame of the shield fixture.
    streams = owner["observations"]
    avatars = [samples for entity, samples in streams.items() if entity.startswith("avatar/")]
    avatar_ticks = {s[0]: s[1] for s in avatars[0] if s[3]} if len(avatars) == 1 else {}
    skew = percentiles(abs(s[1] - avatar_ticks[s[0]]) for s in streams.get("body/level:Crate", [])
                       if s[3] and s[0] in avatar_ticks)
    return {
        "grip_frames": frames,
        "local_grip_frames": local_display["frames"],
        "display_excursion_m": round(excursion, 3),
        "grip_cm": percentiles(row[-1] for row in frames if row[1] not in ("wall", "release")),
        "wall_grip_cm": percentiles(row[-1] for row in frames if row[1] == "wall"),
        "grip_phases_cm": display["phases_cm"],
        "grip_excluded": display["excluded"],
        "server_grip": authority,
        "server_anchor_cm": percentiles(row[-1] for row in authority["frames"]),
        "observed_age_ticks": ages,
        "bracketed_grip_skew_ticks": skew,
        "observed_ticks": ticks,
        "link_ms": [server["link_ms"].get(name), owner["link_ms"].get("server")],
        **contact_membership(server, name),
        "reload": server["reloads"][name],
        "nonempty_correction_us": percentiles(owner["nonempty_us"]),
    }


def collapse_repeats(rows):
    """A render frame without a new physics tick re-records the same command and pose."""
    out = []
    for row in rows:
        if out and out[-1][0] == row[0] and out[-1][1:] == row[1:]:
            continue
        out.append(row)
    return out


def check_flick(run):
    owner = run["clients"][0]
    reference = run["offline_grip"]
    traces = {"solo": reference["trace"], "server": owner["authority_flick"],
              "owner": collapse_repeats(owner["display_flick"])}
    phases = {row[1] for row in reference["frames"]}
    releases = {role: [b[0] for a, b in zip(rows, rows[1:]) if a[1] and not b[1]]
                for role, rows in traces.items()}
    solo_drops = releases["solo"]
    geometry = []
    timing = []
    physical_drop = run.get("barrel") == "barrel2"
    if bool(solo_drops) != physical_drop or len(solo_drops) > 1:
        geometry.append(f"role=solo phase=release unexpected releases: {solo_drops}")
    expected_phases = {"pickup", "walk", "turn", "walking_turn", "rest"}
    if not physical_drop:
        expected_phases.add("pitch")
    if phases != expected_phases:
        geometry.append(f"role=solo phase=coverage expected={expected_phases} actual={phases}")
    solo = {row[0]: row for row in traces["solo"]}
    # Integrate signed increments: a 360° turn has the same start and end heading.
    turns = reference["turns"]
    if {turn[2] for turn in turns} != {-360, -180, -90, 90, 180, 360}:
        geometry.append(f"role=solo phase=turn missing angles: {turns}")
    for start, count, degrees in turns:
        if any(t not in solo for t in range(start - 1, start + count)):
            geometry.append(f"role=solo phase=turn missing commands near {start}")
            continue
        swept = sum(math.remainder(solo[t][5] - solo[t - 1][5], math.tau)
                    for t in range(start, start + count))
        if abs(math.degrees(swept) - degrees) > .01:
            geometry.append(f"role=solo phase=turn command {start}: expected {degrees}°, saw {math.degrees(swept)}°")
    metrics = owner["flick_metrics"] = {}
    for role, rows in traces.items():
        label = "authority" if role == "server" else role
        held = [row for row in rows if row[1]]
        drops = releases[role]
        if (not held or held[0][0] >= 60 or len(drops) != len(solo_drops)
                or (not physical_drop and held[-1][0] < 400)):
            geometry.append(f"role={label} phase=grant held range {[row[0] for row in held[:1] + held[-1:]]}, drops {drops}")
        if physical_drop and role == "server" and drops and solo_drops and abs(drops[0] - solo_drops[0]) > 1:
            geometry.append(f"role=authority phase=release released at {drops}, solo {solo_drops}")
        if physical_drop and role == "owner" and drops and releases["server"] and drops[0] < releases["server"][0]:
            geometry.append(f"role=owner phase=release released at {drops} before the authority")
        if held and [row[0] for row in held] != list(range(held[0][0], held[-1][0] + 1)):
            geometry.append(f"role={label} phase=grant discontinuous command history during flick")
        if role == "server" and held and held[0][0] != 25:
            geometry.append(f"role=authority phase=pickup late barrel pickup: {held[0][0]}")
        for tick, _, _, _, _, yaw, pitch, correction in held:
            if tick not in solo:
                geometry.append(f"role={label} phase=grant missing solo command {tick}")
                break
            ref = solo[tick]
            if abs(math.remainder(yaw - ref[5], math.tau)) > 1e-5 or abs(pitch - ref[6]) > 1e-5:
                geometry.append(f"role={label} phase=aim command={tick} actual={[yaw, pitch]} offline={ref[5:7]}")
        steps = [(100 * math.dist(a[2], b[2]), b[0], a[2], b[2])
                 for a, b in zip(rows, rows[1:]) if b[0] >= 0]
        if not steps:
            geometry.append(f"role={label} phase=display no flick steps")
            continue
        worst = max(steps, key=lambda step: step[0])
        metrics[role] = {"max_step_cm": worst[0], "drops": drops}
        if worst[0] > FLICK_MAX_STEP_CM:
            first = next(step for step in steps if step[0] > FLICK_MAX_STEP_CM)
            geometry.append(f"role={label} phase=display flick step limit={FLICK_MAX_STEP_CM} cm "
                            f"first cmd={first[1]} from={first[2]} to={first[3]} "
                            f"worst cmd={worst[1]} from={worst[2]} to={worst[3]} delta_cm={worst[0]:.6f}")
    for role, frames in (("authority", owner["server_grip"]["frames"]),
                         ("owner", owner["local_grip_frames"])):
        if physical_drop and solo_drops and role == "owner":
            frames = [f for f in frames if f[4] < solo_drops[0]]
        stats = metrics[role + "_error_cm"] = {}
        if role == "owner":
            owner["offline_error_cm"] = stats
        try:
            trace_gate(frames, reference["frames"], required=expected_phases, measured=stats, role=role)
        except CheckFailed as exc:
            geometry.append(str(exc))
    for field in ("nonempty_correction_us", "forced_us"):
        cpu = owner[field]
        if run["rtt_ms"] == 150 and (not cpu["n"] or cpu["p95"] > 10000):
            timing.append(f"role=owner phase=correction {field}: {cpu}")
    for kind, errors, values in (("geometry", geometry, metrics), ("timing", timing, {
            k: owner[k] for k in ("nonempty_correction_us", "forced_us")})):
        run[kind + "_violations"] = errors
        print(f"FLICK {kind} {'FAIL' if errors else 'PASS'} {run['scene']} {values}", flush=True)
        for error in errors:
            print(error, flush=True)
    if run.get("geometry_only") and timing:
        # Shared CI runners have no stable CPU budget; timing gates belong to host NS9 cells.
        print("FLICK timing not gated (geometry-only scenario)", flush=True)
        timing = []
    if geometry or timing:
        raise CheckFailed("\n".join(geometry + timing))


def check_pickup(run):
    owner = run["clients"][0]
    solo = run["offline_grip"]["trace"]
    start = next((row[0] for row in solo if row[1]), None)
    if start != 25:
        raise CheckFailed(f"solo missed pickup command 25: {start}")
    expected = list(range(start - 1, start + 60))
    frames = []
    for rows, repeats in ((solo, 3), (owner["display_flick"], 3), (owner["authority_flick"], 1)):
        window = [row for row in rows if expected[0] <= row[0] <= expected[-1]]
        if [row[0] for row in window] != [tick for tick in expected for _ in range(repeats)]:
            raise CheckFailed("incomplete pickup frame sequence")
        frames.append(window)
    offline, display, authority = frames
    # Compare every presented frame, including the first provisional grip.
    yaw, pitch = offline[3][5:7]
    direction = (-math.sin(yaw) * math.cos(pitch), math.sin(pitch),
                 -math.cos(yaw) * math.cos(pitch))
    def backward(rows):
        return 100 * max(0, *(-dot(sub(b[2], a[2]), direction)
                              for a, b in zip(rows[2:], rows[3:])))
    applied = {row[0]: row for row in authority}
    for ref, shown in zip(offline, display):
        for other in (applied[ref[0]], shown):
            if any(abs(math.remainder(ref[k] - other[k], math.tau)) > 1e-5 for k in (5, 6)):
                raise CheckFailed(f"pickup used different aim at {ref[0]}")
    # The local grip includes the provisional token. Require an actual grant as well.
    if not any(row[-1] > 0 for row in display):
        raise CheckFailed("floor pickup was never granted")
    errors = [100 * math.dist(ref[2], row[2]) for ref, row in zip(offline, display) if ref[1]]
    server_errors = [100 * math.dist(ref[2], applied[ref[0]][2]) for ref in offline if ref[1]]
    posts = [100 * math.dist(post, sealed) for tick, post, sealed in owner["pickup_posts"]
             if start <= tick < start + 60]
    drops = [[b[0] for a, b in zip(rows, rows[1:]) if a[1] and not b[1]]
             for rows in frames]
    metrics = dict(solo_back_cm=backward(offline), owner_back_cm=backward(display),
                   grip_cm=percentiles(errors, 5), server_cm=percentiles(server_errors, 5),
                   ack_body_cm=percentiles(posts, 5), drops=drops)
    print("PICKUP", run["route"], run["topology"], run["rtt_ms"], metrics, flush=True)
    acquired = all(next((row[0] for row in rows if row[1]), None) == start for rows in frames)
    if (not acquired or drops[0] != drops[1] or drops[0] != drops[2]
            or metrics["owner_back_cm"] > metrics["solo_back_cm"] + 2
            or any(metrics[k]["p95"] > 2 or metrics[k]["max"] > 5 for k in ("grip_cm", "server_cm"))
            or not posts or max(posts) > 1):
        raise CheckFailed("floor pickup diverged from solo or its authoritative command")


def check_gui_flick(run):
    owner = run["clients"][0]
    solo = run["offline_grip"]["trace"]
    traces = {"solo": solo, "server": owner["authority_flick"], "owner": owner["display_flick"]}
    drops = {}
    for role, rows in traces.items():
        drops[role] = [b[0] for a, b in zip(rows, rows[1:]) if a[1] and not b[1]]
    display = traces["owner"]
    acks = [b[0] for a, b in zip(display, display[1:]) if a[-1] and not b[-1]]
    if any(len(ends) != 1 for ends in (*drops.values(), acks)):
        raise CheckFailed(f"missing or repeated GUI flick release: {drops}, ack {acks}")

    start = next(row[0] for row in solo if row[1])
    end = max(acks[0], drops["solo"][0])
    rendered = [[row for row in rows if start - 1 <= row[0] <= end] for rows in (solo, display)]
    expected = [tick for tick in range(start - 1, end + 1) for _ in range(3)]
    for frames in rendered:
        if [row[0] for row in frames] != expected:
            raise CheckFailed("incomplete 180 Hz GUI flick frame sequence")

    applied = [row for row in traces["server"] if start <= row[0] <= drops["solo"][0]]
    if [row[0] for row in applied] != list(range(start, drops["solo"][0] + 1)):
        raise CheckFailed("incomplete GUI flick authority commands")
    offline = {row[0]: row for row in solo}
    if any(abs(math.remainder(row[k] - offline[row[0]][k], math.tau)) > 1e-5
           for row in applied for k in (5, 6)):
        raise CheckFailed("GUI flick authority used a different aim from solo")

    # Compare every rendered increment, including tentative pickup and in-flight release.
    # Measure accumulated lost progress in the direction the solo barrel actually moved.
    steps = [0.0, 0.0]
    excursion = worst = 0.0
    direction = (0, 0, 0)
    for i in range(1, len(expected)):
        moves = [sub(rows[i][2], rows[i - 1][2]) for rows in rendered]
        for j, move in enumerate(moves):
            steps[j] = max(steps[j], math.hypot(*move))
        if any(abs(math.remainder(rendered[0][i][k] - rendered[1][i][k], math.tau)) > 1e-5
               for k in (5, 6)):
            raise CheckFailed(f"GUI flick used different look at command {expected[i]}")
        if math.hypot(*moves[0]) > 1e-8:
            direction = norm(moves[0])
        excursion = min(0.0, excursion + dot(sub(moves[1], moves[0]), direction))
        worst = min(worst, excursion)
    metrics = dict(drops=drops, ack=acks[0], solo_step_cm=100 * steps[0],
                   owner_step_cm=100 * steps[1], backward_cm=-100 * worst)
    print("GUI FLICK", run["topology"], run["rtt_ms"], metrics, flush=True)
    owner["flick_metrics"] = metrics
    if drops["server"] != drops["solo"] or drops["owner"] != drops["solo"]:
        raise CheckFailed("GUI flick broke on a different command from solo")
    if steps[1] > steps[0] + .02 or worst < -.02:
        raise CheckFailed("GUI flick display differs from solo")
    reference = run["offline_grip"]["frames"]
    for role, frames in (("authority", owner["server_grip"]["frames"]),
                         ("owner", owner["local_grip_frames"])):
        metrics[role + "_error_cm"] = trace_gate(frames, reference,
                                                 required={f[1] for f in reference})


def release_speed_ratios(display, server, solo, commit, local):
    # Each trace supplies one rendered position per 60 Hz command. Sum travelled
    # distances over the same six intervals, including changes of direction at impact.
    def distances(rows, field=2):
        return {b[0]: math.dist(a[field], b[field]) for a, b in zip(rows, rows[1:])}

    def minimum(shown, physical, release_cmd):
        ratios = []
        for cmd in range(release_cmd + 1, max(physical) + 1):
            if physical[cmd] * 60 < 2:
                break
            if cmd not in shown:
                raise CheckFailed(f"missing release speed sample at command {cmd}")
            if cmd - release_cmd >= 6:
                window = range(cmd - 5, cmd + 1)
                ratios.append(sum(shown[t] for t in window) / sum(physical[t] for t in window))
        return min(ratios, default=None)

    # After impact even a small launch-height difference changes a tumbling body's
    # path. Compare each renderer with the physics that actually drove its throw.
    owner = minimum(distances(display), distances(server), server[commit][0])
    reference = minimum(distances(solo, 5), distances(solo), solo[local][0])
    return owner, reference


def check_release(run):
    owner = run["clients"][0]
    display, server = collapse_repeats(owner["release"]), owner["server_release"]
    solo = run["offline_grip"]["release"]

    def released(rows):
        ends = [i for i in range(1, len(rows)) if rows[i - 1][1] and not rows[i][1]]
        if len(ends) != 1 or ends[0] + 36 >= len(rows):
            raise CheckFailed(f"missing release or incomplete 600 ms window: {ends}")
        return ends[0]

    ack, commit, local = released(display), released(server), released(solo)
    # The authority row is keyed by the owner's consumed input, independent of packet arrival.
    authority = {row[0]: row[2] for row in server}
    direction = norm(display[ack + 1][3])
    start = next((i for i, row in enumerate(display) if row[0] == server[commit][0]), -1)
    if start < 1:
        raise CheckFailed("missing display at the authority release command")
    for rows, index in ((display, start), (server, commit), (solo, local)):
        if any(b[0] != a[0] + 1 for a, b in zip(rows[index-1:-1], rows[index:])):
            raise CheckFailed("non-consecutive commands during release measurement")

    def window(rows, index):
        return zip(rows[index-1:index+36], rows[index:index+37])
    back = 0.0
    for event in (start, ack):
        look = norm(display[event + 1][3])
        excursion = 0.0
        for a, b in window(display, event):
            excursion = next_excursion(excursion, dot(sub(b[2], a[2]), look))
            back = max(back, -excursion)
    step = max(math.dist(a[2], b[2]) for a, b in zip(display[start-1:], display[start:]))
    leads = [(row[0], dot(sub(row[2], authority[row[0]]), direction))
             for row in display[start:] if row[0] in authority]
    ahead_tick, ahead = max(leads, key=lambda pair: pair[1])
    transient = max(value for seq, value in leads if seq <= display[ack + 36][0])
    solo_step = max(math.dist(a[2], b[2]) for a, b in zip(solo[local-1:], solo[local:]))
    rest = next((row[0] for row in server[commit:] if row[4]), None)
    rejoined = None
    if rest is not None:
        rejoined = next((row[0] - rest for row in display if row[0] >= rest and row[5]), None)
        if rejoined is None or rejoined > 60:
            raise CheckFailed(f"release did not return to the timeline within 1 s of rest at {rest}")
    speed = max(math.dist(a[2], b[2]) * 60 for a, b in window(server, commit))
    ratio, solo_ratio = release_speed_ratios(display, server, solo, commit, local)
    metrics = dict(min_speed_ratio=ratio, solo_min_speed_ratio=solo_ratio,
                   back_cm=back * 100, ahead_cm=max(0, ahead) * 100, step_cm=step * 100,
                   ahead_at_tick=ahead_tick - server[commit][0], transient_ahead_cm=max(0, transient) * 100,
                   offline_step_cm=solo_step * 100, server_speed_m_s=speed,
                   timeline_after_rest_ticks=rejoined)
    print("RELEASE", run["route"], run["topology"], run["rtt_ms"], json.dumps(metrics), flush=True)
    owner["release_metrics"] = metrics
    # The 5 cm limit covers the 600 ms handover. Record the full-path maximum separately,
    # since a rebound on the delayed room timeline can appear ahead along the launch direction.
    if (back > .01 or transient > .05 or step > solo_step + .02
            or (run["route"].startswith("throw_") and (speed < 12 or None in (ratio, solo_ratio)))
            or (run["route"] in RELEASE_ROUTES[1:]
                and any(value < .85 for value in (ratio, solo_ratio) if value is not None))):
        raise ReleaseFailed(f"release presentation: {metrics}")


def check_rc_route(run):
    """Baseline, expected to change in NS3 (sofa), NS5 (grip) and NS8 (hitscan)."""
    owner = run["clients"][0]
    route = run["route"]
    if route in RELEASE_ROUTES and run["kernel_requested"] and run["prediction_requested"]:
        check_release(run)
    if route in PICKUP_ROUTES:
        check_pickup(run)
    if route == GUI_FLICK and run["kernel_requested"] and run["prediction_requested"]:
        check_gui_flick(run)
    if route == FLICK and run["kernel_requested"] and run["prediction_requested"]:
        check_flick(run)
    if route in ("carry", "shield"):
        expected = {"pickup", "walk", "turn", "rest"}
        if route == "carry":
            expected.update(("wall", "crouch"))
        for phases in (run["offline_grip"]["phases_cm"], owner["server_grip"]["phases_cm"],
                       owner["grip_phases_cm"]):
            if not expected.issubset(phases):
                raise CheckFailed(f"{route}: missing held phases {expected - phases.keys()}")
    if route == "carry":
        if (owner["grip_cm"]["n"] < 30
                or owner["display_excursion_m"] < 2 or not owner["server_anchor_cm"]["n"]
                or not run["wall_ticks"] or run["throws"] != 1):
            raise CheckFailed(f"NS5 carry baseline: {owner['grip_cm']}, "
                              f"wall ticks {run['wall_ticks']}, throws {run['throws']}")
    if route == "carry" and run["prediction_requested"] and run["kernel_requested"]:
        frames = owner["local_grip_frames"]
        stats = qualify_carry(frames, run["offline_grip"]["frames"], owner.setdefault("offline_error_cm", {}))
        penetration = max((max(0, -6.925 - (row[2][2] - .5)) for row in frames), default=0)
        owner["penetration_m"] = penetration
        if penetration > .005:
            raise CheckFailed(f"wall penetration {penetration} m")
        stamps = owner["withheld_ticks"]
        if len(stamps) < 5 or len(set(stamps)) != 1:
            raise CheckFailed(f"body stream moved during withheld turn: {stamps}")
        # The first yaw change is command 73. The spring must bend towards -Z by the next frame.
        start = next(i for i, row in enumerate(frames) if row[4] >= 73)
        turn = frames[start:start + 3]
        next_frame = next((row for row in turn[1:] if row[4] > turn[0][4]), None)
        owner["turn_responded_next_frame"] = bool(next_frame and next_frame[2][2] < turn[0][2][2])
        if not owner["turn_responded_next_frame"]:
            raise CheckFailed(f"first turn did not respond by the next frame: {turn}")
        print(f"NS5 carry RTT {run['rtt_ms']} offline cm {stats} penetration {penetration:.6f} m; "
              "frozen/self controls rejected", flush=True)
    if route == "fire" and (len(run["shots"]) < 3 or any(owner["suspensions"].values())):
        raise CheckFailed(f"fire route: {len(run['shots'])} shots, {owner['suspensions']}")
    if route == "shield":
        hits = [shot["hit"] for shot in run["shots"]]
        reloads = run["clients"][1]["reload"]
        views = run["clients"][1]["view_shots"]
        skew = run["clients"][1]["bracketed_grip_skew_ticks"]
        if skew["n"] < 100 or skew["max"] > 0.001:
            raise CheckFailed(f"holder/crate render tick disagreement: {skew}")
        expected_hits = ([s["reference"] for s in run["rewound_shots"]] if run["rewind_enabled"]
                         else ["holder", "miss", "crate", "holder"])
        if ([s["sequence"] for s in views] != [s["sequence"] for s in run["shots"]]
                or [s["blocker"] for s in views] != ["holder", "holder", "crate", "crate"]
                or hits != expected_hits or not owner["grip_cm"]["n"]):
            raise CheckFailed(
                f"NS8 shield: {hits}, expected {expected_hits}, views {views}, shots {run['rewound_shots']}"
            )
        if reloads != {"confirmed": 1, "rejected": 1}:
            raise CheckFailed(f"NS6 reload baseline: {reloads}")
    contacts = (run["host_contacts"] if run["topology"] == "listen-host" else owner)["contact_ticks"]
    if route == "plate_jump" and (run["driver"]["rise"] < 0.5
                                  or not any(p.startswith("Cogito_Pressureplate/") for p in contacts["touched"])):
        raise CheckFailed(f"NS3 plate jump: {run['driver']}")
    if route == "plate_walk" and (not run["driver"]["pressed"] or run["driver"]["travel_z"] < 1.6
                                  or "Cogito_Pressureplate/Plate" not in contacts["stood"]):
        raise CheckFailed(f"NS3 plate walk: {run['driver']}")
    if route == "barrel_graze" and (run["driver"]["travel_z"] < 2 or "barrel2" not in contacts["pushed"]):
        raise CheckFailed(f"NS4 barrel graze: {run['driver']}")
    if route in (*NS0_ROUTES, *PROP_ROUTES):
        for client in run["clients"]:
            if any(client["suspensions"].values()):
                raise CheckFailed(f"{route}: {client['client']} suspended {client['suspensions']}")
    if route in ("barrel_graze", "barrel_sprint"):
        if max(run["driver"]["prop_rise"], run["driver"]["rise"]) > 0.02 or run["throws"]:
            raise CheckFailed(f"brush launched actor or barrel: {run['driver']}")
    if route == "barrel_push" and run["driver"]["prop_travel"] < 0.001:
        raise CheckFailed(f"sustained push did not move barrel: {run['driver']}")
    sofa = "ENTRANCE_AREA/loungeDesignSofa2"
    if route == "sofa" and (run["driver"]["travel_z"] < 3.5
                            or sofa not in owner["contact_ticks"]["stood"]):
        raise CheckFailed(f"NS3 sofa crossing: {run['driver']}, {owner['contact_ticks']}")
    if route == "sofa" and owner["predicted_ticks"]:
        if owner["suspensions"] or (owner["correction_cm"]["p95"] or 0) > 2:
            raise CheckFailed(f"NS3 sofa: {owner['suspensions']}, {owner['correction_cm']}")


def rewind_summary(shots):
    ages = {str(edge): 0 for edge in (50, 100, 150, 200)}
    reasons = {}
    for shot in shots:
        age = shot["age_ms"]
        if not 0 <= age <= 200.000001:
            raise CheckFailed(f"rewind age outside 200 ms window: {shot}")
        bucket = next(edge for edge in ages if age <= int(edge) + 1e-6)
        ages[bucket] += 1
        reason = shot["reason"]
        reasons[reason] = reasons.get(reason, 0) + 1
    return {"age_ms_upper_bound": ages, "clamp_reasons": reasons,
            "cpu_us": percentiles([shot["cpu_us"] for shot in shots])}


def report_measurements(reports, passed=True):
    stamp = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime())
    directory = ROOT / "reports"
    directory.mkdir(exist_ok=True)
    first = reports[0]
    with tempfile.NamedTemporaryFile(mode="w", suffix=".json", prefix=f"measure-{stamp}-",
                                     dir=directory, delete=False) as output:
        json.dump(reports, output, indent=2)
        output.write("\n")
        root = Path(output.name)
    def stats(data, keys=("p50", "p95", "p99", "max")):
        return "/".join(str(data[k]) if data[k] is not None else "—" for k in keys)
    rows = [f"{first['cpu']}, {first['physical_cores'] or 'unknown'} cores / {first['logical_cpus']} logical CPUs, Godot {first['godot']}, "
            f"{first['transport']}, {first['route']} route, {first['players']} players, {first['rtt_ms']} ms RTT.",
            "", "| Scene | Entities | Server tick µs p50/p95/p99/max | Engine peak µs | Worst interval µs | Egress B/s |",
            "|---|---:|---|---:|---:|---:|"]
    for run in reports:
        rows.append(f"| {run['scene']} | {run['entities']} | {stats(run['server_tick_us'])} | "
                    f"{run['engine_peak_us']} | {run['worst_frame_interval_us']} | {run['server_egress_Bps']} |")
    rows += ["", "| Scene | Client | Replay µs/correction p50/p95/p99/max | Replay µs/tick "
             "p50/p95/p99/max | Replay µs/command p50/p95/p99/max | Depth p50/p95/max | Correction cm p50/p95/p99/max | Replays/min (%) | Hard resets / resumes | "
             "Suspensions | Up/down B/s | Checkpoint B | Lift m | Camera cm/frame max |",
             "|---|---|---|---|---|---|---|---:|---:|---|---|---|---:|---:|"]
    for run in reports:
        for c in run["clients"]:
            rows.append(f"| {run['scene']} | {c['client']} | {stats(c['replay_per_correction_us'])} | "
                        f"{stats(c['replay_per_tick_us'])} | {stats(c['replay_per_command_us'])} | {stats(c['depth'], ('p50','p95','max'))} | "
                        f"{stats(c['correction_cm'])} | {c['replays_per_min']} ({c['replay_pct']}) | "
                        f"{c['hard_resets']}/{c['resumes']} | "
                        f"{json.dumps(c['suspensions'])} | {c['up_Bps']}/{c['down_Bps']} | "
                        f"{c['checkpoint_B']} | {c['lift_m']} | {c['camera_max_cm']:.3f} |")
    rows += ["", "| Scene | Client | Matched acks | Error cm p50/p95/p99/max | Horizontal m | First restore causes (count) |",
             "|---|---|---:|---|---:|---|"]
    for run in reports:
        for client in run["clients"]:
            ack = client["matched_ack_cm"]
            causes = {k: v["n"] for k, v in client["restore_causes"].items()}
            rows.append(f"| {run['scene']} | {client['client']} | {ack['n']} | {stats(ack)} | "
                        f"{client['horizontal_m']} | {json.dumps(causes)} |")
    rows += ["", "| Scene | Owner | Grip cm open p50/p95/max | Grip cm wall p95 | "
             "Server anchor cm p95 | Nonempty correction µs p50/p95/p99/max | Reload confirmed/rejected |",
             "|---|---|---|---:|---:|---|---|"]
    for run in reports:
        for c in run["clients"]:
            rows.append(f"| {run['scene']} | {c['client']} | {stats(c['grip_cm'], ('p50','p95','max'))} | "
                        f"{stats(c['wall_grip_cm'], ('p95',))} | {stats(c['server_anchor_cm'], ('p95',))} | "
                        f"{stats(c['nonempty_correction_us'])} | {c['reload']['confirmed']}/{c['reload']['rejected']} |")
    for run in reports:
        if not run.get("offline_grip"):
            continue
        client = run["clients"][0]
        rows += ["", "| Held phase | Offline cm p50/p95/max | Server cm p50/p95/max | Display cm p50/p95/max |",
                 "|---|---|---|---|"]
        groups = (run["offline_grip"]["phases_cm"], client["server_grip"]["phases_cm"],
                  client["grip_phases_cm"])
        for phase in dict.fromkeys(phase for group in groups for phase in group):
            values = [stats(group[phase], ("p50", "p95", "max")) if phase in group else "—"
                      for group in groups]
            rows.append("| " + " | ".join([phase, *values]) + " |")
    for run in reports:
        rows.append(f"Rewind {run['scene']} at {run['rtt_ms']} ms: {json.dumps(run['rewind'])}")
    root.with_suffix(".md").write_text("\n".join(rows) + "\n")
    print(*rows, sep="\n")
    print("PASS measurement:" if passed else "FAILED measurement:", root.with_suffix(".json").relative_to(ROOT))
    return root


def enet_segments(data, reliable_history=None):
    """Count data segments in an uncompressed ENet datagram, excluding protocol headers."""
    command_sizes = (0, 8, 48, 44, 8, 4, 6, 8, 24, 8, 12, 16, 24)
    payload_offsets = {6: 4, 7: 6, 8: 6, 9: 6, 12: 6}
    header = int.from_bytes(data[:2], "big")
    if header & 0x4000:
        raise ValueError("cannot meter a compressed ENet packet")
    pos = 4 if header & 0x8000 else 2
    total = fragments = retransmitted = 0
    while pos < len(data):
        command = data[pos] & 15
        if not 0 < command < len(command_sizes):
            raise ValueError(f"unknown ENet command {command}")
        length = 0
        if command in payload_offsets:
            offset = pos + payload_offsets[command]
            length = int.from_bytes(data[offset:offset + 2], "big")
        if reliable_history is not None and command in (6, 8):
            # Reliable sequence numbers are per channel. ENet assigns each fragment its own number.
            key = data[pos+1:pos+4]
            if key in reliable_history:
                retransmitted += length
                reliable_history.move_to_end(key)
            reliable_history[key] = True
            if len(reliable_history) > 32768:
                reliable_history.popitem(last=False)
        fragments += command in (8, 12)
        total += length
        pos += command_sizes[command] + length
    if pos != len(data):
        raise ValueError("incomplete ENet datagram")
    return total, fragments, retransmitted


def enet_payload(data):
    return enet_segments(data)[0]


class DelayRelay:
    """One loopback owner. Delay real ENet datagrams without changing their contents."""

    def __init__(self, server_port):
        self.server = ("127.0.0.1", server_port)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.port = self.sock.getsockname()[1]
        self.running = threading.Event()
        self.running.set()
        self.pending = []
        self.serial = 0
        self.owner = None
        self.meter_until = 0
        self.meter_error = None
        self.admitting = True
        self.entry_payload = [0, 0]
        self.retransmitted = [0, 0]
        self.reliable_history = [OrderedDict(), OrderedDict()]
        self.withhold_downstream = None
        self.payload = [0, 0]
        self.fragments = [0, 0]
        self.datagram_bytes = [0, 0]
        self.profile(0)
        self.thread = threading.Thread(target=self.forward, daemon=True)
        self.thread.start()

    def profile(self, rtt, carry=False):
        # Queue entries retain their old statistics across a profile boundary.
        self.link = (rtt / 2000, 0.010 if carry or rtt >= 100 else 0.0,
                     [random.Random(140), random.Random(141)], [[0.0, 0], [0.0, 0]])

    def meter(self, seconds):
        self.admitting = False
        if seconds > 0:
            self.link = (*self.link[:3], [[0.0, 0], [0.0, 0]])
        self.meter_until = time.monotonic() + seconds

    def _deliver(self, now):
        while self.pending and self.pending[0][0] <= now:
            _, _, dest, data, started, stats = heapq.heappop(self.pending)
            if dest == self.owner and self.withhold_downstream and self.withhold_downstream.exists():
                continue
            self.sock.sendto(data, dest)
            stats[0] += (now - started) * 1000
            stats[1] += 1

    def _receive(self, now):
        data, source = self.sock.recvfrom(65535)
        if source != self.server:
            self.owner = source
        down = int(source == self.server)
        admitting = self.admitting
        if admitting or time.monotonic() < self.meter_until:
            try:
                payload, fragments, retransmitted = enet_segments(data, self.reliable_history[down])
                if admitting:
                    self.entry_payload[down] += payload
                else:
                    self.payload[down] += payload
                    self.fragments[down] += fragments
                    self.retransmitted[down] += retransmitted
                    self.datagram_bytes[down] += len(data)
            except ValueError as error:
                self.meter_error = str(error)
        dest = self.owner if down else self.server
        if dest:
            delay, jitter, rng, stats = self.link
            due = now + delay + rng[down].uniform(-jitter, jitter)
            self.serial += 1
            heapq.heappush(self.pending, (due, self.serial, dest, data, now, stats[down]))

    def forward(self):
        while self.running.is_set():
            now = time.monotonic()
            self._deliver(now)
            timeout = min(0.02, max(0, self.pending[0][0] - now)) if self.pending else 0.02
            if select.select([self.sock], [], [], timeout)[0]:
                self._receive(time.monotonic())

    def begin_frames(self):
        # Transfer the live socket and pending datagrams to the carry frame coordinator.
        self.running.clear()
        self.thread.join()

    def frame(self, now):
        while select.select([self.sock], [], [], 0)[0]:
            self._receive(now)
        self._deliver(now)

    def close(self):
        self.running.clear()
        self.thread.join()
        self.sock.close()


class Role:
    def __init__(self, directory, args, events, expected_failure, bus):
        self.directory = directory
        self.home = directory / "data"
        self.cli_server = "--server" in args
        self.stop_file = directory / "stop"
        self.events = deque()
        self.samples = deque(maxlen=600)
        self.generation = 0
        self.order = 0
        self.tail = deque(maxlen=25)
        self.expected_failure = expected_failure
        self.expected_exit = 0
        self.stopping = False
        self.exited = False
        self.killed = False
        self.bind_failed = False
        self.home.mkdir(parents=True, exist_ok=True)
        cmd = [
            *shlex.split(os.getenv("NICE", "nice -n 19")),
            os.getenv("GODOT_BIN", "godot"), "--headless", "--path", str(ROOT),
            "--max-fps", "60", *args,
        ]
        # A six-frame release window spans six commands. An FPS ceiling can still
        # render a physics tick twice while the file barrier waits for the other peer.
        if "--carry-clock" in args and any(route in args for route in RELEASE_ROUTES[1:]):
            cmd[cmd.index("--max-fps"):cmd.index("--max-fps") + 2] = ["--fixed-fps", "60"]
        if any(route in args for route in RENDER_ROUTES):
            cmd[cmd.index("--max-fps"):cmd.index("--max-fps") + 2] = ["--fixed-fps", "180"]
        if "--travel" in args and "ns9-soak" not in args and args[args.index("--role") + 1] in ("authority", "host"):
            if hasattr(os, "sched_getaffinity") and shutil.which("taskset"):
                cpu = min(os.sched_getaffinity(0))
                cmd = ["taskset", "-c", str(cpu), *cmd]
                print(f"Travel authority pinned to CPU {cpu}")
        extra_env = {}
        if bus:
            extra_env = {"COGITO_FILE_BUS": str(bus),
                         "COGITO_FILE_ID": str(2 + int(directory.name.split("-", 1)[0]))}
        self.process = subprocess.Popen(
            cmd, cwd=ROOT, env={**os.environ, **extra_env, "XDG_DATA_HOME": str(self.home),
                               "COGITO_TEST_CONTROL": str(directory)},
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
            errors="replace", start_new_session=True,
        )

        def read_output():
            with self.process.stdout as stream:
                for line in stream:
                    events.put((self, line.rstrip("\n")))
            events.put((self, None))

        self.reader = threading.Thread(target=read_output, daemon=True)
        self.reader.start()

    def kill(self):
        if self.killed:
            return
        self.killed = True
        self.stopping = True
        try:
            os.killpg(self.process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        self.process.wait()
        self.reader.join()


class Scenario:
    def __init__(self, directory, file_transport=False, *, role_offset=0):
        self.file_transport = file_transport
        self.bus = None
        self.directory = directory
        self.roles = []
        self.measurement_path = None
        self.geometry_only = False
        self.role_offset = role_offset
        self.output = queue.Queue()
        self.timeout_seconds = SCENARIO_SECONDS
        self.deadline = time.monotonic() + self.timeout_seconds
        self.port = None
        self.server = None

    @property
    def role_count(self):
        return self.role_offset + len(self.roles)

    def launch(self, label, args, copy_from=None, expected_failure=None):
        directory = self.directory / f"{self.role_count}-{label}"
        if copy_from:
            identities = list(copy_from.home.rglob("net/identity.cfg"))
            if len(identities) != 1:
                raise CheckFailed(f"{copy_from.directory.name}: expected one client identity file")
            source = identities[0]
            target = directory / "data" / source.relative_to(copy_from.home)
            target.parent.mkdir(parents=True)
            shutil.copyfile(source, target)
        role = Role(directory, args, self.output, expected_failure, self.bus)
        self.roles.append(role)
        return role

    def fixture(self, label, role, copy_from=None, expected_failure=None, extra=(), world="world"):
        directory = self.directory / f"{self.role_count}-{label}"
        args = [
            FIXTURE, "--", "--role", role, "--port", str(self.port), "--name", label,
            "--stop", str(directory / "stop"), "--save-dir", str(self.directory / world),
            *extra,
        ]
        return self.launch(label, args, copy_from, expected_failure)

    def next_line(self):
        remaining = self.deadline - time.monotonic()
        if remaining <= 0:
            raise CheckFailed(f"{self.timeout_seconds} s scenario deadline exceeded")
        try:
            role, line = self.output.get(timeout=remaining)
        except queue.Empty:
            raise CheckFailed(f"{self.timeout_seconds} s scenario deadline exceeded") from None
        if line is None:
            role.exited = True
            try:
                rc = role.process.wait(timeout=max(0, self.deadline - time.monotonic()))
            except subprocess.TimeoutExpired:
                raise CheckFailed(f"{self.timeout_seconds} s scenario deadline exceeded during exit") from None
            if role.bind_failed and role is self.server:
                raise BindFailed(f"could not bind UDP {self.port}")
            if not role.stopping or (rc != role.expected_exit and not role.killed):
                raise CheckFailed(f"{role.directory.name} exited ({rc})")
            return
        role.tail.append(line[:240] + " …" if line.startswith("NET MEASURE RESULT ") else line)
        if "SCRIPT ERROR" in line or "Parse Error" in line or '"!is_inside_tree()"' in line:
            detail = [line]
            for _ in range(10):
                try:
                    owner, entry = self.output.get(timeout=0.1)
                except queue.Empty:
                    break
                if owner is role and entry and entry.startswith(" "):
                    detail.append(entry)
            raise CheckFailed("\n".join(detail))
        if "Cannot bind 127.0.0.1:" in line and role is self.server:
            role.bind_failed = True
        if line.startswith("NET FAILED "):
            reason = json.loads(line.removeprefix("NET FAILED "))
            if reason != role.expected_failure and not role.bind_failed:
                raise CheckFailed(f"{role.directory.name}: {reason}")
        if line.startswith("NET POS "):
            role.samples.append(json.loads(line.removeprefix("NET POS ")))
            return
        if line.startswith("NET ") or "CogitoNet rejected peer " in line:
            role.events.append(line)

    def wait_line(self, role, predicate):
        while True:
            for line in role.events:
                if predicate(line):
                    role.events.remove(line)
                    return line
            self.next_line()

    def start(self, dedicated, restart=False, friendly_fire=True, world="default", host_identity=None, autosave=60):
        if restart:
            self.deadline = time.monotonic() + self.timeout_seconds
        for attempt in range(3):
            if not restart:
                self.port = 17777 if self.file_transport else available_port()
            if self.file_transport:
                self.bus = self.directory / f"bus-{self.role_count:04d}"
                self.bus.mkdir()
            if dedicated and self.file_transport:
                self.server = self.fixture("dedicated", "authority", extra=(
                    "--world", world, "--autosave-seconds", str(autosave),
                    "--friendly-fire", str(friendly_fire).lower()))
            elif dedicated:
                self.server = self.launch("dedicated", [
                    "--", "--server", "--bind", "127.0.0.1", "--port", str(self.port),
                    "--level", "res://tests/net/process_arena.tscn", "--world", world,
                    "--autosave-seconds", str(autosave),
                    "--respawn-delay", "1.5", "--friendly-fire", str(friendly_fire).lower(),
                    "--max-players", "4", "--save-dir", str(self.directory / "world"),
                ])
            else:
                self.server = self.fixture("Host", "host", host_identity, extra=(
                    "--world", world, "--autosave-seconds", str(autosave)))
            try:
                self.wait_line(self.server, lambda line: line == f"NET READY port={self.port}")
                return
            except BindFailed:
                self.server.kill()
                if attempt == 2:
                    raise

    def state(self, role, names):
        line = self.wait_line(role, lambda event: event.startswith("NET STATE "))
        data = json.loads(line.removeprefix("NET STATE "))
        roster = data["roster"]
        ids = {r["display_name"]: r["player_id"] for r in roster}
        if (set(ids) != set(names) or len(set(ids.values())) != len(roster)
                or len({r["peer_id"] for r in roster}) != len(roster)
                or data["local"] not in ids.values()):
            raise CheckFailed(f"{role.directory.name}: unexpected roster {data!r}")
        role.peer_ids = {r["display_name"]: r["peer_id"] for r in roster}
        return data["local"], ids

    def expect_rejection(self, label, reason, copy_from=None, extra=()):
        role = self.fixture(label, "client", copy_from, reason, extra)
        self.wait_line(role, lambda line: line.startswith("NET FAILED "))
        self.wait_line(self.server, lambda line: "CogitoNet rejected peer " in line and reason in line)
        self.stop(role)

    def stop(self, role):
        role.stopping = True
        if role.cli_server:
            role.kill()
        else:
            role.stop_file.touch()
        while not role.exited:
            self.next_line()

    def pose(self, role, names, after=-1):
        while True:
            if role.samples:
                sample = role.samples[-1]
                if (sample["tick"] > after and set(sample["actors"]) == set(names)
                        and sample["count"] == len(names)):
                    return sample
            self.next_line()

    def stationary(self, role, names):
        first = self.pose(role, names)
        last = self.pose(role, names, first["tick"] + 24)
        for name in names:
            a, b = (s["actors"][name] for s in (first, last))
            if math.hypot(a[0] - b[0], a[2] - b[2]) > 0.03:
                raise CheckFailed(f"{name} moved without commands: {a} -> {b}")
        return last

    def drive(self, driver, name, names, observers):
        starts = {role: self.pose(role, names) for role in observers}
        driver.generation += 1
        (driver.directory / f"drive-{driver.generation}").touch()
        while (not driver.samples or driver.samples[-1]["drive"] != driver.generation
               or driver.samples[-1]["progress"] < 140):
            self.next_line()
        if driver is not self.server:
            self.wait_line(driver, lambda line: line.startswith("NET DROPPED JUMP "))
        positions = []
        for role, start in starts.items():
            # Let final snapshots cross the interpolation delay on every observing process.
            last = self.pose(role, names, role.samples[-1]["tick"] + 16)
            a, b = (s["actors"][name] for s in (start, last))
            delta = (b[0] - a[0], b[2] - a[2])
            peak = max(s["actors"][name][1] for s in role.samples
                       if s["tick"] >= start["tick"] and name in s["actors"])
            if not (-3.9 < delta[0] < -2.0 and -4.9 < delta[1] < -3.1 and peak - a[1] > 0.28):
                raise CheckFailed(f"{role.directory.name}: {name} travel {delta}, jump {peak-a[1]}")
            positions.append(b)
        if any(math.dist(positions[0], pos) > 0.2 for pos in positions[1:]):
            raise CheckFailed(f"{name}: peers disagree on final position {positions}")
        return positions[0]

    def sample(self, role, predicate):
        while not role.samples or not predicate(role.samples[-1]):
            self.next_line()
        return role.samples[-1]

    def order(self, role, **command):
        if role is not self.server and role.samples and self.server.samples:
            # An authority fixture can teleport immediately before the next UI order.
            name = role.samples[-1].get("owner_name")
            revision = self.server.samples[-1].get("pose_scopes", {}).get(name)
            if revision is not None:
                self.sample(role, lambda s: s.get("pose_scopes", {}).get(name, [-1, -1]) >= revision)
        role.order += 1
        path = role.directory / f"order-{role.order}"
        pending = path.with_suffix(".tmp")
        pending.write_text(json.dumps(command))
        pending.replace(path)
        return self.sample(role, lambda s: s["order"] == role.order)

    def use(self, role, component, reason=None, **fields):
        self.order(role, op="use", component=component, **fields)
        def result():
            line = self.wait_line(role, lambda event: event.startswith("NET RESULT "))
            return json.loads(line.removeprefix("NET RESULT "))
        reply = result()
        if reply["ok"] != (reason is None) or reply.get("reason") != reason:
            raise CheckFailed(f"{role.directory.name}: unexpected interaction result {reply}")
        if fields.get("retry") and result() != reply:
            raise CheckFailed("duplicate request got a different result")
        if reply["ok"] and role is not self.server:
            # The last periodic server sample in order() can predate this transaction.
            name = role.samples[-1].get("owner_name")
            if name in role.samples[-1].get("pose_scopes", {}):
                scope = [reply["life"], reply["pose_revision"]]
                self.sample(role, lambda s: s.get("pose_scopes", {}).get(name, [-1, -1]) >= scope)

    def panels(self, first, second, first_name, walker=None):
        for role in (first, second):
            self.sample(role, lambda s: s["epoch"] > 0)
        self.use(first, "Door/Use", reason="Out of reach")
        self.order(self.server, op="stage", first=first_name)
        if walker:
            self.order(second, op="walk")
            self.sample(second, lambda s: s["walk"] == 0)
            blocked = self.sample(self.server, lambda s: s["actors"][walker][2] < -13.0)
            if blocked["actors"][walker][2] < -13.95 or blocked["open"]:
                raise CheckFailed("walker crossed the closed door")
        self.use(first, "Door/Use", retry=True)
        for role in (self.server, second):
            self.sample(role, lambda s: s["open"] and s["door_revision"] == 1)
        if walker:
            self.order(second, op="walk")
            self.sample(self.server, lambda s: s["actors"][walker][2] < -14.8)
            self.sample(second, lambda s: s["walk"] == 0)
            self.order(self.server, op="stage", first=first_name)
        self.use(second, "Button/Use")
        for role in (self.server, first):
            self.sample(role, lambda s: s["linked"])
        self.use(first, "Keypad/BasicInteraction", reason="Wrong code", action="submit_code", code="0000")
        if not self.server.samples[-1]["locked"] or not self.server.samples[-1]["keydoor_locked"]:
            raise CheckFailed("wrong code changed the world")
        self.use(first, "Keypad/BasicInteraction", action="submit_code", code="0420")
        for role in (self.server, second):
            self.sample(role, lambda s: not s["locked"] and not s["keydoor_locked"] and s["keydoor_open"])

    def devices(self, first, second, first_name, walker):
        self.order(self.server, op="devices", first=first_name)
        self.order(first, op="wheel", phase="start")
        self.wait_line(first, lambda line: line.startswith("NET RESULT ") and json.loads(
            line.removeprefix("NET RESULT "))["ok"])
        start = self.server.samples[-1]["tick"]
        self.sample(self.server, lambda s: s["tick"] >= start + 24)
        self.order(first, op="wheel", phase="release")
        self.wait_line(first, lambda line: line.startswith("NET RESULT ") and json.loads(
            line.removeprefix("NET RESULT "))["ok"])
        for role in (first, second, self.server):
            self.sample(role, lambda s: s["wheel_open"] and s["turned"])

        self.use(first, "PickDoor/Pick")
        self.sample(first, lambda s: s["picking"])
        self.order(self.server, op="fix_lock")
        self.order(first, op="tension")
        for role in (first, second, self.server):
            self.sample(role, lambda s: s["picked"] and not s["picking"])

        self.order(self.server, op="enter_zone", first=first_name)
        self.sample(first, lambda s: s["cutscene"] and s["cutscene_starts"] == 1)
        before = self.sample(second, lambda s: s["cut_used"])
        self.order(second, op="walk")
        self.sample(self.server, lambda s: s["actors"][walker][2] < before["actors"][walker][2] - 0.6)
        if second.samples[-1]["cutscene_starts"] or not first.samples[-1]["cutscene"]:
            raise CheckFailed("cutscene was not private while the observer moved")

    def physics(self, a, b, first, second, roster):
        def stage(place):
            self.order(self.server, op="physics_stage", place=place, first=first)
            tick = self.server.samples[-1]["tick"]
            self.pose(self.server, roster, tick + 8)

        def throw_and_settle(carrier, name):
            self.sample(carrier, lambda s: s["carrying"])
            self.order(carrier, op="walk")
            self.sample(self.server, lambda s: s["actors"][name][2] < -14.2)
            self.sample(carrier, lambda s: s["walk"] == 0)
            held = self.sample(self.server, lambda s: s["crate"][2] < -15)
            for viewer in (a, b):
                self.sample(viewer, lambda s: math.dist(s["crate"], held["crate"]) < 0.65)
            self.order(carrier, op="throw")
            self.sample(carrier, lambda s: not s["carrying"])
            rest = self.sample(self.server, lambda s: s["rest"])
            if math.dist(held["crate"], rest["crate"]) < 1.0:
                raise CheckFailed("thrown crate did not travel")
            for viewer in (a, b):
                arrived = self.sample(viewer, lambda s: math.dist(s["crate"], rest["crate"]) < 0.035)
                print("NS9 thrown_m", math.dist(arrived["crate"], rest["crate"]), flush=True)

        stage("carry")
        starts = {r: r.samples[-1] for r in (a, b)}
        if a is self.server:
            for carrier, name in ((a, first), (b, second)):
                if carrier is b:
                    stage("carry")
                self.use(carrier, "CarryBox/CarryableComponent", action="interact2")
                throw_and_settle(carrier, name)
        else:
            for role in (a, b):
                self.order(role, op="prepare_grab")
            for role in (a, b):
                self.order(role, op="race")
            replies = [json.loads(self.wait_line(r, lambda x: x.startswith("NET RESULT "))
                                  .removeprefix("NET RESULT ")) for r in (a, b)]
            if sum(reply["ok"] for reply in replies) != 1:
                raise CheckFailed(f"carry race: {replies}")
            winner = 0 if replies[0]["ok"] else 1
            throw_and_settle((a, b)[winner], (first, second)[winner])

        stage("seat")
        self.use(a, "Seat/BasicInteraction")
        self.sample(b, lambda s: s["seat"] == roster[first])
        self.use(b, "Seat/BasicInteraction", reason="In use")
        self.use(a, "Seat/BasicInteraction")
        self.sample(b, lambda s: not s["seat"])
        self.use(b, "Seat/BasicInteraction")
        self.sample(a, lambda s: s["seat"] == roster[second])
        self.use(b, "Seat/BasicInteraction")

        stage("vehicle")
        self.use(a, "Vehicle/BasicInteraction")
        origin = self.sample(b, lambda s: s["driver"] == roster[first])["vehicle"]
        self.order(a, op="walk")
        self.sample(b, lambda s: math.dist(s["vehicle"], origin) > 0.2)
        self.sample(a, lambda s: s["walk"] == 0)
        self.use(a, "Vehicle/BasicInteraction")
        self.sample(b, lambda s: not s["driver"])

        stage("slot")
        self.use(a, "CarryBox/CarryableComponent", action="interact2")
        self.order(a, op="walk")
        for role in (a, b, self.server):
            self.sample(role, lambda s: s["slot_id"] == "physics:box")
        self.sample(a, lambda s: not s["carrying"] and s["walk"] == 0)
        for role, start in starts.items():
            end = role.samples[-1]
            if "rx" in end and role is not self.server:
                rate = (end["rx"] - start["rx"]) * 60 / (end["tick"] - start["tick"])
                print(f"MP4 {role.directory.name} received {rate:.0f} payload bytes/s", flush=True)

    def inventories(self, a, b, first, second):
        def items(role, name):
            return role.samples[-1]["inventories"][name]["items"]

        self.sample(a, lambda s: not s["cutscene"])
        self.order(self.server, op="inventory_stage", place="start", first=first)
        self.sample(a, lambda s: s["inventories"][first]["items"].get("Battery") == 1)
        for role in (a, b):
            self.order(role, op="prepare_pickup")
        for role in (a, b):
            self.order(role, op="race")
        replies = [json.loads(self.wait_line(role, lambda line: line.startswith("NET RESULT "))
                              .removeprefix("NET RESULT ")) for role in (a, b)]
        if sum(reply["ok"] for reply in replies) != 1:
            raise CheckFailed(f"pickup race did not have one winner: {replies}")
        for role in (a, b, self.server):
            self.sample(role, lambda s: not s["loose"])
        for role, name in [(a, first), (b, second)]:
            if items(role, name) != items(self.server, name):
                raise CheckFailed("pickup race owner disagrees with server")
        if sum(items(self.server, name).get("Lockpick", 0) for name in (first, second)) != 1:
            raise CheckFailed("pickup race did not conserve the stack")

        self.order(a, op="inventory", action="drop", item="Battery")
        for role in (b, self.server):
            self.sample(role, lambda s: s["drop"])
        self.sample(self.server, lambda s: s["settled"])
        self.order(self.server, op="inventory_stage", place="drop", first=first)
        self.order(b, op="collect_drop")
        result = self.wait_line(b, lambda line: line.startswith("NET RESULT "))
        if not json.loads(result.removeprefix("NET RESULT "))["ok"]:
            raise CheckFailed(f"runtime pickup failed: {result}")
        for role in (b, self.server):
            self.sample(role, lambda s: not s["drop"] and
                        s["inventories"][second]["items"].get("Battery") == 1)
        self.sample(a, lambda s: "Battery" not in s["inventories"][first]["items"])
        self.order(self.server, op="inventory_stage", place="box", first=first)
        for role in (a, b):
            self.use(role, "SharedBox/BasicInteraction")
        self.order(a, op="inventory", action="put", item="Key")
        for role in (b, self.server):
            self.sample(role, lambda s: s["box"] == {"Key": 1})
        self.order(b, op="inventory", action="take", item="Key")
        for role in (a, b, self.server):
            self.sample(role, lambda s: s["box"] == {})
        if items(b, second).get("Key") != 1 or "Key" in items(a, first):
            raise CheckFailed("shared container did not transfer the key")
        for role in (a, b):
            self.order(role, op="close_box")
        self.sample(self.server, lambda s: not s["container_views"])

        self.order(self.server, op="inventory_stage", place="vendor", first=first)
        self.use(a, "Vendor/GenericButton/BasicInteraction")
        for role in (a, self.server):
            self.sample(role, lambda s: s["stock"] == 2 and
                        s["inventories"][first]["wallet"] == 15 and
                        "Health Potion" not in s["inventories"][first]["items"])
        for role in (a, b, self.server):
            self.sample(role, lambda s: s["stock"] == 2 and s["potion"])
        self.sample(self.server, lambda s: s["potion_settled"])
        component = b.samples[-1]["potion"]
        self.order(self.server, op="inventory_stage", place="potion", first=first)
        self.use(b, component, action="press")
        for role in (a, b, self.server):
            self.sample(role, lambda s: not s["potion"])
        self.sample(b, lambda s: s["inventories"][second]["items"].get("Health Potion") == 1)
        return a.samples[-1]["inventories"][first]

    def combat(self, a, b, first, second):
        def equip(role, owner, name, asset, mesh):
            self.order(role, op="inventory", action="use", item=name)
            for viewer in (a, b, self.server):
                self.sample(viewer, lambda s: s["wield"][owner][0] == f"Cogito_{asset}.tres")
            for viewer in (a, b):
                shown = viewer.samples[-1]["hand_meshes"][owner]
                if (viewer is role and shown) or (viewer is not role and mesh not in shown):
                    raise CheckFailed(f"{owner} equipped {asset}, {viewer.directory.name} sees {shown}")
            generation = self.server.samples[-1]["equip_generations"][owner]
            self.sample(role, lambda s: s["equip_generations"].get(owner) == generation)

        self.order(self.server, op="combat_stage", first=first)
        for role, owner in ((a, first), (b, second)):
            self.sample(role, lambda s: s["ammo"].get(owner) == 2)
        equip(a, first, "Laser Rifle", "LaserRifle", "blasterA")
        self.order(a, op="fire", ticks=24)
        self.sample(self.server, lambda s: s["west"] == 98 and s["ammo"][first] == 0)
        self.sample(a, lambda s: s["ammo"][first] == 0)
        observed = self.sample(b, lambda s: s["shots"] == 2)
        if observed["ammo"] != {second: 2}:
            raise CheckFailed(f"observer received another inventory: {observed['ammo']}")
        if self.server is a:
            equip(b, second, "Laser Rifle", "LaserRifle", "blasterA")
            self.order(b, op="fire", ticks=1)
            self.sample(self.server, lambda s: s["east"] == 99 and s["ammo"][second] == 1)
            self.sample(b, lambda s: s["ammo"][second] == 1)
        self.pose(self.server, (first, second), self.server.samples[-1]["tick"] + 36)
        a.events = deque(line for line in a.events if not line.startswith("NET INVENTORY "))
        self.order(a, op="inventory", action="ammo", item="Foam Pistol", index=1)
        line = self.wait_line(a, lambda event: event.startswith("NET INVENTORY "))
        reply = json.loads(line.removeprefix("NET INVENTORY "))
        if not reply["ok"]:
            raise CheckFailed(f"pistol ammo selection failed: {reply}")
        for role in (a, b):
            self.sample(role, lambda s: s["reloads"] == 1)
        self.sample(a, lambda s: s["pistol_ammo"].get(first) == 1)
        self.order(a, op="reload")
        self.pose(a, (first, second), a.samples[-1]["tick"] + 12)
        self.order(a, op="change_ammo")
        self.sample(a, lambda s: s["pistol_ammo"].get(first) == 10)
        for role in (a, b):
            self.sample(role, lambda s: s["reloads"] == 2)
        equip(a, first, "Dart", "Dart", "foamBulletB")
        self.order(a, op="fire", ticks=1)
        self.sample(b, lambda s: s["flights"] == 1 and s["impacts"] == 1 and s["dart"])
        self.sample(self.server, lambda s: s["west"] == 97)
        self.order(self.server, op="near_dart", who=second)
        self.order(b, op="take_dart")
        self.sample(b, lambda s: not s["dart"] and s["inventories"][second]["items"].get("Dart") == 1)
        equip(a, first, "Flashlight", "Flashlight", "CSGCylinder3D")
        self.order(a, op="fire", ticks=1)
        self.sample(b, lambda s: s["wield"][first][1])
        return self.sample(a, lambda s: s["wield"][first][1])["inventories"][first]

    def hazards(self, a, b, first, second):
        names = (first, second)
        initial = self.pose(self.server, names)["vitals"]
        self.order(self.server, op="survival", place="hazard", first=first)
        self.sample(self.server, lambda s: all(
            s["vitals"][n]["health"] < initial[n]["health"] - 1.5 for n in names))
        self.order(self.server, op="survival", place="clear", first=first)
        tick = self.server.samples[-1]["tick"]
        health = self.pose(self.server, names, tick + 12)["vitals"]
        for owner, name in ((a, first), (b, second)):
            self.sample(owner, lambda s: abs(s["vitals"][name]["health"] - health[name]["health"]) < 1e-6)

    def duel(self, a, b, first, second, friendly_fire=True):
        self.order(self.server, op="survival", place="duel", first=first)
        self.sample(b, lambda s: s["vitals"][second]["health"] == 2)
        self.sample(a, lambda s: s["ammo"].get(first) == 100)
        if a.samples[-1]["wield"][first][0] != "Cogito_LaserRifle.tres":
            for _ in range(3):
                a.events = deque(line for line in a.events if not line.startswith("NET INVENTORY "))
                self.order(a, op="inventory", action="use", item="Laser Rifle")
                line = self.wait_line(a, lambda event: event.startswith("NET INVENTORY "))
                reply = json.loads(line.removeprefix("NET INVENTORY "))
                if reply["ok"]:
                    break
                if reply["reason"] != "Stale revision":
                    raise CheckFailed(f"duel equip failed: {reply}")
            else:
                raise CheckFailed("duel equip did not obtain a current inventory revision")
        self.sample(a, lambda s: s["wield"][first][0] == "Cogito_LaserRifle.tres")
        holdings = b.samples[-1]["inventories"][second]
        self.order(a, op="fire", ticks=35)
        self.sample(self.server, lambda s: s["ammo"][first] <= 97)
        if not friendly_fire:
            if self.server.samples[-1]["vitals"][second]["health"] != 2:
                raise CheckFailed("friendly_fire=false allowed player damage")
            return
        dead = self.sample(b, lambda s: s["death_screen"] and s["vitals"][second]["dead"])
        if dead["paused"] or dead["can_respawn"]:
            raise CheckFailed("private death screen paused the world or unlocked early")
        self.order(b, op="respawn")
        self.sample(b, lambda s: s["respawn_error"] == "Respawn delay")
        self.order(b, op="escape")
        self.sample(b, lambda s: s["menu"] and not s["paused"])
        self.order(b, op="escape")
        self.sample(b, lambda s: not s["menu"] and s["death_screen"])
        observer = self.sample(a, lambda s: s["vitals"][second]["dead"])
        if observer["death_screen"]:
            raise CheckFailed("surviving player received the death screen")
        origin = observer["actors"][first]
        self.order(a, op="walk")
        self.sample(self.server, lambda s: math.dist(s["actors"][first], origin) > 0.5)
        self.sample(b, lambda s: s["can_respawn"])
        self.order(b, op="respawn_button")
        for role in (a, b, self.server):
            self.sample(role, lambda s: not s["vitals"][second]["dead"] and not s["death_screen"]
                        and s["vitals"][second]["fraction"] == 1
                        and math.dist(s["actors"][second], [12, 0.91, 6]) < 0.3)
        if b.samples[-1]["inventories"][second] != holdings:
            raise CheckFailed("respawn changed the victim's inventory or wallet")

    def survival(self, listen=False):
        self.start(dedicated=not listen)
        first = "Host" if listen else "Ada"
        a = self.server if listen else self.fixture(first, "client")
        self.state(a, [first])
        b = self.fixture("Ben", "client")
        self.state(b, [first, "Ben"])
        for role in (a, b, self.server):
            self.pose(role, [first, "Ben"])
        self.hazards(a, b, first, "Ben")
        self.duel(a, b, first, "Ben")
        if listen:
            self.duel(b, a, "Ben", first)
        else:
            c = self.fixture("Cy", "client")
            state = self.pose(c, [first, "Ben", "Cy"])
            if state["vitals"]["Ben"]["dead"] or math.dist(state["actors"]["Ben"], [12, 0.91, 6]) > 0.3:
                raise CheckFailed("late joiner missed the respawn")
        print("PASS survival", "listen" if listen else "dedicated")

    def npc_dedicated(self):
        self.npc(listen=False)

    def npc_listen(self):
        self.npc(listen=True)

    @staticmethod
    def npc_bandwidth(role, start, end):
        if "rx" in start and "rx" in end:
            rate = (end["rx"] - start["rx"]) * 60 / (end["tick"] - start["tick"])
            print(f"NPC {role.directory.name} received {rate:.0f} B/s (all game traffic)")

    @staticmethod
    def same_corpse(sample, reference):
        bones, expected = sample["corpse_bones"], reference["corpse_bones"]
        if not sample["corpse_rest"] or len(bones) != len(expected) or len(bones) != 40:
            return False
        for bone, target in zip(bones, expected):
            dot = abs(sum(a * b for a, b in zip(bone[3:], target[3:])))
            if math.dist(bone[:3], target[:3]) >= 0.02 or dot < math.cos(math.radians(1.5)):
                return False
        pairs = list(zip(bones, expected))
        metres = max(math.dist(a[:3], b[:3]) for a, b in pairs)
        cosine = min(abs(sum(x*y for x, y in zip(a[3:], b[3:]))) for a, b in pairs)
        print("NS9 corpse_m_deg", metres, math.degrees(2 * math.acos(min(1, cosine))), flush=True)
        return True

    def npc(self, listen):
        self.start(dedicated=not listen, friendly_fire=False)
        first = "Host" if listen else "Ada"
        a = self.server if listen else self.fixture(first, "client")
        self.state(a, [first])
        b = self.fixture("Ben", "client")
        self.state(b, [first, "Ben"])
        viewers = [b] if listen else [a, b]
        starts = [(v, self.pose(v, [first, "Ben"])) for v in viewers]

        self.order(self.server, op="npc_stage", place="split", first=first)
        self.sample(b, lambda s: s["npc_target"] == "Ben" and s["indicator"])
        self.sample(a, lambda s: s["npc_target"] == "Ben" and not s["indicator"])
        self.sample(self.server, lambda s: s["vitals"]["Ben"]["dead"])
        for v in viewers:
            self.sample(v, lambda s: s["npc_shots"] == 2)
        self.sample(self.server, lambda s: not s["npc_target"] and s["npc_behaviour"] == 7)
        self.order(self.server, op="npc_stage", place="reveal", first=first)
        self.sample(a, lambda s: s["npc_target"] == first and s["npc_shots"] >= 3)
        self.order(self.server, op="npc_stage", place="aim", first=first)
        self.sample(a, lambda s: s["wield"][first][0] == "Cogito_LaserRifle.tres")
        self.order(a, op="fire", ticks=30)
        settled = self.sample(self.server, lambda s: s["npc_dead"] and s["corpse_rest"])
        for v, start in starts:
            end = self.sample(v, lambda s: s["npc_deaths"] == 1 and s["npc_loot"] == 1
                              and self.same_corpse(s, settled))
            self.npc_bandwidth(v, start, end)
            quiet = self.sample(v, lambda s: s["tick"] >= end["tick"] + 60)
            if quiet["corpse_bytes"] != end["corpse_bytes"]:
                raise CheckFailed("received corpse rows after final rest")
            print(f"CORPSE {v.directory.name} falling {end['corpse_moving_rate']:.0f} B/s, rest 0 B/s")
        expected = 102 - settled["vitals"][first]["health"]
        for v in viewers:
            if v.samples[-1]["npc_shots"] != expected:
                raise CheckFailed(f"shots {v.samples[-1]['npc_shots']} vs MP5 damage {expected}")
        if settled["npc_deaths"] != 1 or settled["npc_loot"] != 1:
            raise CheckFailed("duplicate or missing authoritative death/drop")
        if not listen:
            late = self.fixture("Cy", "client")
            self.state(late, [first, "Ben", "Cy"])
            baseline = self.sample(late, lambda s: s["npc_dead"] and s["npc_loot"] == 1
                                   and self.same_corpse(s, settled))
            if baseline["npc_deaths"] or baseline["npc_shots"] or baseline["indicator"]:
                raise CheckFailed("NPC baseline replayed live effects")
        grip = "DEF-neck" if listen else "DEF-hips"
        self.order(self.server, op="npc_stage", place="drag", first=first, grip=grip)
        self.order(a, op="aim_at_grip")
        self.order(a, op="drag_corpse", grip=grip)
        self.sample(a, lambda s: s["carrying"])
        self.order(a, op="lift_grip")
        self.sample(b, lambda s: math.dist(s["corpse"], settled["corpse"]) > 0.25)
        if not listen:
            dragged = self.sample(late, lambda s: s["tick"] > baseline["tick"]
                                  and math.dist(s["corpse"], settled["corpse"]) > 0.25)
            self.npc_bandwidth(late, baseline, dragged)
        print("PASS authoritative NPC", "listen" if listen else "dedicated")

    def elements(self, a, b, first, cold=False):
        viewers = [b] if cold else [a, b]
        starts = [self.pose(v, [first, "Ben" if not cold else "Ada"]) for v in viewers]
        self.order(self.server, op="element_stage", place="cold" if cold else "fire", first=first)
        if cold:
            switch = "ColdStand/Console/FreezerSwitch/BasicInteraction"
            self.use(a, switch)
            self.sample(b, lambda s: s["vitals"]["Ada"]["locked"])
            frozen = self.sample(self.server, lambda s: s["vitals"]["Ada"]["locked"])
            self.order(b, op="walk")
            self.sample(b, lambda s: s["walk"] == 0 and s["vitals"]["Ada"]["locked"])
            held = self.pose(self.server, [first, "Ada"])
            if math.dist(held["actors"]["Ada"], frozen["actors"]["Ada"]) > 0.12:
                raise CheckFailed("frozen client moved while holding forward")
            self.use(a, switch)
            self.sample(b, lambda s: not s["vitals"]["Ada"]["locked"])
            self.order(b, op="walk")
            self.sample(b, lambda s: math.dist(s["actors"]["Ada"], held["actors"]["Ada"]) > 0.4)
        else:
            self.use(a, "FireStand/Console/CampfireSwitch/BasicInteraction")
            for viewer in viewers:
                self.sample(viewer, lambda s: s["flames"] and s["grass_burning"])
            self.sample(b, lambda s: s["vitals"]["Ben"]["health"] < 100)
            for viewer in [self.server, *viewers]:
                self.sample(viewer, lambda s: s["grass_removed"] and s["burn_removals"] == 1)
            late = self.fixture("Cy", "client")
            self.state(late, [first, "Ben", "Cy"])
            baseline = self.sample(late, lambda s: s["epoch"] and s["flames"] and s["grass_removed"])
            sample = self.sample(late, lambda s: s["tick"] >= baseline["tick"] + 60)
            if "rx" in baseline:
                rate = (sample["rx"] - baseline["rx"]) * 60 / (sample["tick"] - baseline["tick"])
                print(f"MP7 late Cy: {baseline['rx']} bytes through baseline, then {rate:.0f} B/s")
            self.stop(late)
        for viewer, start in zip(viewers, starts):
            end = viewer.samples[-1]
            if "rx" in end:
                rate = (end["rx"] - start["rx"]) * 60 / (end["tick"] - start["tick"])
                print(f"MP7 {viewer.directory.name} received {rate:.0f} B/s (all game traffic)")

    def friendly_fire_off(self):
        self.start(dedicated=True, friendly_fire=False)
        a = self.fixture("Ada", "client")
        self.state(a, ["Ada"])
        b = self.fixture("Ben", "client")
        self.state(b, ["Ada", "Ben"])
        self.pose(a, ["Ada", "Ben"])
        self.pose(b, ["Ada", "Ben"])
        self.duel(a, b, "Ada", "Ben", friendly_fire=False)
        self.elements(a, b, "Ada")
        print("PASS dedicated friendly_fire=false: protected rifle target, fire damage, burnout, late join")

    def ns7(self):
        self.start(dedicated=True)
        driver = self.fixture("Ada", "client")
        self.state(driver, ["Ada"])
        passenger = self.fixture("Ben", "client")
        _, roster = self.state(passenger, ["Ada", "Ben"])
        for role in (self.server, driver, passenger):
            self.pose(role, roster)
        self.order(self.server, op="physics_stage", place="vehicle", first="Ada")
        self.pose(self.server, roster, self.server.samples[-1]["tick"] + 12)
        for role in (driver, passenger):
            self.order(role, op="prepare_seat")
        for role in (driver, passenger):
            self.order(role, op="race")
        replies = [json.loads(self.wait_line(role, lambda s: s.startswith("NET RESULT "))[11:])
                   for role in (driver, passenger)]
        if sum(row["ok"] for row in replies) != 1 or not any(row.get("reason") == "In use" for row in replies):
            raise CheckFailed(f"seat race {replies}")
        if replies[1]["ok"]:
            driver, passenger = passenger, driver
        self.use(passenger, "Vehicle/Passenger/BasicInteraction")
        self.use(passenger, "Vehicle/BasicInteraction", reason="In use")
        start = self.sample(self.server, lambda s: s["driver"] and s["passenger"])
        self.order(driver, op="walk")
        self.sample(passenger, lambda s: math.dist(start["vehicle"], s["vehicle"]) > 0.2)
        self.stop(driver)
        stopped = self.sample(self.server, lambda s: not s["driver"] and s["passenger"] == start["passenger"])
        later = self.sample(self.server, lambda s: s["tick"] > stopped["tick"] + 20)
        if later["driver_meta"] or later["drive_speed"] or later["vehicle"] != stopped["vehicle"]:
            raise CheckFailed(f"driver departure moved vehicle {stopped['vehicle']} -> {later['vehicle']}")
        print("NS7 PASS race, occupied swap, passenger drive and driver disconnect", flush=True)

    def ns8(self):
        for listen in (False, True):
            self.deadline = time.monotonic() + self.timeout_seconds
            self.start(dedicated=not listen, world=f"rewind-{int(listen)}")
            first = "Host" if listen else "Ada"
            a = self.server if listen else self.fixture(first, "client")
            self.state(a, [first])
            b = self.fixture("Ben", "client")
            _, roster = self.state(b, [first, "Ben"])
            for role in (a, b, self.server):
                self.pose(role, roster)
            self.order(self.server, op="rewind_stage", first=first, place="start")
            for role, name, target in ((a, first, "Ben"), (b, "Ben", first)):
                self.sample(role, lambda s: s["wield"][name][0] == "Cogito_LaserRifle.tres")
                self.order(role, op="rewind_aim", target=roster[target])
            outcomes = []
            for phase in ("open", "box", "door", "clear"):
                mark = self.order(self.server, op="rewind_stage", first=first, place=phase)
                self.pose(self.server, roster, mark["tick"] + 30)
                for role, target in ((a, "Ben"), (b, first)):
                    self.order(role, op="rewind_trigger")
                    line = self.wait_line(self.server, lambda s: s.startswith("NET REWIND "))
                    shot = json.loads(line.removeprefix("NET REWIND "))
                    blocker = shot["first_blocker"]
                    expected = {"box": "CarryBox", "door": "Door"}.get(phase, "Player_" + hashlib.sha256(roster[target].encode()).hexdigest())
                    if blocker != expected or not 0 <= shot["age_ms"] <= 200.000001:
                        raise CheckFailed(f"NS8 {phase}: expected {expected}, got {shot}")
                    outcomes.append(phase if phase in ("box", "door") else "player")
            print("NS8", "listen" if listen else "dedicated", outcomes, flush=True)
            for role in reversed(self.roles):
                if not role.exited:
                    self.stop(role)

    def owner_baseline(self, owner, observer, roster):
        expected = "eligible" if os.getenv("COGITO_AUTHORITY_MOVEMENT") != "0" else "fallback"
        for role, own_name in ((owner, "Ada"), (observer, "Ben")):
            start = self.sample(role, lambda s: set(s["pose_bytes"]) == set(roster)
                                and s["owner_mode"] == expected)
            end = self.pose(role, roster, start["tick"] + 60)
            if (end["private_rows"][own_name] <= start["private_rows"][own_name]
                    or any(v for k, v in end["private_rows"].items() if k != own_name)):
                raise CheckFailed(f"owner row privacy: {end['private_rows']}")
            size = end["pose_bytes"]["Ada"] - start["pose_bytes"]["Ada"]
            rate = size * 60 / (end["tick"] - start["tick"])
            if rate <= 0:
                raise CheckFailed("no pose rows delivered")
            view = "owner" if role is owner else "observer"
            print(f"PR2 {view} Ada {rate:.0f} pose payload B/s; local baseline {expected}", flush=True)

    def dedicated(self):
        self.start(dedicated=True)
        first = self.fixture("Ada", "client")
        ada, _ = self.state(first, ["Ada"])
        self.stationary(self.server, ["Ada"])
        settled = self.drive(first, "Ada", ["Ada"], [self.server, first])
        second = self.fixture("Ben", "client")
        ben, roster = self.state(second, ["Ada", "Ben"])
        if self.state(first, roster) != (ada, roster) or roster != {"Ada": ada, "Ben": ben}:
            raise CheckFailed("clients disagree on identities")
        arrival = self.pose(second, roster)
        if math.dist(arrival["actors"]["Ada"], settled) > 0.2:
            raise CheckFailed(f"late-join pose {arrival} vs {settled}")
        self.owner_baseline(first, second, roster)
        self.drive(first, "Ada", roster, [self.server, second])
        self.drive(second, "Ben", roster, [self.server, first])
        self.panels(first, second, "Ada", "Ben")
        self.sample(first, lambda s: s["shared_quest"] == 5 and s["quest_events"] == 2)
        self.sample(second, lambda s: s["shared_quest"] == 5 and s["quest_events"] == 4)
        self.physics(first, second, "Ada", "Ben", roster)
        self.devices(first, second, "Ada", "Ben")
        self.inventories(first, second, "Ada", "Ben")
        holdings = self.combat(first, second, "Ada", "Ben")
        self.hazards(first, second, "Ada", "Ben")
        self.duel(first, second, "Ada", "Ben")
        self.order(first, op="inventory", action="use", item="Flashlight")
        self.order(first, op="fire", ticks=1)
        self.sample(second, lambda s: s["wield"]["Ada"] == ["Cogito_Flashlight.tres", True])
        late = self.fixture("Cy", "client")
        self.state(late, ["Ada", "Ben", "Cy"])
        self.state(first, ["Ada", "Ben", "Cy"])
        self.state(second, ["Ada", "Ben", "Cy"])
        baseline = self.sample(late, lambda s: s["epoch"] > 0)
        if baseline["shared_quest"] != 5 or baseline["quest_events"] or baseline["personal_quest"]:
            raise CheckFailed("late join did not restore only the shared journal silently")
        if (not baseline["open"] or not baseline["keydoor_open"] or baseline["locked"]
                or baseline["keydoor_locked"] or baseline["events"] or not baseline["wheel_open"]
                or not baseline["picked"] or not baseline["cut_used"] or baseline["cutscene_starts"]):
            raise CheckFailed(f"incorrect late-join world baseline: {baseline}")
        if (baseline["wield"]["Ada"] != ["Cogito_Flashlight.tres", True]
                or "CSGCylinder3D" not in baseline["hand_meshes"]["Ada"]
                or baseline["flights"] or baseline["shots"] or baseline["impacts"]):
            raise CheckFailed(f"incorrect combat baseline: {baseline}")
        expected = self.server.samples[-1]["vitals"]["Ada"]["fraction"]
        if (baseline["vitals"]["Ada"]["fraction"] != expected or baseline["vitals"]["Ben"]["dead"]
                or math.dist(baseline["actors"]["Ben"], [12, 0.91, 6]) > 0.3):
            raise CheckFailed("incorrect late-join survival baseline")
        if baseline["slot_id"] != "physics:box":
            raise CheckFailed("missing snapped crate on late join")
        self.sample(late, lambda s: math.dist(s["crate"], self.server.samples[-1]["crate"]) < 0.035)
        if baseline["loose"] or baseline["drop"]:
            raise CheckFailed("picked objects appeared on late join")
        self.order(self.server, op="inventory_stage", place="box", first="Cy")
        self.use(late, "SharedBox/BasicInteraction")
        self.sample(late, lambda s: s["box"] == {})
        self.order(late, op="close_box")
        self.stop(late)
        self.state(first, roster)
        self.state(second, roster)
        self.expect_rejection("old", "Content version mismatch", extra=("--content", "wrong"))
        # A second login with Ada's key takes over the live session (crashed-client rejoin).
        first.expected_failure = "Signed in from another session"
        taken = self.fixture("Ada", "client", copy_from=first)
        self.wait_line(first, lambda line: line.startswith("NET FAILED "))
        if self.state(taken, roster) != (ada, roster):
            raise CheckFailed("session takeover changed identity")
        self.state(second, ["Ben"])
        self.state(second, roster)
        self.stop(first)
        self.stop(taken)
        self.state(second, ["Ben"])
        self.pose(self.server, ["Ben"])
        self.pose(second, ["Ben"])
        again = self.fixture("Ada", "client", copy_from=taken)
        if self.state(again, roster) != (ada, roster) or self.state(second, roster) != (ben, roster):
            raise CheckFailed("client restart changed identities")
        self.sample(again, lambda s: s["inventory_ready"] and s["inventories"].get("Ada") == holdings)
        self.stop(again)
        self.state(second, ["Ben"])
        self.stop(second)
        self.server.kill()
        while not self.server.exited:
            self.next_line()
        self.start(dedicated=True, restart=True)
        restored = self.fixture("Ada", "client", copy_from=again)
        if self.state(restored, ["Ada"]) != (ada, {"Ada": ada}):
            raise CheckFailed("server restart changed identity")
        self.stop(restored)
        print("PASS dedicated + 2 clients: carry race, throw, seats, driving, snap, movement, collision, interaction retry, keypad, turnwheel, lockpick, private cutscene, pickup race, drops, container, purchase, rifle, dart recovery, flashlight, late join, session takeover, inventory reconnect, restart")

    def listen(self):
        self.start(dedicated=False)
        host, _ = self.state(self.server, ["Host"])
        client = self.fixture("Ada", "client")
        ada, roster = self.state(client, ["Host", "Ada"])
        if self.state(self.server, roster) != (host, roster) or roster != {"Host": host, "Ada": ada}:
            raise CheckFailed("listen roster differs")
        self.stationary(self.server, roster)
        self.drive(self.server, "Host", roster, [self.server, client])
        self.drive(client, "Ada", roster, [self.server, client])
        self.panels(self.server, client, "Host")
        self.sample(client, lambda s: s["personal_quest"] and s["quest_events"] == 4)
        self.sample(self.server, lambda s: not s["personal_quest"] and s["quest_events"] == 2)
        self.physics(self.server, client, "Host", "Ada", roster)
        self.devices(self.server, client, "Host", "Ada")
        self.inventories(self.server, client, "Host", "Ada")
        self.combat(self.server, client, "Host", "Ada")
        self.hazards(self.server, client, "Host", "Ada")
        self.duel(self.server, client, "Host", "Ada")
        self.duel(client, self.server, "Ada", "Host")
        self.elements(self.server, client, "Host", cold=True)
        self.stop(client)
        self.state(self.server, ["Host"])
        self.pose(self.server, ["Host"])
        self.stop(self.server)
        print("PASS listen host + 1 client: bidirectional carry, throw, seats, driving, snap, movement, interactions in both directions, turnwheel, lockpick, private cutscene, container trade, purchase, bidirectional shots, dart recovery, flashlight, host identity, freeze, thaw and departure")


    def persistent_dedicated(self):
        self.persistence(True)

    def persistent_listen(self):
        self.persistence(False)

    def carry_on_restart(self, client):
        stage = self.order(self.server, op="physics_stage", place="carry", first="Ben")
        self.sample(self.server, lambda s: s["tick"] >= stage["tick"] + 8)
        self.use(client, "CarryBox/CarryableComponent", action="interact2")
        self.sample(client, lambda s: s["carrying"])
        self.order(client, op="walk")
        self.sample(self.server, lambda s: math.dist(stage["crate"], s["crate"]) > 0.5)
        self.sample(client, lambda s: s["walk"] == 0)
        self.order(client, op="drop_grip")
        self.sample(client, lambda s: not s["carrying"])

    def persistence(self, dedicated):
        world = "restart"
        self.start(dedicated, world=world, autosave=2)
        original_server = self.server
        first_name = "Ada" if dedicated else "Host"
        first = self.fixture("Ada", "client") if dedicated else self.server
        self.state(first, [first_name])
        second = self.fixture("Ben", "client")
        names = [first_name, "Ben"]
        _, roster = self.state(second, names)
        self.state(first, names)
        for role in (first, second):
            self.sample(role, lambda s: s["epoch"] > 0)
        if not dedicated:
            self.carry_on_restart(second)
        world_dir = self.directory / "world" / "worlds" / world
        if dedicated:
            (world_dir / "save.request").touch()
            self.wait_line(self.server, lambda line: line.startswith("NET SAVE OK generation="))
        else:
            self.order(self.server, op="save_world")
            self.wait_line(self.server, lambda line: line == "NET MANUAL World saved")
        self.order(self.server, op="inventory_stage", place="start", first=first_name)
        self.use(second, "LooseItem/PickupComponent")
        self.order(self.server, op="stage", first=first_name)
        self.use(first, "Door/Use")
        self.stationary(self.server, names)
        saved = self.order(self.server, op="wallet", who="Ben", value=43)
        self.sample(self.server, lambda s: s["generation"] > saved["generation"])
        (world_dir / "list.request").touch()
        self.wait_line(self.server, lambda line: line == "NET LIST OK count=2")
        for _ in names:
            line = self.wait_line(self.server, lambda line: line.startswith("NET PROFILE "))
            row = json.loads(line.removeprefix("NET PROFILE "))
            name = row["display_name"]
            if (row["player_id"] != roster[name] or row["last_level"] != "arena" or row["dead"]
                    or row["last_seen"] <= 0
                    or row["item_count"] != sum(saved["inventories"][name]["items"].values())):
                raise CheckFailed(f"wrong live profile listing: {row}")
        if dedicated:
            # Deliberately kill inside the NEXT transaction. Both identities are still live.
            self.order(self.server, op="interrupt_save", who="Ben", value=44)
            self.wait_line(self.server, lambda line: line == "NET STAGING")
            self.server.kill()
            first.kill()
            second.kill()
        else:
            # Leave through the pause menu's Quit button like a player, not the stop file.
            second.stopping = True
            second.order += 1
            order = second.directory / f"order-{second.order}"
            order.with_suffix(".tmp").write_text(json.dumps({"op": "quit_client"}))
            order.with_suffix(".tmp").replace(order)
            while not second.exited:
                self.next_line()
            self.pose(self.server, [first_name])
            self.server.stopping = True
            self.order(self.server, op="quit_host", value=51)
            saved["inventories"][first_name]["wallet"] = 51
        while not self.server.exited:
            self.next_line()
        self.start(dedicated, restart=True, world=world,
                   host_identity=None if dedicated else original_server)
        owner = self.fixture("Ada", "client", first) if dedicated else self.server
        _, single = self.state(owner, [first_name])
        if single[first_name] != roster[first_name]:
            raise CheckFailed("first restored identity changed")
        self.sample(owner, lambda s: s["inventory_ready"] and s["epoch"] > 0)
        later = self.fixture("Ben", "client", second)
        if self.state(later, names)[1] != roster:
            raise CheckFailed("second restored identity changed")
        remote_names = names if dedicated else ["Ben"]
        for name in remote_names:
            if later.peer_ids[name] == second.peer_ids[name]:
                raise CheckFailed(f"{name}: expected a fresh peer ID after restart")
        for role, name in ((owner, first_name), (later, "Ben")):
            result = self.sample(role, lambda s: s["inventory_ready"] and len(s["actors"]) == 2
                                 and s["open"] and not s["loose"])
            if (saved["inventories"][name] != result["inventories"][name]
                    or math.dist(result["actors"][name], saved["actors"][name]) > 0.15):
                raise CheckFailed(f"{name}: restart changed holdings or placement: "
                                  f"{saved['actors'][name]} -> {result['actors'][name]}")
        if not dedicated:
            self.carry_on_restart(later)
        if dedicated:
            self.order(self.server, op="wallet", who="Ben", value=61)
            self.stop(later)
            self.pose(self.server, [first_name])
            self.server.stopping = True
            owner.expected_failure = "Server disconnected"
            (world_dir / "stop.request").touch()
            self.wait_line(self.server, lambda line: line == "NET STOP OK")
            owner.kill()
            while not self.server.exited:
                self.next_line()
            self.start(True, restart=True, world=world)
            returned = self.fixture("Ben", "client", second)
            self.state(returned, ["Ben"])
            self.sample(returned, lambda s: s["inventories"].get("Ben", {}).get("wallet") == 61)
            self.stop(returned)
            self.pose(self.server, [])
            (world_dir / "rebind.request").write_text(f"{roster['Ben']} {roster[first_name]} force")
            self.wait_line(self.server, lambda line: line.startswith("NET REBIND OK "))
            moved = self.fixture("Ada", "client", first)
            self.state(moved, ["Ada"])
            self.sample(moved, lambda s: s["inventories"].get("Ada", {}).get("wallet") == 61)
            self.stop(moved)
            self.order(self.server, op="fail_final_write")
            self.server.expected_exit = 1
            self.server.stopping = True
            (world_dir / "stop.request").touch()
            self.wait_line(self.server, lambda line: line.startswith("NET FINAL SAVE "))
            while not self.server.exited:
                self.next_line()
        print("PASS world restart and offline profile", "dedicated" if dedicated else "listen")

    def menus(self):
        self.port = 17777 if self.file_transport else available_port()
        if self.file_transport:
            self.bus = self.directory / "menu-bus"
            self.bus.mkdir()
        self.server = self.fixture("Host", "menu")
        client = self.fixture("Ada", "menu", expected_failure="Kicked by host")

        def event(role, prefix):
            return self.wait_line(role, lambda line: line.startswith(prefix))

        def click(role, action):
            pending = role.directory / "menu.pending"
            pending.write_text(action)
            pending.rename(role.directory / "menu.request")

        def check_roster(role, count, level=None):
            click(role, "pause")
            expected = count - 1 if role is self.server else 0
            event(role, f"NET KICK BUTTONS {expected}")
            rows = json.loads(event(role, "NET MENU ROSTER ")[16:])
            if len(rows) != count or any(not row["level"] for row in rows):
                raise CheckFailed(f"incomplete menu roster: {rows}")
            if level and any(row["level"] != level for row in rows):
                raise CheckFailed(f"expected {level} as the roster display name: {rows}")

        event(self.server, "NET MAIN")
        event(client, "NET MAIN")
        click(self.server, "host")
        event(self.server, "NET MENU PLAYING")
        click(client, "join")
        first = event(client, "NET MENU PLAYING")
        check_roster(client, 2)
        click(client, "leave")
        event(client, "NET MAIN")
        click(client, "join")
        if event(client, "NET MENU PLAYING") != first:
            raise CheckFailed("identity changed on rejoin")
        check_roster(self.server, 2)
        click(self.server, "kick")
        event(self.server, "NET HOST KICK confirmed")
        event(client, "NET MAIN Kicked by host")
        click(client, "join")
        if event(client, "NET MENU PLAYING") != first:
            raise CheckFailed("identity changed after kick")
        check_roster(client, 2)
        client.expected_failure = "Server disconnected"
        click(self.server, "leave")
        event(client, "NET MAIN Server disconnected")
        event(self.server, "NET MAIN")
        click(self.server, "host")
        event(self.server, "NET MENU PLAYING")
        check_roster(self.server, 1)
        click(self.server, "leave")
        event(self.server, "NET MAIN")
        click(self.server, "solo")
        event(self.server, "NET SOLO READY")
        self.stop(self.server)

        # A direct SceneTree.quit() tears down a live Laboratory and its visible roster.
        self.server = self.fixture("QuitHost", "menu")
        event(self.server, "NET MAIN")
        click(self.server, "host-lab")
        event(self.server, "NET MENU PLAYING")
        click(client, "join")
        event(client, "NET MENU PLAYING")
        check_roster(self.server, 2, level="Laboratory")
        self.server.stopping = True
        click(self.server, "quit-tree")
        while not self.server.exited:
            self.next_line()

        self.stop(client)
        self.start(dedicated=True, world="menu-dedicated")
        client = self.fixture("Ada", "menu", expected_failure="Kicked by host")
        event(client, "NET MAIN")
        click(client, "join")
        event(client, "NET MENU PLAYING")
        world = self.directory / "world/worlds/menu-dedicated"
        (world / "list.request").touch()
        row = json.loads(event(self.server, "NET CONNECTED ").removeprefix("NET CONNECTED "))
        if row["display_name"] != "Ada" or not row["player_id"]:
            raise CheckFailed(f"operator list is missing the connected client: {row}")
        (world / "kick.request").write_text("unknown")
        event(self.server, "NET KICK Does not exist")
        (world / "kick.request").write_text("Ada")
        event(self.server, "NET KICK OK")
        event(client, "NET MAIN Kicked by host")
        click(client, "solo")
        event(client, "NET SOLO READY")
        self.stop(client)
        print("PASS menu rejoin, live roster, host kick, host restart, solo, tree shutdown and dedicated kick")

    @staticmethod
    def prediction_enabled():
        return all(os.getenv(key) != "0" for key in ("COGITO_AUTHORITY_MOVEMENT", "COGITO_OWNER_PREDICTION"))

    def prediction_arena(self, dedicated):
        self.start(dedicated)
        driver = self.fixture("Ada", "client", extra=("--prediction-probe", "true"))
        self.state(driver, ["Ada"] if dedicated else ["Host", "Ada"])
        viewers = [self.server, driver]
        names = ["Host", "Ada"]
        if dedicated:
            other = self.fixture("Ben", "client")
            names = ["Ada", "Ben"]
            self.state(other, names)
            viewers.append(other)
        self.stationary(driver, names)
        self.drive(driver, "Ada", names, viewers)
        self.order(driver, op="probe_crouch")
        for action in ("walk", "crouch"):
            line = self.wait_line(driver, lambda s: s.startswith("NET PREDICTION "))
            result = json.loads(line.removeprefix("NET PREDICTION "))
            moved = result["delta"] > 0.001
            if result["action"] != action or not result["same_pose"] or moved != self.prediction_enabled():
                raise CheckFailed(f"same-tick {action} in process arena: {result}")
            print("PR3 PROCESS", "dedicated" if dedicated else "listen", json.dumps(result))
        sample = self.pose(driver, names)
        if sample["predicted"] != self.prediction_enabled():
            raise CheckFailed(f"owner prediction at destination {sample['predicted']}")
        if self.pose(self.server, names)["predicted"]:
            raise CheckFailed("authority allocated owner prediction")
        for role in reversed(viewers):
            self.stop(role)
        print("PASS prediction arena:", "dedicated" if dedicated else "listen")

    def prediction_route(self, topology, route):
        metrics = self.measure(1, 16, 3, route, topology)
        if route == "plate_walk" and (not metrics["pressed"] or metrics["travel_z"] < 1.6):
            raise CheckFailed(f"failed to walk onto the Laboratory plate: {metrics}")
        if route == "barrel_graze" and metrics["travel_z"] < 2:
            raise CheckFailed(f"failed to graze the Laboratory barrel: {metrics}")
        if metrics["hard_resets"] or metrics["suspensions"]:
            raise CheckFailed(f"prop contact interrupted the driver: {metrics}")

    def prediction_boundaries(self, dedicated):
        lobby = "res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn"
        lab = "res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn"
        extra = ("--travel", "boundaries")
        enabled = self.prediction_enabled()
        self.deadline = time.monotonic() + self.timeout_seconds
        self.port = 17777 if self.file_transport else available_port()
        if self.file_transport:
            self.bus = self.directory / f"bus-{self.role_count}"
            self.bus.mkdir()
        self.server = self.fixture("Host", "authority" if dedicated else "host", extra=extra,
                                   world="boundary-dedicated" if dedicated else "boundary-listen")
        self.wait_line(self.server, lambda line: line.startswith("NET READY"))
        owner = self.fixture("Ada", "client", extra=extra)
        roles = [self.server, owner]
        if dedicated:
            roles.append(self.fixture("Ben", "client", extra=extra))
        for role in roles:
            self.sample(role, lambda s: len(s["actors"]) == 2)
            self.order(role, op="lane")
        self.order(self.server, op="lane_start", who="Ada")
        self.sample(owner, lambda s: abs(s["actors"]["Ada"][2] - 50.801) < 0.005
                    and s["predicting"] == enabled)
        self.order(owner, op="route")
        end = self.sample(owner, lambda s: "route" in s and (
            (s["route"][-1] and s["route_rest"]) or s["route"][0] > 600))
        route = end["route"]
        if route[1] < 0.55 or not all(route[2:]) or not end["route_rest"]:
            raise CheckFailed(f"stairs, slide and slide-jump trace {route}")
        seated = self._use_lobby_chair(owner, enabled)
        self.order(owner, op="volume_input", phase="drop")
        self.order(self.server, op="drop_start", who="Ada")
        for role in roles:
            self.sample(role, lambda s: s["modes"].get("Ada") == "ROLLING"
                        and (role is not owner or s["predicting"] == enabled))
        self.sample(owner, lambda s: s["modes"]["Ada"] == "IDLE")
        self._ride_lobby_lift(roles, owner, enabled)
        self.sample(owner, lambda s: s["predicting"] == enabled)
        self.order(owner, op="pending_ui")
        self.wait_line(owner, lambda line: line == "NET NS2 UI true pending=1")
        self.order(self.server, op="cross_pending", who="Ada")
        self.wait_line(owner, lambda line: line.startswith("NET NS2 CANCEL inventory/") and line.endswith(" Travel"))
        destination = self.sample(owner, lambda s: s["local"] == lab and s["predicting"] == enabled)
        print("NS2 PROCESS UI pending=1, travel cancelled=1, destination prediction =", enabled, flush=True)
        authority = self.sample(self.server, lambda s: s["actors"].get("Ada", [""])[0] == lab)
        if authority["controller"] or destination["seated"]:
            raise CheckFailed("Unexpected controller on authority or destination attachment")
        observer = roles[-1] if dedicated else self.server
        self.sample(observer, lambda s: s["local"] == lobby)
        print("PR4 PROCESS", "dedicated" if dedicated else "listen", json.dumps({
            "route": route, "seat_suspensions": seated.get("suspensions", {}),
            "destination_suspensions": destination.get("suspensions", {}),
            "destination_predicted": destination["predicting"]}), flush=True)
        self.order(self.server, op="cross", who="Ben" if dedicated else "Host")
        self.sample(observer, lambda s: s["local"] == lab and "Ada" in s["actors"])
        self.order(owner, op="volume_input", phase="idle")
        self.order(self.server, op="ladder_start", who="Ada")
        climb = self._volume_motion(roles, owner, "LADDER_CLIMBING", "climb", 0.35, enabled)
        self.order(owner, op="volume_input", phase="idle")
        self.order(self.server, op="water_start", who="Ada")
        dive = self._volume_motion(roles, owner, "SWIMMING", "dive", -0.25, enabled)
        rise = self._volume_motion(roles, owner, "SWIMMING", "rise", 0.30, enabled)
        print("PR6 PROCESS", "dedicated" if dedicated else "listen",
              json.dumps({"climb_m": climb, "dive_m": dive, "rise_m": rise}), flush=True)
        self.order(owner, op="volume_input", phase="idle")
        self.order(self.server, op="ledge_start", who="Ada")
        self.sample(owner, lambda s: abs(s["actors"]["Ada"][1] + 24.825) < 0.06
                    and s["modes"]["Ada"] == "IDLE" and s["predicting"] == enabled)
        self.order(owner, op="volume_input", phase="ledge")
        for role in roles:
            self.sample(role, lambda s: s["modes"].get("Ada") == "LEDGE_CLIMBING"
                        and (role is not owner or s["predicting"] == enabled))
        self.sample(owner, lambda s: s["actors"]["Ada"][2] > 2.68)
        self.order(owner, op="volume_input", phase="drop")
        self.sample(self.server, lambda s: s["modes"]["Ada"] == "IDLE"
                    and s["actors"]["Ada"][2] > 2.75)
        print("PR7 PROCESS", "dedicated" if dedicated else "listen",
              "climb and landing roll seen on all peers; predicting =", enabled, flush=True)
        for role in reversed(roles):
            self.stop(role)

    def _use_lobby_chair(self, owner, enabled):
        def at_chair(s):
            _, x, y, _ = s["actors"]["Ada"]
            return abs(x - 4) < 0.05 and abs(y - 50.801) < 0.01

        self.order(self.server, op="chair_start", who="Ada")
        # The owner's predicted landing can precede the server's seat posture check.
        self.sample(self.server, lambda s: at_chair(s) and s["grounded"]["Ada"]
                    and s["modes"]["Ada"] == "IDLE")
        self.sample(owner, lambda s: at_chair(s) and s["route_rest"])
        chair = "CogitoSittable2/BasicInteraction"
        self.use(owner, chair)
        seated = self.sample(owner, lambda s: s["seated"] and s["predicting"] == enabled)
        self.use(owner, chair)
        self.sample(owner, lambda s: not s["seated"] and s["predicting"] == enabled)
        return seated

    def _ride_lobby_lift(self, roles, owner, enabled):
        self.order(owner, op="volume_input", phase="idle")
        self.order(self.server, op="lift_start", who="Ada")
        starts = {}
        for role in roles:
            staged = self.sample(role, lambda s: abs(s["actors"]["Ada"][1] + 4.167) < 0.05
                                 and s["modes"]["Ada"] == "IDLE"
                                 and (role is not owner or s["predicting"] == enabled))
            starts[role] = staged["lift"]
            role.samples.clear()
        listen = len(roles) == 2
        if listen:
            self.order(self.server, op="lift_start", who="Host", passenger=True)
        for direction, end_height in ((1, 2.614), (-1, 0.0)):
            for role in roles:
                self.order(role, op="lift_watch", direction=direction)
            operator = self.server if listen and direction < 0 else owner
            self.order(operator, op="lift_switch")
            for role in roles:
                row = self.sample(role, lambda s: s["lift_probe"]["distance"] > 0.35)["lift_probe"]
                print("RC LIFT PROCESS", role.directory.name, direction, row, flush=True)
                if row["peak"] > 1.25 or row["back"] < -0.001 or row["frames"] < 4:
                    raise CheckFailed(f"lift start, {role.directory.name}, direction {direction}: {row}")
                self.sample(role, lambda s: abs(s["lift"] - end_height) < 0.001)
            if listen:
                self.sample(self.server, lambda s: abs(s["actors"]["Host"][2] - end_height - 0.90) < 0.05)
        for role in roles:
            role.samples.clear()
        self.order(owner, op="lift_switch")

        def riding(sample, role, distance):
            return (abs(sample["lift"] - starts[role]) > distance
                    and abs(sample["actors"]["Ada"][2] - sample["lift"] - 0.90) < 0.16
                    and sample["modes"]["Ada"] == "IDLE"
                    and (role is not owner or sample["predicting"] == enabled))

        self.sample(owner, lambda s: riding(s, owner, 1.85) and 1.85 < s["lift"] < 2.36)
        self.order(owner, op="volume_input", phase="lift_jump")
        heights = []
        for role in roles:
            # A turn consuming another process's output may span the whole jump.
            # Inspect this role's samples from the switch instead of its newest row.
            while not any(s["modes"].get("Ada") == "JUMPING"
                          and s["actors"]["Ada"][2] > s["lift"] + 1.04
                          and (role is not owner or s["predicting"] == enabled)
                          for s in role.samples):
                self.next_line()
            ride = next((s for s in role.samples if riding(s, role, 0.3)), None)
            if ride is None:
                raise CheckFailed(f"{role.directory.name}: no attached rider during lift travel")
            heights.append(ride["actors"]["Ada"][2])
        self.sample(self.server, lambda s: s["actors"]["Ada"][1] < -5.35)
        self.order(owner, op="volume_input", phase="idle")
        print("PR8 PROCESS Lobby ride and jump", heights, "prediction =", enabled, flush=True)

    def _volume_motion(self, roles, owner, mode, phase, travel, enabled):
        # Require a committed mode on the authority, the owner and the observing window.
        starts = []
        for role in roles:
            pose = self.sample(role, lambda s: s["modes"].get("Ada") == mode
                               and (role is not owner or s["predicting"] == enabled))
            starts.append(pose["actors"]["Ada"][2])
        self.order(owner, op="volume_input", phase=phase)
        deltas = []
        for role, height in zip(roles, starts):
            pose = self.sample(role, lambda s: s["modes"].get("Ada") == mode
                               and (s["actors"]["Ada"][2] - height) / travel >= 1
                               and (role is not owner or s["predicting"] == enabled))
            deltas.append(round(pose["actors"]["Ada"][2] - height, 4))
        return deltas

    def ns1(self):
        lobby = "res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn"
        lab = "res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn"
        extra = ("--travel", "ns1")
        self.port = 17777 if self.file_transport else available_port()
        if self.file_transport:
            self.bus = self.directory / "bus"
            self.bus.mkdir()
        self.server = self.fixture("Host", "authority", extra=extra)
        self.wait_line(self.server, lambda line: line.startswith("NET READY"))
        owner = self.fixture("Ada", "client", extra=extra)
        self.sample(owner, lambda s: s["local"] == lobby)
        self.order(owner, op="volume_input", phase="idle")
        self.order(self.server, op="lift_start", who="Ada")
        viewer = self.fixture("Ben", "client", extra=extra)
        start = self.sample(viewer, lambda s: "Ada" in s["actors"] and s["local"] == lobby
                            and abs(s["actors"]["Ada"][2] - 0.90) < 0.02)
        binding = start["binding"]
        for direction in (1, -1):
            if direction < 0:
                self.order(self.server, op="cross", who="Ben")
                self.sample(viewer, lambda s: s["local"] == lab and "Ada" not in s["actors"])
                self.order(self.server, op="cross", who="Ben")
                self.sample(viewer, lambda s: s["local"] == lobby and s["binding"] != binding
                            and "Ada" in s["actors"] and s["observation"] >= 0)
            viewer.samples.clear()
            self.order(owner, op="lift_switch")
            endpoint = 2.614 if direction > 0 else 0.0
            self.sample(viewer, lambda s: abs(s["lift"] - endpoint) < 0.002)
            moving = [s for s in viewer.samples if 0.15 < s["lift"] < 2.45 and "Ada" in s["actors"]]
            if len(moving) < 8:
                raise CheckFailed(f"insufficient moving rider observations: {len(moving)}")
            errors = [abs(s["actors"]["Ada"][2] - start["actors"]["Ada"][2]
                          - s["mesh_y"] + start["mesh_y"]) for s in moving]
            marker = max(abs(s["marker_y"] - start["marker_y"] - s["mesh_y"] + start["mesh_y"])
                         for s in moving)
            ticks = [s["observation"] for s in moving]
            p95 = percentiles(errors)["p95"]
            print(f"NS1 lift direction={direction} samples={len(moving)} rider_p95_m={p95}"
                  f" marker_max_m={marker:.5f}", flush=True)
            if ticks != sorted(ticks) or p95 > 0.02 or marker > 0.002:
                raise CheckFailed("room observation disagreement on the Lobby lift")
        print("PASS NS1 late observer, independent return, rider, platform mesh and switch marker")

    def ns3(self):
        extra = ("--travel", "ns3")
        self.port = 17777 if self.file_transport else available_port()
        if self.file_transport:
            self.bus = self.directory / "bus"
            self.bus.mkdir()
        self.server = self.fixture("Host", "authority", extra=extra)
        self.wait_line(self.server, lambda line: line.startswith("NET READY"))
        owner = self.fixture("Ada", "client", extra=extra)
        self.sample(owner, lambda s: "panel_x" in s and "Ada" in s["actors"])
        self.order(self.server, op="scripted", action="start", who="Ada")
        self.order(self.server, op="scripted", action="weight")
        self.order(owner, op="volume_input", phase="walk_panel")
        self.sample(self.server, lambda s: s["pressed"] and 8.2 < s["actors"]["Ada"][3] < 8.55)
        self.order(self.server, op="scripted", action="panel_open")
        passing = self.sample(self.server, lambda s: s["actors"]["Ada"][3] < 7.9)
        if not 8.2 < passing["panel_x"] < 10:
            raise CheckFailed(f"panel was not moving during crossing: {passing}")
        self.sample(self.server, lambda s: s["occupants"] == 2)
        self.sample(self.server, lambda s: s["occupants"] == 1 and s["actors"]["Ada"][3] < 3.3)
        self.order(owner, op="volume_input", phase="idle")
        self.sample(owner, lambda s: s["pressed"] and s["cap_gap"] < 0.001)
        self.order(self.server, op="scripted", action="board", who="Ada")
        guest = self.fixture("Ben", "client", extra=extra)
        self.sample(guest, lambda s: "Ben" in s["actors"] and s["pressed"])
        self.order(self.server, op="scripted", action="board", who="Ben")
        self.sample(self.server, lambda s: all(s["grounded"].get(n) for n in ("Ada", "Ben"))
                    and all(s["actors"][n][1] > 13 for n in ("Ada", "Ben")))
        self.order(self.server, op="scripted", action="lift_up")
        top = self.sample(self.server, lambda s: s["lift_y"] > 1.35)
        self.order(self.server, op="scripted", action="lift_down")
        down = self.sample(self.server, lambda s: s["boundary"] > top["boundary"] and s["lift_y"] < 1.2)
        for peer in (owner, guest):
            pose = self.sample(peer, lambda s: s["boundary"] == down["boundary"] and s["lift_y"] < 1.2)
            if max(abs(a-b) for a, b in zip(pose["heights"], down["heights"])) > 0.0001:
                raise CheckFailed(f"lift reversal at {down['boundary']}: {pose['heights']}")
        for name in ("Ada", "Ben"):
            if abs(down["actors"][name][2] - down["lift_y"] - 1.0) > 0.06:
                raise CheckFailed(f"lost rider {name}: {down}")
        print("PASS NS3 moving panel, occupied plate, late rider and two-rider reversal",
              down["boundary"], down["heights"], flush=True)

    def ns4a(self):
        extra = ("--travel", "ns4a")
        self.port = 17777 if self.file_transport else available_port()
        if self.file_transport:
            self.bus = self.directory / "bus"
            self.bus.mkdir()
        self.server = self.fixture("Server", "authority", extra=extra)
        self.wait_line(self.server, lambda line: line.startswith("NET READY"))
        owner = self.fixture("Ada", "client", extra=extra)
        self.sample(owner, lambda s: "Ada" in s["actors"] and "Upper" in s)
        for fixture, body in (("stack", "Upper"), ("single", "Single"), ("overflow", "Bridge")):
            self.order(self.server, op="contact", action=fixture)
            start = self.sample(self.server, lambda s: s["grounded"].get("Ada")
                                and abs(s["actors"]["Ada"][1] - s[body][0]) < 0.25)
            if fixture == "overflow":
                if self.prediction_enabled():
                    full = self.sample(owner, lambda s: s.get("overflow", 0) > 0
                                       and len(s["members"]) == 4)
                    print(f"NS4 overflow: members=4 overflow={full['overflow']}", flush=True)
                continue
            axis = 1 if fixture == "stack" else 0
            action = "lift" if fixture == "stack" else "push"
            self.order(self.server, op="contact", action=action)
            end = self.sample(self.server, lambda s: s[body][axis] - start[body][axis] >
                              (0.65 if fixture == "stack" else 0.04))
            rider = end["actors"]["Ada"][axis + 1] - start["actors"]["Ada"][axis + 1]
            travel = end[body][axis] - start[body][axis]
            print(f"NS4 {fixture}: body={travel:.4f} rider={rider:.4f}", flush=True)
            if abs(rider-travel) > 0.02 and self.prediction_enabled():
                raise CheckFailed(f"{fixture}: rider {rider}, support {travel}")
            if fixture == "stack":
                horizontal = end[body][0] - start[body][0]
                carried = end["actors"]["Ada"][1] - start["actors"]["Ada"][1]
                print(f"NS4 stack horizontal: body={horizontal:.4f} rider={carried:.4f}", flush=True)
                if horizontal < 0.025 or (self.prediction_enabled() and abs(carried-horizontal) > 0.02):
                    raise CheckFailed(f"lower crate push: upper {horizontal}, rider {carried}")
        if self.prediction_enabled():
            pose = self.sample(owner, lambda s: s["predicting"] and s.get("overflow", 0) > 0)
            if any(pose.get("suspensions", {}).get(r) for r in ("dynamic_support", "unsupported_contact")):
                raise CheckFailed(f"contact suspension: {pose}")
        print("PASS NS4a box, moving stack and bounded overflow", flush=True)

    def ns4b(self, rtt):
        extra = ("--travel", "ns4b")
        self.deadline = time.monotonic() + self.timeout_seconds
        self.port = 17777 if self.file_transport else available_port()
        if self.file_transport:
            self.bus = self.directory / f"bus-{rtt}"
            self.bus.mkdir()
        solid = rtt == 150
        server_args = (*extra, "--solid-players", str(solid).lower())
        self.server = self.fixture("Server", "authority", extra=server_args, world=f"world-{rtt}")
        self.wait_line(self.server, lambda line: line.startswith("NET READY"))
        owner = self.fixture("Ada", "client", extra=extra)
        self.sample(owner, lambda s: "hp" in s)
        for peer in (owner, self.server):
            self.order(peer, op="impair", rtt=rtt)
        for route in ("moving_ledge", "npc_brush", "explosion", "player_approach", "fall_lethal"):
            if route == "player_approach":
                blocker = self.fixture("Bo", "client", extra=extra)
                self.sample(blocker, lambda s: "Bo" in s["actors"])
                self.order(self.server, op="external", action="player_block", who="Bo")
                self.sample(owner, lambda s: abs(s["actors"].get("Bo", ["", 0])[1] + 12) < 0.1)
            self.order(self.server, op="external", action=route)
            self.order(owner, op="external_measure")
            if route == "moving_ledge":
                self.sample(owner, lambda s: abs(s["actors"]["Ada"][3] + 1.4) < 0.1)
                self.order(owner, op="volume_input", phase="bank")
                self.sample(self.server, lambda s: s["modes"]["Ada"] == "LEDGE_CLIMBING")
                self.order(self.server, op="external", action="move_lip")
                self.sample(self.server, lambda s: s["lip_x"] > 0.15 and
                            s["actors"]["Ada"][2] > 2 and s["modes"]["Ada"] != "LEDGE_CLIMBING")
                self.order(owner, op="volume_input", phase="idle")
            elif route == "npc_brush":
                self.sample(owner, lambda s: s["actors"]["Ada"][1] < -22)
                self.order(owner, op="volume_input", phase="walk_panel")
                hit = self.sample(self.server, lambda s: s["actors"]["Ada"][3] < -3.0
                                  and s["npc_x"] > -22.93)
                self.order(owner, op="volume_input", phase="idle")
                if hit["actors"]["Ada"][3] < hit["npc_z"]:
                    raise CheckFailed(f"passed through NPC: {hit}")
            elif route == "explosion":
                start = self.sample(self.server, lambda s: s["grounded"]["Ada"]
                                    and abs(s["actors"]["Ada"][1] - s["crate_x"]) < 0.1)
                self.order(self.server, op="external", action="blast")
                self.sample(self.server, lambda s: s["hp"] == start["hp"] - 6
                            and s["crate_x"] > start["crate_x"] + 0.02)
            elif route == "player_approach":
                self.order(owner, op="volume_input", phase="walk_panel")
                self.sample(owner, lambda s: s["external"]["ticks"] >= 75)
                hit = self.order(owner, op="volume_input", phase="idle")
                for peer_pose in (hit, self.server.samples[-1]):
                    gap = peer_pose["actors"]["Ada"][3] - peer_pose["actors"]["Bo"][3]
                    if not (0.2 <= gap <= 0.95 if solid else gap < -0.5):
                        raise CheckFailed(f"solid players {solid}: gap {gap}")
                self.stop(blocker)
            else:
                self.sample(self.server, lambda s: s["dead"])
                self.sample(owner, lambda s: s["dead"])
            pose = self.sample(owner, lambda s: s["external"]["ticks"] >= 72)
            sample = pose["external"]
            stats = {k: percentiles(sample[k]) for k in ("errors_cm", "costs_us", "depths")}
            print(f"NS4b {route} RTT {rtt} {stats} suspensions={sample['suspensions']}", flush=True)
            if self.prediction_enabled() and route in ("explosion", "moving_ledge"):
                error = stats["errors_cm"]["p95"]
                limit = 2 if route == "moving_ledge" else (3.84 if rtt == 16 else math.inf)
                if error is None or error > limit:
                    raise CheckFailed(f"{route}: p95 {error} cm, limit {limit}")
            if any(sample["suspensions"].values()):
                raise CheckFailed(f"{route}: owner suspended {sample['suspensions']}")
        self.stop(owner)
        self.stop(self.server)
        print("PASS NS4b external contacts", flush=True)

    def ns5_corpse(self):
        self.start(dedicated=True, friendly_fire=False)
        a = self.fixture("Ada", "client")
        self.state(a, ["Ada"])
        b = self.fixture("Ben", "client")
        self.pose(b, ["Ada", "Ben"])
        self.order(self.server, op="stage_remains")
        settled = self.sample(self.server, lambda s: s["corpse_rest"] and len(s["corpse_bones"]) == 40)
        for role in (a, b):
            self.sample(role, lambda s: self.same_corpse(s, settled))
        self.order(self.server, op="npc_stage", place="drag_race", first="Ada", grip="DEF-hips")
        for role in (a, b):
            self.order(role, op="aim_at_grip")
            self.order(role, op="prepare_corpse", grip="DEF-hips")
        for role in (b, a):
            self.order(role, op="race")
        replies = [json.loads(self.wait_line(role, lambda s: s.startswith("NET RESULT ")).removeprefix("NET RESULT "))
                   for role in (a, b)]
        print("NS5 grip race", [(r["ok"], r.get("reason", "granted")) for r in replies])
        if sum(reply["ok"] for reply in replies) != 1:
            raise CheckFailed(f"corpse grab contention: {replies}")
        winner, other = (a, b) if replies[0]["ok"] else (b, a)
        self.sample(winner, lambda s: s["carrying"])
        self.order(winner, op="lift_grip")
        self.sample(other, lambda s: math.dist(s["corpse"], settled["corpse"]) > .10)
        if self.prediction_enabled():
            self.sample(winner, lambda s: s["predicted_bone"] == "DEF-hips")
            if other.samples[-1]["predicted_bone"]:
                raise CheckFailed("private grip on observer")
        self.order(winner, op="drop_grip")
        self.sample(winner, lambda s: not s["carrying"])
        rest = self.sample(self.server, lambda s: s["corpse_rest"])
        self.sample(other, lambda s: self.same_corpse(s, rest))
        name = "Ben" if other is b else "Ada"
        self.order(self.server, op="npc_stage", place="drag", first=name, grip="DEF-neck")
        self.order(other, op="aim_at_grip")
        self.order(other, op="drag_corpse", grip="DEF-neck")
        self.sample(other, lambda s: s["carrying"])
        self.order(other, op="lift_grip")
        if self.prediction_enabled():
            self.sample(other, lambda s: s["predicted_bone"] == "DEF-neck")
        self.sample(winner, lambda s: math.dist(s["corpse"], rest["corpse"]) > .10)
        print("PASS NS5 exclusive corpse grant, observer, rest and neck handover")
        for role in (a, b, self.server):
            self.stop(role)

    def ns6_purchase(self):
        self.start(dedicated=True)
        a = self.fixture("Ada", "client")
        self.state(a, ["Ada"])
        b = self.fixture("Ben", "client")
        self.pose(b, ["Ada", "Ben"])
        self.order(self.server, op="inventory_stage", place="start", first="Ada")
        self.combat(a, b, "Ada", "Ben")
        self.order(self.server, op="inventory_stage", place="last_item", first="Ada")
        for peer in (a, b):
            self.sample(peer, lambda s: s["stock"] == 1)
            self.order(peer, op="prepare_purchase")
            peer.events = deque(line for line in peer.events if not line.startswith("NET RESULT "))
        for peer in (a, b):
            self.order(peer, op="race")
        replies = [json.loads(self.wait_line(peer, lambda line: line.startswith("NET RESULT "))
                              .removeprefix("NET RESULT ")) for peer in (a, b)]
        if sum(reply["ok"] for reply in replies) != 1:
            raise CheckFailed(f"last vendor item: {replies}")
        result = self.sample(self.server, lambda s: s["stock"] == 0 and s["potion"])
        for peer, name, reply in zip((a, b), ("Ada", "Ben"), replies):
            expected = 15 if reply["ok"] else 20
            if result["inventories"][name]["wallet"] != expected:
                raise CheckFailed(f"wrong debit for {name}")
            self.sample(peer, lambda s: s["inventories"][name]["wallet"] == expected
                        and s["stock"] == 0 and s["potion"]
                        and "Health Potion" not in s["inventories"][name]["items"])
        print("PASS NS6 fire/reload, dart recovery and last vendor item", replies)
        for role in (a, b, self.server):
            self.stop(role)

    def heavy_pickup(self):
        self.start(False)
        client = self.fixture("Ada", "client", extra=("--prediction-probe", "true"))
        player, roster = self.state(client, ["Host", "Ada"])
        self.sample(client, lambda s: s["epoch"] > 0)
        stage = self.order(self.server, op="physics_stage", place="heavy", first="Ada")
        self.pose(self.server, roster, stage["tick"] + 8)
        self.sample(client, lambda s: s["predicted"] == self.prediction_enabled()
                    and math.dist(s["crate"], stage["crate"]) <= .001)
        for attempt in range(4):
            allowed = attempt == 3
            if allowed:
                buff = self.order(self.server, op="strength_potion", target=player)
                self.pose(self.server, roster, buff["tick"] + 8)
            self.use(client, "CarryBox/CarryableComponent", action="interact2",
                     reason=None if allowed else "You are too weak.", measure_preview=True)
            line = self.wait_line(client, lambda event: event.startswith("NET PICKUP "))
            probe = json.loads(line.removeprefix("NET PICKUP "))
            if (probe["active"] != self.prediction_enabled()
                    or probe["armed"] != (allowed and probe["active"])
                    or (not allowed and probe["metres"] > .001)):
                raise CheckFailed(f"pickup before/after strength potion: {probe}")
            print("PICKUP", "allowed" if allowed else "refused", probe, flush=True)
        self.sample(client, lambda s: s["carrying"])
        self.stop(client)
        self.stop(self.server)

    def flick_lab(self):
        if not self.prediction_enabled() or os.getenv("COGITO_AUTHORITY_MOVEMENT") == "0":
            raise CheckFailed("flick_lab requires authority movement and owner prediction")
        self.geometry_only = True
        try:
            self.measure(1, 150, 7, FLICK, "listen-client", barrel="barrel2")
        finally:
            self.geometry_only = False

    def flick(self, rtt, topology):
        self.measure(1, rtt, 7, FLICK, topology)
        self.measure(1, rtt, 11, "flick_release", topology)
        if self.prediction_enabled():
            self.measure(1, rtt, 6, GUI_FLICK, topology, barrel="barrel2")

    def ns0(self, rtt, routes):
        for route in routes:
            self.measure(2 if route == "shield" else 1, rtt,
                         7 if route in ("carry", "shield") else 3, route)

    def _carry_frames(self, clock, roles, relays, seconds):
        # Pace the two independent processes by completed physics ticks. The relay still
        # delivers real packets with its usual seeded delay, jitter and withheld turn.
        hz = 60
        for relay in relays:
            relay.begin_frames()
        start = time.monotonic()
        try:
            server, owner = roles
            last = (seconds + 1) * hz
            self.wait_line(owner, lambda line: line == "NET CARRY FRAME 1")
            for frame in range(1, last + 1):
                self.wait_line(server, lambda line: line == f"NET CARRY FRAME {frame}")
                now = start + frame / hz
                if frame == hz:
                    for relay in relays:
                        relay.meter(math.inf)
                for relay in relays:
                    relay.frame(now)
                (clock / f"P1-{frame}").touch()
                if frame < last:
                    self.wait_line(owner, lambda line: line == f"NET CARRY FRAME {frame + 1}")
                for relay in relays:
                    relay.frame(now)
                (clock / f"{server.directory.name.split('-', 1)[1]}-{frame}").touch()
        finally:
            for relay in relays:
                relay.meter(0)

    def measure(self, players, rtt, seconds, route, topology="dedicated", *, scene_filter=None,
                qualification=False, barrel=None):
        params = dict(scene_filter=scene_filter, qualification=qualification, barrel=barrel)
        offset = self.role_count
        try:
            return self._measure(players, rtt, seconds, route, topology, **params)
        except RegisteredFailure as first:
            # Preserve the route's peer IDs and leave later group members on their original seeds.
            attempts = [{"verdict": "FAIL", "assertion": str(first), "report": first.report.name}]
            print(f"FLAKY-RERUN attempt=1 FAIL {first.entry} {first.report}", flush=True)
            with tempfile.TemporaryDirectory(prefix="flick-gui-retry-") as work:
                retry = Scenario(Path(work), self.file_transport, role_offset=offset)
                try:
                    path = retry._measure(players, rtt, seconds, route, topology, **params)
                    attempts.append({"verdict": "PASS", "report": path.name})
                except Exception as second:  # Archive acquisition errors as well as assertion failures.
                    attempts.append({"verdict": "FAIL", "assertion": str(second),
                                     "report": retry.measurement_path.name if retry.measurement_path else None,
                                     "tails": {r.directory.name: list(r.tail) for r in retry.roles}})
                finally:
                    for role in reversed(retry.roles):
                        role.kill()
            journal = first.report.with_suffix(".rerun.json")
            journal.write_text(json.dumps({"signature": first.entry, "attempts": attempts}, indent=2) + "\n")
            print(f"FLAKY-RERUN attempt=2 {attempts[1]['verdict']} {journal}", flush=True)
            if attempts[1]["verdict"] == "PASS":
                # Registered open defect: one exact-signature rerun may pass; both attempts stay archived.
                return Path(attempts[1]["report"]) if retry.measurement_path is None else retry.measurement_path
            raise CheckFailed(f"{first} (diagnostic rerun {attempts[1]['verdict']}, {journal})") from first

    def _measure(self, players, rtt, seconds, route, topology, *, scene_filter, qualification, barrel):
        offset = self.role_count
        targeted = route in (*PROP_ROUTES, "sofa")
        reports = []
        scenes = ("COGITO_4_Laboratory",) if targeted else ("COGITO_4_Laboratory", "COGITO_3_Lobby")
        reference = None
        if route in (*RELEASE_ROUTES, "shield", FLICK, *RENDER_ROUTES):
            reference = offline_grip(route, seconds, self.directory, barrel)
            scenes = ({"carry": "grip_room", "shield": "grip_room",
                       **dict.fromkeys(PICKUP_ROUTES, "pickup_room"),
                       "throw_battery": "throw_battery_room"}.get(route, "flick_room"),)
        elif route == "fire":
            scenes = ("grip_room",)
        elif route == "sofa":
            scenes = ("COGITO_3_Lobby",)
        if barrel:
            scenes = ("COGITO_4_Laboratory",)
        if scene_filter:
            scenes = (scene_filter,)
        for scene in scenes:
            self.timeout_seconds = 90 + seconds + 6 * players
            self.deadline = time.monotonic() + self.timeout_seconds
            self.port = 17777 if self.file_transport else available_port()
            if self.file_transport:
                self.bus = self.directory / f"{scene}-{self.role_count}"
                self.bus.mkdir()
            path = (f"res://tests/net/{scene}.tscn" if not scene.startswith("COGITO_")
                    else f"res://addons/cogito/DemoScenes/{scene}.tscn")
            extra = ("--measure-scene", path,
                     "--players", str(players), "--rtt", str(rtt), "--seconds", str(seconds),
                     "--measure-route", route, "--topology", topology)
            if barrel:
                extra += ("--barrel", barrel)
            if qualification:
                extra += ("--qualify", str(qualification))
            clock = None
            if route in (*RELEASE_ROUTES, FLICK, *RENDER_ROUTES):
                clock = self.directory / f"clock-{self.role_count}"
                clock.mkdir()
                extra += ("--carry-clock", str(clock))
            role = "authority" if topology == "dedicated" else "host"
            label = "Server" if topology == "dedicated" else "Host"
            self.server = self.fixture(label, role, extra=extra, world=f"{scene}-{self.role_count}")
            self.wait_line(self.server, lambda s: s.startswith("NET READY"))
            port = self.port
            clients, relays = [], []
            with contextlib.ExitStack() as cleanup:
                for index in range(players):
                    if not self.file_transport:
                        relay = DelayRelay(port)
                        relays.append(relay)
                        cleanup.callback(relay.close)
                        relay.profile(rtt, carry=clock is not None)
                        self.port = relay.port
                    client = self.fixture(f"P{index+1}", "client", extra=extra)
                    clients.append(client)
                    if relays and route == "carry":
                        relay.withhold_downstream = client.directory / "withhold-downstream"
                    self.wait_line(client, lambda s: s.startswith("NET STATE "))
                roles = [self.server, *clients]
                for role in roles:
                    self.wait_line(role, lambda s: s == "NET MEASURE READY")
                if not clock:
                    time.sleep(1)  # drain spawn baselines and the rider's placement correction
                    for relay in relays:
                        relay.meter(seconds)
                for role in roles:
                    (role.directory / "measure").touch()
                if clock:
                    self._carry_frames(clock, roles, relays, seconds)
                def result(role):
                    line = self.wait_line(role, lambda s: s.startswith("NET MEASURE RESULT "))
                    return json.loads(line.removeprefix("NET MEASURE RESULT "))
                server = result(self.server)
                owners = []
                for i, client in enumerate(clients):
                    data = result(client)
                    if i == 0:
                        first_client = data
                    if clock:
                        # The solo comparison requires one authority step for each input,
                        # including the approach and release. A repeated ack can move twice.
                        first = data["first_sequence"]
                        applied = [seq - first for _, seq, *_ in server["grip"]
                                   if first <= seq <= first + 300]
                        if applied != list(range(301)):
                            raise CheckFailed(f"carry authority command history: {applied}")
                    if relays:
                        up, down = relays[i].payload
                        if relays[i].meter_error:
                            raise CheckFailed(relays[i].meter_error)
                        duration = data["seconds"] if clock else seconds
                        data["sent_Bps"], data["received_Bps"] = up / duration, down / duration
                    if data["predictor_installed"] != self.prediction_enabled():
                        raise CheckFailed(f"unexpected movement negotiation for P{i+1}")
                    if not data["checkpoint_bytes"] or min(data["sent_Bps"], data["received_Bps"]) <= 0:
                        raise CheckFailed(f"missing owner checkpoint or traffic for P{i+1}")
                    if scene.endswith("Lobby") and route not in ("sofa", "sofa_support") and i == 0 and data["rider_travel_m"] < 0.2:
                        raise CheckFailed("Lobby owner did not ride the moving lift")
                    contacts = server["contacts"].get(f"P{i+1}", [])
                    for event in data["events"]:
                        if not event["collider"]:
                            event["collider"] = next((c["collider"] for c in contacts
                                                      if c["start"] <= event["tick"] <= c["end"]), "")
                    joined = joined_samples(server, data, f"P{i+1}")
                    if route in RELEASE_ROUTES:
                        joined.update(release=data["release"], server_release=server["release"])
                    if route in (FLICK, *RENDER_ROUTES):
                        if route in PICKUP_ROUTES:
                            joined["pickup_posts"] = data["pickup_posts"]
                        joined["authority_flick"] = flick_trace(server["flick"], data["first_sequence"])
                        joined["display_flick"] = flick_trace(data["flick"], data["first_sequence"])
                    if relays:
                        delay = relays[i].link[3]
                        joined["link_ms"] = [round(total / n, 3) if n else None for total, n in delay]
                    owners.append({
                        "memory_bytes": data["memory_bytes"],
                        "forced_us": percentiles(data["forced_us"]), "live_step_us": percentiles(data["live_us"]),
                        "forced_depth": percentiles(data["forced_depth"]),
                        "load_ticks": data["load_ticks"], "attempts": data["attempts"],
                        "traffic_bytes": relays[i].payload if relays else data["traffic_bytes"],
                        "admission_payload_bytes": relays[i].entry_payload if relays else data["admission_bytes"],
                        "retransmitted_payload_bytes": relays[i].retransmitted if relays else None,
                        "datagram_bytes": relays[i].datagram_bytes if relays else None,
                        "fragments": relays[i].fragments if relays else None,
                        **joined, "withheld_ticks": data["withheld_ticks"], "view_shots": data["view_shots"],
                        "client": f"P{i+1}", "predicted_ticks": data["predicted_ticks"], "up_Bps": data["sent_Bps"],
                        "down_Bps": data["received_Bps"], "checkpoint_B": data["checkpoint_bytes"],
                        "replay_per_tick_us": percentiles(data["replay_us"]),
                        "replay_per_command_us": percentiles(data["step_us"]),
                        "replay_per_correction_us": percentiles(data["corrections_us"]),
                        "depth": percentiles(data["depth"]), "correction_cm": percentiles(data["error_cm"]),
                        "matched_ack_cm": percentiles(data["ack_cm"]), "horizontal_m": round(data["walked_m"], 2),
                        "hard_resets": data["hard_resets"], "suspensions": data["suspensions"],
                        "contact_set": data.get("contact_set", {}),
                        "restore_causes": {k: percentiles(v, 12) for k, v in data["causes"].items()},
                        "resumes": data["resumes"], "replays_per_min": round(len(data["depth"]) * 60 / data["seconds"], 2),
                        "replay_pct": round(100 * len(data["depth"]) / data["predicted_ticks"], 3)
                        if data["predicted_ticks"] else None, "events": data["events"], "authority_contacts": contacts,
                        "camera_max_cm": data["camera_max_cm"], "owner_seconds": data["seconds"], "lift_m": round(data["rider_travel_m"], 3),
                    })
                if targeted:
                    result = server if topology == "listen-host" else first_client
                    metrics = {k: result[k] for k in ("travel_z", "rise", "camera_max_cm", "hard_resets", "suspensions")}
                    metrics.update(pressed=server["pressed"], prop_travel=server["prop_travel"], prop_rise=server["prop_rise"],
                                   replay=percentiles(result["depth"]), corrections=percentiles(result["error_cm"]),
                                   matched=percentiles(result["ack_cm"]))
                    print("PROP ROUTE", route, topology, rtt, json.dumps(metrics), flush=True)
                if self.prediction_enabled() and not all(c["predicted_ticks"] for c in owners):
                    raise CheckFailed(f"no predicted movement during the route in {scene}")
                duration = server["seconds"] if clock else seconds
                egress = (sum(r.payload[1] for r in relays) / duration if relays else server["sent_Bps"])
                reports.append({
                    "scene": scene, **({"barrel": barrel} if barrel else {}), "route": route, "topology": topology, "driver": metrics if targeted else None, "players": players, "rtt_ms": rtt, "seconds": server["seconds"],
                    "rewind_enabled": os.getenv("COGITO_LAG_COMPENSATION") != "0",
                    "rewind": rewind_summary(server["rewinds"]), "rewound_shots": server["rewinds"],
                    "offline_grip": reference, "shots": server["shots"], "wall_ticks": server["wall_ticks"], "throws": server["throws"],
                    "host_contacts": contact_membership(server, "Host") if topology != "dedicated" else None,
                    "transport": "file" if self.file_transport else "enet", "cpu": server["cpu"],
                    "logical_cpus": server["logical_cpus"], "physical_cores": physical_cores(), "affinity": sorted(os.sched_getaffinity(0))
                    if hasattr(os, "sched_getaffinity") else None, "godot": server["godot"],
                    "prediction_requested": os.getenv("COGITO_OWNER_PREDICTION") != "0",
                    "kernel_requested": os.getenv("COGITO_AUTHORITY_MOVEMENT") != "0",
                    "memory_bytes": server["memory_bytes"], "load_ticks": server["load_ticks"],
                    "entities": server["entities"], "server_tick_us": percentiles(server["ticks_us"]),
                    "worst_frame_interval_us": server["worst_interval_us"], "engine_peak_us": server["engine_peak_us"],
                    "server_egress_Bps": round(egress), "clients": owners,
                })
                for role in reversed(roles):
                    self.stop(role)
        if route in (FLICK, GUI_FLICK):
            for run in reports:
                run["source_sha256"] = fingerprint()
                run["engine_build"] = subprocess.check_output(
                    [os.getenv("GODOT_BIN", "godot"), "--version"], text=True, stderr=subprocess.DEVNULL).strip()
                run["command_order"] = {"role_offset": offset, "clock": "owner then authority",
                                        "file_profile_seed": 140} if self.file_transport else {
                                            "role_offset": offset, "clock": "owner then authority",
                                            "relay_seeds": [140, 141]}
        if qualification:
            return reports[0]
        try:
            for run in reports:
                run["geometry_only"] = self.geometry_only
                check_rc_route(run)
        except CheckFailed as exc:
            if route in (*RELEASE_ROUTES, FLICK, *RENDER_ROUTES):
                run["assertion_error"] = str(exc)
                self.measurement_path = report_measurements(reports, passed=False)
                if route == GUI_FLICK and (entry := flaky_entry(run, str(exc))):
                    raise RegisteredFailure(str(exc), self.measurement_path, entry) from exc
            raise
        self.measurement_path = report_measurements(reports)
        if route == GUI_FLICK:
            return self.measurement_path
        if targeted:
            return metrics

    def latency(self):
        self.timeout_seconds = 60
        self.deadline = time.monotonic() + self.timeout_seconds
        self.port = 17777 if self.file_transport else available_port()
        if self.file_transport:
            self.bus = self.directory / "bus"
            self.bus.mkdir()
        extra = ("--latency", "true")
        self.server = self.fixture("Authority", "authority", extra=extra)
        self.wait_line(self.server, lambda line: line.startswith("NET READY"))
        relay = None if self.file_transport else DelayRelay(self.port)
        with contextlib.ExitStack() as cleanup:
            if relay:
                cleanup.callback(relay.close)
                self.port = relay.port
            owner = self.fixture("Owner", "client", extra=extra)
            self.state(owner, ["Owner"])
            for rtt in (0, 16, 100, 150):
                if relay:
                    relay.profile(rtt)
                for action in ("walk", "jump", "crouch"):
                    trial = {"rtt": rtt, "action": action}
                    for role in (self.server, owner):
                        role.order += 1
                        path = role.directory / f"trial-{role.order}"
                        tmp = path.with_suffix(".tmp")
                        tmp.write_text(json.dumps(trial))
                        tmp.replace(path)
                        self.wait_line(role, lambda line: line == f"NET ARMED {role.order}")
                    phases = []
                    for role in (self.server, owner):
                        event = self.wait_line(role, lambda line: line.startswith("NET LATENCY "))
                        phases.append(json.loads(event.removeprefix("NET LATENCY ")))
                    authority, client = phases
                    if (authority["action"] != action or client["action"] != action
                            or authority["seq"] != client["seq"] or client["pose_ack"] < client["seq"]
                            or not authority["consume_tick"] <= authority["effect_tick"]
                            <= authority["capture_tick"] <= client["pose_tick"]
                            or client["sample_us"] > min(client["arrival_us"], client["render_us"])
                            or (not client["predicted"] and client["render_us"] < client["arrival_us"])
                            or client["predicted"] != self.prediction_enabled()):
                        raise CheckFailed(f"invalid latency phases {phases}")
                    up, down = ([total / count for total, count in relay.link[3]] if relay
                                else [phase["delivered_ms"] for phase in phases])
                    minimum = rtt * 0.5 - (10 if rtt >= 100 else 0)
                    if min(up, down) + 0.001 < minimum:
                        raise CheckFailed(f"early delivery at {rtt} ms RTT: {up=}, {down=}")
                    row = {**trial, **authority, **client, "up_ms": up, "down_ms": down}
                    print("PR0", "enet" if relay else "file", json.dumps(row), flush=True)
            self.stop(owner)
            self.stop(self.server)

    def travel_dedicated(self):
        self.travel(True)

    def travel_listen(self):
        self.travel(False)

    def residency_dedicated(self):
        self.travel(True, preload=True)

    def travel(self, dedicated, preload=False):
        lobby = "res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn"
        lab = "res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn"
        self.port = 17777 if self.file_transport else available_port()
        extra = ("--travel", "preload" if preload else "demo")

        def start(previous=None):
            if self.file_transport:
                self.bus = self.directory / f"bus-{self.role_count}"
                self.bus.mkdir()
            role = "authority" if dedicated else "host"
            self.server = self.fixture("Host", role, previous, extra=extra)
            self.wait_line(self.server, lambda line: line.startswith("NET READY"))

        def at(role, room, count):
            return self.sample(role, lambda s: s["local"] == room and len(s["actors"]) == count
                               and (role is self.server or s["levels"] == 1))

        start()
        name = "Ada" if dedicated else "Host"
        b = self.fixture("Ben", "client", extra=extra)
        a = self.fixture(name, "client", extra=extra) if dedicated else self.server
        at(a, lobby, 2)
        at(b, lobby, 2)
        if preload:
            self.sample(self.server, lambda s: s["levels"] == 2 and s["lab_frozen"])
        if not preload:
            vendor = "BREAK_ROOM/VendingMachine/GenericButton"
            self.order(self.server, op="demo_start", who="Ben", path=vendor)
            self.use(b, vendor + "/BasicInteraction")
            for role in (a, b, self.server):
                self.sample(role, lambda s: s.get("potion"))
            self.sample(self.server, lambda s: s["potion_settled"])
            if "Health Potion" in b.samples[-1]["hud_items"]:
                raise CheckFailed("purchase inserted a potion before pickup")
            self.order(self.server, op="demo_start", who="Ben", path="potion")
            self.use(b, b.samples[-1]["potion"], action="press")
            self.sample(b, lambda s: "Health Potion" in s.get("hud_items", {}))
        self.order(b, op="watch")
        self.order(self.server, op="stage", who="Ben")
        self.order(self.server, op="cross", who=name)
        self.order(b, op="interact")
        self.sample(b, lambda s: not s["switch"])
        at(a, lab, 1 if dedicated else 2)
        at(b, lobby, 1)
        self.order(b, op="report")
        report = self.wait_line(b, lambda line: line.startswith("NET SNAPSHOTS "))
        if int(report.split()[2]) < 2:
            raise CheckFailed("No continuous snapshot stream in the staying client")
        print(report)
        self.order(self.server, op="measure")
        print("Two occupied rooms (ms):", self.wait_line(
            self.server, lambda line: line.startswith("NET TICK ")).removeprefix("NET TICK "))
        if preload:
            print("PASS preloaded dedicated crossing, staying client in Lobby")
            return
        self.order(self.server, op="cross", who="Ben")
        at(b, lab, 2)
        self.sample(b, lambda s: "Health Potion" in s.get("hud_items", {}))
        stone = "NavigationRegion3D/SHOOTING_RANGE/pickup_stone_bullet"
        self.order(self.server, op="demo_start", who="Ben", path=stone)
        self.use(b, stone + "/ExtendedPickupInteraction", action="press")
        for role in (a, b, self.server):
            self.sample(role, lambda s: s.get("stone") is False)
        self.sample(b, lambda s: "Stone Bullets" in s.get("hud_items", {}))
        dispenser = "VendingMachine/GenericButton"
        self.order(self.server, op="demo_start", who="Ben", path=dispenser)
        self.use(b, dispenser + "/BasicInteraction")
        for role in (a, b, self.server):
            self.sample(role, lambda s: s.get("ammo") is True)
        self.order(self.server, op="demo_start", who=name, path="ammo")
        self.sample(a, lambda s: "Laser Ammo" in s.get("hud_items", {}) and not s["ammo"])
        self.sample(b, lambda s: not s["ammo"])
        print("RC GUI: physically collected potion survived travel, stone collected, laser ammo shared")

        self.order(self.server, op="cross", who=name)
        at(a, lobby, 1 if dedicated else 2)
        if dedicated:
            at(b, lab, 1)
        world = self.directory / "world" / "worlds" / "default"
        (world / "save.request").touch()
        self.wait_line(self.server, lambda line: line.startswith("NET SAVE OK"))
        if dedicated:
            poses = self.sample(self.server, lambda s: len(s["actors"]) == 2)["actors"]
            self.stop(a)
            self.stop(b)
            self.stop(self.server)
            start()
            a = self.fixture(name, "client", a, extra=extra)
            b = self.fixture("Ben", "client", b, extra=extra)
            at(a, lobby, 1)
            at(b, lab, 1)
            self.sample(b, lambda s: {"Health Potion", "Stone Bullets"} <= s.get("hud_items", {}).keys())
            restored = self.sample(self.server, lambda s: len(s["actors"]) == 2)["actors"]
            for identity, pose in poses.items():
                other = restored[identity]
                if other[0] != pose[0] or math.dist(other[1:], pose[1:]) > 0.25:
                    raise CheckFailed(f"travel restart placement: {pose} -> {other}")
        print("PASS independent real demo travel", "dedicated + restart" if dedicated else "listen")


def run_parallel(names, args):
    """Run each scenario in its own child process, at most args.jobs at a time."""
    from concurrent.futures import ThreadPoolExecutor

    common = []
    if args.file_transport:
        common.append("--file-transport")
    if args.survival_only:
        common.append("--survival-only")
    if args.survival_only:
        common.append("--survival-only")
    common += ["--players", str(args.players), "--rtt", str(args.rtt),
               "--measure-route", args.measure_route, "--topology", args.topology]
    lock = threading.Lock()
    stopping = threading.Event()
    children = []

    def run(name):
        cmd = [sys.executable, str(Path(__file__).resolve()), "--scenario", name, "--jobs", "1", *common]
        # A full run measures for 4 s; an explicit --scenario measure defaults to 60 s.
        if name == "measure":
            cmd += ["--seconds", str(args.seconds or 4), "--players", str(args.players),
                    "--rtt", str(args.rtt), "--measure-route", args.measure_route,
                    "--topology", args.topology]
        started = time.monotonic()
        with lock:
            if stopping.is_set():
                return name, 1
            child = subprocess.Popen(cmd, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     text=True, errors="replace")
            children.append(child)
        output, _ = child.communicate()
        with lock:
            status = "PASS" if child.returncode == 0 else "FAIL"
            print(f"===== {status} {name} ({time.monotonic() - started:.0f} s, rc {child.returncode})")
            print(output, end="" if output.endswith("\n") else "\n", flush=True)
        return name, child.returncode

    started = time.monotonic()
    pool = ThreadPoolExecutor(args.jobs)
    try:
        results = list(pool.map(run, names))
    except BaseException:
        # Each child kills its Godot roles on SIGTERM; do not leave them orphaned.
        stopping.set()
        with lock:
            for child in children:
                if child.poll() is None:
                    child.terminate()
        raise
    finally:
        pool.shutdown(wait=True)
    failed = [name for name, code in results if code]
    print(f"{len(results) - len(failed)}/{len(results)} scenarios passed in "
          f"{time.monotonic() - started:.0f} s with {args.jobs} jobs", flush=True)
    if failed:
        print("FAILED scenarios:", *failed, file=sys.stderr)
        return 1
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parts = tuple(name for group in SCENARIO_PARTS for name in scenario_names(group))
    parser.add_argument("--scenario", choices=(*SCENARIOS, *TARGETED_SCENARIOS, *parts), metavar="NAME",
                        help="run a group or a single part (see --check-shards 1 for the full set)")
    parser.add_argument("--quick", action="store_true", help="run the fixed multiplayer smoke set")
    sharding = parser.add_mutually_exclusive_group()
    sharding.add_argument("--shard", type=shard_index, metavar="I/N",
                          help="run shard I of N, numbered from 1")
    sharding.add_argument("--check-shards", type=int, metavar="N",
                          help="verify and print N shards and their estimated total costs, without Godot")
    parser.add_argument("--barrel", choices=("barrel2", "barrel3", "barrel4", "barrel5"),
                        help="measure the selected Laboratory barrel at its authored position")
    parser.add_argument("--file-transport", action="store_true", help="use a socket-free packet bus")
    parser.add_argument("--survival-only", action="store_true", help="run only MP5 scenarios")
    parser.add_argument("--players", type=int, choices=(1, 2, 4, 8), default=1)
    parser.add_argument("--rtt", type=int, choices=(0, 16, 150), default=16)
    parser.add_argument("--measure-route", choices=("steady", "contacts", "fire", FLICK, *RENDER_ROUTES, *RELEASE_ROUTES[1:], *PROP_ROUTES, *NS0_ROUTES), default="steady",
                        help="steady drive, PR9 contacts, or a named regression fixture")
    parser.add_argument("--topology", choices=("dedicated", "listen-client", "listen-host"), default="dedicated")
    parser.add_argument("--seconds", type=int, help="measurement seconds per demo room (default 60, gate 4)")
    parser.add_argument("--jobs", type=int, default=int(os.getenv("JOBS", "1")),
                        help="run up to N scenarios in parallel child processes (default 1, env JOBS)")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    if args.quick and (args.scenario or args.survival_only):
        parser.error("--quick cannot be combined with --scenario or --survival-only")
    if args.check_shards is not None and args.check_shards < 1:
        parser.error("--check-shards must be positive")
    if args.seconds is not None and args.seconds < 3:
        parser.error("--seconds must be at least 3 for the lift and walking route")
    if args.scenario == GUI_FLICK:
        args.measure_route = GUI_FLICK
    if args.measure_route in PICKUP_ROUTES and args.seconds is not None and args.seconds < 6:
        parser.error("pickup routes need at least 6 seconds")
    if args.measure_route == GUI_FLICK:
        if args.seconds is not None and args.seconds < 6:
            parser.error("flick_gui needs at least 6 seconds")
        if args.barrel and args.barrel != "barrel2":
            parser.error("flick_gui replays the Laboratory barrel2 capture")
        args.barrel = "barrel2"
    if args.barrel and (args.measure_route not in (FLICK, GUI_FLICK) or args.scenario not in ("measure", GUI_FLICK)):
        parser.error("--barrel requires --scenario measure --measure-route flick")
    if args.measure_route == "shield" and args.players != 2:
        parser.error("shield needs two remote players (--players 2)")
    if args.measure_route in ("carry", "shield", FLICK) and args.seconds is not None and args.seconds < 7:
        parser.error("grip routes need at least 7 seconds")
    if args.measure_route in ("carry", FLICK, *RENDER_ROUTES) and args.players != 1:
        parser.error("the command-synchronized offline carry comparison needs one owner")
    if args.topology != "dedicated" and args.measure_route not in PROP_ROUTES and not (
            args.measure_route in (*RELEASE_ROUTES, FLICK, *RENDER_ROUTES) and args.topology == "listen-client"):
        parser.error("--topology applies to targeted prop routes")
    groups = (args.scenario,) if args.scenario else SCENARIOS[:3] if args.survival_only else SCENARIOS
    names = longest_first(QUICK_SCENARIOS if args.quick else
                          (name for group in groups for name in scenario_names(group)))
    if args.check_shards is not None:
        shards = assign_shards(names, args.check_shards)
        assigned = [name for members, _ in shards for name in members]
        if len(assigned) != len(set(assigned)) or set(assigned) != set(names):
            raise CheckFailed("shards must cover each selected scenario exactly once")
        for index, (members, cost) in enumerate(shards, 1):
            print(f"Shard {index}/{args.check_shards}: {len(members)} scenarios, estimated {cost} s total")
            for name in members:
                print(f"  {name} ({SCENARIO_CASES[name].seconds} s)")
        return 0
    if args.shard:
        index, count = args.shard
        names, cost = assign_shards(names, count)[index - 1]
        print(f"Shard {index}/{count}: {len(names)} scenarios, estimated {cost} s total", flush=True)
    if len(names) > 1:
        return run_parallel(names, args)
    for name in names:
        started = time.monotonic()
        with tempfile.TemporaryDirectory(prefix=f"cogito-{name}-") as directory:
            offset = scenario_role_offset(name, Scenario.prediction_enabled())
            scenario = Scenario(Path(directory), args.file_transport, role_offset=offset)
            try:
                if name == "pickup":
                    for route in PICKUP_ROUTES:
                        for topology in ("dedicated", "listen-client"):
                            for rtt in (16, 150):
                                scenario.measure(1, rtt, 6, route, topology)
                elif name == GUI_FLICK:
                    scenario.measure(1, args.rtt, args.seconds or 6, GUI_FLICK, args.topology, barrel=args.barrel)
                elif name == "measure":
                    scenario.measure(args.players, args.rtt, args.seconds or (60 if args.scenario else 4), args.measure_route, args.topology, barrel=args.barrel)
                elif args.survival_only and name != "friendly_fire_off":
                    scenario.survival(listen=name == "listen")
                else:
                    case = SCENARIO_CASES[name]
                    getattr(scenario, case.method)(*case.args)
            except (OSError, ValueError, KeyError, CheckFailed) as exc:
                print(f"FAIL {name}: {exc}", file=sys.stderr)
                for role in scenario.roles:
                    print(f"[{role.directory.name}]", *role.tail, sep="\n", file=sys.stderr)
                return 1
            finally:
                print(f"{name}: {time.monotonic() - started:.2f} s", flush=True)
                for role in reversed(scenario.roles):
                    role.kill()
    return 0


def interrupted(_signum, _frame):
    raise KeyboardInterrupt


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, interrupted)
    sys.exit(main())
