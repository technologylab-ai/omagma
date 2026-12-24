# Install Omagma on macOS

The terminal app and CLI require **Apple Silicon and macOS 13 or later**.
`sysctl -n hw.optional.arm64` prints `1` on Apple Silicon, even under Rosetta.
The last Intel download was [v0.2.17](https://github.com/technologylab-ai/omagma/releases/tag/v0.2.17).

## Install with Homebrew

Check for an existing `omagma` command first. If you already have Omagma,
follow [updates](UPDATES.md). Without Homebrew, use the [manual bundle](#manual-release-bundle).

```sh
brew install renerocksai/tap/omagma
omagma --version
```

## Choose Interactive or Agent-enabled setup

Choose once before connecting accounts. Keep your existing choice during repairs.

| For | Choose | Refresh tokens |
| --- | --- | --- |
| Your unlocked local terminal | **Interactive** (default) · [Connect Gmail](SETUP.md) | Your default Keychain |
| Agent subprocesses outside your Keychain session | **Agent-enabled** | Owner-only **unencrypted files** |

Both use the same executable. Anyone who can read a token file can use its
permissions. The agent still needs access to the config, grants, cache,
credential files and Google network endpoints.

**`credentialStore` applies to every account in the config.** If any account
is already connected, [migrate existing credentials](#switch-credential-stores)
to switch stores.

### Agent-enabled setup

For a new installation, add these fields to your [private config](SETUP.md#configuration)
before consent.

```json
{
  "credentialStore": "file",
  "credentialDirectory": "/absolute/private/path/omagma-credentials"
}
```

Use a canonical path outside Git and shared folders. Omagma can create the last
directory (`0700`) and token files (`0600`). It rejects unsafe ownership,
permissions, access lists and symlinks.

## Accounts and Chrome

[Connect Gmail](SETUP.md) or [ask your agent](AGENT-SETUP.md#terminal-client-and-agents).
For Agent-enabled setup, [verify live reads](AGENT-CLI.md#verify-agent-access)
from the agent’s own process.

If the first launch reports `FileNotFound`, check for
`~/.config/omagma/config.json` or `$XDG_CONFIG_HOME/omagma/config.json`.
Homebrew supplies the [setup skill](AGENT-SETUP.md#optional-setup-skill) but
leaves account setup to you.

### Interactive Keychain access

For `KeyringUnavailable`, unlock your default keychain locally and retry.
In Keychain Access, select **login → Unlock Keychain “login”** or run the
command below for the login keychain. Enter the password only at the hidden
prompt.

```sh
security unlock-keychain ~/Library/Keychains/login.keychain-db
```

macOS may ask you to approve an **Omagma account credential** for Apple’s
`security` tool. Cancel unexpected prompts. SSH and agent sessions can lack
access even when your desktop is unlocked.

### Switch credential stores

For existing grants, use an unlocked terminal with access to the source.
Keep any custom `--config` and `--grant-file` options. To move to file storage,
replace the example path with a private directory.

```sh
omagma credentials status --json
omagma credentials migrate --to file --directory /absolute/private/path/omagma-credentials
```

Migration verifies the copies before switching configuration. It needs no new
Google sign-in. Omit `--directory` to use `credentials` beside the config.

To switch back, run `omagma credentials migrate --to keyring`. **Both directions
leave the source copies intact.** Previously created token files remain
unencrypted. Restart Omagma and [check access](AGENT-CLI.md#verify-agent-access).

## Manual release bundle

Download `SHA256SUMS` and `omagma-VERSION-macos-arm64.tar.gz` from the
[same release](https://github.com/technologylab-ai/omagma/releases/latest).
In your download directory, substitute the version number without `v`.

```sh
omagma_bundle=omagma-VERSION-macos-arm64.tar.gz
awk -v selected="$omagma_bundle" '$2 == selected { print; count++ } END { if (count != 1) exit 1 }' SHA256SUMS > omagma-selected.sha256 &&
  shasum -a 256 --check omagma-selected.sha256
```

**Stop on any error or missing `OK`.** The checksum detects mismatched files
and provides no independent signature. Extract into a fresh directory.

```sh
omagma_release_dir="$HOME/.local/share/omagma/releases/${omagma_bundle%.tar.gz}"
mkdir -p "$HOME/.local/share/omagma/releases" &&
  mkdir "$omagma_release_dir" &&
  tar -xzf "$omagma_bundle" -C "$omagma_release_dir" &&
  "$omagma_release_dir/omagma/zig-out/bin/omagma" --version
```

Check the version and inspect any existing `omagma` command. For a first
install with `$HOME/.local/bin` on `PATH`, create the link below. Then
[choose your setup](#choose-interactive-or-agent-enabled-setup).

```sh
mkdir -p "$HOME/.local/bin"
ln -s "$omagma_release_dir/omagma/zig-out/bin/omagma" "$HOME/.local/bin/omagma"
omagma --version
```

## Upgrade, remove and background fetching

- [Upgrade with the original installation method](UPDATES.md).
- [Remove credentials and revoke access](PRIVACY.md#disconnect-or-remove)
  first if needed. Then run `brew uninstall omagma` or unlink the manual command.
- Mac installs add no service. For one cache refresh, `omagma cache-refresh`
  requires a [read-only grant](SETUP.md#read-only-google-oauth-registration).
  The [systemd timer](TERMINAL-BACKGROUND.md) runs on Linux.

## Source builds

[Build from source](DEVELOPMENT.md#build-from-source) with Xcode Command Line
Tools and Zig 0.17.1.
