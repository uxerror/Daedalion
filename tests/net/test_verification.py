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

    def test_checkpoint_ground_and_moved_suites_keep_their_invariants(self):
        codec = "tests/core/checkpoint/owner_checkpoint_codec_test.gd"
        ground = "tests/modules/movement/"
        paths = {
            "addons/daedalion/core/checkpoint/owner_checkpoint_codec.gd": [codec, "tests/net/net_owner_session_test.gd"],
            "addons/daedalion/modules/combat/equipment/equipment_phase_record.gd": [codec, "tests/net/net_wield_phase_test.gd"],
            "tests/core/checkpoint/owner_checkpoint_fixture.gd": [codec, "tests/net/net_seats_test.gd"],
            "tests/modules/movement/trailing_checkpoint_codec.gd": [codec],
            "tests/modules/movement/ground_authority_fixture.gd": [ground + "ground_authority_test.gd",
                                                                  "tests/net/net_authority_movement_test.gd"],
            "tests/net/net_owner_codec_test.gd.uid": [codec],
            "tests/net/net_authority_trace_test.gd": [ground + "ground_authority_trace_test.gd"],
            "tests/player/golden_movement_test.gd.uid": [ground + "golden_movement_test.gd"],
            "tests/player/movement_step_test.gd": [ground + "ground_rules_test.gd"],
            "tests/net/net_authority_movement_test.gd": [ground + "ground_authority_test.gd"],
            "tests/net/net_prediction_boundaries_test.gd": [ground + "ground_prediction_test.gd"],
        }
        for module in ("posture", "sprint", "stamina", "bunny_hop", "slide", "stairs", "landing"):
            paths[f"addons/daedalion/modules/movement/{module}/manifest.tres"] = [
                ground + f"ground_{kind}_test.gd" for kind in ("profile", "rules", "authority", "prediction")
            ] + [ground + "ground_authority_trace_test.gd", "flick_lab"]
        for path, targets in paths.items():
            with self.subTest(path=path):
                selected = affected.selection([path])["jail"]
                self.assertNotIn("full multiplayer", list(selected))
                self.assertTrue(set(targets).issubset(selected), targets)
                self.assertIn("goldens", selected)
                self.assertTrue(all(Path(item).is_file() for item in selected if item.endswith(".gd")))

    def test_owner_checkpoint_fixtures_select_authority_and_replay_consumers(self):
        fixtures = (
            "tests/core/checkpoint/owner_checkpoint_fixture.gd",
            "tests/net/owner_checkpoint_trace.gd",
        )
        targets = {
            "tests/modules/movement/ground_authority_test.gd",
            "tests/modules/movement/ground_authority_trace_test.gd",
            "tests/net/net_authority_movement_test.gd",
            "tests/net/net_prediction_boundaries_test.gd",
            "tests/net/net_prediction_ledge_roll_test.gd",
            "tests/net/net_prediction_support_test.gd",
            "tests/core/checkpoint/owner_checkpoint_codec_test.gd",
            "tests/net/net_grip_replay_test.gd",
            "tests/net/net_seats_test.gd",
            "tests/net/net_travel_test.gd",
            "tests/net/net_contact_rider_test.gd",
            "tests/net/net_owner_session_test.gd",
            "tests/net/net_prediction_alloc_test.gd",
            "tests/net/net_prediction_handoff_test.gd",
            *affected.rules.CORE,
        }
        for path in fixtures:
            with self.subTest(path=path):
                selected = affected.selection([path])["jail"]
                self.assertNotIn("full multiplayer", selected)
                self.assertEqual(sorted(targets - selected.keys()), [])

    def test_cross_cutting_paths_still_widen(self):
        for path in ("addons/unknown/runtime.gd", "project.godot", "addons/cogito/Networking/net_protocol.gd",
                     "addons/daedalion/core/profile/profile_compiler.gd", "addons/cogito/Networking/net_transport.gd",
                     "addons/cogito/Networking/enet_transport.gd", "addons/cogito/Networking/net_command_channel.gd"):
            with self.subTest(path=path):
                self.assertIn("full multiplayer", affected.selection([path])["jail"])

        channel = "addons/cogito/Networking/net_command_channel.gd"
        reasons = affected.selection([channel])["jail"]["tests/net/net_authority_movement_test.gd"]
        self.assertIn(f"authority and owner checkpoints ({channel})", reasons)

    def test_file_transport_subprocess_uses_requested_bounded_jobs(self):
        for requested, expected in ((1, 1), (2, 2), (4, 4), (7, 4)):
            with self.subTest(jobs=requested), patch.object(affected.subprocess, "run") as launch:
                affected.execute({"full multiplayer", "flick_gui"}, requested)
                self.assertEqual(launch.call_count, 2)
                for call in launch.call_args_list:
                    argv = call.args[0]
                    self.assertIn("--file-transport", argv)
                    self.assertEqual(argv[argv.index("--jobs") + 1], str(expected))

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
