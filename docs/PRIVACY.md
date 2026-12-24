# Privacy and credentials

Gmail accounts connect directly to Google. Each has its own consent, mail,
unread count and Chrome profile. The bar keeps Gmail in memory. **The terminal
saves plaintext mail and drafts by default.**

## Sail accounts

For a [Sail mailbox](SAIL.md), Omagma talks to its configured server. It keeps
a private signing key for each server and address in the selected credential
store. The optional file store is unencrypted. The Omagma vault does not
support Sail. Keep the computer locked when unattended.

Pairing grants mailbox access. Enabling sending separately lets a program
with access to that key send as you. Sign out of webmail whenever you like.
To disconnect a computer, revoke it on the Devices page. Existing local mail
and drafts stay on that computer. Previously approved deliveries can finish.

## Bar access

The bar reads up to 30 Inbox messages per account as metadata and snippets.
It leaves read status and labels alone, sends no mail and discards its cache
when the backend exits. Gmail handles messages opened in Chrome.

Google’s restricted [`gmail.readonly` scope](https://developers.google.com/workspace/gmail/api/auth/scopes)
permits broader mailbox access. The terminal can use that grant to read
complete messages, threads and attachments.

## Credentials and consent

[Google consent](SETUP.md) opens in the account’s Chrome profile. Omagma
checks the temporary local callback, random state, [PKCE exchange](https://developers.google.com/identity/protocols/oauth2/native-app)
and Gmail identity before accepting the grant. Keep account config, client
JSON and callback URLs private.

| Store | Where refresh tokens live |
| --- | --- |
| Default `keyring` | Linux Secret Service or your Mac’s default user Keychain |
| Explicit `file` | Unencrypted owner-only files (`0600`) in a private directory (`0700`) |
| [Activated vault](ENCRYPTION.md) | Encrypted native terminal records. Bar credentials stay separate. |

**Anyone who can read a token file can use its grant.** Keep these files
outside Git and shared folders. Access tokens stay in memory. Tokens stay
out of command arguments and normal UI responses.

- `omagma credentials status --json` reads the original config. Check an
  active vault separately with `omagma vault status`.
- [Switching stores](MACOS.md#switch-credential-stores) preserves source copies,
  including unencrypted files when you switch back to Keychain.
- Mac Keychain entries trust Omagma and Apple’s signed `security` helper.
  [Review prompts locally](MACOS.md#interactive-keychain-access).
  [Agent-enabled setup](MACOS.md#choose-interactive-or-agent-enabled-setup)
  still requires agent file and network permissions.

## Terminal client

[Broader terminal permissions](SETUP.md#full-tuicli-permissions) use a separate
client and grant when you have a read-only bar. An agent needs your explicit
request to send mail or change contacts.

- Mail, drafts, contacts, Calendar data and operation receipts live in
  `$XDG_CACHE_HOME/omagma/terminal` or `~/.cache/omagma/terminal`.
  Directories use `0700` and files `0600`. Administrators and backups
  with file access can still read plaintext.
- `${XDG_CONFIG_HOME:-$HOME/.config}/omagma/ui.json` saves addresses, mailbox
  and message selection, shortcuts and layout. Protect CLI output, agent logs
  and saved files as carefully as mail.
- [Cache clearing](TUI-CACHE.md) keeps drafts, contacts and receipts.
  `:restore-draft` recovers the last draft discarded in the TUI per account
  until the next discard or seven days. Startup removes expired copies.
- [Vault migration](ENCRYPTION.md) preserves plaintext originals. Exports,
  attachment saves and external editor files remain outside vault protection.

## If you used the old browser demo

Omagma no longer serves a browser mailbox or exports connection files.
An upgrade leaves earlier browser storage and exported files in place.

Before clearing the old site’s data, check for drafts you want to keep and
verify any uncertain sends in the account’s Sent folder. Each browser profile
and local port can have its own plaintext mail cache, contacts and drafts.
Closing the tab or disconnecting leaves that data behind.

Treat any old connection file as private. It contains refresh tokens.
Remove copies you no longer need and revoke affected Google grants if a copy
was exposed. The native terminal still supports Google consent, links and
private previews of individual drafts.

## Message rendering and attachments

The reader removes terminal controls and directional formatting. It prefers
plain text and renders HTML as formatted text without scripts or remote images.
Only selected HTTP(S) links open in the account’s Chrome profile.

Choose a destination to save an attachment. Existing files are protected.
**Open** hands supported saved files to your desktop viewer.

Markdown composition renders locally. Raw HTML is escaped, remote images stay
inert and the embedded footer logo makes no tracking request. Previewing and
autosaving send no mail.

## Release checks

Daily [update checks](UPDATES.md) contact GitHub’s public release API and,
for Homebrew, the public tap formula. Requests contain no Google credentials,
account details or mail. Run `omagma updates automatic off` to stop them.

## Disconnect or remove

Uninstalling leaves your accounts, credentials and cache in place. Choose
the steps you need before removing the executable.

1. For the terminal, run `omagma terminal-auth revoke --account personal@example.com`
   with your address and any custom `--config` or `--grant-file`. This removes
   the active token and grant entry. A separate bar grant can still allow reading.
2. For the Linux bar, send a `disconnect` request with the account address
   through the [`omagma daemon` JSON-lines protocol](PROTOCOL.md). This
   removes the local bar token and clears that daemon’s account snapshot.
3. To invalidate Google access, revoke the app in your Google Account.
   Local removal leaves Google’s grant intact.
4. Review the terminal cache, earlier credential copies, vaults, exports and
   backups separately. Check for unsent drafts and unresolved submissions
   before deleting any local data.
