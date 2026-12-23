# How much memory does Omagma use?

On Linux x86_64, the agent CLI settled at about **9 MB** and the terminal UI at **12 MB** in October 2026 tests. A separate bar estimate came to **31 MB**. These figures describe specific older versions. Large messages can use much more.

## Published terminal workload, v0.2.6

On 8 October, the published Safe build ran 100 warm-ups, 1,000 cycles and a quiet minute with three fictional accounts. Each row describes a separate Omagma process. The terminal emulator, editor and bar are excluded.

| Workload | Settled RSS | Settled PSS |
| --- | ---: | ---: |
| Agent CLI | 8,460 KiB | 8,452 KiB |
| Terminal UI | 11,400 KiB | 11,392 KiB |
| Markdown composer | 12,968 KiB | 12,960 KiB |
| 2 MiB HTML message | 29,844 KiB | 29,836 KiB |

RSS counts shared pages in full. PSS divides them among processes. See the [v0.2.6 measurements](evidence/terminal-0.2.6.md) for other platforms.

## What the bar estimate includes

On 5 October, the v0.2.2 backend with three connected accounts used 15,380 KiB PSS. A separate offscreen test attributed 14,433 KiB PSS to the bar UI. The [combined estimate](https://github.com/technologylab-ai/omagma/blob/main/docs/MEMORY.md#three-account-bar-measurement-v022) excludes Chrome and unrelated widgets.

## Large messages

A large reply, forward or preview can temporarily use more than 256 MiB. Check [how Omagma allocates memory](TERMINAL-IMPLEMENTATION.md) before interpreting a process peak or a configured limit.

## Terminal modes, 0.2.1

The [5 October benchmark](evidence/terminal-0.2.1.md) recorded 6,932 KiB settled RSS for the CLI and 8,180 KiB for the TUI. Those results apply only to that build and workload.
