# Build and publish releases

End users should [install a verified release bundle](INSTALL.md). This page is for
maintainers building Linux/macOS backends and publishing their matching bundles.
[Development](DEVELOPMENT.md) covers faster local iteration: it keeps the package
version unchanged and does not publish a release or rerun resource qualification
for every interface edit. Existing release assets remain immutable; each new
version bundles its own qualified source tree.

## Version and compiler

`build.zig.zon` is the source of the package version and minimum Zig version. The required compiler is **0.17.1 exactly**. Release tooling reads both fields; a compiler upgrade needs corresponding source changes and verification. If the system compiler differs, download and verify the [Zig 0.17.1 archive](https://ziglang.org/download/) for your OS and CPU. Put the extracted directory first on this shell's `PATH` and check `zig version`. Nested packaging commands must inherit the same selection.

Bump `.version` in `build.zig.zon`, commit the change and push `main` to qualify a new candidate. The **Release** workflow checks for an existing `vVERSION` GitHub release, builds all three native platforms (Linux x86_64/arm64 and macOS Apple Silicon) and runs the complete gates. It saves the verified artifacts for 30 days and does not publish. `workflow_dispatch` can also start qualification; development branches are verified without becoming publishable candidates.

Let qualification run while the user tests locally. After the user explicitly approves publication, dispatch **Publish qualified release** on `main` with the successful qualification run ID. It verifies the source revision, platform results and artifact provenance, then publishes those exact artifacts without rebuilding or repeating the long suites. The dispatch revision must match the qualified commit. Changes after qualification require a new run; expired, failed, foreign or incomplete runs cannot be promoted.

A manual **Release** dispatch with `qualify_existing_version=true` can force
full read-only qualification of an already-published package version. That
option only builds and verifies a candidate; it neither
changes the existing release nor authorizes publication. The publisher's
existing-release and tag protections still apply.

A newer source run cancels obsolete qualification on the same branch instead
of waiting behind it. Publication has its own protected concurrency group.

Publication creates only a new version and never replaces a release, draft or tag. A prerelease version remains a prerelease rather than becoming latest. Homebrew and documentation deployment follow publication.

Review `docs/release-notes/VERSION.md` before requesting publication. The publisher uses that version's highlights and appends matching compiler, download and setup links; a generic description is available when no versioned notes exist. Release notes describe the complete current application, including its experimental terminal status.

The website requires notes for the current package version and links them from
the homepage. Add each published note to the reviewed historical list in
`website/build.mjs` so its permalink remains available after the next version bump.

## Local packaging

From a source checkout with the declared Zig compiler and Python 3, stage or commit the intended public changes first. The packager uses audited tracked files and rejects unstaged tracked changes; ignored or untracked files are not bundled. On shared hosts, reserve the complete build/check workload using the [cooperative lock](VERIFICATION.md#cooperative-host-measurement-lock) before starting.

```sh
python3 scripts/release.py --arch x86_64
python3 tests/release_check.py --arch x86_64
python3 scripts/release.py --arch arm64
python3 tests/release_check.py --arch arm64
# On a matching native Mac, choose its architecture:
python3 scripts/release.py --os macos --arch arm64
python3 tests/release_check.py --os macos --arch arm64
```

The packager builds stripped `safe` backends (`-Doptimize=safe`) with baseline CPUs. Linux defaults remain static musl and require static ELF output. `--os macos` requires a matching native Mac, targets macOS 13.0 explicitly and validates thin Mach-O CPU subtype, minimum OS/platform, system-only dependencies, loader/search-path bounds and stripped/private-path constraints. The observed direct libraries are libSystem, libobjc, Security and CoreFoundation; no Homebrew dylibs are bundled. Output goes to `dist/` by default; `--output-dir` chooses another directory. Linux writes `SHA256SUMS-x86_64` or `SHA256SUMS-arm64`; Mac writes `SHA256SUMS-macos-arm64`. Publication combines all platform fragments and the license notice into `SHA256SUMS`. `--print-version` and `--print-zig-version` report the values read from `build.zig.zon`. These are build-time tools, not installed runtime helpers. Packaging does not edit an installed desktop configuration or private credentials.

The release executable contains the native client. Packaging no longer builds
the browser mail demo or needs its npm dependencies. The binary checks reject
embedded WebAssembly, demo assets and the browser credential exporter on both
Linux and macOS. On the matching platform, the archive check also verifies
that retired commands are absent from dispatch and help, and that credential
migration, Google consent, link opening and the saved-draft preview remain
available in help.

The complete audited source bundle keeps the historical demo source and
license notices. Developer-only adapter tests run separately from the native
executable. The release includes no generated demo or exporter binary.

Each OS/architecture produces a raw binary and complete audited-source bundle:

| Asset | Contents |
| --- | --- |
| `omagma-linux-x86_64` / `omagma-linux-arm64` | Static backend executable |
| `omagma-VERSION-linux-x86_64.tar.gz` / `omagma-VERSION-linux-arm64.tar.gz` | Complete Linux plugin under one top-level `omagma/` directory |
| `omagma-macos-arm64` | Native Mac terminal executable using system libraries |
| `omagma-VERSION-macos-arm64.tar.gz` | Complete audited source/docs and native executable under `omagma/` |
| `SHA256SUMS` | Checksums for the published binary and bundle assets, using basenames |
| `LICENSES.txt` | Project license and all [tracked notices](../LICENSES/README.md), including the archived browser dependencies. The source bundle also retains each notice separately. |

The bundle includes tracked public project contents: runtime QML/JavaScript,
manifest, assets, examples, docs, setup skill and optional user service/timer
files under `systemd/`, including `omagma-cache-refresh.service` and `.timer`;
packaging does not enable them. The included backend is
`omagma/zig-out/bin/omagma`, preserving the plugin's
default lookup. Packaging stamps the bundle manifest with the package version.
Private config, OAuth downloads, local notes and raw live-test output stay
excluded. `--version` reports `omagma VERSION`.

The compiler installer uses checked official per-platform archive metadata in
`.github/zig-release.json`, verifies the downloaded size/hash and exact version,
and exposes that compiler to subsequent job steps. Changing only a version
string or depending on `download/index.json` is insufficient for a compiler
port. Keep archive metadata, package pin, source guard, scripts and CI in sync.

## Continuous release checks

CI uses **Safe only**, the optimized mode shipped to users. Debug is built on
demand for local work or investigations. Three native platform preflights build
the bundles and run the complete applicable short CLI/TUI, fixture, integration,
transport, editor, first-use and credential acceptance suites. Platform-independent
source checks run once before those builds. Linux uses native Ubuntu 24.04 x86_64
and ARM runners; macOS uses a native Apple Silicon runner.

After all short preflights pass, each platform primes the shared history test
executable without running tests. The remaining unique test executables compile
and run in parallel in their own jobs. Each platform fans out into eleven
independently retryable gates: three correctness groups, shared mail/contacts/browser adapters,
growing-mail stress, five separate retained-history lifecycles, and resource
measurements. The three correctness groups preserve the original test roots
while compiling shared dependencies together; the real worker-stack regression
retains its separate LLVM executable. Resource checks run sequentially on their
own runner, preserving the 1,000-cycle workloads, quiet intervals and thresholds.
All five history lifecycles share one compiled executable, selected at runtime;
each shard must admit its own case and skip the other four. Unknown selectors
fail. Each lifecycle retains its 1,200-second per-test watchdog. Source and
policy tests enforce the inventory and preflight dependency order.

Compiler archives are cached and revalidated against the pinned official hash
before extraction. Completed app/probe compilation is saved before functional
tests and keyed by its actual build inputs, so a Python harness fix preserves
that work. Bundles and tests are still rebuilt or rerun as appropriate; cached
compilation is never qualification evidence. The shared compiler/dependency cache includes native OS/CPU,
compiler, dependency pins and SDK identity, independently of the application
version. A version bump therefore preserves that cache. Completed test objects
are cached once per compilation group for the exact source commit; failed or
cancelled compilation saves separate partial progress for a retry. History
execution jobs share the primed binary without writing duplicate caches. Temporary
test data is excluded, and PRs never cache their local test-output directories.
Tests always execute, including with a warm cache; cached compilation is never
accepted as a fresh test result. Each attempt preserves its own failed receipts.

Use `gh run rerun RUN_ID --failed` after diagnosing a transient failed gate.
Successful gates and bundles from earlier attempts may be reused only within
that same run and exact source commit. The verifier selects the newest execution
of every required gate, rejects a newer failure instead of falling back to an
older success, binds artifacts to the latest successful platform preflight, and
requires compilation and execution to follow their prerequisites. Rerunning a
platform preflight reruns the dependent compilation and gate matrices; rerunning
one failed execution preserves successful preflights and compilation. A code fix
needs a new qualification run. Every three-platform preflight and compile stage
and all 33 Safe execution gates must pass before promotion.
The entire run must have succeeded, and artifact expiry and provenance checks
still apply.

After explicit approval, the promotion workflow downloads the successful run's three release artifacts, verifies their checksums and uses the GitHub CLI to upload all eight assets through an internal draft before publishing. It cleans up that draft on ordinary upload failures. If a terminated job leaves an unpublished draft, inspect its version, commit and assets before removing it and retrying. The publisher refuses to replace an existing release, draft or tag and does not expose an incomplete release as latest.

Mac jobs run natively on Apple Silicon hosts and verify the actual
packaged executable, native Keychain/upgrade/lifecycle behavior and the
platform-specific terminal gates. Run `python3 tests/release_binary.py` for the
independent literal ELF/Mach-O format oracles; these lightweight tests do not
replace native qualification. All three platform jobs must succeed before
publishing. Homebrew installation is preferred on Mac; its formula must use the
selected immutable release archive and verified architecture-specific SHA256.

Before publishing, verify executable versions and checksums, platform linkage,
archive paths, license notices and public setup instructions. Check actual
downloaded native release bytes separately: checksum, `--version`/`build-info`,
no ELF interpreter or DT_NEEDED on Linux, validated Mach-O/system dependencies
on Mac, and the corresponding synthetic integration/transport checks. Source-built
checks alone do not establish the published artifact. The included backend still
relies on system CA certificates and external Chrome/keyring programs; the QML UI
requires a compatible Omarchy/Quickshell host. Fixture and release checks remain
developer responsibilities, not tasks required of an ordinary installer.

Native ARM backend tests and cross-compilation do not prove ARM desktop integration. Browser consent and live account routing remain explicit local checks; release CI uses synthetic fixtures and does not access Gmail credentials. Existing [memory gates](VERIFICATION.md) continue to apply to their measured workloads.
