#!/usr/bin/env python3
"""The relay forwards only Band sockets and removes aliases on stdin EOF."""
from pathlib import Path
import select
import socket
import subprocess
import sys
import tempfile

runtime = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix="band-relay-test-", dir="/tmp") as directory:
    state = Path(directory)
    with socket.socket(socket.AF_UNIX) as service, socket.socket(socket.AF_UNIX) as ignored:
        service.bind(str(state / "service.rpc"))
        service.listen()
        service.settimeout(5)
        ignored.bind(str(state / "other.sock"))
        (state / "fake.ctl").symlink_to(state / "service.rpc")
        with subprocess.Popen([runtime, "ssh-relay", state], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, text=True) as relay:
            try:
                assert select.select([relay.stdout], [], [], 5)[0], "Relay did not publish its socket directory"
                alias = Path(relay.stdout.readline().strip())
                assert alias.is_absolute() and alias.stat().st_mode & 0o777 == 0o700
                assert sorted(entry.name for entry in alias.iterdir()) == ["service.rpc"]
                with socket.socket(socket.AF_UNIX) as client:
                    client.settimeout(5)
                    client.connect(str(alias / "service.rpc"))
                    backend, _ = service.accept()
                    with backend:
                        backend.settimeout(5)
                        client.sendall(b"request")
                        client.shutdown(socket.SHUT_WR)
                        with backend.makefile("rb") as incoming:
                            assert incoming.read() == b"request"
                        backend.sendall(b"reply")
                        backend.shutdown(socket.SHUT_WR)
                        with client.makefile("rb") as response:
                            assert response.read() == b"reply"
            finally:
                relay.stdin.close()
                assert relay.wait(timeout=5) == 0
            assert not alias.exists()
print("PASS: SSH relay allowlist, bidirectional forwarding, half-close and cleanup")
