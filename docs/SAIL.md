# Use a Sail mailbox in Omagma

Pair a computer once. You can then read and organize mail in the terminal. If you also let that computer send, **the final Send confirmation in Omagma is the approval**. You can close the browser after setup.

This is an experimental client for a Sail server that offers terminal access. Check that `omagma sail --help` lists `pair`. An older installation can have the same application version and lack this feature.

## Add an account

Ask your operator for your mailbox address and HTTPS webmail origin. Add an entry to the `accounts` array in your existing [configuration](SETUP.md). Keep your existing entries. This example shows a complete account list for one fictional mailbox.

```json
{
  "accounts": [
    {
      "provider": "sail",
      "address": "alex@example.test",
      "sailOrigin": "https://mail.example.test"
    }
  ]
}
```

Use the lowercase address and origin supplied by the operator. Omit a trailing slash, path and Chrome profile. A local test server may use `http://localhost:PORT`. Gmail accounts still use their existing profiles. The three-account limit applies across providers. Only Gmail appears in the desktop bar.

1. Run `omagma sail pair --account alex@example.test` on the computer to connect. Copy the 64 hexadecimal characters in `publicKey`. Running this again displays the same key.
2. In your own Sail mailbox, open **Account → Devices → Add Omagma**. Name the computer, paste the public key and choose **Review access**. Compare the entire key on that page with the one in your terminal. Confirm with the mailbox passkey. This grants access to mail and contacts. It also lets the computer mark and move mail.
3. To allow sending, choose **Enable sending** on that computer's entry. At the separate approval site, compare the address, device ID and public key. Confirm with your approval passkey. Skip this step if you only want mailbox access.
4. Run `omagma sail status --account alex@example.test`. A successful response means this terminal is paired. `canSend` tells you whether it may send. `selfTrial` means the recipient has to be the same address.
5. Start `omagma tui --account alex@example.test`. You can use `--config FILE` for a separate configuration on each command.

Omagma stores a separate private key for each server and address. The default is the system credential store. If you explicitly select the file store, the owner-only file is **unencrypted**. The Omagma vault does not yet support Sail. A paired computer keeps access across restarts without refreshing a browser session. Keep the computer locked when unattended.

**If you lose a device**, revoke it in Sail's Devices screen from a different computer. Access stops on subsequent requests. Previously authorized messages can still complete delivery. Revocation does not erase local drafts, copies or saved passkeys. To remove send permission while keeping mailbox access, revoke the pairing and pair again without enabling sending. Only approve a key you obtained from your own computer.

## Read and send

| In the terminal | Action |
| --- | --- |
| `g i`, `g r`, `g j` | Open Inbox, Review or Junk. Review is an incoming folder for mail that needs a decision. |
| `g f`, `g d`, `g b` | Open Starred, local drafts or drafts saved on Sail. |
| `g o`, `g s` | Open Outbox or Sent. |
| `j` or `k`, then Enter | Preview without changing unread status, then open and mark read. |
| `s`, `u`, `m` | Star, change the read flag or move a received message. |
| `c` or `r` | Compose or reply. Use Tab to move between To, Cc, Bcc and the other fields. |
| Ctrl+G, then `i` | In a reply, move to the top of the body and type above the quote. |
| Ctrl+S, then `y` | Review the saved message, then confirm sending in Omagma. |

To practice in a local trial, press `g r` to open Review. Select the welcome message and press `r`. Use Ctrl+G then `i` to write. Check the recipient and text with Ctrl+S. Press `y` to approve, then `g s` to check Sent. Reopening the terminal leaves the pairing in place until the trial ends.

Sail supplies the reply address, including a usable Reply-To. An ambiguous address needs your choice. Sail adds the conversation headers from the original message. Each message still appears as a separate row.

**Sending to several people.** Separate addresses with commas. Sail accepts up to **32 recipients in total** across To, Cc and Bcc. You can leave To empty if you use Cc or Bcc. Use each address once, even if the spelling differs only in capitalization. A self-trial allows just your own address in any one field. Outside the trial, the current server accepts only destinations outside its own domain. Use ordinary ASCII mailboxes such as `ada@other.example.test`. Display names stay in the local draft.

Everyone sees the To and Cc addresses. Sail leaves Bcc addresses out of the delivered message. Your outgoing copy shows all three lists. Check every field in the review before approving. One confirmation covers everyone. A server that only supports a single To cannot approve the additional recipients, so Omagma stops before sending.

The body may contain up to **32,768 UTF-8 bytes** of plain text or Markdown. The subject limit is **200 UTF-8 bytes**. Accents and emoji may each use several bytes. Sail renders the outgoing Markdown, so the preview is a guide to formatting. Sail in Omagma has no file attachments, embedded files, delayed send or undo window. Gmail search, offline mailbox sync, Calendar, Drive and address book editing are outside this client.

## Understand a receipt

**Accepted** means Sail recorded your permission to send. An accepted draft moves out of the active local drafts list. Check Outbox for pending delivery. A message reaches Sent once every destination has accepted it. This does not tell you whether anyone read the message.

**Mixed results** means the destinations had different outcomes and no automatic deliveries remain pending. The message stays in Outbox. Open it to see the result and attempt count beside each address. For example, one server may have accepted the message and another refused it. It is also possible that one address was refused and another is on hold, with no confirmed delivery. Check held addresses with the operator before retrying. Sending the group again could give people duplicate copies.

**Unknown** means the connection or local save may have failed after submission. Keep the draft and the same operation ID. Use `:receipt`, check the server's Outbox and Sent, and inspect `omagma operation read --account alex@example.test --operation-id ID`. Do not copy the message to a new draft and send it again just because the reply was lost.

The [agent CLI](AGENT-CLI.md) uses the same keys. For a saved draft, call `draft.measure` with the draft ID and a fresh operation ID. Review the saved source. Pass the returned `contentDigest` as `expectedContentDigest` to `draft.send` with those same IDs. For Sail, the send digest includes the account, saved draft ID and original message ID for replies. Use the digest from `draft.measure` or a dry run of `draft.send`. The editing digest from `draft.read` serves a different purpose. A changed draft needs a new review. To resolve an uncertain send, repeat **only that same request** after checking the receipt. The server recognizes a previous acceptance. A retry can complete a pending send, so use it only if you still intend to send. A fresh operation ID represents a different send.

A program with access to the authorized key can issue a send directly. The server verifies the device signature and the exact message. It cannot prove a human saw the preview. Limit send permission to computers and programs you trust.

## Local verification

With a Safe build, run `python3 tests/terminal_sail.py --binary /path/to/omagma` under the [shared host lock](VERIFICATION.md#cooperative-host-measurement-lock). The test runs a fictional loopback mailbox, checks signatures with OpenSSL, and drives the real CLI and terminal. It uses disposable settings and never connects to a real account.

On Linux with Bubblewrap, run `python3 tests/terminal_sail_https.py --binary /path/to/omagma` under the same lock to test HTTPS. The test creates a short-lived certificate for a fictional hostname. Its test authority and host mappings exist only inside an isolated environment. The client must connect to the matching server and refuse an incorrect hostname or missing trust anchor.
