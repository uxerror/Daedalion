#!/usr/bin/env python3
"""Compile every GameProfile with Godot and require the complete validator summary."""

import os
import re
import subprocess
import sys

from project_scripts import ROOT


def main() -> int:
    result = subprocess.run(
        [os.getenv("GODOT_BIN", "godot"), "--headless", "--path", str(ROOT),
         "--script", "res://tools/profile_check.gd"],
        cwd=ROOT, capture_output=True, text=True, errors="replace", timeout=120,
    )
    output = result.stdout + result.stderr
    if (result.returncode or re.search(r"SCRIPT ERROR|Parse Error|Failed to load", output)
            or not re.search(r"^PROFILE CHECK: [1-9]\d* resources, PASS$", output, re.M)):
        print(output, file=sys.stderr)
        return 1
    print("\n".join(line for line in result.stdout.splitlines()
                    if line.startswith(("res://", "PROFILE CHECK:"))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
