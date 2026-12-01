"""Carry's simulated link clock, using datagrams without opening a socket."""

from collections import deque
from unittest import TestCase
from unittest.mock import patch

from tools.check_multiplayer import DelayRelay


class CarryRelayTest(TestCase):
    def test_frame_delivers_both_directions_only_when_the_link_deadline_passes(self):
        owner = ("127.0.0.1", 2)
        with (patch("tools.check_multiplayer.socket.socket") as socket,
              patch("tools.check_multiplayer.threading.Thread"),
              patch("tools.check_multiplayer.select.select") as readable):
            link = socket.return_value
            link.getsockname.return_value = ("127.0.0.1", 3)
            relay = DelayRelay(1)
            relay.profile(150, carry=True)
            packets = deque([(b"command", owner), (b"checkpoint", relay.server)])
            link.recvfrom.side_effect = lambda _: packets.popleft()
            readable.side_effect = lambda *_: ([link] if packets else [], [], [])
            relay.begin_frames()
            relay.frame(10)
            # Even several polls at this frame cannot exhaust a 75 +/- 10 ms link.
            for _ in range(5):
                relay.frame(10)
            relay.frame(10.064)
            link.sendto.assert_not_called()
            relay.frame(10.086)
            self.assertCountEqual(
                [call.args for call in link.sendto.call_args_list],
                [(b"command", relay.server), (b"checkpoint", owner)],
            )
            relay.close()
