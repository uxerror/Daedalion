"""Exercise the actual stdout warning and cooldown on a socket-free, overloaded server."""

import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
import unittest


class ServerOverloadTest(unittest.TestCase):
    def test_sustained_slow_ticks(self):
        root = Path(__file__).resolve().parents[2]
        with tempfile.TemporaryDirectory() as work:
            bus = Path(work) / "bus"
            bus.mkdir()
            env = dict(os.environ, XDG_DATA_HOME=work, COGITO_FILE_BUS=str(bus),
                       COGITO_TEST_TICK_DELAY_MS="25")
            cmd = ["nice", "-n", "19", "timeout", "60", os.getenv("GODOT_BIN", "godot"),
                   "--headless", "--path", str(root), "res://tests/net/server_tick_probe.tscn",
                   "--", "server", "res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn", "0", "36"]
            warnings = []
            statuses = []
            begin = None
            with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  text=True, env=env) as proc:
                for line in proc.stdout:
                    if line.startswith("PROFILE BEGIN"):
                        begin = time.monotonic()
                    if line.startswith("NET OVERLOAD"):
                        warnings.append((time.monotonic(), line.strip()))
                        if len(warnings) == 1:
                            world, = Path(work).glob("**/worlds/default")
                            subprocess.run(["sh", root / "server/daedalion-server-ctl", world, "list"],
                                           check=True, capture_output=True)
                    if line.startswith("NET TICK "):
                        statuses.append(line.strip())
                self.assertEqual(proc.wait(), 0)
            self.assertIsNotNone(begin)
            self.assertEqual(len(warnings), 2, warnings)
            self.assertGreaterEqual(warnings[0][0] - begin, 2.9)
            self.assertGreaterEqual(warnings[1][0] - warnings[0][0], 29.9)
            for _, line in warnings:
                match = re.fullmatch(r"NET OVERLOAD tick_p95_ms=(\d+\.\d+) budget_ms=16.67 room=COGITO_3_Lobby", line)
                self.assertIsNotNone(match, line)
                self.assertGreaterEqual(float(match[1]), 25)
            self.assertEqual(len(statuses), 1, statuses)
            self.assertRegex(statuses[0], r"budget_ms=16.67 room=COGITO_3_Lobby overloaded=true$")


if __name__ == "__main__":
    unittest.main()
