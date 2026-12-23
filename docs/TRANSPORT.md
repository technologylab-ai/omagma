# Network and storage limits

The [HTTP client](../src/http_client.zig) checks certificates, host names and allowed destinations. It rejects redirects and compressed responses. The bar uses read-only Gmail access, while the terminal checks permissions for each operation.

## Bar refresh

One worker checks one Inbox page at a time, with one pending request per account. A successful check replaces the account’s snapshot. Failed checks keep the previous rows, and mail that disappears during a check can leave a partial page.

| [Bar limits](../src/limits.zig) | Maximum |
| --- | --- |
| Accounts / rows per account | 3 / 30 |
| Fixed backend storage | 16 MiB |
| HTTP and TLS workspace / JSON workspace | 8 MiB / 2 MiB |
| HTTP body / token response / headers | 512 KiB / 16 KiB / 32 KiB |
| [Bar protocol](PROTOCOL.md) input / output | 16 KiB / 512 KiB |
| Sender or subject / snippet | 512 / 1,024 UTF-8 bytes |
| HTTP request / full refresh | 10 / 30 seconds |
| Consent / keyring operation | 180 / 10 seconds |

## Terminal requests

Mail and Contacts use the standard Google request path. Calendar, Meet and Drive each have their own destination checks.

| [Terminal limits](../src/terminal/types.zig) | Maximum |
| --- | --- |
| Ordinary application heap / TUI response | 64 MiB / 32 MiB |
| Ordinary mail JSON / decoded text part | 3 MiB / 2 MiB |
| Calendar request / response | 256 KiB / 1 MiB |
| Meet response | 64 KiB |
| Ordinary attachments combined / encoded MIME | 25 MiB / 35 MiB |
| Incoming file / download deadline | 50 MiB / 180 seconds |

### Large messages

[Incoming files](../src/attachment_limits.zig) stream separately from ordinary JSON. Large outgoing messages can use [additional temporary memory](../src/terminal/send_memory.zig). [Drive preparation and Gmail submission](../src/terminal/send_budget.zig) have separate deadlines.

### Measure memory

Use `omagma budget` for allocation limits and `omagma build-info` for compiler and build mode. Measure process RSS and PSS independently using the [verification procedure](VERIFICATION.md). [Published measurements](MEMORY.md) identify the platform, workload and version.
