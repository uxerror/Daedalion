from collections import OrderedDict
import copy
import contextlib
import io
import json
from pathlib import Path
import tempfile
from unittest.mock import patch
import unittest

from tools import release_gate as gate


class QualificationTest(unittest.TestCase):
    def test_budget_and_missing_evidence(self):
        config = {"parts": ["matrix"], "players": [1], "rtts": [0], "seconds": 10, "transport": "file"}
        owner = {"client": "P1", "up_Bps": 12288, "down_Bps": 65536, "predicted_ticks": 601,
                 "replay_per_tick_us": {"n": 601}, "link_ms": [0, 0], "traffic_bytes": [1, 1],
                 "admission_payload_bytes": [100, 100], "suspensions": {}}
        owner["memory_bytes"] = [10, 11, 12]
        owner["observed_age_ticks"] = {}
        for name in ("live_step_us", "depth", "correction_cm", "matched_ack_cm", "nonempty_correction_us",
                     "forced_us", "forced_depth", "replay_per_command_us", "replay_per_correction_us"):
            owner[name] = gate.mp.percentiles([])
        owner["replay_per_tick_us"] = gate.mp.percentiles([0] * 601)
        report = {"config": config, "cells": {}}
        for cell in gate.plan(config):
            report["cells"][cell.key] = {"clients": [copy.deepcopy(owner)], "seconds": 10,
                "server_tick_us": {"n": 600}, "scene": cell.scene, "route": "steady", "cpu": "test",
                "godot": "test", "affinity": [0], "entities": 1, "worst_frame_interval_us": 16667,
                "memory_bytes": [10, 11, 12],
                "rtt_ms": 0, "players": 1, "transport": "file", "topology": "dedicated"}
        self.assertTrue(all(g["pass"] for g in gate.audit(report)))
        row = report["cells"][cell.key]
        row["clients"][0]["down_Bps"] += .25
        failures = [g for g in gate.audit(report) if not g["pass"]]
        self.assertEqual([(g["gate"], g["margin"]) for g in failures], [("P1 downstream", -.25)])
        self.assertEqual((failures[0]["role"], failures[0]["phase"]), ("owner/P1", "organic"))
        del row["clients"][0]["link_ms"]
        self.assertFalse(all(g["pass"] for g in gate.audit(report)))

    def test_enet_fragment_and_ack(self):
        # Peer header, one ACK and one SEND_FRAGMENT with a three-byte payload.
        packet = bytes(2) + bytes([1]) + bytes(7) + bytes([8, 0, 0, 0, 0, 0, 0, 3]) + bytes(16) + b"abc"
        history = OrderedDict()
        self.assertEqual(gate.mp.enet_segments(packet, history), (3, 1, 0))
        self.assertEqual(gate.mp.enet_segments(packet, history), (3, 1, 3))
        with self.assertRaises(ValueError):
            gate.mp.enet_segments(packet[:-1])

    def test_interrupted_soak_keeps_completed_observations(self):
        cell = gate.Cell("soak", "churn")
        lap = {"desync_m": .1, "counts": {}, "owner_counts": {}}
        row = {"error": "server exited", "elapsed_s": 9, "laps": [lap]}
        results = gate.checked(cell, row, {"soak_minutes": 3})
        self.assertTrue(any(g["gate"].startswith("execution:") for g in results))
        self.assertTrue(any(g["value"] == .1 and not g["pass"] for g in results))

    def test_default_plan(self):
        config = {"parts": gate.PARTS, "players": [1, 2, 4, 8], "rtts": [0, 16, 150]}
        cells = gate.plan(config)
        self.assertEqual(len([c for c in cells if c.part == "matrix"]), 24)
        self.assertEqual({c.route for c in cells if c.forced}, {"steady", *gate.LOADS})
        self.assertEqual(len({c.key for c in cells}), len(cells))

    def test_exact_behavior_selection(self):
        config = {"parts": gate.PARTS, "players": [1], "rtts": [16, 150]}
        key = "behavior/flick/COGITO_4_Laboratory/1/150/listen-client/False"
        self.assertEqual([c.key for c in gate.plan(dict(config, selection=[key]))], [key])
        for bad in ([], ["flick"], [key, "unknown"]):
            with self.assertRaises(ValueError):
                gate.plan(dict(config, selection=bad))

    def test_manifest_options_partial_verdict_and_resume(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            selected = root / "cells.txt"
            first, second = [gate.Cell("behavior", name).key for name in ("menus", "ns7")]
            selected.write_text(second + "\n")
            path = root / "reports" / "partial.json"
            args = ["--cell", first, "--cell", first, "--cells-from", str(selected),
                    "--report", str(path), "--jobs", "1"]
            with (patch.object(gate.mp, "ROOT", root),
                  patch.object(gate.os, "sched_getaffinity", return_value=set(range(8))),
                  patch.object(gate.os, "sched_setaffinity"),
                  patch.object(gate.subprocess, "check_output", return_value="engine-build"),
                  patch.object(gate, "fingerprint", return_value="original") as digest,
                  patch.object(gate, "execute", return_value={"rc": 0}) as execute,
                  contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO())):
                self.assertEqual(gate.main(args), 0)
                data = json.loads(path.read_text())
                self.assertTrue(data["pass"])
                self.assertFalse(data["full_enet_matrix_passed"])
                self.assertEqual(set(data["cells"]), {first, second})
                self.assertEqual(gate.main([*args, "--resume"]), 0)
                self.assertEqual(execute.call_count, 2)
                digest.return_value = "new motor"
                with self.assertRaises(SystemExit):
                    gate.main([*args, "--resume"])
                self.assertEqual(execute.call_count, 2)

    def test_fingerprint_covers_runtime_and_capture_inputs(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            for name in ("project.godot", "default_bus_layout.tres", "export_presets.cfg"):
                (root / name).touch()
            for name in ("addons/daedalion/motor.gd", "tests/gui.json", "addons/data.res",
                         "addons/motor.gd.uid", "addons/texture.png.import"):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"before")
                before = gate.fingerprint(root)
                path.write_bytes(b"after")
                self.assertNotEqual(before, gate.fingerprint(root), name)
