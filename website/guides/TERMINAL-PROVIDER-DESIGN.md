# How Omagma talks to Gmail

The CLI and TUI share the [Gmail provider](../src/terminal/gmail.zig). Keep each request, cursor and saved result tied to the selected account. Two accounts can have identical message IDs.

## Check access first

Check [terminal permissions](SETUP.md#full-tuicli-permissions) before requesting access. Verify that the Gmail profile matches the selected account before loading mail. Preserve the bar's read-only registration. Broader terminal access requires a separate OAuth client.

## Follow a message from list to reader

Gmail lists IDs. Fetch the message to get its headers and body. If the text part has an attachment ID, fetch that part separately. Leave ordinary file attachments alone until requested.

Prefer plain text. For HTML-only mail, [decode the body](../src/terminal/gmail_decode.zig) without executing scripts or loading remote resources. Mark incomplete cached threads as partial. A [cache refresh](TUI-CACHE.md) must leave saved drafts and pending operations intact.

## Check a reply

Use Reply-To when available, otherwise From. For reply-all, include To and Cc, remove duplicates and verified self addresses, and never add Bcc recipients. Keep the original Message-ID and references for threading.

## Recover after a failed write

- **Mail** — Check the saved operation and Sent before considering another send. Never automatically repeat an uncertain submission.
- **Contacts** — Compare the contact's current version with the reviewed version. Reload on conflict.
- **Invitations** — Check the email and [Calendar result](CALENDAR-SERVICE.md#replies-to-recurring-invitations) separately. A failed Calendar save never calls for a second RSVP email.
