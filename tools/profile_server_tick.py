#!/usr/bin/env python3
"""Time a fresh dedicated room and its real, idle file-transport clients without sockets."""

import argparse
from collections import defaultdict
from contextlib import ExitStack
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
SCENES = {"lab": "COGITO_4_Laboratory", "lobby": "COGITO_3_Lobby"}
PROBE = "res://tests/net/server_tick_probe.tscn"


def script_samples(lines):
    """Local debugger reports one sampled process frame per second, including idle callbacks."""
    functions = defaultdict(lambda: [0.0, 0.0])
    calls = defaultdict(int)
    frames = 0
    for i, line in enumerate(lines):
        if line.startswith("FRAME:"):
            frames += 1
        signature = re.match(r"\d+:res://(.+)::\d+::(.+)", line)
        if signature and i + 1 < len(lines):
            times = re.search(r"total: ([\d.]+)/.*self: ([\d.]+)/.*tcalls: (\d+)", lines[i + 1])
            if times:
                key = "::".join(signature.groups())
                row = functions[key]
                calls[key] += int(times[3])
                for j in (0, 1):
                    row[j] += float(times[j + 1]) * 1e6
    if not frames:
        raise ValueError("No debugger samples in the steady window. Use a longer --seconds.")
    return {"frames": frames, "calls_per_frame": {k: round(n / frames, 2) for k, n in calls.items()},
            "inclusive_self_us_per_frame": {
        key: [round(v / frames, 2) for v in values] for key, values in functions.items()
    }}


def cell(folder, scene, players, seconds, scripts):
    folder.mkdir()
    args = [f"res://addons/cogito/DemoScenes/{SCENES[scene]}.tscn", str(players), str(seconds)]
    with ExitStack() as stack:
        work = Path(stack.enter_context(tempfile.TemporaryDirectory(dir=folder)))
        bus = work / "bus"
        bus.mkdir()
        env = dict(os.environ, COGITO_FILE_BUS=str(bus), COGITO_FILE_ID="2")

        def launch(role):
            log = stack.enter_context((folder / f"{role}.log").open("w"))
            command = ["nice", "-n", "19", os.environ.get("GODOT_BIN", "godot"), "--headless",
                       "--path", str(ROOT)]
            if scripts and role == "server":
                command += ["-d", "--profiling", "--ignore-error-breaks"]
            proc = subprocess.Popen(command + [PROBE, "--", role, *args], stdout=log,
                                    stderr=subprocess.STDOUT, env=dict(env, XDG_DATA_HOME=str(work / role)))
            stack.callback(proc.wait)
            stack.callback(proc.kill)
            return proc

        server = launch("server")
        if players:
            launch("clients")
        code = server.wait(timeout=seconds + 90)
    lines = (folder / "server.log").read_text().splitlines()
    prefix = "PROFILE RESULT "
    result = next((line.removeprefix(prefix) for line in lines if line.startswith(prefix)), None)
    client_log = (folder / "clients.log").read_text() if players else ""
    if code or not result or "SCRIPT ERROR" in client_log or any("SCRIPT ERROR" in line for line in lines):
        raise RuntimeError(f"{scene}/{players} failed, see {folder}/server.log")
    report = json.loads(result)
    if hasattr(os, "sched_getaffinity"):
        report["affinity"] = sorted(os.sched_getaffinity(0))
    if report["observers"] != players:
        raise RuntimeError(f"lost an observer: {report}")
    if scripts:
        report["script_samples"] = script_samples(lines[lines.index("PROFILE BEGIN") + 1:
                                                       lines.index("PROFILE RESULT " + result)])
    print(scene, players, report["total_us"], flush=True)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scenes", choices=SCENES, nargs="+", default=list(SCENES))
    parser.add_argument("--players", type=int, choices=range(5), nargs="+", default=[0, 1, 4])
    parser.add_argument("--seconds", type=int, default=60)
    parser.add_argument("--scripts", action="store_true", help="sample inclusive and self function times")
    parser.add_argument("--output", type=Path, required=True, help="new directory for JSON and logs")
    args = parser.parse_args()
    if args.seconds <= 0:
        parser.error("--seconds must be positive")
    folder = args.output.resolve()
    folder.mkdir(parents=True, exist_ok=False)
    for scene in args.scenes:
        for n in args.players:
            report = cell(folder / f"{scene}-{n}", scene, n, args.seconds, args.scripts)
            (folder / f"{scene}-{n}.json").write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
