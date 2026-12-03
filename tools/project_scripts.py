"""Enumerate the project's GDScript sources for the static checks."""

from os import walk
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXCLUDED = {
    "addons/gdUnit4",
    "addons/godot_state_charts",
    "addons/input_helper",
}


def project_scripts() -> list[str]:
    scripts = []
    for directory, subdirectories, files in walk(ROOT):
        parent = Path(directory).relative_to(ROOT)
        subdirectories[:] = [
            name
            for name in subdirectories
            if not name.startswith(".")
            and (parent / name).as_posix() not in EXCLUDED
            and not (ROOT / parent / name / ".gdignore").exists()
        ]
        scripts.extend((parent / name).as_posix() for name in files if name.endswith(".gd"))
    return sorted(scripts)
