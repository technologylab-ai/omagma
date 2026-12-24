# Archived browser mail behavior

This document records the former prototype’s behavior for developers
maintaining synthetic tests. **Live mail is unsupported. Use only the
[fictional fixtures](README.md).** For current mail, see
[Omagma in the terminal](../docs/TERMINAL.md).

The prototype shared the terminal controller, Gmail request builder, message
decoder, recipient validation and MIME encoder. JavaScript supplied HTTP and
held credentials in the tab. Browser storage retained mail, contacts, drafts
and receipts separately. Native file dialogs, the external editor and the
background send queue remained outside the experiment.

## Historical connection design

Earlier builds let a local server provide a temporary connection bundle to
a browser tab. They also supported a private connection file containing
the client registration, permissions and refresh tokens. Both native entry
points have been retired. The [privacy guide](../docs/PRIVACY.md#if-you-used-the-old-browser-demo)
explains what can remain on disk after an upgrade.

The adapter checked the account profile and required existing Gmail scopes
for each operation. A read-only grant allowed reading. Sending and mailbox
changes required their own permissions. The synthetic harness exercises
these checks with fictional credentials and intercepted responses.

## Read and reply

The browser keeps account views separate and limits each list to 30 messages.
It loads the selected message's body using the native bounded decoder.
Reading a message does not mark it read. Refresh and search use the browser
adapter's bounded request path.

Plain-text compose and reply use the terminal fields and the shared recipient
and reply-header rules. Send review displays the account and exact recipients.
Review starts with Back selected; only explicit Send begins submission.
The normal ten-second cancellation opportunity remains available before the
HTTP request starts.

`r` replies and `R` replies to all, excluding the account's verified aliases.
HTML sources offer **Keep formatting** or **Text quote**. `f` forwards with the
same choices plus **Attach original .eml**, also available for plain-text sources.
Formatted originals preserve their HTML, styling and embedded CID/Content-Location
resources below the editable note. Preview uses the shared passive semantic reader;
it never executes source HTML or retrieves remote resources. Text quotes preserve
safe literal links. Forwards retain source files and leave reply/thread headers empty.
The composer and send review show the outgoing files; `[x]` removes a file.

Source files use bounded inline storage: 2 MiB decoded data per draft, a 3 MiB
JSON envelope and an 8 MiB aggregate browser draft quota. MIME/base64 overhead can
lower the effective send limit. An oversized capture or send is refused without
silently omitting files. For over-quota forward sources, **Text quote · omit files**
explicitly creates a quote without files; the omission warning stays in send review.
`.eml` sources retain the shared 2 MiB raw-message limit.
Local MIME preparation finishes before any send request or cancellation window.

Contacts need
the existing contacts capability and matching Google scope; the browser never
upgrades a grant. `a` opens the bounded contacts page, `/` searches contacts,
and Enter selects an address. Recipient completion works while typing;
Ctrl+Space searches Google when local choices do not match.
Malformed contacts do not abort the page: usable names/addresses and healthy
neighbors remain, with visible omission counts. Incomplete contacts cannot be
edited from a retained subset. Browser contact editing remains unavailable.

Granted mailbox changes use the native shortcuts and action palette: `x`
archives, `D` reviews Trash, `s` toggles star, `u` toggles unread and `m` stages
labels. Space selects rows; Ctrl+Z undoes confirmed touched-label changes.
`:spam`, `:unspam`, `:scope message|thread` and `:labels` use the shared workflows.
Custom-label creation, rename, color and reviewed deletion are supported.
Per-item failures and unknown undo outcomes require review; uncertain actions
are not automatically replayed. Up to 64 mailbox receipts are retained in the
tab, rotating settled history while protecting unknown outcomes.
After a mailbox request is dispatched, the status strip waits for Google's
confirmation. Ctrl+C does not abort that mutation or offer a misleading cancel
action.

`/` in the mailbox searches the local cache; `\` searches Gmail and Ctrl+R
refreshes. The cache merges current records across folders and searches, with
up to 300 records per account and 30 visible matches. Body eviction, 3 MiB
snapshot and 8 MiB total quotas bound persistence. Cached HTML is passive source
for the native sanitized reader, never browser DOM. Restoring first verifies
the Gmail profile and exact account/client/grant; contact scope loss hides cached
contacts. Disconnect keeps these snapshots; **Clear cache** removes them.
Drafts, OAuth credentials and uncertain-send state are excluded from this cache.

Drafts have their own private browser store: at most eight per verified actor,
8 MiB combined draft data, and 64 recent send receipts. The same account,
registration and grant must verify before saved drafts are exposed. Whole
originals, files, format and unfinished recipient fields survive reload and
disconnect. Ctrl+S still requires a complete reviewed envelope before sending.
Storage errors keep the previous saved copy and current editor contents; the
status strip explains the refusal. When storage cannot be loaded, mail browsing
remains available but drafting/sending for that account is blocked until a
successful reconnect. Other verified accounts can keep working.

**Saved drafts…** reviews local record counts before clearing known saved
drafts and settled history. Cancel is selected initially. Unconfirmed sends,
unconsumed send receipts and unreadable records are preserved; cleanup makes
no Google requests and disconnects the current session after committing. Mail
cache is kept. Reconnect to continue with the remaining saved records.

A reload during the countdown retains an editable draft and requires fresh
review. Once submission may have started, its draft and receipt stay protected
without automatic retry. The acknowledgement control names and pins the account
being checked. A generic token-free marker also warns before connection; it
contains no account or message body. Settled send history rotates within the
limit; unconfirmed outcomes are never evicted to make room.

## HTTP boundary

The WASM module imports only explicit browser transport, clock and draft-storage adapters.
The host permits fixed Google OAuth/Gmail HTTPS destinations, bounds request
and decoded response bytes, rejects redirects and applies finite request/job
deadlines. It serializes operations so suspended WASM calls cannot race over
the shared request buffers. Tokens are sent to Google's fixed endpoints and
are omitted from URLs, diagnostics and browser persistence.

The default fictional mode performs no Google requests. Live mode uses
existing user-authorized grants; synthetic acceptance tests replace Google
responses inside an owned headless browser. Those tests establish integration
behavior, not delivery to a real recipient.

Google documents [browser API calls](https://developers.google.com/identity/oauth2/web/guides/use-token-model),
[refreshing installed-client tokens](https://developers.google.com/identity/protocols/oauth2/native-app#offline)
and [Gmail message sending and replies](https://developers.google.com/workspace/gmail/api/guides/sending).
The browser suspension mechanism is documented by
[WebAssembly.Suspending](https://developer.mozilla.org/en-US/docs/WebAssembly/Reference/JavaScript_interface/Suspending).

## Verification

Use the repository's cooperative host lock before compilation or browser
suites. Tests use fictional client files, refresh tokens, accounts and mail;
they must never obtain real credentials or send production mail.

The ordinary browser suite covers the fictional UI. The live browser harness
intercepts the real fixed endpoint URLs and supplies independent synthetic
provider responses. It verifies file pairing, account identity, scope
restrictions, body decoding, reply MIME, explicit review/cancellation, exact
send count and uncertain-result protection. Private screenshots and receipts
belong under a scratch directory, outside the tracked source tree.

Drafts autosave after a 1.5-second pause, or within ten seconds of continuous
editing, and typing during automatic saves queues without loss. Successful sends
retire their drafts only after the shared controller consumes the receipt.
Explicit saves that open send review pause input; typing before the review is
visible cannot become a confirmation.
Reload and Disconnect retain saved drafts and warn about unsaved changes or
pending work. Pasted input is limited to 64 KiB per event; oversized
paste is skipped while keeping the session. Paste autosave happens after the
complete paste. Ctrl+C cancels reads and the send countdown; it does not abort
an already submitted send or mailbox change.

Switching connected accounts reads the local snapshot and cached reader only.
It does not refresh OAuth, enumerate Gmail or fetch an uncached body. First
Connect initializes an account without a snapshot; afterward use Ctrl+R to
refresh, Enter to load a missing body, or an explicit Gmail search. Empty, failed
and cleared caches remain local on account selection too.
