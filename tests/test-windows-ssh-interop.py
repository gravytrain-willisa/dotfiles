#!/usr/bin/env python3
"""Exercise Windows SSH pipes and tunnels against a disposable local SSH server.

Requires paramiko and rsync. The test server accepts no-password auth only on
loopback, uses an ephemeral host key, and runs commands in the temporary tree.
"""
import os
import shlex
import socket
import subprocess
import tempfile
import threading
import time
from pathlib import Path

import paramiko

root = Path(__file__).resolve().parent.parent
windows_ssh = os.environ.get("TEST_SSH_EXECUTABLE", "/mnt/c/Windows/System32/OpenSSH/ssh.exe")


class Server(paramiko.ServerInterface):
    def __init__(self, cwd):
        self.cwd = cwd
        self.command = None
        self.target = None
        self.ready = threading.Event()

    def check_auth_none(self, username):
        return paramiko.AUTH_SUCCESSFUL

    def check_channel_request(self, kind, chanid):
        return paramiko.OPEN_SUCCEEDED if kind == "session" else paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED

    def check_channel_direct_tcpip_request(self, chanid, origin, destination):
        if destination != allowed_target:
            return paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED
        self.target = destination
        self.ready.set()
        return paramiko.OPEN_SUCCEEDED

    def check_channel_exec_request(self, channel, command):
        args = shlex.split(command.decode())
        if args != ["printf", "interop-ok"] and not (
            len(args) == 5 and args[:2] == ["rsync", "--server"]
            and args[2].startswith("-e.") and args[3:] == [".", str(self.cwd / "received")]
        ):
            return False
        self.command = args
        self.ready.set()
        return True


def pump(source, destination, stop):
    try:
        while True:
            data = source.recv(65536)
            if not data:
                break
            destination.sendall(data)
    except (OSError, EOFError):
        pass
    finally:
        stop()


def handle(client, host_key, cwd):
    transport = paramiko.Transport(client)
    transport.add_server_key(host_key)
    server = Server(cwd)
    try:
        transport.start_server(server=server)
        channel = transport.accept(10)
        if channel is None or not server.ready.wait(10):
            return
        if server.target:
            peer = socket.create_connection(server.target, timeout=5)
            a = threading.Thread(target=pump, args=(channel, peer, lambda: peer.shutdown(socket.SHUT_WR)), daemon=True)
            a.start()
            pump(peer, channel, channel.shutdown_write)
            a.join(5)
            peer.close()
        else:
            process = subprocess.Popen(server.command, cwd=cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

            def input_to_process():
                try:
                    while True:
                        data = channel.recv(65536)
                        if not data:
                            break
                        process.stdin.write(data)
                        process.stdin.flush()
                except (OSError, EOFError, BrokenPipeError):
                    pass
                finally:
                    process.stdin.close()

            threading.Thread(target=input_to_process, daemon=True).start()
            while True:
                data = process.stdout.read1(65536)
                if not data:
                    break
                channel.sendall(data)
            error = process.stderr.read()
            if error:
                channel.sendall_stderr(error)
            channel.send_exit_status(process.wait())
            channel.close()
    except (EOFError, OSError, paramiko.SSHException) as exc:
        print("SSH test server:", exc)
    finally:
        transport.close()


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


with tempfile.TemporaryDirectory(prefix=".test-interop.", dir=root) as directory:
    directory = Path(directory)
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    listener.settimeout(1)
    port = listener.getsockname()[1]
    host_key = paramiko.RSAKey.generate(2048)
    stopped = threading.Event()
    allowed_target = None

    def serve():
        while not stopped.is_set():
            try:
                client, _ = listener.accept()
                threading.Thread(target=handle, args=(client, host_key, directory), daemon=True).start()
            except socket.timeout:
                continue
            except OSError:
                break

    threading.Thread(target=serve, daemon=True).start()
    common = [windows_ssh, "-F", "NUL", "-o", "UserKnownHostsFile=NUL", "-o", "StrictHostKeyChecking=no", "-o", "ConnectTimeout=5", "-p", str(port)]
    try:
        result = subprocess.run(common + ["test@127.0.0.1", "printf", "interop-ok"], capture_output=True, timeout=20)
        if result.returncode or result.stdout != b"interop-ok":
            raise RuntimeError(f"Windows SSH command failed: {result.returncode} {result.stderr!r} {result.stdout!r}")
        print("Windows SSH command and stdout: passed")

        wrapper = directory / "ssh-for-rsync"
        wrapper.write_text("#!/bin/sh\nexec " + " ".join(shlex.quote(x) for x in common) + ' "$@"\n')
        wrapper.chmod(0o700)
        source = directory / "source"
        source.write_bytes(bytes(range(256)) * 1024)
        target = directory / "received"
        result = subprocess.run(["rsync", "-e", str(wrapper), str(source), "test@127.0.0.1:" + str(target)], capture_output=True, timeout=30)
        if result.returncode or not target.exists() or source.read_bytes() != target.read_bytes():
            raise RuntimeError(f"rsync over Windows SSH failed: {result.returncode} {result.stderr!r}")
        print("rsync binary pipes over Windows SSH: passed")

        target_socket = socket.socket()
        target_socket.bind(("127.0.0.1", 0))
        target_socket.listen()
        target_socket.settimeout(10)
        allowed_target = ("127.0.0.1", target_socket.getsockname()[1])
        forward_port = free_port()
        forward = subprocess.Popen(common + ["-o", "ExitOnForwardFailure=yes", "-N", "-L", f"127.0.0.1:{forward_port}:127.0.0.1:{target_socket.getsockname()[1]}", "test@127.0.0.1"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            for attempt in range(50):
                try:
                    connection = socket.create_connection(("127.0.0.1", forward_port), timeout=1)
                    break
                except OSError:
                    if forward.poll() is not None:
                        raise RuntimeError(f"Windows tunnel exited: {forward.stderr.read()!r}")
                    time.sleep(0.1)
            else:
                script = ("$ErrorActionPreference = 'Stop'; $c = $null; "
                          f"for ($i=0; $i -lt 20; $i++) {{ try {{ $c = [System.Net.Sockets.TcpClient]::new('127.0.0.1',{forward_port}); break }} catch {{ Start-Sleep -Milliseconds 250 }} }}; "
                          "if ($null -eq $c) { exit 1 }; $b = [System.Text.Encoding]::ASCII.GetBytes('windows-ok'); "
                          "$c.GetStream().Write($b, 0, $b.Length); $c.Close()")
                probe = subprocess.run(["/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script], capture_output=True, timeout=20)
                if probe.returncode:
                    raise RuntimeError(f"Windows tunnel also unreachable from Windows: {probe.stderr!r}")
                peer, _ = target_socket.accept()
                if peer.recv(64) != b"windows-ok":
                    raise RuntimeError("Windows-side tunnel failed to forward bytes")
                peer.close()
                linux_port = free_port()
                linux = subprocess.Popen(["/usr/bin/ssh", "-F", "/dev/null", "-o", "UserKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=no", "-p", str(port), "-N", "-L", f"127.0.0.1:{linux_port}:127.0.0.1:{target_socket.getsockname()[1]}", "test@127.0.0.1"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                try:
                    for _ in range(50):
                        try:
                            local = socket.create_connection(("127.0.0.1", linux_port), timeout=1)
                            break
                        except OSError:
                            if linux.poll() is not None:
                                raise RuntimeError(f"Linux tunnel exited: {linux.stderr.read()!r}")
                            time.sleep(0.1)
                    else:
                        raise RuntimeError("Linux tunnel not reachable from WSL loopback")
                    local.sendall(b"linux-ok")
                    peer, _ = target_socket.accept()
                    if peer.recv(64) != b"linux-ok":
                        raise RuntimeError("Linux tunnel did not forward bytes")
                    peer.close()
                    local.close()
                    print("Linux SSH WSL-loopback tunnel: passed")
                finally:
                    linux.terminate()
                    linux.wait(timeout=10)
                raise RuntimeError("Windows tunnel works on Windows loopback but is not reachable from WSL loopback")
            connection.sendall(b"tunnel-ok")
            peer, _ = target_socket.accept()
            if peer.recv(64) != b"tunnel-ok":
                raise RuntimeError("Windows tunnel did not forward bytes")
            peer.close()
            connection.close()
            print("Windows SSH TCP tunnel: passed")
        finally:
            forward.terminate()
            forward.wait(timeout=10)
            target_socket.close()
    finally:
        stopped.set()
        listener.close()