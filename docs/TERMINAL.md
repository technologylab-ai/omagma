# Mail in the terminal

Run `omagma tui` after [Gmail setup](SETUP.md), or try `omagma tui --fixtures` with fictional mail.

For a [Sail mailbox](SAIL.md), pair your computer once. You can then stay in the terminal for reading, reviewing and sending. The examples below show Gmail. Sail has its own [folders, shortcuts and limits](SAIL.md#read-and-send).
Press `?` for [shortcuts](FEATURES.md) or `Ctrl+P` to find an action by name.

![The action menu lists the shortcuts for Follow up, Compose, Reply and Forward](images/omagma-guide-actions.png)

## Read and navigate

Choose an account with `1`, `2` or `3`. Press `j` or `k` to move and `Enter` to open a conversation.
Gmail leaves read status unchanged. In Sail, moving through the list previews an item without marking it read. Pressing Enter opens it and marks it read.

![The selected message in the inbox, with a dot beside each unread subject](images/omagma-guide-inbox.png)

| To do this | Press |
| --- | --- |
| Move between panes | `Tab` or `h` / `l` |
| Expand the reader or change its position | `z` or `v` |
| Next or previous unread message | `n` / `N` |
| Next or previous message in the reader | `J` / `K` |
| Move within a conversation | `{` / `}` |
| Open this message in Gmail | `o` |
| Inbox, Sent or Drafts | `g i`, `g s` or `g d` |
| Refresh | `Ctrl+R` |
| Go back | `q` |

### Received message views

Press `p` to switch between plain and formatted text. The reader blocks scripts and remote images.
Press `Q` to fold quotes or `S` to fold signatures.

### Copying received mail

Drag across the text and press `y`. With the keyboard, press `V`, move to the first character, press `Space`, extend the selection and press `y`.

Use `:copy-message` for the entire message with headers. Your terminal needs OSC 52 clipboard support.

## Search

Press `/` to search downloaded mail. Press `\` to search Gmail, or `Ctrl+G` to switch while typing.

![Local search for messages with Workshop in the subject](images/omagma-guide-search.png)

Try `from:alex@example.test is:unread`. Use `:save-search NAME` to keep a query and `:saved-searches` to run it again.

To find words inside the open message, type `:find TEXT`. Step through matches with `n` and `N`, then press `Esc`.

## Compose, reply and forward

Press `c` to write, `r` to reply, `R` to reply all or `f` to forward.
Use `Tab` to move between fields, `i` to type and `Esc` to return to the controls.
Press `Ctrl+S` to review and `y` to confirm.

![A draft on the left with its Markdown preview on the right](images/omagma-guide-compose.png)

### Choose recipients and sender

Type a name in **To**, choose a suggestion with `Ctrl+N` or `Ctrl+P`, then press `Enter`.
Use `a` to browse Contacts or `f` in the composer to change **From**.

### Include the original

Choose **Keep formatting** to leave the original intact or **Text quote** to edit it.
When forwarding, you can also attach the original as an `.eml` file.

In a formatted reply, `Q` includes or omits the original. Folding it with `z` only changes the preview.

### Preview a draft

Press `Ctrl+T` to switch between Markdown and plain text.
Press `p` to cycle through previews in the terminal. Press `P` to open a private local HTML file for this draft in Chrome. It blocks remote content and scripts. This preview works without a mailbox server.

![The composer’s Preview in browser, Continue in Gmail and Discard controls](images/omagma-guide-tools.png)

### Send or cancel

**Sail sends immediately when you confirm.** Use `Ctrl+S` to review and `y` to approve. There is no countdown or undo window for a Sail message.

With Gmail, you have ten seconds by default after you confirm. Press `Ctrl+Z` to cancel or `Ctrl+S` to send now.

![Back and Send buttons in the send review](images/omagma-guide-review.png)

After Gmail accepts a reply, Omagma marks the original message as read if the account allows it.

## Drafts

Press `Esc` then `q` to leave the composer. Edits save locally. An untouched new message leaves no draft.
Press `g d` in Mail to reopen a draft.

### Discard a draft

Press `Ctrl+X`, wait a second, then press `Ctrl+X` again. Any copy in Gmail stays there.
Press `Ctrl+Z` in Mail to undo.

![The discard dialog for Workshop agenda with Cancel selected](images/omagma-guide-discard.png)

### Restore a draft later

Use `:restore-draft` to recover the last discarded draft for this account.
It’s available for up to seven days or until you discard another draft.

### Continue a draft in Gmail

Press `g` to review the upload. Confirm to continue editing in Gmail.

**Take back** resumes local editing and leaves a Gmail copy. Before sending, check Gmail Drafts and Sent, then press `g` in **Review send** to acknowledge the copy.

## Attachments and links

Press `A` in the composer. Tab to the file list, mark files with `Space` and press `Ctrl+S` to attach.
Paste an image with `Ctrl+V` to insert it in a Markdown body or attach it elsewhere.

![The attachment row with the Add button](images/omagma-guide-attach.png)

In received mail, `B` opens the files and `L` opens the links.

### File dialogs

Use `Ctrl+F` to complete a path and `Tab` to move between controls.
Choose a new filename when saving. Omagma won’t overwrite an existing file.

### Google Drive delivery

Choose **Drive** beside a file or **Auto** to share only what won’t fit. [Connect Drive](SETUP.md#optional-google-drive-delivery) if prompted.

After the countdown, **To** and **Cc** recipients get viewer access. Drive sharing blocks **Bcc**. Files and permissions can remain in Drive even if sending stops.

## Labels, bulk actions and contacts

Press `m` to change labels. Toggle a label with `Space`, then press `Ctrl+S` to apply.

![Label controls for adding, removing, cancelling and applying changes](images/omagma-guide-labels.png)

### Organize messages

Select several messages with `Space`. Press `x` to archive, `s` to star, `u` to change read status or `D` to review a move to Trash.
Use `:scope thread` for a whole conversation and `:scope message` to switch back.

### Follow up later

Press `b` on a message, choose a date, then press `Ctrl+S`.
Open **Follow-ups** and press `d` to mark it done. Reminders stay on this computer.

![Follow up offers Today, Tomorrow or a date](images/omagma-guide-follow.png)

### Manage contacts

Press `a` in Mail to open Contacts. Search with `/`, create with `n` or edit with `e`. Press `Ctrl+S` to save.
Use `:add-contact` on a message to start with the sender’s address.

## Invitation replies

Press `I` to review an invitation. Check the date and whether the reply covers one meeting or the series.
These keys can send your answer immediately. Press `a` to accept, `t` for tentative or `d` to decline.

![Respond on the invitation inside Mail](images/omagma-mail-invitation.png)

### Add an invitation to Calendar

Accept and Tentative also save supported meetings to your primary calendar.
If Calendar needs attention, press `A` to review it or `s` to send just the RSVP. Decline sends only the reply.

### Calendar

Press `C` to [create events, copy meeting details and join calls](CALENDAR-EVENTS.md).

## Keys

Press `?` then `/` to search Help. [See the shortcut list](FEATURES.md).

## Bounds and recovery

### Did the message go through?

If the outcome is unknown, start with `:receipt`. For Sail, check Outbox and Sent and follow [the receipt guide](SAIL.md#understand-a-receipt). Creating a second draft can send two copies.

For Gmail, check the Sent folder before trying again.
For a paused countdown, use `:resume-send` or `:cancel-send`.

### Draft changed elsewhere

Use `:resolve-draft` to choose which version to keep.

### Message too large

The [35 MiB limit](https://github.com/technologylab-ai/omagma/blob/main/docs/TERMINAL-IMPLEMENTATION.md#size-and-count-limits) includes email encoding. Remove a file, switch it to Drive or omit the original.

### Reconnect an expired sign-in

Press `Ctrl+O`, then `Enter` on **Reconnect**. Confirm the account in Chrome.
See [Google permissions](SETUP.md#full-tuicli-permissions) or [Calendar access](CALENDAR-PERMISSIONS.md).

### Software updates

Use `:version` to see your version and `:updates` to check for a release. [Update Omagma](UPDATES.md).
