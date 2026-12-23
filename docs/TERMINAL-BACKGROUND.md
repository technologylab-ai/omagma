# Refresh terminal mail in the background

The optional Linux timer checks enabled accounts every five minutes, even with the terminal closed. It uses each account’s [read-only bar grant](SETUP.md#read-only-google-oauth-registration). You can leave the bar itself uninstalled.

The timer cannot refresh an [activated vault](ENCRYPTION.md). Unlock the vault and run `omagma mail refresh --account personal@example.com` to refresh one account.

## Check once

Run this on Linux or [macOS](MACOS.md). Check each slot’s result for `auth_needed` or `offline`, even if the command succeeds.

```sh
omagma cache-refresh
```

## Install the Linux timer

Back up existing units first. From the matching release bundle, copy the service and timer into your user systemd directory.

```sh
omagma_unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
mkdir -p "$omagma_unit_dir"
cp systemd/omagma-cache-refresh.service systemd/omagma-cache-refresh.timer "$omagma_unit_dir/"
```

Check `ExecStart` in the copied [service](../systemd/omagma-cache-refresh.service). It expects `~/.local/bin/omagma`, `~/.config/omagma/config.json` and `~/.cache/omagma/terminal`. If yours differ, use their absolute paths.

## Start and verify

```sh
systemctl --user daemon-reload
systemctl --user enable --now omagma-cache-refresh.timer
systemctl --user list-timers omagma-cache-refresh.timer
```

After the first run, inspect `systemctl --user status omagma-cache-refresh.service`. The service exits after each check. An open terminal picks up new mail without losing your place.

![New mail card showing arrivals by account](images/omagma-tui-arrivals.png)

## Stop scheduled checks

```sh
systemctl --user disable --now omagma-cache-refresh.timer
```

Your [downloaded mail](TUI-CACHE.md), drafts, credentials and [bar refresh setting](BACKGROUND-REFRESH.md) stay intact.
