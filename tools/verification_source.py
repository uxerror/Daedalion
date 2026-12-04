"""Content identity of the working inputs, including local edits in a gitless checkout."""
import hashlib
from pathlib import Path


def fingerprint(root=None):
    root = root or Path(__file__).resolve().parents[1]
    inputs = [root / name for name in ("project.godot", "default_bus_layout.tres", "export_presets.cfg")]
    for base in ("addons", "tests", "tools", "server"):
        inputs.extend(path for path in (root / base).rglob("*")
                      if path.is_file() and "__pycache__" not in path.parts and path.suffix != ".pyc")
    digest = hashlib.sha256()
    for path in sorted(inputs):
        digest.update(path.relative_to(root).as_posix().encode() + b"\0")
        with path.open("rb") as stream:
            digest.update(hashlib.file_digest(stream, "sha256").digest())
    return digest.hexdigest()
