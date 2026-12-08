#!/usr/bin/env python3
"""Select a checkpoint from paths. File lists can contain git name-status records."""
import argparse
from collections import defaultdict
from fnmatch import fnmatchcase
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

if __package__:
    from . import affected_rules as rules, verify_gdunit
else:
    import affected_rules as rules
    import verify_gdunit


def status_paths(fields):
    """Consume git diff --name-status -z, including both names of a copy/rename."""
    paths = []
    it = iter(fields)
    for status in it:
        if not re.fullmatch(r"[ACDMRTUXB]\d*", status):
            raise ValueError(f"invalid name-status record {status!r}")
        for _ in range(2 if status[0] in "RC" else 1):
            path = next(it, None)
            if not path:
                raise ValueError(f"missing path after {status}")
            paths.append(path)
    return paths


def list_paths(lines):
    paths = []
    for line in lines:
        if line:
            paths.extend(status_paths(line.split("\t")) if "\t" in line else [line])
    return paths


def git_paths(revision):
    cmd = ["git", "diff", "-M", "--name-status", "-z", "--end-of-options", revision or "HEAD", "--"]
    fields = os.fsdecode(subprocess.check_output(cmd)).split("\0")
    paths = status_paths(fields[:-1])
    if not revision:
        extra = subprocess.check_output(["git", "ls-files", "-z", "--others", "--exclude-standard"])
        paths.extend(filter(None, os.fsdecode(extra).split("\0")))
    return paths


def selection(paths):
    selected = {area: defaultdict(set) for area in ("jail", "ENet CI", "host hardware")}

    def add(target, reason):
        if target == "tests/net/enet_transport_test.gd":
            selected["ENet CI"][target].add(reason)
        elif target.startswith(("matrix/", "behavior/", "workloads/", "soak/")):
            selected["host hardware"][target].add(reason)
        elif target.endswith(".gd") or target in ("goldens", "lint", "profiles", "smoke", "python"):
            selected["jail"][target].add(reason)
        else:
            for area in ("jail", "ENet CI"):
                selected[area][target].add(reason)

    add("lint", "lint includes test_map --check")
    broad = set()
    matches = defaultdict(set)
    for path in sorted(set(paths)):
        path = path.removeprefix("./").removesuffix(".uid")
        if path.startswith("docs/") or path in ("Readme.md", "CHANGELOG.md"):
            continue
        for item in rules.CORE:
            add(item, "core: boot/admission, command/codec, prediction, short movement and goldens")
        matched = False
        for patterns, rule, _ in rules.RULES:
            if any(fnmatchcase(path, pat) for pat in patterns):
                matches[rule].add(path)
                matched = True
        if path.startswith("tests/") and path.endswith("_test.gd") and Path(path).is_file():
            add(path, "changed gdUnit suite")
            matched = True
        if not matched or any(fnmatchcase(path, pat) for pat in rules.BROAD):
            broad.add(path)
    for _, rule, items in rules.RULES:
        if rule in matches:
            reason = rule + " (" + ", ".join(sorted(matches[rule])) + ")"
            for item in items:
                add(item, reason)
    if broad:
        reason = "broad fallback: unclassified runtime, configuration or harness (" + ", ".join(sorted(broad)) + ")"
        for item in (*verify_gdunit.declarations(), "profiles", "smoke", "python", "full multiplayer"):
            add(item, reason)
        for key in ("matrix/steady/COGITO_4_Laboratory/8/150/dedicated/False",
                    "soak/churn//0/0/dedicated/False"):
            add(key, reason)
    return selected


def execute(items, jobs):
    check = ["tools/check.sh", "--jobs", str(jobs)]
    def run(*cmd):
        print("+", *cmd, flush=True)
        subprocess.run(cmd, check=True)
    for step in ("lint", "profiles", "smoke"):
        if step in items:
            run(*check, step)
    if "python" in items:
        run(sys.executable, "-m", "unittest", "discover", "-s", "tests/net", "-p", "test_*.py")
    suites = sorted(item for item in items if item.endswith(".gd"))
    if suites:
        with tempfile.TemporaryDirectory() as work:
            manifest = Path(work) / "expected.txt"
            manifest.write_text("\n".join(suites) + "\n")
            run(*check, "selected-tests", str(manifest))
    if "goldens" in items:
        run(*check, "goldens")
    mp = [sys.executable, "tools/check_multiplayer.py", "--file-transport", "--jobs", str(min(4, jobs))]
    if "full multiplayer" in items:
        run(*mp)
    for item in sorted(items):
        if (item in ("lint", "profiles", "goldens", "smoke", "python", "full multiplayer")
                or item.endswith(".gd") or ("full multiplayer" in items and item != "flick_gui")):
            continue
        args = ["--topology", "listen-client", "--rtt", "150"] if item == "flick_gui" else []
        run(*mp, "--scenario", item, *args)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("revision", nargs="?")
    source.add_argument("--files", nargs="+")
    source.add_argument("--files-from", type=Path)
    parser.add_argument("--run", action="store_true")
    parser.add_argument("--jobs", type=int, default=int(os.environ.get("JOBS", 1)))
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    try:
        paths = (list_paths(args.files_from.read_text().splitlines()) if args.files_from
                 else list_paths(args.files) if args.files else git_paths(args.revision))
        plan = selection(paths)
        # Print shared rule explanations once, even when fallback selects every suite.
        reasons = sorted({reason for items in plan.values() for matches in items.values() for reason in matches})
        labels = {reason: f"R{i}" for i, reason in enumerate(reasons, 1)}
        for reason in reasons:
            print(f"{labels[reason]} {reason}")
        for area, items in plan.items():
            print(f"[{area}]", flush=True)
            for item, reasons in sorted(items.items()):
                if item == "goldens":
                    item += " (tests/player/golden_runner.tscn, tests/player/volume_golden_runner.tscn)"
                print(f"  {item} <- {', '.join(labels[r] for r in sorted(reasons))}", flush=True)
        if args.run:
            execute(plan["jail"], args.jobs)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"affected: {exc}\n")


if __name__ == "__main__":
    main()
