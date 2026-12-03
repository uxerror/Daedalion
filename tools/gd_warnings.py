#!/usr/bin/env python3
"""Collect GDScript warnings/errors from Godot's language server (headless editor).

Godot only reports its static warnings (unused variables, shadowing, unsafe
calls...) inside the editor, so this starts `godot --headless --editor
--lsp-port`, opens every project script over LSP and collects the diagnostics.
The check fails on any warning or error.

    GODOT_BIN=godot python3 tools/gd_warnings.py
"""

import argparse
import json
import os
import re
import socket
import subprocess
import sys
import time

from project_scripts import ROOT, project_scripts

PORT = int(os.environ.get("GD_LSP_PORT", "6105"))


class Lsp:
    def __init__(self, port: int, deadline: float):
        while True:
            try:
                self.sock = socket.create_connection(("127.0.0.1", port), timeout=5)
                break
            except PermissionError:
                raise
            except OSError:
                if time.time() > deadline:
                    raise RuntimeError("Godot LSP did not start")
                time.sleep(1)
        self.sock.settimeout(1)
        self.buf = b""
        self.next_id = 1

    def send(self, method: str, params: dict, request: bool = False) -> None:
        msg = {"jsonrpc": "2.0", "method": method, "params": params}
        if request:
            msg["id"] = self.next_id
            self.next_id += 1
        body = json.dumps(msg).encode()
        self.sock.sendall(b"Content-Length: %d\r\n\r\n" % len(body) + body)

    def messages(self, timeout: float):
        end = time.time() + timeout
        while time.time() < end:
            while b"\r\n\r\n" in self.buf:
                head, rest = self.buf.split(b"\r\n\r\n", 1)
                match = re.search(rb"Content-Length: (\d+)", head)
                if not match:
                    raise RuntimeError(f"bad LSP header: {head!r}")
                length = int(match.group(1))
                if len(rest) < length:
                    break
                self.buf = rest[length:]
                yield json.loads(rest[:length])
            try:
                self.sock.settimeout(max(0.01, min(0.5, end - time.time())))
                chunk = self.sock.recv(1 << 16)
                if not chunk:
                    return
                self.buf += chunk
            except socket.timeout:
                yield None  # lets callers check their own exit conditions


def collect(godot: str, scripts: list[str]) -> dict[str, list[dict]]:
    proc = subprocess.Popen(
        [godot, "--headless", "--editor", "--path", str(ROOT), "--lsp-port", str(PORT)],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    try:
        t0 = time.time()
        lsp = Lsp(PORT, time.time() + 600)
        print(f"lsp up after {time.time() - t0:.0f}s", file=sys.stderr)
        root_uri = ROOT.as_uri()
        lsp.send("initialize", {"processId": os.getpid(), "rootUri": root_uri, "capabilities": {}}, True)
        for msg in lsp.messages(30):
            if msg and msg.get("id") == 1:
                break
        lsp.send("initialized", {})
        diags: dict[str, list[dict]] = {}
        uri_to_path = {(ROOT / p).as_uri(): p for p in scripts}
        for p in scripts:
            lsp.send("textDocument/didOpen", {"textDocument": {
                "uri": (ROOT / p).as_uri(), "languageId": "gdscript", "version": 1,
                "text": (ROOT / p).read_text(encoding="utf-8-sig")}})
            for msg in lsp.messages(0.02):
                if msg and msg.get("method") == "textDocument/publishDiagnostics":
                    path = uri_to_path.get(msg["params"]["uri"])
                    if path:
                        diags[path] = msg["params"]["diagnostics"]
        print(f"opened {len(scripts)} scripts after {time.time() - t0:.0f}s", file=sys.stderr)
        quiet_until = time.time() + 5
        for msg in lsp.messages(120):
            if msg and msg.get("method") == "textDocument/publishDiagnostics":
                path = uri_to_path.get(msg["params"]["uri"])
                if path:
                    diags[path] = msg["params"]["diagnostics"]
                quiet_until = time.time() + 5
            if len(diags) >= len(scripts) and time.time() > quiet_until:
                break
        print(f"diagnostics for {len(diags)} scripts after {time.time() - t0:.0f}s", file=sys.stderr)
        return diags
    finally:
        proc.kill()
        proc.wait()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    godot = os.environ.get("GODOT_BIN", "godot")
    scripts = project_scripts()
    try:
        diags = collect(godot, scripts)
    except (OSError, RuntimeError) as error:
        print(f"gd_warnings: {error}", file=sys.stderr)
        return 1

    missing = [path for path in scripts if path not in diags]
    errors = 0
    warnings = 0
    for path in sorted(diags):
        for diagnostic in diags[path]:
            line = diagnostic["range"]["start"]["line"] + 1
            if diagnostic.get("severity") == 1:
                errors += 1
                level = "ERROR"
            else:
                warnings += 1
                level = "WARNING"
            print(f"{level} {path}:{line}: {diagnostic['message']}")
    if missing:
        print(f"no diagnostics received for {len(missing)} script(s), e.g. {missing[:3]}")
    print(f"gd_warnings: {len(scripts)} files, {warnings} warnings, {errors} errors")
    return 1 if warnings or errors or missing else 0


if __name__ == "__main__":
    sys.exit(main())
