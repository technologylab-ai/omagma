# Archived WebAssembly mail demo

This developer experiment reproduces the terminal UI in a browser with
fictional mail. **Live mail is unsupported. Never load real accounts, grants
or connection files.** Use the [native terminal](../docs/TERMINAL.md) for
mail. To try the current interface with sample data, run `omagma tui --fixtures`.

Version 0.2.8 introduced a bundled browser demo. Current native builds have
no browser mailbox server or credential export command. The source remains
available for fixture tests and historical reference. See the [privacy
guide](../docs/PRIVACY.md#if-you-used-the-old-browser-demo) for earlier exports
and browser storage.

## Optional developer checks

Use Zig 0.17.1 and Node.js. On a shared machine,
[reserve the host](../docs/VERIFICATION.md#cooperative-host-measurement-lock)
before builds or headless tests. From the repository root, build the
standalone module and its local test site.

```sh
zig version
zig build browser -Dbrowser=true -Doptimize=safe -j2
npm ci --prefix web-demo --ignore-scripts --no-audit --no-fund
npm run build --prefix web-demo -- --wasm "$PWD/zig-out/web-demo/omagma.wasm"
npm test --prefix web-demo
node tests/browser_wasm.mjs --site-dir web-demo/dist
node tests/browser_wasm_live.mjs --site-dir web-demo/dist
```

The Node harness starts its own loopback server and a fresh headless
Chromium profile. The second test substitutes synthetic provider responses.
Keep screenshots and receipts outside the repository. The historical
`tests/browser_server.mjs` test targeted an old bundled binary. The current
release check verifies that native binaries omit that interface.

## What is reused

The browser runs the native `App` workflow controller, screen renderer and
bounded state with platform and provider adapters.
Browser glue passes terminal bytes and resize events into WebAssembly, and
passes the resulting terminal frame to xterm.js. It does not recreate the mail
interface in HTML.

`src/browser.zig` exports the browser ABI. The thin `BrowserSession` in
`src/terminal/tui.zig` supplies the terminal surface and delegates input, jobs
and drawing to `App`. `src/browser_provider.zig` implements the existing
`types.Client` command envelopes for browser transport, cache and browser drafts.
Native and browser providers share draft builders, validation, MIME and send
outcome rules. [Architecture and extension guidance](../docs/BROWSER-ARCHITECTURE.md). The pinned libvaxis parser, screen, text layout and renderer run in
WASM. The freestanding module imports only `env.http_request`, `env.now_ms` and `env.drafts_store`.
The HTTP call is suspended while browser `fetch` runs, then returns status and
bounded response bytes to the same Zig request/decoder code. OAuth credentials
stay in the host transport, outside WASM and diagnostics. The build requires
explicit `-Dbrowser=true`; ordinary native builds keep their existing entry
point and dependency selection. No WASI runtime or remote PTY is involved.

The browser terminal queries the WASM renderer's scalar-width policy through
`codepoint_width`, so xterm and the shared TUI use the same Unicode tables in
the browser's additive `wcwidth` mode. This also covers newer emoji and invisible
characters that differ from older terminal width tables. A small DOM placement
adapter gives xterm's existing styled spans their declared column positions,
including characters whose fonts ignore letter-spacing. It preserves their
text and styles, pins box-drawing glyphs individually without splitting normal
text shaping, and observes row replacements from focus, selection and hover.
The host's inset box
defines the usable grid size; margins are excluded from fitting so the right
and bottom borders remain visible.

The native executable keeps its ordinary platform entry point. A freestanding
WebAssembly module cannot open `/dev/tty`, start native processes, use the
desktop keyring or listen for the current loopback OAuth callback. Those need
browser adapters; selecting a WASM target alone is insufficient.

## Historical transport notes

The archived [browser adapter](LIVE-MAIL.md) ran JavaScript in the same page
as its data. A WASM memory buffer was visible to that JavaScript. The
prototype depended on explicit trust in the browser page and its storage.

A transport-only probe on 2026-10-11 found that Google's token endpoint
accepted a localhost-origin CORS preflight and returned a CORS-readable
`invalid_client` response to a POST with entirely synthetic credentials.
The live adapter is additionally exercised through synthetic browser responses
at the fixed Google URLs. These checks establish transport/integration
behavior, not success with a particular real desktop grant or recipient
delivery.

The browser adapter supplies token expiry handling and asynchronous HTTP
completion through Promise Integration. One operation owns the request path;
account views and drafts remain bounded in session memory. Mail/contact
snapshots have bounded IndexedDB persistence, with no tokens or draft state.
Separate bounded draft storage keeps whole originals, unfinished fields and
send receipts. A generic pending
send receipt survives reload and carries no token or message body. Full draft
recovery uses the browser storage adapter; native background send queues remain
unavailable in the browser.

Replies use the ordinary Gmail API. The existing MIME and reply/thread-header
logic can be reused with explicit send authorization, send review and the
current protection against retrying an uncertain outcome. Google's
[mail sending guide](https://developers.google.com/workspace/gmail/api/guides/sending)
describes the MIME/raw-message and reply requirements.

## Scope and safety

Use fictional accounts and intercepted responses only. The test site is
local developer output. Native packaging does not run npm for this demo,
bundle the site, or install an exporter.
