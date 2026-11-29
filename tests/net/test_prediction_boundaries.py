"""Regression for the file-driven chair interaction in the multiplayer harness."""

from collections import deque
from pathlib import Path
from types import SimpleNamespace
import unittest

from tools.check_multiplayer import Scenario


class ChairStageTest(unittest.TestCase):
    def test_owner_lands_before_authority(self):
        scenario = Scenario(Path(), file_transport=True)
        landed = {"actors": {"Ada": ["Lobby", 4, 50.801, 1.1]}, "modes": {"Ada": "IDLE"}}
        owner = SimpleNamespace(samples=[dict(landed, route_rest=True)], events=deque())
        airborne = {"actors": {"Ada": ["Lobby", 4, 50.943, 1.1]}, "modes": {"Ada": "AIR_CONTROL"}}
        server = SimpleNamespace(samples=[dict(airborne, grounded={"Ada": False})])
        scenario.server = server
        # On the first floor contact, the seat guard can still see is_in_air.
        landings = iter(dict(landed, grounded={"Ada": ready}) for ready in (False, True))
        scenario.next_line = lambda: server.samples.append(next(landings))
        requests = []

        def order(role, **command):
            if role is server:
                self.assertEqual(command, {"op": "chair_start", "who": "Ada"})
                return
            self.assertTrue(server.samples[-1]["grounded"]["Ada"], "Posture blocks interaction")
            self.assertEqual(command, {"op": "use",
                                       "component": "CogitoSittable2/BasicInteraction"})
            seated = not requests
            requests.append(seated)
            role.events.append('NET RESULT {"ok": true}')
            role.samples.append(dict(landed, seated=seated, predicting=not seated))

        scenario.order = order
        self.assertTrue(scenario._use_lobby_chair(owner, enabled=True)["seated"])
        self.assertEqual(requests, [True, False])
        self.assertFalse(owner.events)
