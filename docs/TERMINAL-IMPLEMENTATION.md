# Terminal mail implementation

Developer reference for the current source tree. Start with [development](DEVELOPMENT.md)
for local builds and focused checks; ordinary use is covered by [the terminal guide](TERMINAL.md)
and [account setup](SETUP.md#full-tuicli-permissions). The TUI and CLI remain experimental.
Dated results below identify their own artifacts and do not qualify every
current change.

## Current implementation

The desktop bar retains its read-only API, account separation, 30-message
snapshots and existing memory gates. New terminal modes have separate bounded
storage and explicit capabilities. Tests use fictional accounts; no production
mailbox or contact is changed during development.

The implementation uses exact Zig 0.17.1 and pinned libvaxis, taking
layout and terminal lifecycle lessons from Omajot. `omagma tui` provides Vim
navigation, full mail and bounded thread reading, separate local/server search,
cache-first scrolling, contacts, drafts, replies, reply-all, forwarding and review
before sending. The reader can be right, below or expanded. A built-in split composer
keeps the mail context visible. `$EDITOR` runs with terminal takeover and restores
the TUI afterward. Received-message viewing uses an owner-only temporary text
snapshot and discards editor changes; compose retains its existing readback.
Mail and Calendar share one bounded selection model for the displayed message
or event. It keeps Unicode graphemes intact and rejoins soft wraps without pane
padding. Event selection maps the fixed title and time and the scrolling body
to one document. Replacing the event invalidates the selection. After a resize
the selection survives only if the underlying text still matches.
Keyboard and mouse selections write to the clipboard via terminal OSC 52
only on an explicit copy.
New TUI compositions opt into Markdown; saved drafts retain
their interpretation. A shared native renderer derives bounded HTML and plain
alternatives from exact draft source for preview and send review. Ctrl+T changes
format, normal compose `p` selects outgoing/original/plain context, and only
explicit confirmation in review starts the configured send countdown. The CLI defaults to Plain and supports explicit
format selection and local `draft.preview`. No tmux is required. The upstream embedded VT widget has
process lifecycle and parser issues described in [the UI reference](TERMINAL-UI-DESIGN.md#external-editor);
embedded arbitrary-editor panes are not implemented.

`omagma cli` (also `omagma agent`) reads JSON requests, one per line. Every mail
operation explicitly names its account. One-shot `mail`, `contacts`,
`invitations`, `attachment`, `draft` and `queue` commands use the same executor. Local drafts and cache are private,
account-scoped files. Defaults are the newest 2,000 metadata entries and 256 MiB of disk per
account, with hard limits of 10,000 and 1 GiB. One response page contains at most
100 messages; the TUI replaces 32-row windows. Missing recent bodies are prefetched
with a default head of 32, configurable from 0 to 64, within those same quotas.
Ordinary decoded reader bodies retain their 2 MiB limit. Application allocations reuse a
startup-reserved 72 MiB coalescing pool with a 64 MiB payload ceiling. Separate
fixed reservations provide 16 MiB for one message's decoding workspace, 4 MiB
for IO, 2 MiB for startup/environment data, and the existing 16 MiB backend
storage. Sixteen IO workers and their requested 1 MiB stacks start before the
runtime seals, including the daemon worker. The interactive vault relay uses
the same ceiling: joined tasks can briefly retain their worker slots while an
immediate foreground action starts, so the pool accommodates both. CLI-only
vault relays retain their smaller four-worker pool. Vault controls use the
16-worker ceiling for nested identity and transport deadlines and their
retiring predecessors. No workers are created after startup. Normal read/UI arenas subdivide
and return this reserved storage without an allocator fallback. Native full-source
capture for reply/forward, draft editing/reopening, preview, send staging/submission,
RSVP mail and Gmail draft upload explicitly
use a separate OS-backed operation arena. It can grow beyond 256 MiB when
necessary and is wiped and released on success, failure or joined cancellation;
it never becomes a Session or access-token-cache allocator. Message, attachment,
MIME and disk quotas remain enforced. Native source text/rendering can reach
35 MiB; the final MIME spool is checked against Gmail's exact 35 MiB maximum
before submission. Native ordinary files and included original resources share
1,040 outgoing parts and 25 MiB decoded; up to 1,024 original resources are
retained. The browser demo keeps 16 ordinary outgoing files. Formatted
captures save resources as immutable blobs from the first image, so further
replies exchange handles instead of copying base64 screenshots through JSON.
Outgoing local imports may stage up to 1 GiB per file, subject to the account's
configured disk quota and storage overhead. Only native ordinary files may
choose `attach`, `auto` or `drive`; preserved original resources retain their
existing attachment policy. Auto moves the largest eligible files first when
the decoded or encoded message limit would be exceeded. At most 16 files may
resolve to Drive. The 25 MiB decoded and 35 MiB MIME limits continue to govern
the materialized email. Incoming files retain their independent 50 MiB limit;
metadata and whole-record vault APIs retain their 64 MiB limit. Only attachment
stream records have the larger ceiling.

Drive preparation uses the optional `drive.file` terminal grant and a separate
HTTP destination policy. A private bounded ledger persists reserved file IDs,
resumable session state and uncertain grants before mutations. Explicit retries
reconcile those identities; unconfirmed permission creation is never repeated
without observing its result. All selected uploads finish before grants are
created. Complete owner/reader ACLs and content checksums are verified before
Gmail submission. Restricted links are rendered separately from authored
Markdown and placed before the footer and original. Bcc with Drive is refused.

The exact MIME spool and quota checks precede upload/sharing. Preparation
receipts identify files and confirmed/unconfirmed viewers, while private
session URLs stay in local encrypted or owner-only storage. Source bindings
make interrupted preparation recoverable without creating duplicate drafts.
The final Drive receipts are frozen with the same durable transaction that
publishes the Gmail unknown/submitting fence, and remain part of settled
history after the preparation ledger compacts.

Protected vault execution uses `OMAVIPC3`; old generations are boundedly drained
and refused before dispatch. V1 status/lock/stop controls remain available.
Progress is an opt-in sequence of small scalar frames under one request
deadline. A coalesced mailbox feeds an independent writer with a per-frame
deadline. Completion joins the writer at a frame boundary; failed or canceled
partial writes close the connection without a final frame. Opted-in send
connections cancel and join their exact operation on disconnect. A subsequent
durable read establishes whether preparation stopped or Gmail is uncertain;
connection closure alone is never a retry authorization.

Native blob metadata uses paged immutable records under the account disk quota;
the legacy 4,096-entry flat map remains readable. Larger
source fetches grow from received bytes, and large native draft/IPC records
have separate serialization ceilings rather than preallocated buffers. The
ordinary reader can retain a source envelope without expanding an oversized
cached body; the compose-source route fetches the complete original by ID.
Selected source/media operations have a cancellable three-minute deadline.
Gmail draft status, takeback and import use the same native draft allowance.
Small imports remain complete editable plain-text copies without an added
footer. When an illustrated remote copy exceeds ordinary file slots, native
import preserves its HTML, plain alternative and related resources as a
protected original below a new editable note, retaining ordinary files
separately. The response marks this mode with `importedOriginal: true`; it does
not claim the remote HTML is editable. The original local draft and remote
Gmail copy remain intact. The final remote-version check precedes publication
of the new local draft and its duplicate-send guard.
Portable/browser body and JSON byte tiers remain unchanged. Production sends render once into a
private MIME spool and stream it to Gmail without another render or JSON/base64
copy. `outgoingTransient` in memory diagnostics reports these allocations
separately; the 64 MiB figure applies to the normal fixed heap, not their sum.
External libc/pthread, Keychain and subprocess internals remain outside this
application-owned guarantee. Reservations describe capacity, not resident RSS
or PSS; demand faults can make reserved pages resident later.

Native account indexes keep compact active draft counts and navigation data.
Exact draft sources and their attachment pins publish as immutable records;
settled sources, receipts and queues move to paged history. The 128-draft and
1,000-operation active bounds protect ongoing work rather than limiting
lifetime use. Unknown, queued and unresolved Gmail/Calendar work stays active.
Explicit settled-source deletion preserves permanent operation fingerprints.
Calendar publishes its active document and settled identity/receipt roots in
one transaction, retaining UID/version and cancellation fences. Migration
inventories also page their authenticated records.

An encrypted stream owns a handle-token lease until finish or abort. Shared
workspace operations fail while that writer is live; nested history reads use
separate bounded, wiped scratch. Source reads can use the ciphertext half while
the writer retains buffered plaintext. Releasing a Store keeps the owner lease
until the stream completes, including across account handoffs.

The shared metadata policy permits 16 KiB subjects plus 16 bytes of prefix
headroom, 1 KiB display names and received addresses, 512-byte outgoing
addresses and filenames, and 128 KiB of aggregate headers. All counts are UTF-8
bytes. Preview snippets are bounded separately at 16 KiB; clipping them leaves
the full body available and reports a warning. Outgoing envelopes remain
limited to 500 recipients natively and 32 in the browser demo. Extended
addresses produce a portable-SMTP warning
in send review; Gmail and downstream delivery may still reject them. Encoded
aggregate header limits are checked before a spool/provider receives any bytes;
combining every individual maximum can still exceed those aggregate limits.

Raw folded headers unfold in one pass into one bounded allocation. Each
provider response has a temporary scope; only owned normalized DTOs survive
it. Metadata batches admit at most 4 MiB of complete DTOs plus bounded identity
placeholders; an exceptional row can be read separately. A per-message decoding
refusal preserves identifiable warnings and good
neighbors without advancing an unverified identity or replacing unknown label
membership. Supported multipart alternatives survive an unsupported sibling
charset. Windows-1251 and ISO-8859-2 join the existing charset set. Thread DTOs
have a 4 MiB aggregate body allowance plus bounded identity placeholders;
individual reads remain available. Index saves target less than 8 MiB by
evicting whole oldest mail entries while retaining complete metadata in kept
rows; the 16 MiB legacy index read bound remains. Drafts and receipts are never
discarded to meet that target. `status:partial` finds warning rows locally.

Cached lists and bodies remain usable during the one owned network worker's
refresh. Account/request-scoped progress reports actual metadata/body batches;
32 immutable preview slots expose completed metadata and body excerpts without
borrowing provider scratch. Missing rows animate with finite 180 ms waits only
while loading. Provisional rows become interactive only after the view commits.
The optional native background one-shot uses the same disk cache and per-account
refresh lease, with read-only bar credentials, and exits between timer runs.

The composer saves private recovery drafts after a short pause, including
incomplete recipient text. Such drafts require a validated update before send.
Verified same-account aliases and configured signatures are explicit draft
state. Bulk triage handles at most 100 IDs with per-message outcomes and bounded
selective undo; it never batches sends or retries uncertain mutations automatically.
Labels expose complete counts over pinned targets; the TUI stages checked/mixed
membership changes until Apply. Account-scoped custom label
creation, renaming, colors and reviewed deletion share the executor and operation
journal, separately from message assignment; system definitions are protected.
Contacts support read/search/create/update, not
deletion. Native Calendar provides Agenda/Day/Week views
and source-bound invitation Add/Update/Cancel reviews, separately from RSVP
email. Calendar provider,
timezone, persistence and command modules are shared by the native TUI and CLI;
the browser does not yet expose these views. See [permissions](CALENDAR-PERMISSIONS.md)
and [service contracts](CALENDAR-SERVICE.md).

The contextual action palette, rendered-message find and saved/history query
lists stay local and bounded. Unread navigation uses cache predicates and
explicit anchored target selection, including worker-owned body-query pages;
it never implicitly marks mail read. Conversation actions resolve a complete
bounded ID set before reviewed mutation. Native edit undo, verified sender
choice and named recipient insertion share the existing draft model. Contacts
retain all supported addresses and provider version metadata through edits.

Outgoing files use immutable account storage and bounded MIME spooling;
received saves stream into private no-clobber destinations. Multi-file
selection and Save All/selected use explicit file lists. A private sandboxed
browser preview renders outgoing styles and verified inline raster resources
without scripts or remote fetching. See [size and count limits](#size-and-count-limits).

Sending defaults to a ten-second local cancellation period, configurable from
zero to thirty seconds. A durable queued intent records the operation and
exact draft/account. Explicit processing claims it before submission;
submitting/unknown states never retry automatically. Restart leaves queued
intents paused, with Resume/Cancel available only for the matching open draft.
Normal countdown cancellation retains the draft. The CLI shares these queue
operations; scheduled/background delivery remains a separate feature.

Sending and RSVP require an operation identity. An uncertain remote outcome is
recorded and never automatically retried. Contact writes compare versions.
Trash is reversible; permanent deletion is unsupported. Reading does not mark
mail read. Mail is data: no terminal controls, remote HTML content or shell
commands are executed.

Public release discovery uses `terminal/updates.zig` with the existing owned
worker and HTTP slab, after pending mail work. Its fixed GitHub endpoints have
a separate credential-free request policy, 64 KiB response cap and five-second
deadline per request. A bounded private state file records daily attempts,
last successful metadata, server retry delays, automatic/manual preference and
exact-release dismissal. Checks persist the attempt before waiting and retain
external preference changes on completion. Stable semantic versions and proven
installation ownership determine actionable notices; Homebrew lag and pins
are respected. The guide and `omagma updates` share this state independently
of Gmail configuration and grants. See [updates](UPDATES.md).

The mock provider supports all workflows before permission upgrades. Live send,
mail modification and People access require a separately scoped grant, preserving
the installed bar's existing read-only grant. A dedicated test mailbox is required
for developer live-write qualification, not for normal installation or user-authorized
mail use. Fixture success does not establish recipient delivery.

Source ownership is separated among shared executor/persistence/CLI, provider/MIME/
recipient/invitation modules, and libvaxis TUI/editor. [Provider design](TERMINAL-PROVIDER-DESIGN.md),
[UI design](TERMINAL-UI-DESIGN.md) and [verification](TERMINAL-VERIFICATION.md) describe
the contracts and remaining qualification boundaries.

## Retaining received HTML

Formatted replies and forwards treat the received HTML as mail data. The
outbound assembler locates a safe body insertion point for the separately
rendered note and source header; it does not validate the original against an
HTML conformance checklist or serialize a replacement DOM. Ordinary malformed
tags, repeated wrappers and trailing content belong to the recipient's HTML
recovery rules. Keep original markup, styles, images and links in source order,
including the absence of a doctype when the original uses quirks mode.

Boundary detection still needs bounded token awareness: comments, quoted
attributes, raw-text elements and template contents can contain literal body
tags that are not insertion points. An incomplete tail after a known body
boundary must not become an unrelated HTML validation failure. An unfinished
head that leaves no safe place for the note can fail explicitly. Decoded text,
token, tag, resource, rendering and storage limits remain enforced, and a
recognized CID reference must have its retained image data. Unexpected CSS
syntax does not justify dropping mail or treating every attachment as inline.

[The synthetic compatibility corpus](../tests/fixtures/terminal/html-compatibility/README.md)
records acceptance and boundary cases with primary references. Its independent
Chromium oracle compares original content, root/body attributes, tables,
images, links, styles and compatibility mode after excluding only the generated
note/header. Run `python3 tests/terminal_html_compatibility.py --binary PATH`
under the cooperative host reservation. The browser uses a fresh headless
profile, isolated synthetic drafts and blocked external resources; it does not
use private mail or the user's desktop/browser profile.

## Historical release checkpoints

Version 0.2.0 expands the completed 0.1.1 release. Runtime source is
`7568a2467b5a93142259bc50057a177c3acf7150`; [qualification](evidence/terminal-0.2.0.md)
records exact artifacts and results. Version 0.2.1 at
`858ce32d21625a136fbed102d265e97bb95b0a48` separates incoming address-header bounds
from the sending envelope; its [patch qualification](evidence/terminal-0.2.1.md)
preserves the original release evidence. [Cache-first 0.2.2](evidence/terminal-0.2.2.md)
and [the published 0.2.3 mouse/HTML checkpoint](evidence/terminal-0.2.3-mouse.md)
retain their exact compiler, source, artifact and platform identities. New local
interface checks do not replace those release or memory measurements.
Drive preparation has one absolute 30-minute deadline, including authentication,
uploads and sharing. Each resumable request has at most 120 seconds and cannot
renew that deadline. An authoritative phase transition reserves a fresh 180 seconds
for Gmail plus 30 seconds for local journal/receipt work. The daemon uses its
existing timer task and serializes expiry against phase transitions. The client
transport has a finite ceiling covering these phases; ordinary daemon and Gmail
request budgets are unchanged. Before actual Gmail dispatch, a spent commit
reserve produces a durable local rejection with `DriveSubmissionBudgetExpired`.

Editing/discarding a stopped source or explicitly cancelling its queue retires
its preparation only when no related active queue or unknown Gmail receipt is
protected. Retirement first publishes a permanent, quota-bounded history receipt
(`kind: drivePreparationRetired`, `errorCode: DrivePreparationRetired`) with its
frozen file IDs and confirmed/unconfirmed access, then removes active mappings
and resumable records. Replaying the retired operation cannot upload or send.
Remote files and permissions remain unchanged. History and account disk quotas
continue to apply; active unknown outcomes are never evicted to free capacity.

## Size and count limits

Limits apply per account unless a row specifies a message, page or other unit.

| Item | Native terminal | Portable browser, where different |
| --- | --- | --- |
| Retained mail | 2,000 messages / 256 MiB by default, up to 10,000 / 1 GiB | |
| Message list | 32 rows in the TUI, 100 per CLI page | |
| Open conversation | 20 cards, 1,000 member IDs, 4 MiB of loaded body data per window | |
| Ordinary received body | 2 MiB, with 3 MiB for ordinary MIME decoding in total | |
| Compose source or one rendered alternative | 35 MiB, subject to the final message limit | 2 MiB |
| Attachments and included original resources | 1,040 parts and 25 MiB decoded in total | 16 ordinary attachments |
| Retained original inline resources | 1,024, sharing the file limits above when included | 2 MiB resource limit |
| Original message (.eml) | 25 MiB, stored as a blob above 2 MiB | 2 MiB |
| Incoming files | 1,041 descriptors per message, 4,180 MIME parts, 50 MiB per streamed file within the account disk quota | |
| Recipients per message | 500 across To, Cc and Bcc | 32 |
| Active drafts and undo | 128 editable or protected drafts, 16 undo receipts | |
| Contacts | 1,024 with up to 32 addresses each | |
| Active operations | 1,000 protected or pending entries | |
| Active Calendar invitation reviews and identities | 256 | |
| Serialized JSON | 3 MiB per ordinary request, 420 MiB for selected compose frames and records | 3 MiB |
| Complete outgoing MIME | 35 MiB (36,700,160 bytes) including encoded files, inline resources and the logo | |
| Find in message | 256 query bytes, 256 matches, 2 MiB of display text scanned. `+` indicates a capped count. | |
| Searches | 8 recent and 8 named, 4,096 bytes per query, 96 per name | |
| HTML preview and UI preferences | One streamed preview up to 246 MiB within the disk quota, 256 KiB for private preferences | |
| Send queue | 32 active intents, 0–30 seconds of delay | |

Native compose storage grows with actual content. The JSON ceiling allows for
escaping and multiple alternatives. The final MIME size still applies. Settled
sent sources, receipts, Calendar identities and queue records move to paged
history within the account disk quota.
