#!/usr/bin/env python3
"""Refresh the test inventory in docs/dev/test-map.md or check it for drift."""

import argparse
import re
import sys
from collections import Counter

from check_multiplayer import SCENARIOS, TARGETED_SCENARIOS, scenario_names
from project_scripts import ROOT, project_scripts

MAP = ROOT / "docs/dev/test-map.md"
BEGIN = "<!-- test-map:begin -->"
END = "<!-- test-map:end -->"
STAGES = tuple(f"M{number}" for number in range(1, 18))
GOLDENS = ("tests/player/golden_runner.tscn", "tests/player/volume_golden_runner.tscn")


def suites() -> dict[str, int]:
    result = {}
    for path in project_scripts():
        if not path.startswith("tests/"):
            continue
        source = (ROOT / path).read_text(encoding="utf-8-sig")
        count = len(re.findall(r"^func test_\w+\s*\(", source, re.M))
        if count or re.search(r"^extends GdUnitTestSuite\b", source, re.M):
            result[path] = count
    return result


def annotations(table: str) -> dict[str, tuple[str, str]]:
    result = {}
    for line in table.splitlines():
        if line.startswith("| `"):
            key, *_, stage, invariant = line[2:-2].split(" | ")
            name = key.strip("`")
            if name in result:
                raise ValueError(f"{name}: duplicate row")
            result[name] = (stage, invariant)
    return result


def render(notes: dict[str, tuple[str, str]]) -> tuple[str, list[str]]:
    discovered = suites()
    missing = []
    counts = [Counter() for _ in range(4)]

    def row(name: str, column: int, *fields: str) -> str:
        stage, invariant = notes.get(name, ("?", "?"))
        if stage not in STAGES or not invariant.strip() or invariant == "?":
            missing.append(name)
        counts[column][stage] += 1
        return "| " + " | ".join((f"`{name}`", *fields, stage, invariant)) + " |"

    cases = []
    fixtures = []
    for path, count in discovered.items():
        entry = row(path, 0 if count else 1, str(count), path.split("/")[1])
        (cases if count else fixtures).append(entry)
    process = [row(name, 2, "обычный" if name in SCENARIOS else "целевой", str(len(scenario_names(name))))
               for name in (*SCENARIOS, *TARGETED_SCENARIOS)]
    goldens = [row(path, 3) for path in GOLDENS if (ROOT / path).is_file()]

    stages = [
        f"| {stage} | " + " | ".join(str(group[stage]) for group in counts) + " |"
        for stage in STAGES
    ]
    suite_header = [
        "| Путь | Функции | Подсистема | Этап | Инвариант |",
        "|---|---:|---|---|---|",
    ]
    lines = [
        "## Сводка по основному этапу", "",
        "| Этап | gdUnit | Базы gdUnit | Процессные сценарии | Golden runners |",
        "|---|---:|---:|---:|---:|",
        *stages, "",
        f"## gdUnit · {len(cases)} наборов, {sum(discovered.values())} функций", "",
        *suite_header, *cases, "",
        "### Базовые наборы без собственных тестов", "",
        *suite_header, *fixtures, "",
        f"## Процессные сценарии · {len(process)}", "",
        "| Сценарий или группа | Набор | Запуски | Этап | Инвариант |",
        "|---|---|---:|---|---|", *process, "",
        "## Golden runners", "",
        "| Путь | Этап | Инвариант |",
        "|---|---|---|", *goldens,
    ]
    return "\n\n" + "\n".join(lines) + "\n\n", missing


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail if the checked-in map is stale")
    args = parser.parse_args(argv)
    try:
        original = MAP.read_text(encoding="utf-8")
        before, body = original.split(BEGIN)
        table, after = body.split(END)
        updated, missing = render(annotations(table))
    except (OSError, ValueError) as exc:
        print(f"test map: {exc}", file=sys.stderr)
        return 1
    if not args.check:
        MAP.write_text(before + BEGIN + updated + END + after, encoding="utf-8")
    if missing:
        print("test map: add an M1–M17 stage and invariant for", *missing, sep="\n  ", file=sys.stderr)
        return 1
    if args.check and table != updated:
        print("test map: stale inventory, run python3 tools/test_map.py", file=sys.stderr)
        return 1
    print("test map: current")
    return 0


if __name__ == "__main__":
    sys.exit(main())
