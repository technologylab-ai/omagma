# Install Omagma on Linux

Download and verify one bundle, then link either the terminal app or the
Omarchy plugin. The plugin also installs the terminal command.
[Mac installation](MACOS.md) · [Agent-assisted setup](AGENT-SETUP.md)

Live mail needs Google Chrome and system CA certificates. The default
credential store needs an unlocked Secret Service keyring with `secret-tool`.
Use a UTF-8 terminal for the TUI and Omarchy with Quickshell user plugins for the bar.

## Download and verify

Download `SHA256SUMS` and your bundle from the [same release](https://github.com/technologylab-ai/omagma/releases/latest).
Replace `VERSION` with the release number without `v`.

| `uname -m` | Bundle |
| --- | --- |
| `x86_64` | `omagma-VERSION-linux-x86_64.tar.gz` |
| `aarch64` or `arm64` | `omagma-VERSION-linux-arm64.tar.gz` |

In the download directory, run the check and **stop unless your bundle reports
`OK`**. A checksum detects mismatched files and provides no independent signature.

```sh
sha256sum --check --ignore-missing SHA256SUMS
```

## Extract and link

Use your actual filename and a new directory. Keep this shell open for the
next step.

```sh
omagma_bundle=omagma-VERSION-linux-x86_64.tar.gz
omagma_release_dir="$HOME/.local/share/omagma/releases/${omagma_bundle%.tar.gz}"
mkdir -p "$HOME/.local/share/omagma/releases" &&
  mkdir "$omagma_release_dir" &&
  tar -xzf "$omagma_bundle" -C "$omagma_release_dir" &&
  "$omagma_release_dir/omagma/zig-out/bin/omagma" --version
```

Check that the version matches before continuing. Inspect existing commands,
links and launcher files first. For an existing installation, use [updates](UPDATES.md).

Put `$HOME/.local/bin` on your `PATH`. Follow **one** path below for the
[terminal alone](#terminal-command-and-launcher) or [bar and terminal](#install-the-bar-widget).

## Terminal command and launcher

For terminal use alone, link the verified executable.

```sh
mkdir -p "$HOME/.local/bin"
ln -sT "$omagma_release_dir/omagma/zig-out/bin/omagma" "$HOME/.local/bin/omagma"
omagma --version
```

[Connect an account](SETUP.md), then run [`omagma tui`](TERMINAL.md).
You can also [add an application menu entry](#other-linux-desktops).

For a smaller download, verify the matching raw binary with `sha256sum`,
keep `LICENSES.txt`, set the executable bit and check `--version` before linking it.

## Install the bar widget

Link the plugin first so the terminal command follows future plugin upgrades.
The ARM desktop integration is untested.

```sh
omagma_plugin="$HOME/.config/omarchy/plugins/io.github.technologylab_ai.omagma"
mkdir -p "$HOME/.config/omarchy/plugins" "$HOME/.local/bin"
ln -sT "$omagma_release_dir/omagma" "$omagma_plugin"
ln -sT "$omagma_plugin/zig-out/bin/omagma" "$HOME/.local/bin/omagma"
omagma --version
```

### Add the bar entry

1. [Connect Gmail](SETUP.md) with read-only access.
2. Back up `~/.config/omarchy/shell.json`. Append this object to an existing
   section such as `bar.layout.center`, preserving other entries.

```json
{
  "id": "io.github.technologylab_ai.omagma",
  "daemonPath": "",
  "configPath": "",
  "fixtures": false
}
```

Leave both paths empty for the bundled backend and default config. For a
custom config, set `configPath` to its absolute path.

Click the magma icon, choose your account and check that **Open inbox** and
message links open the right Chrome profile. **Open TUI** opens that account
in the terminal.

If the widget is missing, run `omarchy-shell shell rescanPlugins`. For stale
QML, `omarchy restart shell` restarts the entire bar.

### Application launcher

To open a floating terminal from the app menu, install the optional launcher
and icon. Search for **Omagma**. The launcher stays hidden if it cannot find `omagma` on `PATH`.

```sh
mkdir -p "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/256x256/apps"
cp -i "$omagma_plugin/assets/omagma.desktop" "$HOME/.local/share/applications/omagma.desktop"
cp -i "$omagma_plugin/assets/omagma-logo.png" "$HOME/.local/share/icons/hicolor/256x256/apps/omagma.png"
update-desktop-database "$HOME/.local/share/applications"
```

### Keyboard shortcut

Omarchy binds **Super+Shift+E** to HEY. To switch it to Omagma, inspect
`omarchy menu keybindings --print`, back up `~/.config/hypr/bindings.lua`
and append the following lines there. Leave `/usr/share/omarchy/` untouched.

```lua
hl.unbind("SUPER + SHIFT + E")
o.bind("SUPER + SHIFT + E", "Email", { launch = "omagma.desktop", focus = "^TUI[.]float[.]omagma$" })
```

Run `hyprctl reload` and check `hyprctl configerrors`. Press the shortcut again
to focus the open window. Remove both lines and reload to restore HEY.

For a larger window, copy the [example rules](../examples/omagma-hyprland.lua)
into your user Hyprland Lua config and repeat the reload and check.

## Other Linux desktops

Run `omagma tui` directly or create this optional menu entry. Check for an
existing `omagma.desktop` first.

```sh
mkdir -p "$HOME/.local/share/applications"
cat > "$HOME/.local/share/applications/omagma.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Omagma
GenericName=Terminal email client
Exec=omagma tui
TryExec=omagma
Icon=omagma
Terminal=true
Categories=Network;Email;
Keywords=mail;email;gmail;terminal;tui;
EOF
```

For the icon, copy the bundle’s `assets/omagma-logo.png` to
`~/.local/share/icons/hicolor/256x256/apps/omagma.png`.

## Optional demo

Try `omagma tui --fixtures` without Google credentials. For the bar, set
`fixtures` to `true` for fictional mail and back to `false` for live mail.

## Remove Omagma

To [revoke access or remove saved data](PRIVACY.md#disconnect-or-remove), do
that first. Uninstalling alone preserves credentials and cached mail.

Remove the bar entry, shortcut and launcher files you added. Unlink the
command and plugin before removing the bundle.

## Source fallback

If a matching release is unavailable, [build from source](DEVELOPMENT.md#build-from-source)
using exactly Zig 0.17.1 in your shell. Link the resulting binary or the
absolute checkout directory for the plugin.
