#!/usr/bin/env python3
"""NS9 qualification. Run from an imported checkout on the machine under test."""
import argparse
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait
from dataclasses import asdict, dataclass
import json
import math
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tempfile
import time

if __package__:
    from .verification_source import fingerprint
    from . import check_multiplayer as mp, release_soak, verify_gdunit
else:
    from verification_source import fingerprint
    import check_multiplayer as mp
    import release_soak
    import verify_gdunit

ROOMS = ("COGITO_4_Laboratory", "COGITO_3_Lobby")
LOADS = {"dense": ("contact_lane", 1), "grip": ("grip_room", 1),
         "contested": ("grip_room", 2), "fire": ("grip_room", 1),
         "corpse": ("qualification_room", 1), "drive": ("drive_room", 1),
         "push": (ROOMS[0], 1), "sofa_support": (ROOMS[1], 1), "platform": (ROOMS[1], 1)}
CONTACT = {"dense", "grip", "contested", mp.FLICK, "carry", "shield", "sofa", "push", "sofa_support", "platform", *mp.PROP_ROUTES}
PARTS = ("matrix", "workloads", "behavior", "offline", "unit", "soak")


@dataclass(frozen=True)
class Cell:
    part: str
    route: str
    scene: str = ""
    clients: int = 0
    rtt: int = 0
    topology: str = "dedicated"
    forced: bool = False

    @property
    def key(self):
        return "/".join(str(v) for v in asdict(self).values())

    @property
    def cost(self):
        if self.part == "unit":
            return 4  # two shards can each start a golden runner
        if self.part == "offline":
            return 1
        if not self.scene:
            return 4 if self.route == "dedicated" else 3
        return self.clients + 1


def plan(config):
    cells = []
    for scene in ROOMS:
        for players in config["players"]:
            for rtt in config["rtts"]:
                cells.append(Cell("matrix", "steady", scene, players, rtt))
    for route, (scene, players) in LOADS.items():
        for rtt in config["rtts"]:
            cells.append(Cell("workloads", route, scene, players, rtt))
    if 150 in config["rtts"]:
        for route, (scene, players) in {"steady": (ROOMS[0], 1), **LOADS}.items():
            cells.append(Cell("workloads", route, scene, players, 150, forced=True))
    for rtt in (16, 150):
        for route in ("carry", "shield", "sofa", *mp.PROP_ROUTES):
            scene = "grip_room" if route in ("carry", "shield") else ROOMS[route == "sofa"]
            players = 2 if route in ("shield", *mp.PROP_ROUTES) else 1
            cells.append(Cell("behavior", route, scene, players, rtt))
        for topology in ("dedicated", "listen-client"):
            cells.append(Cell("behavior", mp.FLICK, "flick_room", 1, rtt, topology))
        for topology in ("listen-host", "listen-client"):
            for route in ("plate_walk", "barrel_graze"):
                cells.append(Cell("behavior", route, ROOMS[0], 1, rtt, topology))
    cells.append(Cell("behavior", mp.FLICK, ROOMS[0], 1, 150, "listen-client"))
    for name in ("dedicated", "ns1", "ns3", "ns4a", "ns5", "ns7", "ns8", "menus", "room_fire"):
        cells.append(Cell("behavior", name))
    cells.extend([Cell("unit", "gdUnit"), Cell("offline", "goldens"), Cell("soak", "churn")])
    available = [c for c in cells if c.part in config["parts"]]
    keys = config.get("selection")
    if keys is None:
        return available
    missing = set(keys) - {c.key for c in available}
    if not keys or missing:
        raise ValueError(f"empty or unknown NS9 cell selection: {sorted(missing)}")
    return [c for c in available if c.key in keys]


def duration(cell, config):
    if cell.part == "behavior":
        return max(config["seconds"], 7 if cell.route in ("carry", "shield", mp.FLICK) else 3)
    return max(config["seconds"], 18 if cell.forced else 3)


def execute(cell, config):
    with tempfile.TemporaryDirectory(prefix="ns9-") as directory:
        root = Path(directory)
        scenario = mp.Scenario(root, config["transport"] == "file")
        try:
            if cell.route == "room_fire":
                return release_soak.room_fire(scenario)
            if cell.part == "soak":
                return release_soak.run(scenario, config["soak_minutes"], config["inject_desync"])
            if cell.part in ("unit", "offline") or not cell.scene:
                return functional(cell, root, config)
            result = scenario.measure(cell.clients, cell.rtt, duration(cell, config), cell.route,
                                      cell.topology, scene_filter=cell.scene,
                                      qualification="forced" if cell.forced else "organic",
                                      barrel="barrel2" if cell.route == mp.FLICK and cell.scene == ROOMS[0] else None)
            if cell.part == "behavior":
                try:
                    mp.check_rc_route(result)
                except mp.CheckFailed as error:
                    result["assertion_error"] = str(error)
            for client in result["clients"]:
                # Keep the distributions, clock-aligned oracle and counters. Millions of raw
                # observation pairs from eight players need not be rewritten at every checkpoint.
                for field in ("observed_ticks", "membership", "events", "authority_contacts"):
                    client.pop(field, None)
            return result
        except (mp.CheckFailed, OSError, ValueError, KeyError) as error:
            tails = {p.directory.name: list(p.tail)[-5:] for p in scenario.roles}
            return {"error": str(error), "tails": tails}
        finally:
            for role in reversed(scenario.roles):
                role.kill()


def functional(cell, root, config):
    if cell.part == "unit":
        command = ["bash", "tools/check.sh", "--jobs", "2", "tests"]
    elif cell.part == "offline":
        command = ["bash", "tools/check.sh", "goldens"]
    else:
        command = [sys.executable, "tools/check_multiplayer.py", "--scenario", cell.route]
        if config["transport"] == "file":
            command.append("--file-transport")
    result = subprocess.run(command, cwd=mp.ROOT, env={**os.environ, "XDG_DATA_HOME": str(root),
                                                   "GDUNIT_ARTIFACTS": str(root / "unit")},
                            capture_output=True, text=True, errors="replace", timeout=1800)
    output = result.stdout + result.stderr
    evidence = {"command": command, "rc": result.returncode,
                "output": [line for line in output.splitlines() if
                           line.startswith(("PASS", "NS", "PR", "GOLDEN", "VOLUME GOLDEN"))]}
    if result.returncode or "SCRIPT ERROR" in output:
        evidence["error"] = output[-4000:]
    elif cell.part == "unit":
        evidence["suites"] = verify_gdunit.verify((root / "unit").glob("shard*.reports/*/results.xml"))
        logs = "\n".join(p.read_text(errors="replace") for p in (root / "unit").glob("shard*.log"))
        evidence["metrics"] = unit_metrics(logs)
    return evidence


def unit_metrics(logs):
    # Numeric witnesses printed by the same cases whose assertions are checked in the XML.
    number = r"[0-9.eE+\-]+"
    rest = {rtt: json.loads(values) for rtt, values in
            re.findall(r"NS4 REST rtt=(\d+) poses=2 m/deg/mps=(\[[^\]]+])", logs)}
    riders = {kind + rtt: float(value) for kind, rtt, value in
              re.findall(r"NS4 (STACK|SINGLE) rtt=(\d+) ack n=\d+ p95_m=(" + number + ")", logs)}
    shots = {rtt: {} for rtt in ("16", "150")}
    for rtt, route, trace in re.findall(r"NS8 GEOMETRY (16|150) (\w+) error_m=\S+ (\{[^\n]*?\})", logs):
        shots[rtt][route] = json.loads(trace)
    decay = re.search(r"NS9 DECAY (" + number + ")", logs)
    return {"rest": rest, "riders": riders, "decay_m": float(decay[1]) if decay else None,
            "historical_shots": shots}


def limit(name, value, threshold, unit="", *, minimum=False, role=None, phase=None):
    valid = type(value) in (float, int) and math.isfinite(value) and value >= 0
    margin = (value - threshold if minimum else threshold - value) if valid else None
    return {"gate": name, "role": role, "phase": phase, "value": value, "limit": threshold, "unit": unit,
            "op": ">=" if minimum else "<=", "margin": margin, "pass": valid and margin >= 0}


def distribution_complete(stats):
    count = stats["n"]
    return (isinstance(count, int) and count >= 0 and
            all((stats[q] is None if count == 0 else
                 isinstance(stats[q], (int, float)) and math.isfinite(stats[q]))
                for q in ("p50", "p95", "p99", "max")))


def evaluate(cell, row, config):
    if "error" in row:
        failure = limit("execution: " + row["error"][-500:], 1, 0, "errors", role="harness", phase="execution")
        if cell.part == "soak" and "laps" in row:
            return [failure, *soak_gates(row, config)]
        return [failure]
    if cell.part == "soak":
        return soak_gates(row, config)
    if not cell.scene:
        gates = [limit(cell.route, row["rc"], 0, "exit code")]
        if cell.route == "room_fire":
            gates.append(limit("Laboratory sustained historical shots", row["shots"], 32, "shots", minimum=True))
            if row.get("detail"):
                gates.append(limit(row["detail"], 1, 0, "errors"))
        if cell.part == "unit":
            groups = {
                "Carry / rotating long box, thin door": ["net_contact_test", "net_grip_replay_test"],
                "Push / opposing impulses and loaded plate": ["net_contact_rider_test", "net_contact_test"],
                "Agreement / rest, rider and corpse": ["net_contact_rider_test", "net_npc_corpse_test"],
                "Correction / replay, aim, effects and smoothing": [
                    "net_prediction_test", "net_prediction_handoff_test", "net_grip_replay_test",
                    "net_wield_phase_test"],
                "PvP / historical blocker, life, timestamps": [
                    "net_historical_combat_test", "net_hit_history_test"],
                "Coverage / allocations, loss, wrap, reversal, privacy": [
                    "net_prediction_alloc_test", "net_prediction_support_test", "net_owner_session_test",
                    "net_feedback_test", "net_prediction_test"],
            }
            for label, suites in groups.items():
                missing = sum(not row["suites"].get(f"tests/net/{s}.gd") for s in suites)
                gates.append(limit(label, missing, 0, "missing suites"))
            metrics = row["metrics"]
            for rtt in ("16", "150"):
                for i, (unit, ceiling) in enumerate((("m", .02), ("deg", 2), ("m/s", .1))):
                    gates.append(limit(f"rest after two poses {rtt} ms {unit}",
                                       metrics["rest"][rtt][i], ceiling, unit))
                for kind in ("STACK", "SINGLE"):
                    gates.append(limit(f"{kind} rider support p95 {rtt} ms",
                                       metrics["riders"][kind + rtt], .02, "m"))
                gates.append(limit(f"historical shot oracles {rtt} ms",
                                   len(metrics["historical_shots"][rtt]), 8, "routes", minimum=True))
            gates.append(limit("visual offset after 250 ms", metrics["decay_m"], .01, "m"))
        if cell.route in ("dedicated", "ns5"):
            values = [line.split()[2:] for line in row["output"] if line.startswith(
                "NS9 thrown_m " if cell.route == "dedicated" else "NS9 corpse_m_deg ")]
            if cell.route == "dedicated":
                gates.append(limit("thrown box rest", max(float(v[0]) for v in values), .035, "m"))
            else:
                gates.append(limit("40-bone rest position", max(float(v[0]) for v in values), .02, "m"))
                gates.append(limit("40-bone rest angle", max(float(v[1]) for v in values), 3, "deg"))
        return gates
    clients = row["clients"]
    expected = (cell.scene, cell.route, cell.rtt, cell.clients, cell.topology, config["transport"])
    actual = tuple(row[k] for k in ("scene", "route", "rtt_ms", "players", "topology", "transport"))
    if expected != actual or {c["client"] for c in clients} != {f"P{i+1}" for i in range(cell.clients)}:
        return [limit("cell identity or roster mismatch", 1, 0, "errors", role="session", phase="admission")]
    gates = [limit("measured clients", len(clients), cell.clients, "clients", minimum=True, role="session", phase="admission"),
             limit("window", row["server_tick_us"]["n"] if cell.route in ("carry", mp.FLICK) else row["seconds"],
                   duration(cell, config) * (60 if cell.route in ("carry", mp.FLICK) else 1),
                   "ticks" if cell.route in ("carry", mp.FLICK) else "s", minimum=True, role="authority"),
             limit("server samples", row["server_tick_us"]["n"], 1, "ticks", minimum=True, role="authority")]
    if not (row["cpu"] and row["godot"] and row["affinity"] and row["entities"] > 0
            and len(row["memory_bytes"]) == 3 and min(row["memory_bytes"]) > 0
            and row["worst_frame_interval_us"] > 0):
        gates.append(limit("missing server instrumentation", 1, 0, "errors", role="authority"))
    if cell.clients == 8:
        for q, maximum in (("p95", 15000), ("p99", 16670)):  # NS9 provisional; NS10 target 12000
            gates.append(limit(f"server tick {q}", row["server_tick_us"][q], maximum, "µs"))
    if cell.part == "behavior":
        geometry = row.get("geometry_violations", [])
        timing = row.get("timing_violations", [])
        errors = [*geometry, *timing] or ([row["assertion_error"]] if "assertion_error" in row else [])
        if errors:
            for error in errors:
                for detail in error.splitlines():
                    role = re.search(r"role=([\w-]+)", detail)
                    phase = re.search(r"phase=([\w-]+)", detail)
                    gates.append(limit("route assertions: " + detail, 1, 0, "failures",
                                       role=role[1] if role else "route",
                                       phase=phase[1] if phase else cell.route))
        else:
            gates.append(limit("route assertions", 0, 0, "failures"))
        metrics = clients[0].get("flick_metrics", {})
        for role, phases in (("authority", metrics.get("authority_error_cm", {})),
                             ("owner", clients[0].get("offline_error_cm", {}))):
            for phase, dist in phases.items():
                for q, maximum in (("p95", 2), ("max", 5)):
                    gates.append(limit(f"carry {phase} {q}", dist[q], maximum, "cm", role=role, phase=phase))
        if cell.route in ("barrel_graze", "plate_walk"):
            gates.append(limit("travel", row["driver"]["travel_z"],
                               2 if cell.route == "barrel_graze" else 1.6, "m", minimum=True, role="driver"))
        if cell.route == mp.FLICK:
            if cell.scene == ROOMS[0]:
                gates.append(limit("Laboratory wall placement", int(row.get("barrel") != "barrel2"),
                                   0, "errors", role="scene", phase="placement"))
            gates.append(limit("owner barrel step", metrics.get("owner", {}).get("max_step_cm"),
                               mp.FLICK_MAX_STEP_CM, "cm", role="owner", phase="display"))
        if cell.route == "carry":
            gates.extend([limit("wall penetration", clients[0].get("penetration_m"), .005, "m", role="owner", phase="wall"),
                          limit("first turn responds by next frame",
                                int(clients[0].get("turn_responded_next_frame", False)), 1, "frame",
                                minimum=True, role="owner", phase="turn")])
        if cell.route in ("barrel_graze", "barrel_sprint"):
            gates.extend([limit("unintended rise", max(row["driver"]["prop_rise"], row["driver"]["rise"]), .02, "m", role="driver"),
                          limit("brush throw events", row["throws"], 0, "events", role="authority")])
        if cell.route == "barrel_push":
            gates.append(limit("head-on barrel displacement", row["driver"]["prop_travel"], .001, "m", minimum=True, role="driver"))
        if cell.route == "shield":
            gates.append(limit("holder/crate render skew", clients[1]["bracketed_grip_skew_ticks"]["max"],
                               .001, "ticks", role="observer", phase="display"))
    if cell.route == "fire":
        gates.append(limit("accepted shots", sum(row["rewind"]["age_ms_upper_bound"].values()),
                           3, "shots", minimum=True, role="authority"))
    if cell.route == "corpse":
        gates.append(limit("active 40-bone corpse", row["load_ticks"], row["server_tick_us"]["n"] // 2, "ticks", minimum=True))
    if cell.route == "contested":
        gates.append(limit("independent grab requests", sum(c["attempts"] for c in clients),
                           2, "requests", minimum=True))
    if cell.route in ("drive", "grip", "dense", "contested", "push", "sofa_support", "platform"):
        gates.append(limit("active workload", max(c["load_ticks"] for c in clients),
                           1, "ticks", minimum=True))
    cpu_budget = 10000 if cell.route in CONTACT else 8000  # NS9 provisional; NS10 target 3000
    if cell.forced:
        gates.append(limit("representative population", max(c["forced_us"]["n"] for c in clients),
                           200, "corrections", minimum=True, role="owner", phase="forced"))
    for c in clients:
        first_gate = len(gates)
        prefix = c["client"] + " "
        gates.extend([limit(prefix + "upstream", c["up_Bps"], 12 * 1024, "B/s"),
                      limit(prefix + "downstream", c["down_Bps"],
                            (128 if cell.clients == 8 else 64) * 1024, "B/s")])
        bad = sum(n for reason, n in c["suspensions"].items() if
                  reason != "replay_budget" or (cell.clients != 8 and cell.route != "dense"))
        gates.append(limit(prefix + "forbidden suspensions", bad, 0, "entries"))
        distributions = ("live_step_us", "depth", "correction_cm", "matched_ack_cm",
                         "nonempty_correction_us", "forced_us", "forced_depth", "replay_per_command_us",
                         "replay_per_correction_us", "replay_per_tick_us")
        if (len(c["memory_bytes"]) != 3 or min(c["memory_bytes"]) <= 0
                or not isinstance(c["observed_age_ticks"], dict)
                or any(not distribution_complete(c[field]) for field in distributions)):
            gates.append(limit(prefix + "incomplete owner instrumentation", 1, 0, "errors"))
        if not c["replay_per_tick_us"]["n"] or c["predicted_ticks"] < 1:
            gates.append(limit(prefix + "owner measurement missing", 1, 0, "errors"))
        if cell.rtt == 150:
            for label, field in (("organic", "nonempty_correction_us"), ("forced", "forced_us")):
                if c[field]["n"]:
                    gates.append(limit(prefix + label + " correction p95", c[field]["p95"],
                                       cpu_budget, "µs", phase=label))
        traffic = c["traffic_bytes"]
        if len(traffic) != 2 or not all(n > 0 for n in traffic):
            gates.append(limit(prefix + "missing bidirectional traffic", 1, 0, "errors"))
        if len(c["admission_payload_bytes"]) != 2:
            gates.append(limit(prefix + "missing entry metering", 1, 0, "errors"))
        if config["transport"] == "enet" and any(len(c[field]) != 2 for field in
                ("fragments", "datagram_bytes", "retransmitted_payload_bytes")):
            gates.append(limit(prefix + "missing ENet metering", 1, 0, "errors"))
        if len(c["link_ms"]) != 2:
            gates.append(limit(prefix + "missing achieved delays", 1, 0, "errors"))
        for direction, delay in zip(("up", "down"), c["link_ms"]):
            gates.append(limit(prefix + direction + " delay observed", delay, 0, "ms", minimum=True))
        for g in gates[first_gate:]:
            g["role"] = "owner/" + c["client"]
            g["phase"] = g["phase"] or ("forced" if cell.forced else "organic")
    return gates


def soak_gates(row, config):
    laps = row["laps"]
    warm = laps[1:]
    gates = [limit("soak duration", row["elapsed_s"], config["soak_minutes"] * 60, "s", minimum=True),
             limit("completed reconnect cycles", len(laps), 3, "laps", minimum=True)]
    if not laps:
        return gates
    gates.extend([limit("observer/authority rest disagreement", max(l["desync_m"] for l in laps), .02, "m"),
             limit("post-leave handle/record drift",
                   sum(any(l[k] != laps[0][k] for k in ("counts", "owner_counts")) for l in warm), 0, "laps")])
    if len(warm) < 2:
        return gates
    for field in ("memory_B", "owner_memory_B"):
        # A cold room and a newly created render cache are expected on the first round trip.
        growth = warm[-1][field] - warm[0][field]
        gates.append(limit(field + " growth after warmup", max(0, growth),
                           config["soak_growth_mib"] * 1024**2, "B"))
    for field in ("suspensions", "owner_suspensions"):
        population = laps[-1:] if field == "owner_suspensions" else laps
        count = sum(n for l in population for reason, n in l[field].items()
                    if reason not in ("travel", "pose_revision"))
        gates.append(limit(field + " outside planned transitions", count, 0, "entries"))
    return gates


def checked(cell, row, config):
    try:
        gates = evaluate(cell, row, config)
    except (ValueError, KeyError, TypeError, IndexError) as error:
        gates = [limit(f"incomplete evidence ({error})", 1, 0, "errors", role="harness", phase="evidence")]
    for g in gates:
        g["role"] = g["role"] or ("authority" if cell.part in ("matrix", "workloads") else
                                  "solo" if cell.part == "offline" else "session")
        g["phase"] = g["phase"] or cell.route
    return gates


def audit(report):
    config = report["config"]
    rows = []
    for cell in plan(config):
        entry = report["cells"].get(cell.key, {"error": "missing cell"})
        for gate in checked(cell, entry, config):
            rows.append({"cell": cell.key, **gate})
    return rows


def line(g):
    status = "PASS" if g["pass"] else "FAIL"
    return (f"{status} role={g['role']} phase={g['phase']} {g['gate']} = {g['value']} {g['unit']} "
            f"({g['op']} {g['limit']}, margin {g['margin']})")


def save(report, path):
    gates = audit(report)
    report["pass"] = bool(gates) and all(g["pass"] for g in gates)
    report["gates"] = gates
    config = report["config"]
    report["full_enet_matrix_passed"] = (report["pass"] and config["transport"] == "enet"
        and config.get("selection") is None
        and config["seconds"] >= 60 and config["soak_minutes"] >= 20
        and set(config["parts"]) == set(PARTS) and config["players"] == [1, 2, 4, 8]
        and config["rtts"] == [0, 16, 150] and not config["inject_desync"])
    label = ("file transport, sandbox — not release hardware" if report["config"]["transport"] == "file"
             else "real ENet")
    lines = ["# NS9 release qualification", "", label, "",
             f"{sum(g['pass'] for g in gates)} / {len(gates)} gates passed. "
             f"{len(report['cells'])} / {len(plan(report['config']))} cells recorded.", "",
             "| Cell | Role | Phase | Gate | Value | Requirement | Margin | Result |",
             "|---|---|---|---|---:|---:|---:|---|"]
    for g in gates:
        name = g["gate"].replace("|", "/").replace("\n", " ")
        lines.append(f"| {g['cell']} | {g['role']} | {g['phase']} | {name} | {g['value']} {g['unit']} | {g['op']} {g['limit']} "
                     f"| {g['margin']} | {'PASS' if g['pass'] else 'FAIL'} |")
    lines.extend(["", "## MP11 measurements", "",
                  f"Godot {config['godot']}. Host {config['host']}. CPU affinity {config['affinity']}.",
                  "Server tick and owner correction distributions are in µs. Bandwidth is payload B/s.",
                  "JSON retains per-entity ages, shot-age buckets, memory and per-step/tick distributions.", "",
                  "| Cell | Entities | Server tick n / p50 / p95 / p99 / max | Worst interval µs | Owner | Up / down B/s | Up / down fragments | Organic n / p50 / p95 / p99 / max | Forced n / p50 / p95 / p99 / max | Suspensions |",
                  "|---|---|---|---:|---|---|---|---|---|---|"])
    def distribution(value):
        return "/".join(str(value[k]) if value[k] is not None else "—" for k in ("n", "p50", "p95", "p99", "max"))
    for key, result in sorted(report["cells"].items()):
        for c in result.get("clients", []):
            lines.append(f"| {key} | {result['entities']} | {distribution(result['server_tick_us'])} | "
                         f"{result['worst_frame_interval_us']} | {c['client']} | "
                         f"{c['up_Bps']:.1f}/{c['down_Bps']:.1f} | {c['fragments'] or '—'} | "
                         f"{distribution(c['nonempty_correction_us'])} | {distribution(c['forced_us'])} | "
                         f"{c['suspensions']} |")
    for dest, data in ((path, json.dumps(report, allow_nan=False, separators=(",", ":"))),
                       (path.with_suffix(".md"), "\n".join(lines))):
        tmp = dest.with_suffix(dest.suffix + ".tmp")
        tmp.write_text(data + "\n")
        tmp.replace(dest)


def schedule(pending, jobs, cap, config, accept):
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        running = {}
        while pending or running:
            free = cap - sum(c.cost for c in running.values())
            for cell in list(pending):
                if len(running) < jobs and cell.cost <= free:
                    running[pool.submit(execute, cell, config)] = cell
                    pending.remove(cell)
                    free -= cell.cost
            for future in wait(running, return_when=FIRST_COMPLETED).done:
                cell = running.pop(future)
                try:
                    row = future.result()
                except Exception as exc:
                    row = {"error": f"{type(exc).__name__}: {exc}"}
                accept(cell, row)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--file-transport", action="store_true")
    parser.add_argument("--players", type=int, nargs="+", choices=(1, 2, 4, 8), default=[1, 2, 4, 8])
    parser.add_argument("--rtts", type=int, nargs="+", choices=(0, 16, 150), default=[0, 16, 150])
    parser.add_argument("--seconds", type=int, default=60)
    parser.add_argument("--soak-minutes", type=float, default=20)
    parser.add_argument("--soak-growth-mib", type=float, default=8, help="post-warmup heap growth tolerance")
    parser.add_argument("--parts", nargs="+", choices=PARTS, default=PARTS)
    parser.add_argument("--cell", action="append", metavar="KEY", help="exact cell key, repeatable")
    parser.add_argument("--cells-from", type=Path, help="one exact cell key per line")
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--cpu-cap", type=int, help="Godot process slots and maximum inherited CPUs")
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--report", type=Path, help="report JSON path (default reports/ns9-TRANSPORT.json)")
    parser.add_argument("--evaluate", type=Path, help="recompute verdict from an existing report only")
    parser.add_argument("--inject-desync", action="store_true", help="negative control: shift observer readback 1 m")
    args = parser.parse_args(argv)
    selection = args.cell
    if args.cells_from:
        try:
            selection = [*(selection or []), *filter(None, args.cells_from.read_text().splitlines())]
        except OSError as exc:
            parser.error(str(exc))
    if args.evaluate:
        try:
            report = json.loads(args.evaluate.read_text())
            if selection is not None:
                available = {c.key for c in plan(report["config"])}
                if not set(selection) <= available:
                    parser.error("cell outside original report selection")
                report["config"]["selection"] = selection
            gates = audit(report)
        except (OSError, ValueError) as exc:
            parser.error(str(exc))
        for gate in gates:
            print(gate["cell"], line(gate))
        return int(not gates or not all(g["pass"] for g in gates))
    if args.cpu_cap is not None and args.cpu_cap < 2:
        parser.error("--cpu-cap must be at least 2")
    cpus = sorted(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else list(range(os.cpu_count() or 1))
    cap = args.cpu_cap or min(12, max(2, len(cpus) * 3 // 4))
    if (args.seconds < 3 or args.jobs < 1 or cap < 2 or cap > max(2, len(cpus) - 1)
            or not math.isfinite(args.soak_minutes) or args.soak_minutes <= 0
            or not math.isfinite(args.soak_growth_mib) or args.soak_growth_mib < 0):
        parser.error("invalid duration, jobs, CPU cap or soak tolerance")
    if hasattr(os, "sched_setaffinity"):
        os.sched_setaffinity(0, cpus[:cap])
    for switch in ("COGITO_AUTHORITY_MOVEMENT", "COGITO_OWNER_PREDICTION", "COGITO_LAG_COMPENSATION"):
        if os.getenv(switch) is not None:
            parser.error(f"qualification requires shipped defaults: unset {switch}")
    transport = "file" if args.file_transport else "enet"
    path = (args.report or (mp.ROOT / "reports" / f"ns9-{transport}.json")).resolve()
    if not path.is_relative_to(mp.ROOT / "reports") or path.suffix != ".json":
        parser.error("--report must name a .json file under reports/")
    path.parent.mkdir(parents=True, exist_ok=True)
    godot = os.environ.get("GODOT_BIN", "godot")
    engine = subprocess.check_output(["nice", "-n", "19", godot, "--version"], text=True).strip()
    source = fingerprint()
    config = {"selection": sorted(set(selection)) if selection is not None else None,
              "source_id": os.getenv("GITHUB_SHA") or "sha256:" + source, "seconds": args.seconds, "transport": transport, "soak_minutes": args.soak_minutes,
              "soak_growth_mib": args.soak_growth_mib, "parts": sorted(set(args.parts)),
              "players": sorted(set(args.players)), "rtts": sorted(set(args.rtts)),
              "affinity": cpus[:cap], "jobs": args.jobs, "host": platform.node(), "godot": engine,
              "source_sha256": source, "inject_desync": args.inject_desync}
    try:
        pending = plan(config)
    except ValueError as exc:
        parser.error(str(exc))
    if cap < max(c.cost for c in pending):
        parser.error("CPU cap too small for the largest selected cell")
    # Keep one writer for this run, including simultaneous --resume invocations.
    import fcntl
    with path.with_suffix(".lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            parser.error("report already has an active writer")
        if path.exists() and not args.resume:
            parser.error("report exists: use --resume or a new report name")
        report = json.loads(path.read_text()) if path.exists() else {"config": config, "cells": {}}
        if report["config"] != config:
            parser.error("resume configuration, source or host changed: choose a new report")
        # A completed over-budget measurement is evidence. Retry only interrupted/failed acquisition.
        pending = [c for c in pending if c.key not in report["cells"] or "error" in report["cells"][c.key]]
        def accept(cell, row):
            report["cells"][cell.key] = row
            save(report, path)
            for gate in checked(cell, row, config):
                print(cell.key, line(gate), flush=True)
        schedule(pending, args.jobs, cap, config, accept)
        save(report, path)
        print(f"{'PASS' if report['pass'] else 'FAIL'} {path}")
        return int(not report["pass"])


if __name__ == "__main__":
    sys.exit(main())
