#!/usr/bin/env python3
"""Exercise Omagma's normal HTTPS path with a private test CA and loopback DNS.

Linux, Bubblewrap, Python 3 and OpenSSL 3. Run under the cooperative host lock.
The child has no external network, personal configuration or host trust store.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import shutil
import socket
import ssl
import subprocess
import tempfile

import terminal_sail as fixture


def credentials(root, env):
    def openssl(*args):
        subprocess.run(["openssl", *args], env=dict(env, OPENSSL_CONF=os.devnull), check=True,
                       capture_output=True, timeout=15, cwd=root)

    config = root / "subject.cnf"
    config.write_text("[req]\ndistinguished_name = dn\n[dn]\n")
    key = ["-newkey", "rsa:2048", "-noenc", "-config", str(config)]
    openssl("req", "-new", "-x509", "-days", "1", *key,
            "-subj", "/CN=Temporary test root", "-addext", "basicConstraints=critical,CA:TRUE",
            "-addext", "keyUsage=critical,keyCertSign,cRLSign", "-keyout", "ca.key", "-out", "ca.pem")
    openssl("req", "-new", *key, "-subj", "/CN=mail.example.test", "-keyout", "leaf.key", "-out", "leaf.csr")
    (root / "extensions").write_text("subjectAltName=DNS:mail.example.test\n"
                                     "basicConstraints=critical,CA:FALSE\nextendedKeyUsage=serverAuth\n")
    openssl("x509", "-req", "-in", "leaf.csr", "-days", "1", "-CA", "ca.pem", "-CAkey", "ca.key",
            "-extfile", "extensions", "-out", "leaf.pem")
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(root / "leaf.pem", root / "leaf.key")
    return context


def check():
    if {n for _, n in socket.if_nameindex()} != {"lo"} or not Path("/etc/ssl/certs/ca-certificates.crt").is_symlink():
        raise SystemExit("This test runs only in its own temporary network and filesystem.")
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as name:
        work = Path(name)
        env = dict(PATH=os.defpath, LANG="C.UTF-8", TZ="UTC", TERM="xterm-256color")
        for key in ("HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_RUNTIME_DIR"):
            directory = work / key
            directory.mkdir()
            env[key] = str(directory)
        tls = credentials(work, env)
        mailbox = fixture.Mailbox(work, "openssl", env)
        with fixture.serve(mailbox, tls):
            trust = Path("/tmp/sail-fixture-ca.pem")
            trust.symlink_to(work / "ca.pem")
            cli = fixture.CLI(Path("/client"), env, work, mailbox.origin, mixed=False)
            fixture.setup(cli, mailbox, mixed=False)
            fixture.mailbox_checks(cli, mailbox)
            fixture.send_checks(cli, mailbox)
            mailbox.active = True
            before = len(mailbox.calls)
            other = fixture.CLI(Path("/client"), env, work, mailbox.origin.replace("mail.", "other."), mixed=False)
            other.call("sail.pair")
            other.call("sail.status", error="SailTransport")
            assert len(mailbox.calls) == before
            trust.unlink()
            cli = fixture.CLI(Path("/client"), env, work, mailbox.origin, mixed=False)
            cli.call("sail.status", error="SailTransport")
            assert len(mailbox.calls) == before
            trust.symlink_to(work / "ca.pem")
            assert cli.call("sail.status")["canSend"]
            assert len(mailbox.calls) > before
    print("Sail HTTPS passed. Only the matching server name and trusted test CA reached the mailbox.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path)
    parser.add_argument("--inside", action="store_true", help=argparse.SUPPRESS)
    options = parser.parse_args()
    if options.inside:
        check()
        return
    if options.binary is None or not shutil.which("bwrap"):
        parser.error("Provide --binary and install Bubblewrap on Linux")
    tests = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory() as name:
        hosts = Path(name) / "hosts"
        hosts.write_text("127.0.0.1 localhost mail.example.test other.example.test\n")
        subprocess.run([
            "bwrap", "--unshare-net", "--unshare-pid", "--die-with-parent",
            "--dev", "/dev", "--proc", "/proc", "--tmpfs", "/tmp", "--chmod", "0700", "/tmp",
            "--ro-bind", "/usr", "/usr", "--ro-bind", "/bin", "/bin", "--ro-bind", "/lib", "/lib",
            "--ro-bind-try", "/lib64", "/lib64", "--ro-bind", hosts, "/etc/hosts",
            "--dir", "/etc/ssl/certs", "--symlink", "/tmp/sail-fixture-ca.pem", "/etc/ssl/certs/ca-certificates.crt",
            "--ro-bind", tests, "/tests", "--ro-bind", options.binary.resolve(strict=True), "/client",
            "--chdir", "/tmp", "--", "/usr/bin/python3", "-B", "/tests/terminal_sail_https.py", "--inside",
        ], env=dict(PATH=os.environ["PATH"], HOME="/tmp", LC_ALL="C.UTF-8", TMPDIR="/tmp"),
           check=True, timeout=180)


if __name__ == "__main__":
    main()
