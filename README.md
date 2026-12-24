# Omagma

Gmail and Google Calendar in your terminal, on Linux and Apple Silicon Macs. Keep up to three inboxes separate and see your calendars together.

![Calendar Week with fictional meetings from several calendars](docs/images/omagma-calendar-week.png)

[Website](https://technologylab-ai.github.io/omagma/) · [Guides](docs/README.md) · [Downloads](https://github.com/technologylab-ai/omagma/releases/latest)

## Install

[Ask your coding agent](docs/AGENT-SETUP.md) to install Omagma, or follow the [Linux](docs/INSTALL.md) or [Mac](docs/MACOS.md) guide. No compiler needed.

Try the terminal with fictional data before connecting Google.

```sh
omagma tui --fixtures
```

For live mail, [connect your accounts](docs/SETUP.md), then run `omagma tui`. [Calendar access](docs/CALENDAR-PERMISSIONS.md) is optional for each account.

The built-in browser mailbox has been retired. You can still use Chrome for Google sign-in, links and [draft previews](docs/TERMINAL.md#preview-a-draft). If you tried the old demo, [check for saved drafts and connection files](docs/PRIVACY.md#if-you-used-the-old-browser-demo) before clearing its data.

## Mail and Calendar in the terminal

The terminal and [agent CLI](docs/AGENT-CLI.md) are experimental. Press `?` for [shortcuts](docs/FEATURES.md).

Source builds also support [Sail mailboxes](docs/SAIL.md). Pair a computer once, then read, reply, review and send from the terminal.

### Mail, keyboard and agent workflows

Press `r` to reply. Check the preview as you type, then press `Ctrl+S` to review before sending.

![A draft with its formatted preview](docs/images/omagma-guide-compose.png)

### Calendar, meetings and invitations

Press `I` on an invitation to review your response. Press `C` to open [Calendar](docs/CALENDAR-EVENTS.md).

![An invitation in the message reader](docs/images/omagma-mail-invitation.png)

Press `n` to schedule a meeting, add guests and request a Google Meet link. Review who will be notified before confirming.

![Meeting details and guests before saving](docs/images/omagma-calendar-review.png)

A reminder lets you join in the account’s Chrome profile.

![Meeting reminder with Join](docs/images/omagma-meeting-reminder.png)

## Use the bar

The optional [read-only Omarchy bar](docs/UI.md) shows recent mail and unread counts on Linux.

![Omarchy mail dropdown with fictional accounts](docs/images/omagma.png)

## Documentation

[Mail](docs/TERMINAL.md) · [Privacy](docs/PRIVACY.md) · [Encrypted vault](docs/ENCRYPTION.md) · [Updates](docs/UPDATES.md)

## Build from source

Use **Zig 0.17.1 exactly**. See [development](docs/DEVELOPMENT.md#build-from-source) and [release checks](docs/RELEASING.md).

MIT licensed. Copyright technologylab.ai. [Third-party notices](LICENSES/README.md).
