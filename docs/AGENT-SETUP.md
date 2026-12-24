# Agent-assisted setup

Copy one prompt into your coding agent. You approve each Google sign-in in
Chrome. Share the **local path** to any downloaded registration JSON and keep
its contents, tokens and callback URLs out of chat.

The agent installs the native client. The old browser mailbox has been
retired. Setup never needs a browser connection file. If you used the demo,
[check for saved drafts and private exports](PRIVACY.md#if-you-used-the-old-browser-demo).

## Sail in the terminal

> Check whether my installed build lists `pair` in `omagma sail --help`. Follow the [Sail guide](SAIL.md), preserve my existing accounts and credential store, and show me how to pair this computer. I will compare the public key in Devices and confirm with my passkey. Verify access with `sail status`. Leave sending off unless I choose to enable it.

The Gmail consent steps below apply only to Google accounts.

## Read-only Omarchy bar

> Read AGENTS.md at https://github.com/technologylab-ai/omagma/blob/main/AGENTS.md and follow the setup guide. Install the latest verified read-only Omarchy bar and launcher. Ask before changing Super+Shift+E. Preserve existing settings. Guide me through consent one account at a time, then verify mail access and profile links.

## Terminal client and agents

> Read AGENTS.md at https://github.com/technologylab-ai/omagma/blob/main/AGENTS.md and follow the setup guide. Install the latest verified TUI and CLI for full mail and contacts access. Preserve existing registrations. On Mac, ask which credential store to use for a new setup. Guide me through consent account by account. Verify access with reads only, including from the agent for Agent-enabled setup.

Mention any [Calendar access](CALENDAR-PERMISSIONS.md), [narrower permissions](SETUP.md#smaller-permission-sets)
or [background fetching](TERMINAL-BACKGROUND.md) you want. Setup never
authorizes an agent to send mail or change contacts.

## Mac setup choice

Choose **Interactive** for the default Keychain in an unlocked local terminal.
Choose **Agent-enabled** for private, owner-only **unencrypted token files**.
Keep your existing choice during repairs.

[Set up or migrate credentials](MACOS.md#choose-interactive-or-agent-enabled-setup)
before [checking live agent access](AGENT-CLI.md#verify-agent-access).
The agent still needs permission to use your files and reach Google.

## Optional setup skill

Agents can read [omagma-setup](../skills/omagma-setup/SKILL.md) directly.
To register it in Codex, check for existing links and substitute the absolute
path to your extracted bundle or checkout. For Homebrew use
`$(brew --prefix)/opt/omagma/share/doc/omagma` as the root.

```sh
mkdir -p ~/.codex/skills
ln -s /absolute/path/to/omagma/skills/omagma-setup ~/.codex/skills/omagma-setup
```

Restart the agent and request `$omagma-setup`.

## Optional usage skill

Link [omagma](../skills/omagma/SKILL.md) for everyday [mail and Calendar tasks](AGENT-CLI.md)
using the [same root](#optional-setup-skill). Restart the agent and request `$omagma`.

```sh
mkdir -p ~/.codex/skills
ln -s /absolute/path/to/omagma/skills/omagma ~/.codex/skills/omagma
```

Claude Code uses `~/.claude/skills` and agents with a shared directory use
`~/.agents/skills`. To unregister either skill, remove only the link you created.
