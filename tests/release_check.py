#!/usr/bin/env python3
"""Verify release checksums, archive contents and the native packaged executable."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from release import TARGETS, artifact_names, distribution_licenses, is_native, package_versions, verify_binary  # noqa: E402


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def check_native_commands(binary, work):
    # A private, empty environment exercises the actual packaged dispatcher.
    # No account, grants, desktop or browser profile are required.
    env = {"HOME": str(work), "XDG_CONFIG_HOME": str(work), "XDG_CACHE_HOME": str(work), "PATH": os.defpath}

    def run(*argv):
        return subprocess.run([str(binary), *argv], cwd=work, env=env, stdin=subprocess.DEVNULL,
                              capture_output=True, timeout=10)

    output = work / "connection.json"
    for args, reason in ((("server", "--help"), b"UnknownMode"),
                         (("server", "--port", "0"), b"UnknownMode"),
                         (("credentials", "export", "--help"), b"UnknownCommand"),
                         (("credentials", "export", "--format", "browser", "--output", str(output)), b"UnknownCommand")):
        result = run(*args)
        require(result.returncode == 2 and not result.stdout and reason in result.stderr,
                "Packaged executable still recognizes a retired browser command")
        require(not output.exists(), "A retired command created a connection file")
    for args in (("--help",), ("--help-all",), ("credentials", "--help")):
        result = run(*args)
        require(result.returncode == 0 and result.stdout and not result.stderr, "Native help failed")
        for marker in (b"  server ", b"omagma server", b"credentials export", b"  export ",
                       b"export existing credentials", b"browser connection file", b"--format browser"):
            require(marker not in result.stdout.lower(), "Help advertises retired browser features")
    for args, marker in ((("credentials", "migrate", "--help"), b"omagma credentials migrate"),
                         (("terminal-auth", "authorize", "--help"), b"--capabilities"),
                         (("mail", "open-link", "--help"), b"--url"),
                         (("draft", "open-preview", "--help"), b"--draft-id"),
                         (("draft", "preview", "--help"), b"--browser")):
        result = run(*args)
        require(result.returncode == 0 and marker in result.stdout and not result.stderr,
                f"Supported native command missing from help: {args[:2]}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arch", choices=TARGETS, required=True)
    parser.add_argument("--os", dest="os_name", choices=("linux", "macos"), default="linux")
    parser.add_argument("--output-dir", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    version, compiler = package_versions()
    directory = args.output_dir.resolve()
    raw_name, bundle_name, checksum_name = artifact_names(version, args.arch, args.os_name)
    raw = directory / raw_name
    bundle = directory / bundle_name
    checksum_file = directory / checksum_name
    if not checksum_file.exists():
        checksum_file = directory / "SHA256SUMS"
    checksums = {}
    for line in checksum_file.read_text().splitlines():
        digest, name = line.split("  ", 1)
        require(len(digest) == 64 and name == Path(name).name and name not in checksums, "Invalid checksum entry")
        checksums[name] = digest
    for path in (raw, bundle):
        require(checksums.get(path.name) == hashlib.sha256(path.read_bytes()).hexdigest(), "Release checksum mismatch")
    report = verify_binary(raw, args.arch, args.os_name)
    tracked = set(subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT, text=True).strip("\0").split("\0"))
    require((directory / "LICENSES.txt").read_bytes() == distribution_licenses(tracked), "Binary distribution license notices differ")
    expected = {"omagma/" + name for name in tracked} | {"omagma/zig-out/bin/omagma"}
    required = {"AGENTS.md", "README.md", "BarWidget.qml", "Service.qml", "manifest.json", "Model.mjs",
                "docs/INSTALL.md", "docs/SETUP.md", "skills/omagma-setup/SKILL.md", "assets/magma.svg",
                "LICENSE", "LICENSES/README.md", "LICENSES/zig.txt", "LICENSES/musl.txt",
                "LICENSES/xterm.txt", "LICENSES/xterm-addon-fit.txt"}
    require(required <= tracked, "Bundle lacks an installation or runtime file")
    with tarfile.open(bundle) as archive:
        members = archive.getmembers()
        require(len(members) == len(expected) and {m.name for m in members} == expected, "Bundle differs from the audited tracked tree")
        for member in members:
            require(not member.name.endswith((".wasm", "/omagma-browser-export")) and
                    not member.name.startswith("omagma/web-demo/dist/"),
                    "Generated browser artifacts must stay out of distribution bundles")
            require(member.isfile() and not Path(member.name).is_absolute() and ".." not in Path(member.name).parts, "Unsafe archive member")
            require(member.uid == member.gid == 0 and not member.uname and not member.gname, "Archive embeds user or group metadata")
            data = archive.extractfile(member).read()
            name = member.name.removeprefix("omagma/")
            if name == "zig-out/bin/omagma":
                require(data == raw.read_bytes() and member.mode == 0o755, "Packaged executable differs from the raw artifact")
            elif name == "manifest.json":
                manifest = json.loads((ROOT / name).read_text())
                manifest["version"] = version
                require(json.loads(data) == manifest, "Plugin manifest version or contents differ")
            else:
                require(data == (ROOT / name).read_bytes(), "Packaged source differs from the verified tree")
        native = is_native(args.arch, args.os_name)
        if native:
            with tempfile.TemporaryDirectory(prefix="omagma-release-test-") as temporary:
                archive.extractall(temporary, filter="data")
                binary = Path(temporary) / "omagma/zig-out/bin/omagma"
                env = os.environ.copy()
                env.pop("HOME", None)
                actual = subprocess.check_output([str(binary), "--version"], env=env, text=True, timeout=5).strip()
                require(actual == "omagma " + version, "Extracted binary cannot report its package version")
                info = json.loads(subprocess.check_output([str(binary), "build-info"], env=env, text=True, timeout=5))
                require(info == {"version": version, "zigVersion": compiler, "optimizeMode": "safe"}, "Extracted binary compiler/mode differs from release contract")
                report["buildInfo"] = info
                check_native_commands(binary, Path(temporary))
                report["nativeCommandsChecked"] = True
                budget = json.loads(subprocess.check_output([str(binary), "budget"], text=True, timeout=5))
                require(budget["reservationBytes"] == 16 * 1024 * 1024, "Release changed the application memory reservation")
                require(budget["assignedBytes"] + budget["unassignedBytes"] == budget["reservationBytes"], "Invalid reservation accounting")
    print(json.dumps({"passed": True, "version": version, "os": args.os_name, "files": len(expected), "nativeSmokeTest": native, "binary": report}, indent=2))


if __name__ == "__main__":
    main()
