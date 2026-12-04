#!/usr/bin/env python3
"""Measure a scene or record the M0 composition reports after a fixed number of physics frames."""

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
from pathlib import Path

if __package__:
    from .check_multiplayer import CheckFailed, Scenario
    from .project_scripts import ROOT
else:
    from check_multiplayer import CheckFailed, Scenario
    from project_scripts import ROOT

DEMO = "res://addons/cogito/DemoScenes/"
LAB = DEMO + "COGITO_4_Laboratory.tscn"
SCENES = {
    "player_alone": "res://tools/census/player_alone.tscn",
    "COGITO_3_Lobby": DEMO + "COGITO_3_Lobby.tscn",
    "COGITO_4_Laboratory": LAB,
    "MainMenu": DEMO + "COGITO_0_MainMenu.tscn",
    "minimal_player": "res://tests/player/minimal_player.tscn",
}
SERVER = "COGITO_4_Laboratory_dedicated"


def local(scene: str, output: Path, frames: int, directory: Path) -> None:
    command = [
        *shlex.split(os.getenv("NICE", "nice -n 19")),
        os.getenv("GODOT_BIN", "godot"), "--headless", "--path", str(ROOT),
        "--fixed-fps", "60", "res://tools/census/runner.tscn", "--", scene, str(output), str(frames),
    ]
    completed = subprocess.run(
        command, cwd=ROOT, env={**os.environ, "XDG_DATA_HOME": str(directory)},
        text=True, errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180,
    )
    errors = [
        line for line in completed.stdout.splitlines()
        if re.search(r"SCRIPT ERROR|Parse Error|^ERROR", line)
        and not re.search(r"leaked at exit|still in use at exit|Pages in use exist at exit", line)
    ]
    if errors or completed.returncode or not output.is_file():
        raise CheckFailed(completed.stdout)


def dedicated(output: Path, frames: int, directory: Path) -> None:
    scenario = Scenario(directory, file_transport=True)
    scenario.port = 17777
    scenario.bus = directory / "bus"
    scenario.bus.mkdir()
    extra = ("--measure-scene", LAB, "--players", "1", "--topology", "dedicated", "--rtt", "0")
    try:
        server = scenario.fixture("Server", "authority", extra=(
            *extra, "--census-output", str(output), "--census-frames", str(frames),
        ))
        scenario.server = server
        scenario.wait_line(server, lambda line: line.startswith("NET READY"))
        client = scenario.fixture("P1", "client", extra=extra)
        scenario.wait_line(client, lambda line: line == "NET MEASURE READY")
        scenario.wait_line(server, lambda line: line == "NET CENSUS READY")
        scenario.stop(client)
        scenario.stop(server)
        if not output.is_file():
            raise CheckFailed("dedicated census did not write a report")
    except CheckFailed:
        for role in scenario.roles:
            print(f"[{role.directory.name}]", *role.tail, sep="\n", file=sys.stderr)
        raise
    finally:
        for role in reversed(scenario.roles):
            if not role.exited:
                role.kill()


def structure(report):
    scene = report["composition"]
    summary = {k: scene[k] for k in ("nodes", "outgoing_connections", "physics", "timers",
                                      "groups", "persistence")}
    summary["callbacks"] = {name: data["count"] for name, data in scene["processing"].items()}
    summary["save_records"] = report["save_records"]
    summary["players"] = {name: data["composition"]["nodes"] for name, data in report["players"].items()}
    for kind in ("autoloads", "ui", "npcs"):
        summary[kind] = {name: data["nodes"] for name, data in report[kind].items()}
    summary["interactables"] = {name: len(data["roots"]) for name, data in report["interactables"].items()}
    if "network" in report:
        summary["network"] = report["network"]
    if "sessions" in scene:
        summary["sessions"] = scene["sessions"]
    return summary


def structural_diff(before, after, path=""):
    if isinstance(before, dict) and isinstance(after, dict):
        changes = []
        for key in sorted(before.keys() | after.keys()):
            changes.extend(structural_diff(before.get(key), after.get(key), f"{path}/{key}"))
        return changes
    return [] if before == after else [{"path": path, "before": before, "after": after}]


def compare(directory, labels, baseline, frames):
    engine = subprocess.check_output([os.getenv("GODOT_BIN", "godot"), "--version"], text=True).strip()
    current = {"engine": engine, "frames": frames, "scenes": {
        name: structure(json.loads((directory / f"{name}.json").read_text())) for name in labels}}
    (directory / "structure.json").write_text(json.dumps(current, indent=2, sort_keys=True) + "\n")
    expected = json.loads(baseline.read_text())
    comparable = engine == expected["engine"] and frames == expected["frames"]
    changes = structural_diff(expected["scenes"], current["scenes"]) if comparable else []
    diff = {"comparable": comparable, "engine": engine, "baseline_engine": expected["engine"],
            "frames": frames, "baseline_frames": expected["frames"], "changes": changes}
    dest = directory / "structural-diff.json"
    dest.write_text(json.dumps(diff, indent=2, sort_keys=True) + "\n")
    if not comparable:
        raise CheckFailed(f"census build or frame count differs: {dest}")
    for change in changes:
        print(f"  {change['path']}: {change['before']} -> {change['after']}")
    print(f"census diff: {len(changes)} structural changes, {engine}, {dest}")
    return int(bool(changes))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scene", nargs="?", help="res:// path to a single scene")
    parser.add_argument("--frames", type=int, default=120)
    parser.add_argument("--output-dir", type=Path, default=ROOT / "reports" / "census")
    parser.add_argument("--baseline", type=Path, default=ROOT / "tools/census/baseline.json")
    args = parser.parse_args()
    if args.frames < 1:
        parser.error("--frames must be positive")
    if args.scene and not args.scene.startswith("res://"):
        parser.error("scene must be a res:// path")
    reports = {Path(args.scene).stem: args.scene} if args.scene else {**SCENES, SERVER: None}
    output_dir = args.output_dir.resolve()
    try:
        output_dir.mkdir(parents=True, exist_ok=True)
        for label, scene in reports.items():
            with tempfile.TemporaryDirectory(prefix="cogito-census-") as directory:
                with tempfile.TemporaryDirectory(dir=output_dir) as pending:
                    output = Path(pending) / f"{label}.json"
                    if scene:
                        local(scene, output, args.frames, Path(directory))
                    else:
                        dedicated(output, args.frames, Path(directory))
                    final_path = output_dir / output.name
                    output.replace(final_path)
                    print(f"census {label}: {final_path}", flush=True)
        if not args.scene:
            return compare(output_dir, reports, args.baseline, args.frames)
    except (OSError, ValueError, CheckFailed, subprocess.SubprocessError) as exc:
        print(f"census failed: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
