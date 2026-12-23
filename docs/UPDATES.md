# Update Omagma

Open **How to update** on the mailbox notice or type `:updates`. Check the
installation method on the host running Omagma. Use **Copy commands** to
update it yourself or **Copy agent request** for help.

## Before replacing Omagma

Save your work and close all clients sharing the store. Upgrade them together.
If you use the [encrypted vault](ENCRYPTION.md), run `omagma vault stop`.
Keep your configuration, grants, credentials and data in place.

**For rollback, back up the complete cache or locked vault first.**
Versions through 0.2.12 cannot read account indexes or Calendar invitation
state once 0.2.13 or later writes the new format. Restoring an older backup
loses newer drafts and submission records. Never clear local data to fix a
version mismatch.

## Use the procedure for your installation

### Homebrew

```sh
brew update
brew upgrade renerocksai/tap/omagma
omagma --version
```

Notices respect pinned installs and wait for the tap to offer the release.

### Release bundle or manual binary

1. Follow the [Linux download](INSTALL.md#download-and-verify) or
   [Mac download](MACOS.md#manual-release-bundle) steps. Verify the checksum,
   extract into a fresh directory and check the new executable’s version.
2. Switch only the symlink you own. For a terminal installation, switch
   the command link. For an Omarchy bundle, switch the plugin link to the
   new `omagma/` folder and run `omarchy-shell shell rescanPlugins`.
3. Keep the previous version and run `omagma --version`.

### Omarchy plugin from Git

Preserve local changes first. The plugin updater fetches source only.

```sh
omarchy plugin update io.github.technologylab_ai.omagma
```

[Rebuild the backend](DEVELOPMENT.md#build-from-source) with that checkout’s
exact Zig version, check the installed binary and run
`omarchy-shell shell rescanPlugins`.

### Other installations

Follow the owning package manager’s instructions or the
[source build guide](DEVELOPMENT.md#build-from-source). Check the command path
if you have multiple installations.

## Reopen Omagma

For vault installations, use the new executable to stop any old daemon,
then run `omagma vault start` and `omagma vault unlock`.

Reopen the TUI. Pending sends stay paused until you review and resume them.

## Upgrade notice

The TUI checks for stable releases every 24 hours across restarts. **Dismiss**
hides just that release. In `:updates`, use **Automatic/Manual** to change the
schedule or **Check again** to refresh. Offline checks retain cached status.
GitHub retry delays still apply.

## CLI and agents

These commands work before account setup. Only `check` requests fresh
release information.

| Command | Action |
| --- | --- |
| `omagma updates status --json` | Read saved status |
| `omagma updates check --json` | Check now |
| `omagma updates guide` | Show instructions for this installation |
| `omagma updates guide --json` | Get versions, install method and commands |
| `omagma updates dismiss` | Hide the current notice |
| `omagma updates automatic off` | Turn off daily checks |
| `omagma updates automatic on` | Resume daily checks |

[Release checks](PRIVACY.md#release-checks) store preferences and timing in
`${XDG_STATE_HOME:-$HOME/.local/state}/omagma/updates.json`.
