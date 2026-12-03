#!/usr/bin/env python3
"""Generate the M0 -> 2.0 naming inventory from the maintained tables in section 2."""

import argparse
import json
import re
from pathlib import Path

from project_scripts import ROOT

DOCUMENT = ROOT / "docs/dev/naming.md"
OUTPUT = ROOT / "tools/names_map.json"


def snake(name: str) -> str:
    name = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", name)
    return re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", name).lower()


def inventory() -> dict:
    section = DOCUMENT.read_text().split("\n## 2.", 1)[1].split("\n## 3.", 1)[0]
    blocks = dict(re.findall(r"^~~~(\w+)\n(.*?)^~~~$", section, re.M | re.S))
    routes = {}
    for row in blocks["routes"].splitlines():
        stage, *entries = row.split()
        for entry in entries:
            key, owner = entry.split("=")
            routes[key] = (f"M{stage}", owner)
    scripts = []
    for row in blocks["types"].splitlines():
        if row.startswith("@"):
            folder = Path("addons/cogito") / row[1:]
            continue
        source, old, target, route = row.split()
        stem, _, line = source.partition(":")
        stage, owner = routes[route]
        name = target.strip("+?")
        removed = name == "-"
        module = owner if "." in owner else None
        new_dir = "modules/" + owner.replace(".", "/") if module else owner
        dest = None if removed else f"addons/daedalion/{new_dir}/{snake(name)}.gd"
        scripts.append({
            "old_path": (folder / (stem + ".gd")).as_posix(), "old_line": int(line or 1),
            "old_symbol": name if old == "=" else None if old == "-" else old,
            "kind": "script", "decision": "delete" if removed else "move",
            "new_path": dest, "new_symbol": None if removed else name,
            "visibility": None if removed else "public" if "+" in target else "internal",
            "module_id": module, "stage": stage,
            "status": "review" if "?" in target else "planned",
            "reason": f"§2.2, route {route}", "replaced_by": [dest] if dest else [],
        })
    literals = []
    for row in blocks["literals"].splitlines():
        kind, old, new = row.split()
        literals.append({"kind": kind, "old": old, "new": new})
    for kind in ("actions", "groups"):
        for row in blocks[kind].splitlines():
            old, new = row.split()
            literals.append({"kind": kind[:-1], "old": old.split(":")[0], "new": new})
    for row in blocks["rpc"].splitlines():
        filename, owner, *entries = row.split()
        for entry in entries:
            old, new = entry.split(":")
            dest = new if new == "-" or "." in new else f"{owner}.{new}"
            literals.append({"kind": "rpc", "file": filename, "old": old, "new": dest})

    # Keep the editorial tables too, including mixed owners, wire IDs and save keys.
    tables = []
    for subsection in re.split(r"(?m)(?=^### 2\.)", section)[1:]:
        title = subsection.splitlines()[0].removeprefix("### ")
        for block in re.findall(r"(?m)(?:^\|.*\|\n)+", subsection):
            rows = [[cell.strip() for cell in line.strip("|").split(" | ")]
                    for line in block.splitlines()]
            tables.append({"section": title, "columns": rows[0], "rows": rows[2:]})
    return {"scripts": scripts, "literals": literals, "tables": tables}


def main(check: bool = False) -> int:
    generated = json.dumps(inventory(), indent=2, ensure_ascii=False) + "\n"
    if check and (not OUTPUT.exists() or OUTPUT.read_text() != generated):
        print("Naming map is stale. Run python3 tools/generate_names_map.py")
        return 1
    if not check:
        OUTPUT.write_text(generated)
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    raise SystemExit(main(parser.parse_args().check))
