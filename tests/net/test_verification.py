import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from tools import affected, census, check_multiplayer as mp, verify_gdunit


class StageVerificationTest(unittest.TestCase):
    def test_rules_follow_both_names_and_widen_for_unknown_or_deleted(self):
        paths = affected.list_paths(["R090\ttests/player/grip_route.gd\tdocs/moved.md", "D\tnew/motor.gd"])
        self.assertEqual(paths, ["tests/player/grip_route.gd", "docs/moved.md", "new/motor.gd"])
        self.assertEqual(set(affected.selection(["docs/testing.md"])["jail"]), {"lint"})
        self.assertIn("flick_lab", affected.selection(paths[:2])["jail"])
        broad = affected.selection(paths)
        self.assertIn("full multiplayer", broad["jail"])
        self.assertIn("tests/net/enet_transport_test.gd", broad["ENet CI"])
        self.assertTrue(broad["host hardware"])

    def test_git_range_reads_nul_delimited_old_and_new_paths(self):
        record = b"R100\0old name.gd\0new name.gd\0D\0removed.gd\0"
        with patch.object(affected.subprocess, "check_output", return_value=record) as diff:
            self.assertEqual(affected.git_paths("base...head"), ["old name.gd", "new name.gd", "removed.gd"])
            self.assertIn("base...head", diff.call_args.args[0])

    def test_empty_manifest_or_absent_cases_fail(self):
        with tempfile.TemporaryDirectory() as d:
            manifest = Path(d) / "expected"
            manifest.touch()
            with self.assertRaisesRegex(ValueError, "empty expected"):
                verify_gdunit.verify([], manifest)
            manifest.write_text("tests/player/prop_contact_test.gd\n")
            with self.assertRaisesRegex(ValueError, "missing suites"):
                verify_gdunit.verify([], manifest)

    def test_flaky_signature(self):
        metrics = {"ack": 103, "backward_cm": 17.66}
        run = dict(route="flick_gui", topology="listen-client", rtt_ms=150,
                   clients=[{"flick_metrics": metrics}])
        assertion = "GUI flick display differs from solo"
        self.assertIsNotNone(mp.flaky_entry(run, assertion))
        for key, value in (("route", "flick"), ("topology", "dedicated"), ("rtt_ms", 16)):
            self.assertIsNone(mp.flaky_entry({**run, key: value}, assertion))
        self.assertIsNone(mp.flaky_entry(run, assertion + "!"))
        for changes in ({"ack": 102}, {"backward_cm": 17.67}, {"backward_cm": 17.64}):
            with patch.dict(metrics, changes):
                self.assertIsNone(mp.flaky_entry(run, assertion))

    def test_only_one_diagnostic_retry_archives_both_attempts(self):
        with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(io.StringIO()) as log:
            root = Path(d)
            first = mp.RegisteredFailure("known failure", root / "attempt1.json", {"ack": 103})
            scenario = mp.Scenario(root, True, role_offset=4)
            for second, verdict in ((root / "second.json", "PASS"), (first, "FAIL")):
                with patch.object(mp.Scenario, "_measure", side_effect=[first, second]) as run:
                    if verdict == "PASS":
                        # The registered open defect may pass on its single rerun; both attempts are archived.
                        scenario.measure(1, 150, 6, "flick_gui", "listen-client", barrel="barrel2")
                    else:
                        with self.assertRaisesRegex(mp.CheckFailed, "diagnostic rerun FAIL"):
                            scenario.measure(1, 150, 6, "flick_gui", "listen-client", barrel="barrel2")
                    self.assertEqual(run.call_count, 2)
                    attempts = json.loads((root / "attempt1.rerun.json").read_text())["attempts"]
                    self.assertEqual([a["verdict"] for a in attempts], ["FAIL", verdict])
            self.assertIn("FLAKY-RERUN attempt=1", log.getvalue())
            self.assertIn("FLAKY-RERUN attempt=2", log.getvalue())
            with patch.object(mp.Scenario, "_measure", side_effect=mp.CheckFailed("new")) as run:
                with self.assertRaisesRegex(mp.CheckFailed, "new"):
                    scenario.measure(1, 150, 6, "flick_gui")
                self.assertEqual(run.call_count, 1)

    def test_trace_reports_first_worst_and_coordinates(self):
        def frame(tick, x):
            return [0, "walk", [x, 0, 0], [], tick, 0]
        with self.assertRaisesRegex(mp.CheckFailed, "role=authority phase=walk .*first cmd=1 actual=.*offline=.*worst cmd=2"):
            mp.trace_gate([frame(i, x) for i, x in enumerate([0, .03, .06])],
                          [frame(i, 0) for i in range(3)], required={"walk"}, role="authority")

    def test_structural_diff(self):
        self.assertEqual(census.structural_diff({"lab": {"nodes": 1}}, {"lab": {"nodes": 2}}),
                         [{"path": "/lab/nodes", "before": 1, "after": 2}])

    def test_census_refuses_cross_build_comparison(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            baseline = root / "baseline.json"
            baseline.write_text(json.dumps({"engine": "good-build", "frames": 120, "scenes": {}}))
            with patch.object(census.subprocess, "check_output", return_value="other-build"):
                with self.assertRaisesRegex(census.CheckFailed, "build or frame count"):
                    census.compare(root, [], baseline, 120)
            self.assertFalse(json.loads((root / "structural-diff.json").read_text())["comparable"])
