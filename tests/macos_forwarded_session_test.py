#!/usr/bin/env python3
"""Opt-in acceptance test against an installed Band runtime on a Linux SSH host."""
import argparse
from contextlib import contextmanager
import json
import os
from pathlib import Path
import select
import shlex
import socket
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
import time


def rpc(state, method, **fields):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as channel:
        channel.settimeout(10)
        channel.connect(str(state / "service.rpc"))
        channel.sendall(json.dumps(dict(protocol=1, method=method, **fields)).encode() + b"\n")
        with channel.makefile("rb") as reply:
            result = json.loads(reply.readline(1024 * 1024))
    if not result["ok"]:
        raise RuntimeError(result["error"])
    return result


def wait_for(process, path):
    for _ in range(200):
        if process.poll() is not None:
            raise RuntimeError(f"Process exited before opening {path}")
        if path.is_socket():
            return
        time.sleep(0.05)
    raise TimeoutError(path)


def peer_frame(stream):
    header = stream.read(5)
    if len(header) != 5:
        raise EOFError("Peer stream closed")
    kind, length = struct.unpack(">BI", header)
    return kind, stream.read(length)


def attach_peer(state, identity, takeover=False):
    peer = socket.socket(socket.AF_UNIX)
    peer.settimeout(10)
    try:
        peer.connect(str(state / f"{identity}.ctl"))
        peer.sendall((b"ATM1\n" if takeover else b"ATS1\n") + b"f64f4aca2c29b554d111b36c3d946a9bddd159ff")
        stream = peer.makefile("rb")
        try:
            while True:
                kind, _ = peer_frame(stream)
                if kind == 3:
                    return peer, stream
                if kind in (4, 10):
                    raise AssertionError("The Linux peer could not attach")
        except BaseException:
            stream.close()
            raise
    except BaseException:
        peer.close()
        raise


def check_takeover(peers):
    for _, stream in peers[:2]:
        while peer_frame(stream)[0] != 10:
            pass
    survivor, stream = peers[2]
    probe = b"printf 'BAND_SCOPE_%s\\n' KEEP\n"
    survivor.sendall(struct.pack(">BI", 16, len(probe)) + probe)
    output = b""
    while b"BAND_SCOPE_KEEP" not in output:
        kind, chunk = peer_frame(stream)
        if kind in (4, 10):
            raise AssertionError("The unrelated workspace lost its attachment")
        if kind == 1:
            output = (output + chunk)[-65536:]


def serve(runtime, takeover=False):
    # This runs over a separate SSH connection. Keep the temporary service
    # alive through interruption of the forwarded connection under test.
    if os.uname().sysname != "Linux":
        raise RuntimeError("This acceptance test requires a Linux host")
    runtime = str(Path(runtime).resolve(strict=True))
    with TemporaryDirectory(prefix="band-ssh-test-", dir="/tmp") as directory:
        state = Path(directory)
        (state / "workspaces.json").write_text('{"version":1,"workspaces":[]}\n')
        (state / "SSH project").mkdir()
        with subprocess.Popen(
            [runtime, "service", "--state-dir", directory, "--runtime", runtime, "--cwd", directory],
            stdin=subprocess.DEVNULL, stdout=sys.stderr, stderr=sys.stderr,
        ) as service:
            launch = dict(runtime=runtime, cwd=directory)
            peers = []
            try:
                wait_for(service, state / "service.rpc")
                name = "Band Takeover Test" if takeover else "Band SSH Test"
                data = rpc(state, "workspace.create_at", title=name,
                           project_directory=directory, **launch)["data"]
                terminal = data["workspaces"][0]["terminals"][0]["id"]
                if takeover:
                    rpc(state, "terminal.create", identity=data["workspaces"][0]["id"], title="Second pane", **launch)
                    data = rpc(state, "workspace.create_at", title="Other workspace",
                               project_directory=directory, **launch)["data"]
                    for workspace in data["workspaces"]:
                        for pane in workspace["terminals"]:
                            peers.append(attach_peer(state, pane["id"]))
                workspace = data["workspaces"][0]["id"]
                if takeover:
                    data = rpc(state, "workspace.rename", identity=workspace, title="Renamed takeover test", **launch)["data"]
                print(json.dumps(dict(state=directory, terminal=terminal, workspace=workspace)), flush=True)
                for action in sys.stdin.buffer:
                    if takeover and action == b"reclaim\n":
                        check_takeover(peers)
                        for pane in data["workspaces"][0]["terminals"]:
                            peers.append(attach_peer(state, pane["id"], takeover=True))
                        continue
                    if action != b"rename\n":
                        raise AssertionError("Unknown acceptance test action")
                    workspace = data["workspaces"][0]["id"]
                    rpc(state, "workspace.rename", identity=workspace, title="Band SSH Updated", **launch)
                catalog = rpc(state, "catalog.read")["data"]
                ids = [pane["id"] for workspace in catalog["workspaces"] for pane in workspace["terminals"]]
                if takeover:
                    assert len(peers) == 5
                    assert len(ids) == 3 and all(rpc(state, "terminal.status", identity=id_)["state"] == "running" for id_ in ids)
                    print("PASS: Linux took both panes back; its other workspace retained live input", file=sys.stderr)
                elif ids != [terminal] or rpc(state, "terminal.status", identity=terminal)["state"] != "running":
                    raise AssertionError("Linux service lost the original shell or retained the spare")
            finally:
                for peer, stream in peers:
                    stream.close()
                    peer.close()
                try:
                    catalog = rpc(state, "catalog.read")["data"]
                    ids = [pane["id"] for workspace in catalog["workspaces"] for pane in workspace["terminals"]]
                    if ids:
                        rpc(state, "session.stop", terminal_ids=ids, **launch)
                finally:
                    try:
                        rpc(state, "service.shutdown")
                        service.wait(timeout=5)
                    except (OSError, subprocess.TimeoutExpired):
                        service.terminate()


def line_from(process, timeout=30):
    if not select.select([process.stdout], [], [], timeout)[0]:
        raise TimeoutError("Timed out waiting for the acceptance test")
    line = process.stdout.readline()
    if not line:
        raise RuntimeError(f"Acceptance test closed its output (status {process.poll()})")
    return line.decode().strip()


@contextmanager
def forwarding(ssh, host, local, remote, terminal):
    names = ("service.rpc", f"{terminal}.ctl")
    args = [ssh[0], "-N", *ssh[1:], "-o", "ExitOnForwardFailure=yes",
            "-o", "StreamLocalBindUnlink=yes", "-o", "StreamLocalBindMask=0177"]
    for name in names:
        args += ["-L", f"{local / name}:{remote / name}"]
    with subprocess.Popen([*args, "--", host], stdin=subprocess.DEVNULL) as tunnel:
        try:
            for name in names:
                wait_for(tunnel, local / name)
            if rpc(local, "terminal.status", identity=terminal)["state"] != "running":
                raise AssertionError("Forwarded Linux terminal is not running")
            yield
        finally:
            tunnel.terminate()
            try:
                tunnel.wait(timeout=5)
            except subprocess.TimeoutExpired:
                tunnel.kill()
                tunnel.wait()
            for name in names:
                (local / name).unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", help="Existing SSH alias with a trusted host key")
    parser.add_argument("linux_runtime", help="Absolute path to an installed band-session on the host")
    parser.add_argument("--manual", action="store_true", help="Exercise independently managed forwarding")
    parser.add_argument("--relay-runtime", help="Absolute path to band-session with relay support on Linux")
    parser.add_argument("--takeover", action="store_true", help="Verify whole-workspace takeover from an attached Linux peer")
    parser.add_argument("--mixed", action="store_true", help="Verify a Linux workspace alongside local workspaces in one window")
    parser.add_argument("--restart", action="store_true", help="Verify a saved Linux workspace is restored by a second AppKit process")
    args = parser.parse_args()
    mixed = args.mixed or args.restart
    takeover = args.takeover or mixed
    if not args.linux_runtime.startswith("/"):
        parser.error("linux_runtime must be an absolute path")
    if takeover and args.manual:
        parser.error("--takeover requires managed SSH")
    if args.relay_runtime and (args.manual or not args.relay_runtime.startswith("/")):
        parser.error("--relay-runtime requires managed SSH and an absolute path")
    root = Path(__file__).resolve().parents[1]
    app = root / ".local/build/mac-client/band-mac"
    runtime = root / "target/debug/band-session"
    if not app.is_file() or not runtime.is_file():
        parser.error("Run just mac-client-build first")

    ssh = ["ssh", "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
           "-o", "ConnectTimeout=8", "-o", "ControlPath=none"]
    fixture = Path(__file__).read_text().split("\ndef line_from(", 1)[0]
    fixture += "\nserve(sys.argv[1], sys.argv[2] == 'takeover')\n"
    command = shlex.join(["python3", "-u", "-c", fixture, args.linux_runtime, "takeover" if takeover else "manage"])
    with TemporaryDirectory(prefix="band-ssh-", dir="/tmp") as directory, subprocess.Popen(
        [*ssh, "--", args.host, command], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0,
    ) as server:
        local = Path(directory).resolve()
        client = None
        try:
            info = json.loads(line_from(server))
            remote = Path(info["state"])
            terminal = info["terminal"]
            if args.manual:
                with forwarding(ssh, args.host, local, remote, terminal):
                    client = subprocess.Popen(
                        [app, runtime, "--forwarded-state", local, args.host, "--forwarded-test"],
                        stdout=subprocess.PIPE, bufsize=0,
                    )
                    assert line_from(client) == "BREAK SSH"
                assert line_from(client) == "RESTORE SSH"
                with forwarding(ssh, args.host, local, remote, terminal):
                    (local / "test.ready").touch()
                    assert client.wait(timeout=30) == 0
            else:
                transport = ["--ssh", args.host, remote]
                if args.relay_runtime:
                    transport = ["--ssh-relay", args.host, remote, args.relay_runtime]
                if takeover:
                    transport.extend(("--workspace-id", info["workspace"]))
                env = None
                if mixed:
                    profile = dict(host=args.host, directory=str(remote), relay=args.relay_runtime or "", workspace=info["workspace"])
                    env = dict(os.environ, BAND_TEST_SSH_WORKSPACE=json.dumps(profile))
                    if args.restart:
                        env.update(BAND_TEST_SSH_RESTORE_STATE=str(local), BAND_TEST_SSH_RESTORE_PHASE="save")
                launch = [app, runtime, "--service-test"] if mixed else [app, runtime, *transport, "--forwarded-test"]
                client = subprocess.Popen(
                    launch, stdout=subprocess.PIPE, bufsize=0, env=env,
                )
                if takeover:
                    assert line_from(client) == "TAKEOVER READY"
                    server.stdin.write(b"reclaim\n")
                else:
                    assert line_from(client) == "RENAME WORKSPACE"
                    server.stdin.write(b"rename\n")
                assert client.wait(timeout=30) == 0
            print(line_from(client), flush=True)
            if args.restart:
                env["BAND_TEST_SSH_RESTORE_PHASE"] = "restore"
                client = subprocess.Popen(launch, stdout=subprocess.PIPE, bufsize=0, env=env)
                assert client.wait(timeout=30) == 0
                print(line_from(client), flush=True)
        finally:
            try:
                if client is not None and client.poll() is None:
                    client.terminate()
                    try:
                        client.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        client.kill()
                        client.wait()
            finally:
                server.stdin.close()
                try:
                    if server.wait(timeout=30) != 0:
                        raise RuntimeError("The Linux acceptance test or its cleanup failed")
                except subprocess.TimeoutExpired:
                    server.terminate()
                    server.wait()
                    raise


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] in ("--serve", "--serve-takeover"):
        serve(sys.argv[2], takeover=sys.argv[1] == "--serve-takeover")
    else:
        main()
