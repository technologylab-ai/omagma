# Bar JSON Lines protocol v1

The Linux bar sends one JSON object per line to `omagma daemon` on stdin. Read replies and events from stdout. The [agent CLI](AGENT-CLI.md) has a separate protocol.

## Try a handshake

```sh
printf '%s\n' '{"id":1,"cmd":"hello"}' | omagma daemon --fixtures --dry-run-open
```

Fixtures supply fictional accounts without Gmail or keyring access. `--dry-run-open` returns browser arguments without launching Chrome.

## Send a command

Give each outstanding request an integer `id` from `0` to `9007199254740991`. Match replies by `re` and check `ok`. A failed request includes `error`, and a malformed frame can return `re: null`.

| `cmd` | Fields | Effect |
| --- | --- | --- |
| `hello` | None | Get `version`, `selected`, `accounts` and `metrics` |
| `status` | None | Get the same fields, even while closed |
| `visibility` | `open` boolean, optional `account` | Show or hide the dropdown and optionally select an account |
| `select` | `account` | Switch accounts and refresh old data while visible |
| `refresh` | `account` | Request a check while visible |
| `open` | `account`, `kind` | Open `inbox` or `message` in Chrome. For `message`, pass its ID in `message`. |
| `disconnect` | `account` | Delete the local bar credential and clear this account’s snapshot |

## Apply a snapshot

Accept one to three distinct accounts from `hello` and replace the entire list on reconnect. For `{"ev":"snapshot"}` events, accept only known accounts with a newer `generation`. Replace that account’s rows, up to 30 messages.

- `checkedAt` and `retryAt` use Unix seconds, with zero for unset times. Message `receivedAt` uses milliseconds.
- `unread` is the account’s Inbox count or `null`. On a message it’s a boolean.
- `partial` flags incomplete results. Render the sender, subject and snippet as plain text.

See the [snapshot fields](../src/model.zig) and [client validation](../Model.mjs) for state names and field limits.

## Handle closing and overflow

Closing hides snapshot events and cancels work unless [background refresh](BACKGROUND-REFRESH.md) is enabled. Closing stdin stops all work.

Limit input to 16 KiB per frame, output to 512 KiB and outstanding requests to 64. If the daemon drops old replies, clear pending request IDs and send a fresh `hello` on this event.

```json
{"ev":"error","error":"ReplyWindowExceeded"}
```

[Request parser](../src/protocol.zig) · [Daemon](../src/daemon.zig) · [Bar tests](VERIFICATION.md)
