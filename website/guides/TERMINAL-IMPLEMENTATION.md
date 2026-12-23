# Terminal architecture

Start in [core.zig](../src/terminal/core.zig) for a change that affects both the agent CLI and the terminal UI. Both call the same executor. The desktop bar has its own read-only path.

## Trace a request

1. [cli.zig](../src/terminal/cli.zig) handles shell arguments and JSON lines. [tui.zig](../src/terminal/tui.zig) handles navigation, editing and drawing.
2. The executor checks the selected account and permissions before calling the [mail provider](TERMINAL-PROVIDER-DESIGN.md) or [Calendar service](CALENDAR-SERVICE.md).
3. [store.zig](../src/terminal/store.zig) keeps each account's cache, drafts and operation records separate. Always pair a message ID with its account.

## Find the relevant limit

| Area | Default or limit |
| --- | --- |
| TUI message window | 32 rows |
| CLI mail page | Up to 100 messages |
| Cache per account | 2,000 messages and 256 MiB by default |
| Ordinary decoded body | 2 MiB |
| Final outgoing message with MIME encoding | 35 MiB |

The ordinary heap allows 64 MiB of payload. Native composition, preview and submission can use [additional temporary memory](../src/terminal/send_memory.zig). See [all size limits](https://github.com/technologylab-ai/omagma/blob/main/docs/TERMINAL-IMPLEMENTATION.md#size-and-count-limits) or [measured memory usage](MEMORY.md).

## Protect unfinished work

Evict older cached messages first. Preserve drafts, queued sends and uncertain operations across restarts. A lost connection can leave a send in progress. Inspect its saved receipt before acting.

Use [terminal verification](TERMINAL-VERIFICATION.md) to test with fictional accounts that share message IDs.
