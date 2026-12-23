# Verify the desktop bar

Use [Zig 0.17.0](DEVELOPMENT.md#build-from-source) and a Safe build. Test with fictional accounts. Start with formatting, fixture checks and the model test before running the affected integration checks.

## Cooperative host measurement lock

On a shared host, reserve `/tmp/zig-http-measurement.lock` before a heavy build, runtime suite or measurement.

1. Check for other workloads. Acquire the directory with one atomic `mkdir`. An existing directory is busy even if its metadata is incomplete.
2. Write `owner.json` with owner, purpose, host, UTC start time, PID, unique token and working directory. On Linux, include process start ticks.
3. Hold the lock through child cleanup. Verify the path and token, unlink only your `owner.json`, then use `rmdir`. If ownership is uncertain, [coordinate recovery](https://github.com/technologylab-ai/omagma/blob/main/docs/VERIFICATION.md#cooperative-host-measurement-lock).

## Check the backend and model

From the repository root, use a fresh development build.

```sh
node tests/ui_model.mjs
zig build -Doptimize=safe
zig-out/bin/omagma build-info
python3 tests/integration.py --binary zig-out/bin/omagma --build-mode safe
```

Check account isolation, stale replies and failed fetches. At most three accounts can hold 30 rows each. Keep one network worker and at most one pending job per account. Keep Quickshell tests offscreen and leave the installed desktop untouched.

## Measure a release candidate

Run the [complete short checks](RELEASING.md#continuous-release-checks) first. The [resource tests](https://github.com/technologylab-ai/omagma/blob/main/docs/VERIFICATION.md#release-resource-qualification) use 1,000 cycles and a quiet minute.

| Measurement | Maximum |
| --- | ---: |
| Backend RSS | 64 MiB |
| Closed bar UI above the Quickshell baseline, PSS | 20 MiB |
| Warm median growth | 2 MiB |
| Quiet CPU | 0.5% of one core |

Preserve failed results and record the actual binary, compiler, mode and platform. [Terminal checks](TERMINAL-VERIFICATION.md) run separately.
