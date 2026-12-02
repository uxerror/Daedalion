"""Exercise the server-port handoff with four workers paused before Godot binds."""
import errno
import socket
import threading
from concurrent.futures import ThreadPoolExecutor
from unittest import TestCase
from unittest.mock import patch

from tools.check_multiplayer import available_port


class MultiplayerPortTest(TestCase):
    def test_parallel_workers_skip_reserved_and_occupied_ports(self):
        claims = {(socket.SOCK_DGRAM, 10240)}
        lock = threading.Lock()
        both_probed = threading.Barrier(4)

        class BoundSocket:
            def __init__(self, _family, kind):
                self.kind = kind
                self.claim = None

            def bind(self, address):
                claim = self.kind, address[1]
                with lock:
                    if claim in claims:
                        raise OSError(errno.EADDRINUSE, "in use")
                    claims.add(claim)
                    self.claim = claim

            def close(self):
                with lock:
                    claims.discard(self.claim)

            def __enter__(self):
                return self

            def __exit__(self, *_):
                self.close()

        def probe(_):
            port = available_port()
            both_probed.wait(timeout=5)
            return port

        with (patch("tools.check_multiplayer.socket.socket", BoundSocket),
              patch("tools.check_multiplayer.random.SystemRandom.shuffle", lambda _, ports: None),
              patch("tools.check_multiplayer.Path.read_text", return_value="32768 60999"),
              ThreadPoolExecutor(4) as workers):
            self.assertCountEqual(workers.map(probe, range(4)), range(10241, 10245))
