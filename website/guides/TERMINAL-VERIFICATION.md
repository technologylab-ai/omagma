# Test the terminal and agent CLI

Use fictional accounts and a private test terminal. The fixtures deliberately reuse message IDs across accounts. A request for one account must never show another account's mail.

## Check a local UI change

Use Zig 0.17.1 and take the [shared host lock](VERIFICATION.md#cooperative-host-measurement-lock) before builds and runtime tests. From the repository root, these checks cover the account screen and help.

```sh
python3 tests/terminal_fixture_check.py
zig build test -Doptimize=safe -Dtest-filter="local UI:"
zig build -Doptimize=safe --prefix .verification-local
.verification-local/bin/omagma build-info
python3 tests/terminal_local_ui.py --binary .verification-local/bin/omagma
```

For reader or editor changes, [select the matching tests](https://github.com/technologylab-ai/omagma/blob/main/docs/TERMINAL-VERIFICATION.md#focused-local-source-regressions). Check the visible screen and saved bytes after editing, resizing and quitting. Verify terminal settings return to their original values.

## Exercise a complete workflow

For Calendar changes, run the relevant CLI and TUI suites together. Give each run a fresh result filename.

```sh
python3 tests/terminal_workflow_regressions.py \
  --binary .verification-local/bin/omagma --build-mode safe \
  --suite terminal_calendar --suite terminal_calendar_tui \
  --output tests/results/workflows-calendar-safe.json
```

Check the exact account, event and number of provider writes. Reopening an uncertain operation must never send another invitation.

## Qualify a release

Omit the `--suite` filters to run [all workflows](../tests/terminal_workflow_regressions.py) against each packaged Safe executable. Complete all short checks before [release qualification](RELEASING.md). Preserve failed results privately.

Fixtures cannot prove live delivery. Live write tests require separate authorization and a disposable mailbox.
