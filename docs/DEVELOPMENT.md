# Develop Omagma

For a ready-built app, follow [Linux installation](INSTALL.md) or [Mac installation](MACOS.md). For source changes, read the [project rules](../AGENTS.md#developing-omagma) and [reserve a shared host](VERIFICATION.md#cooperative-host-measurement-lock) before heavy builds or test runs.

## Build from source

Download and verify the [Zig 0.17.0 archive](https://ziglang.org/download/0.17.0/) for your OS and CPU. Put its directory first in this shell’s `PATH` and check the [compiler pin](../build.zig.zon).

```sh
export PATH="/absolute/path/to/extracted-zig-0.17.0:$PATH"
zig version
```

Continue only if the result is exactly `0.17.0`. From the repository root, build a Safe executable in a separate directory and check what it reports.

```sh
zig fmt --check build.zig src
zig build -Doptimize=safe --prefix .verification-local
.verification-local/bin/omagma --version
.verification-local/bin/omagma build-info
```

For a static Linux build, choose `-Dtarget=x86_64-linux-musl` or `-Dtarget=aarch64-linux-musl` and add `-Dcpu=baseline`. Test on the target platform.

## Test with fictional mail

```sh
.verification-local/bin/omagma tui --fixtures
```

Use fixtures for sends, contact changes and Calendar actions. Keep credentials, account files, real mail and private test results out of Git.

### Terminal changes

Run the focused checks for account and help changes. For all correctness groups, omit `-Dtest-filter`.

```sh
zig build test -Doptimize=safe -Dtest-filter="local UI:"
python3 tests/terminal_local_ui.py --binary .verification-local/bin/omagma
```

### Linux bar changes

The Qt harness runs offscreen. Leave the user’s desktop, keyboard and installed configuration untouched.

```sh
node tests/ui_model.mjs
python3 tests/ui_gui.py --binary .verification-local/bin/omagma
```

## Native macOS checks

Use Apple Silicon with Xcode Command Line Tools. If SDK discovery fails, pass `-Dmacos-sdk=/absolute/path/to/MacOSX.sdk` to the build.

```sh
xcode-select -p
zig build -Doptimize=safe -Dtarget=aarch64-macos.13.0 -Dcpu=baseline --prefix .verification-local
zig build test probes -Doptimize=safe -j2 --prefix .verification-local
.verification-local/bin/omagma probe-keyring
python3 tests/terminal_macos.py --binary .verification-local/bin/omagma
python3 tests/launch_macos.py --binary .verification-local/bin/omagma
python3 tests/terminal_integration.py --binary .verification-local/bin/omagma --build-mode safe
```

Record the host’s macOS version, SDK and executable separately from the macOS 13 deployment target.

## Check the website

Use Node.js 24 and npm. The [Pages workflow](../.github/workflows/pages.yml) audits public files, renders Markdown into `website/dist/` and checks links, anchors and assets.

```sh
python3 tests/publication_gif.py
python3 tests/publication_check.py
npm ci --prefix website --ignore-scripts --no-audit --no-fund
OMAGMA_SITE_BASE=/omagma/ npm run build --prefix website
npm run check --prefix website
```

Use `OMAGMA_SITE_BASE=/` for a root-domain build. Inspect each image and animation for private content. Pages deploys from `main` once [the matching release files exist](../.github/pages_release_ready.py).

## Qualify a release

Pass the applicable short [bar](VERIFICATION.md) and [terminal](TERMINAL-VERIFICATION.md) suites before expensive native runs. Freeze the source and build, preserve failures and rerun affected checks after changes.
[Release maintenance](RELEASING.md) covers qualification and separate approval to publish the exact verified artifacts.
