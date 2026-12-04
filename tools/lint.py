#!/usr/bin/env python3
"""Check GDScript lint and formatting for the project's own scripts.

    uvx --from gdtoolkit==4.5.0 python tools/lint.py
    uvx --from gdtoolkit==4.5.0 python tools/lint.py --format tests/foo.gd
"""

import argparse
import os
import sys
from pathlib import Path

from gdtoolkit.formatter import format_code
from gdtoolkit.linter import DEFAULT_CONFIG, lint_code
from gdtoolkit.parser import parser as gd_parser

from names import main as check_names
from project_scripts import ROOT, project_scripts
from test_map import main as test_map

CONFIG = ROOT / "gdlintrc"
LINE_LENGTH = 100


def load_config() -> dict:
    config = dict(DEFAULT_CONFIG)
    if CONFIG.exists():
        import yaml  # gdtoolkit depends on PyYAML

        config.update(yaml.safe_load(CONFIG.read_text()) or {})
    return config


def check_file(path: str, config: dict) -> tuple[list[str], bool]:
    """Return human-readable findings and whether the file is formatted."""
    code = (ROOT / path).read_text(encoding="utf-8-sig")
    try:
        problems = lint_code(code, config)
    except Exception as e:  # lark parse errors: gdtoolkit can't read this file
        first = str(e).strip().splitlines()[0] if str(e).strip() else type(e).__name__
        return [f"{path}: parse error: {first}"], False
    lines = [f"{path}:{p.line}: {p.description} ({p.name})" for p in problems]
    try:
        formatted = format_code(code, LINE_LENGTH) == code
    except Exception:
        formatted = False
    return lines, formatted


def main() -> int:
    # gdtoolkit 4.5 hardcodes ~/.cache on Linux, even in a read-only home.
    if sys.platform.startswith("linux") and os.getenv("XDG_CACHE_HOME"):
        gd_parser._cache_dirpath = str(Path(os.environ["XDG_CACHE_HOME"]) / "gdtoolkit")
    parser = argparse.ArgumentParser()
    parser.add_argument("--format", nargs="+", metavar="FILE", help="format files in place")
    args = parser.parse_args()

    if args.format:
        failed = 0
        for f in args.format:
            p = Path(f)
            code = p.read_text(encoding="utf-8-sig")
            try:
                p.write_text(format_code(code, LINE_LENGTH), encoding="utf-8")
            except Exception as e:  # parse error or formatter safety check
                failed += 1
                first = str(e).strip().splitlines()[0] if str(e).strip() else type(e).__name__
                print(f"FAILED {f}: {first}")
                continue
            print("formatted", f)
        return 1 if failed else 0

    config = load_config()
    scripts = project_scripts()
    problems = 0
    unformatted = 0
    for path in scripts:
        findings, formatted = check_file(path, config)
        problems += len(findings)
        for finding in findings:
            print(finding)
        if not formatted:
            unformatted += 1
            print(f"{path}: not gdformat-formatted (run tools/lint.py --format {path})")

    print(f"lint: {len(scripts)} files, {problems} problems, {unformatted} unformatted")
    map_status = test_map(["--check"])
    names_status = check_names()
    return 1 if problems or unformatted or map_status or names_status else 0


if __name__ == "__main__":
    sys.exit(main())
