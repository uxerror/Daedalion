#!/usr/bin/env python3
"""Check names introduced in the 2.0 addon against the complete Godot project."""

import os
import re
import sys
from collections import defaultdict
from pathlib import Path

from generate_names_map import main as generate_map
from project_scripts import ROOT

ADDON = ROOT / "addons/daedalion"
BOOT = ADDON / "core/framework.gd"
SEGMENT = r"[a-z][a-z0-9]*(?:_[a-z0-9]+)*"
MODULE = rf"{SEGMENT}\.{SEGMENT}"
QUALIFIED = r"[a-z][a-z0-9]*(?:_[a-z0-9]+)+"
DECL = re.compile(r"^(?:@\w+(?:\([^\n]*?\))?[ \t]+)*class_name[ \t]+(\w+)", re.M)
FORBIDDEN = ("Cogito", "Daedalion", "PD", "Manager", "System", "Helper", "Util", "Tools",
             "Globals", "Base", "Advanced", "Data", "Def", "Config", "Rules")
DOMAINS = set("audio combat craft economy element input interaction inventory movement "
              "network npc physics quest save survival transport ui view".split())
ENGINE_SETTINGS = set("application audio animation debug display editor filesystem gui input "
                      "internationalization layer_names network physics rendering xr".split())


def project_files():
    for directory, subdirs, names in os.walk(ROOT):
        parent = Path(directory)
        subdirs[:] = sorted(d for d in subdirs if not d.startswith(".")
                            and not (parent / d / ".gdignore").exists())
        yield from (parent / name for name in sorted(names))


def check_text(path: Path, text: str, classes: dict[str, str]) -> list[str]:
    issues = []

    def require(kind, value, pattern):
        if not re.fullmatch(pattern, value):
            issues.append(f"{kind}: invalid {value!r}")

    def action(value):
        require("action", value, rf"(?!ui_){QUALIFIED}")

    for value in re.findall(r'\b(?:add_to_group|remove_from_group|is_in_group|get_nodes_in_group|'
                            r'get_first_node_in_group)\(\s*&?"([^"]*)"', text):
        require("group", value, QUALIFIED)
    for groups in re.findall(r'\bgroups\s*=\s*\[([^\]]*)\]', text):
        for value in re.findall(r'"([^"]*)"', groups):
            require("group", value, QUALIFIED)
    for method, value in re.findall(r'\b(add_action|action_add_event|is_action_\w+|'
                                    r'get_action_strength)\(\s*&?"([^"]*)"', text):
        if method == "add_action" or not value.startswith("ui_"):
            action(value)
    settings = re.findall(r'ProjectSettings\.(?:get|set|has)_setting\(\s*&?"([^"]*)"', text)
    settings += re.findall(r'^\s*const \w*SETTING\s*(?::=|=)\s*"([^"]*)"', text, re.M)
    for value in settings:
        if value.split("/")[0] not in ENGINE_SETTINGS:
            require("project setting", value, rf"framework/(?:{SEGMENT}/)*{SEGMENT}")

    if path.suffix not in {".tscn", ".tres"}:
        return issues
    external = {}
    for header in re.findall(r'^\[ext_resource [^\n]+', text, re.M):
        attrs = dict(re.findall(r'(\w+)="([^"]*)"', header))
        external[attrs.get("id")] = classes.get(attrs.get("path"))
    for section in re.split(r"(?m)(?=^\[(?:resource\]|sub_resource |node ))", text)[1:]:
        script = re.search(r'^script = ExtResource\("([^"]+)"\)', section, re.M)
        kind = external.get(script[1]) if script else None
        for field, value in re.findall(r'^(\w+) = &?"([^"]*)"', section, re.M):
            if field == "module_id" or (kind == "ModuleManifest" and field == "id"):
                require("module", value, MODULE)
                if value.split(".")[0] not in DOMAINS:
                    issues.append(f"unregistered module domain: {value!r}")
            if field == "action_id" or (kind in {"ActionSchema", "ActionOverride"} and field == "id"):
                action(value)
        for mapping in re.findall(r'^(?:settings_schema|settings_patch)\s*=\s*(?:Dictionary'
                                  r'\[[^\]]+\]\()?(\{[^}]*\})', section, re.M):
            for value in re.findall(r'&?"([^"]*)"\s*:', mapping):
                require("setting key", value, SEGMENT)
    return issues


def main() -> int:
    files = list(project_files())
    owners = defaultdict(list)
    parents = {}
    classes = {}
    contents = {}
    for path in files:
        if path.suffix == ".gd":
            source = path.read_text(encoding="utf-8-sig")
            for name in DECL.findall(source):
                owners[name].append(path)
                classes["res://" + path.relative_to(ROOT).as_posix()] = name
                base = re.search(r'^extends\s+(\w+)', source, re.M)
                if base:
                    parents[name] = base[1]
            if path.is_relative_to(ADDON):
                contents[path] = source

    native = set((ROOT / "tools/godot_classes_4.7.txt").read_text().splitlines())
    project = (ROOT / "project.godot").read_text()
    autoload = project.split("[autoload]", 1)[1].split("\n[", 1)[0]
    singletons = set(re.findall(r"^(\w+)=", autoload, re.M))
    issues = []
    for name, paths in owners.items():
        if name in native or name in singletons or len(paths) > 1:
            locations = ", ".join(str(p.relative_to(ROOT)) for p in paths)
            issues.append(f"global name clash {name}: {locations}")
    folded = {}
    for path in files:
        if not path.is_relative_to(ADDON) or path.suffix not in {".gd", ".tscn", ".tres", ".res"}:
            continue
        rel = path.relative_to(ADDON)
        if rel.as_posix().casefold() in folded:
            issues.append(f"{rel}: path clashes with {folded[rel.as_posix().casefold()]}")
        folded[rel.as_posix().casefold()] = rel
        if not all(re.fullmatch(SEGMENT, part) for part in (*rel.parts[:-1], rel.stem)):
            issues.append(f"{rel}: use ASCII snake_case")
        if path.suffix == ".res":
            continue
        source = contents.get(path) or path.read_text(encoding="utf-8-sig")
        if path.suffix == ".gd":
            names = DECL.findall(source)
            expected = "".join(word.capitalize() for word in path.stem.split("_"))
            # Godot registers this script as a global singleton under its filename.
            if path == BOOT and "Framework" in singletons:
                if names:
                    issues.append(f"{rel}: singleton Framework already provides the global name")
            elif names != [expected]:
                issues.append(f"{rel}: expected class_name {expected}, found {names}")
            for name in names:
                if name.startswith(("Cogito", "Daedalion")) or name.endswith(FORBIDDEN):
                    issues.append(f"{rel}: forbidden class name {name}")
                base = parents.get(name)
                visited = set()
                while base and base not in visited:
                    if base == "ModuleSettings" and not name.endswith("Settings"):
                        issues.append(f"{rel}: editable module parameters must end in Settings")
                    visited.add(base)
                    base = parents.get(base)
        issues.extend(f"{rel}: {issue}" for issue in check_text(path, source, classes))
    for issue in issues:
        print(issue)
    print(f"names: {len(contents)} new scripts, {len(issues)} findings")
    return int(bool(issues) or bool(generate_map(check=True)))


if __name__ == "__main__":
    sys.exit(main())
