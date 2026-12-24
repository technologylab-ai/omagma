# Archived browser platform adapter

This document describes a developer experiment preserved for synthetic tests.
Omagma’s native build no longer includes a webmail server, browser assets or a
credential exporter. Live mail in this demo is unsupported. Use
[the terminal](TERMINAL.md) for mail and [the fixture guide](../web-demo/README.md)
to inspect the archived adapter. Historical limits and design notes follow.

The browser and native terminal run the same `App` controller in
`src/terminal/tui.zig`. Input, mail navigation, search, contacts, recipient
completion, composing, draft review and send receipts use that controller.
The browser shell initializes a terminal surface and drains the same completed
jobs through `App.finish`; it has no separate workflow state machine.

```mermaid
flowchart LR
    Native[Native terminal surface] --> App[Shared App controller and renderer]
    Browser[xterm browser surface] --> App
    App --> Client[types.Client command protocol]
    Client --> Core[Native core provider and private disk store]
    Client --> Web[Browser provider and bounded session store]
    Core --> Domain[Shared draft builders, validation, MIME and send rules]
    Web --> Domain
    Web --> Fetch[Browser fetch and IndexedDB]
```

`src/terminal/platform.zig` supplies job launch/completion, event delivery,
operation identity and platform capabilities. Native jobs retain concurrent
futures and the original blocking versus nonblocking event behavior. Browser
jobs run through WebAssembly Promise Integration; the host serializes one
operation, and completion is applied after the worker returns. The native
controller's account, selection and draft generation checks remain in use.
Native account switches retain their background refresh. The browser platform
selects cached accounts locally, including missing bodies and failed/empty
cache states. Explicit connection initializes an uncached actor once; Ctrl+R,
Enter and Gmail search retain their network routes.

`src/browser_provider.zig` implements the native `types.Client` JSON protocol.
It owns verified browser sessions, current mail inventory, bounded folder/search
views, read-only contacts, browser drafts and send receipts. It never receives
keyboard events. `src/browser_live.zig` supplies the bounded HTTPS transport to
the ordinary Gmail/People decoders. Tokens remain in the JavaScript host.

Both providers use `conversation_draft.zig`, `conversation_source.zig`,
`draft_codec.zig`, `draft_summary.zig`, `send_outcome.zig` and `client_contract.zig`.
These modules define reply/forward
construction, draft validation, content identity, conservative uncertain-send
classification and the strictly read-only cache command contract. Storage and
transport remain separate because native files and browser storage have
different lifetimes and capabilities.

Draft lists carry compact shared summaries; explicit draft reads carry full
content. The controller sends edited fields without retransmitting the immutable
stored original and requests an ID-only save acknowledgement. Both adapters
retain full responses by default for existing API clients.

## Extending a workflow

Add UI behavior to `App` once. Add provider commands through `types.Client` when
the behavior needs account data or storage. Put portable mail rules in shared
domain modules. Platform-specific services belong at the platform or provider
boundary; expose capabilities and use the existing common help/action filtering
when a platform cannot support an action yet.

Native capability defaults preserve existing behavior. Browser capabilities
support reading, cache search, contacts and completion, persistent browser drafts,
plain/Markdown compose, text-quoted or formatted reply/reply-all/forward,
original `.eml` forwarding, source attachment retention and reviewed sending.
Mailbox changes use the shared triage rules and `batch_item.zig` transaction
engine. Native and browser stores supply storage edges; reviewed targets,
touched-label undo and preflight/unknown classification remain shared.
Browser authority requires declared `mail-modify` and the actual Google scope.
Confirmed label receipts update cached membership; unknown changes invalidate
membership instead of guessing or replaying.
Replies exclude the account's verified aliases. Source capture uses fresh FULL
metadata, the shared original-resource plan and an injected attachment source;
cached reader snapshots never stand in for a complete formatted source.
Native filesystem dialogs, external editors, sender-alias selection, contact
mutations, desktop preferences and background send queues remain unavailable.

Browser source files use the existing portable inline tier: at most 2 MiB of
decoded attachment data in a draft, a bounded 3 MiB JSON envelope, and the
aggregate browser draft quota. The exact MIME/base64 envelope can impose a
smaller send limit. Oversized captures and sends fail explicitly without
dropping files. For over-quota sources the shared chooser explicitly offers
Text quote with omitted files, and the omission remains visible through review.
Native blob-backed files retain their separate 25 MiB decoded /
35 MiB MIME spool tier. A future browser blob/upload adapter can supply the
shared byte-source encoder without changing the workflow controller.

## Bounds and verification

Browser storage keeps at most three verified actors, 300 current mail records
per actor, 30 visible rows per page, 100 contacts, eight browser drafts per actor
under an aggregate 8 MiB draft quota, and 64 send records. Persisted mail has a
3 MiB snapshot and 8 MiB aggregate limit. Cache restores require a fresh profile
verification and exact account/client/grant binding. Cache contains no tokens,
drafts, native handles or provider metadata. Browser date filters use UTC.

Drafts and send receipts use a separate bounded IndexedDB store. The portable
`browser_drafts.zig` envelope validates whole drafts through the shared codec;
`drafts_store` suspends WASM until an atomic transaction completes. Unfinished
addresses remain bounded raw recovery fields, separate from the validated
sending envelope. Save/discard acknowledges committed storage; quota failures
retain the prior saved copy and current editor contents. Storage load failure
permits mail browsing while drafting/sending for the affected actor remains
blocked. Other verified actors keep working; their successful saves do not
erase the affected actor's warning or stored data. Restore follows
fresh profile and exact account/client/grant checks. Draft persistence, native
send queues and saved workspace preferences have separate capabilities.

The host autosave timer calls the shared App after 1.5 seconds without editing,
or ten seconds of continued editing. One bounded input queue retains typing
during automatic save writes. Draft snapshots borrow reusable heap storage without
an additional large static transfer buffer or memory growth. Explicit review
saves pause input so earlier keystrokes cannot confirm a later review. Send preparation
records a paused intent before the countdown; the host pins its operation ID,
draft/content identity and revision at actual submission. Another tab's changed
record rejects submission before POST. Reloaded paused intents require fresh
review; submitted unknowns remain protected. Atomic cross-account rotation keeps
64 recent send receipts, protecting unacknowledged unknowns and unconsumed
receipts. Mailbox receipts use a separate 64-record/2 MiB in-tab journal; unknown
records and each actor's latest undo stay protected while settled history rotates.
The transport distinguishes a proven pre-POST refusal from possible submission,
even when saving its result fails. Submitted mailbox changes wait for the
provider receipt; Ctrl+C cancels reads, never an already dispatched mutation.

Reviewed saved-draft cleanup rechecks whole-row eligibility and the generic
pending-send identity inside its transaction. Matching unconsumed receipts,
unconfirmed recoveries and unreadable rows remain protected. Cleanup retires
the current WASM session so it cannot resave a deleted revision. Inactive empty
settled history can rotate under quota pressure; connected actor revisions
remain intact.

The browser uses a 64 MiB coalescing heap and a separate 16 MiB message-decoding
workspace within a fixed 96 MiB WASM memory. Static buffers, tables and the
2 MiB stack occupy the remainder. WASM memory cannot grow. Temporary response
and validation arenas reuse these reservations and release their buffers before
retaining normalized results or serializing drafts. Browser JavaScript, DOM,
IndexedDB and browser networking have their own host-managed allocations.

Native entrypoints also reserve their application and IO pools at startup;
both front ends use the same message-decoding workspace and metadata policy.
WASM exports that policy so JavaScript cache admission uses the compiled
limits. Subjects allow 16 KiB plus reply/forward prefixes, display names 1 KiB,
received addresses 1 KiB, submitted addresses 512 bytes, filenames 512 bytes,
and aggregate headers 128 KiB. Sizes count UTF-8 bytes. Outgoing envelopes still
allow at most 32 recipients. Portable SMTP address lengths produce a review
warning rather than rejecting received mail or bounded Gmail submission.

Message-local failures retain identifiable warning rows and readable neighbors.
Unsupported text alternatives can retain a supported sibling; an unavailable
body stays an explicit placeholder. Metadata batches and conversation results
each retain up to 4 MiB of full message DTOs, with bounded placeholders for remaining members; an omitted
body can be read individually. Cache admission failure does not hide a decoded
body. `status:partial` searches warnings locally. Unknown labels do not authorize
membership reconciliation. Authentication, cancellation, identity mismatches
and exhaustion of the retained application pool remain operation failures.

The browser displays the newest 30 members from the shared provider's bounded
100-member thread enumeration and reports omitted members. It chooses that
window before individual body fetches. Both adapters spend the full-body budget
on newest members first, then return chronological results. Cached metadata-only
members stay visible; focus their card and press Enter to read the body. Replies
and text/formatted forwards refuse unavailable bodies rather than using compact
metadata or silently empty quotes. Original `.eml` forwarding remains a separate
opaque-byte path with a 2 MiB original limit.

Decoder revisions accompany saved snapshots. A known refusal fixed by a newer
decoder becomes eligible for one later read without fetching during restore;
current refusals stay final. Legacy display headers normalize locally without
changing addresses, threading headers, body bytes or native cached files.

These allowances do not provide full IDNA normalization, every historical
charset, automatic selection among multiple From authors, or unbounded bodies,
conversations and reference chains. Browser contact editing, general filesystem
workflows, RSVP, URL opening, clipboard integration, external editors,
sender-alias selection and background send queues retain platform restrictions. Browser
dates use UTC. Scoped view IDs live in the tab's bounded ledger; after reload,
rows with unverified labels can be found through All Mail and `status:partial`.

The new allowances are still quotas: 256 threading references cannot accept a
257th parent reference, and a subject already filling prefix headroom can refuse
an additional prefix. There is no reference-chain compaction, full Unicode
normalization/case-folded search, universal charset support, or acceptance of
arbitrarily large filename/participant/body combinations. Shared contact-page
normalization retains safe names/addresses and healthy neighbors, with cached
per-record and page warning counts. Unsafe identity rows are omitted; corrupt
page envelopes and authentication/cancellation/network/global allocation errors
remain fatal. Partial contacts cannot be edited from a retained subset; strict
contact-write validation remains unchanged.

The shared Gmail preparation phase renders and freezes the exact MIME and host
JSON payload before an uncertain send is recorded. Local preparation failures
return a rejected receipt without starting a provider request. If even that
local rejection cannot be allocated, a proven-before-submission signal keeps
the shared composer editable without allocating a receipt. The host fence remains
unconfirmed until the shared controller acknowledges consumption of the exact
receipt. Any provider, envelope or UI allocation failure after submission retains uncertainty;
only consumed successful sends retire their drafts and free active draft slots.
Quota admission can reclaim these confirmed retired draft bytes across accounts;
active drafts, uncertain sends and receipts awaiting consumption stay protected.
Native clients can omit this callback because their durable receipt log remains
available for reconciliation. Editing, discarding or
resubmitting its protected draft is refused until explicit acknowledgement;
mail browsing and checking Sent remain available. The pending host marker
and protected drafts survive reload. Acknowledgement names and pins the target
account/draft, retains the uncertain receipt and requires a fresh review before a new submission.

For developer work on this archived adapter, reserve the
[cooperative host lock](VERIFICATION.md#cooperative-host-measurement-lock) and
build the standalone fixture site as described in the
[fixture guide](../web-demo/README.md). These optional browser tests use the
generated directory from that build.

```sh
zig build test -Doptimize=safe -Dtest-filter="local UI:"
zig build test-browser-provider test-browser-cache -Doptimize=safe
zig build test-contacts test-browser-mail-actions -Doptimize=safe
npm test --prefix web-demo
node tests/browser_wasm.mjs --site-dir web-demo/dist
node tests/browser_wasm_live.mjs --site-dir web-demo/dist
node tests/browser_wasm_live.mjs --site-dir web-demo/dist --next-work-only true
node tests/browser_wasm_live.mjs --site-dir web-demo/dist --reply-read-only true
```

Provider tests use independent synthetic responses and allocator faults.
Browser acceptance uses an owned headless profile and intercepts Google URLs;
it makes no production mailbox writes. Native PTY acceptance checks the same
workflows without capturing the user's desktop or keyboard. The optional browser harness is separate from native release qualification.

Browser persisted inventory is a cached snapshot, not proof of current query
membership. Runtime complete query views are bounded and not persisted. Fresh
profile verification and mailbox refresh establish the current live view;
cached query results may be stale until that refresh. Complete unfiltered
folder responses reconcile their known label membership in the saved inventory.
Live provider queries currently return a 30-message head; use a narrower Gmail
query for older mail. Cached pagination stays within the retained inventory.
