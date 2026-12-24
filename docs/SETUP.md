# Connect Gmail

For a [Sail mailbox](SAIL.md), use a device key and the Sail webmail origin. The Google setup below applies only to Gmail entries.

[Install on Linux](INSTALL.md) or [macOS](MACOS.md), then start with one
account. An [agent can guide you](AGENT-SETUP.md) through Google Console.
You approve access in Chrome, then return to the terminal. There is no
browser mailbox to set up. If you used the old demo, keep any connection
files private and [review its saved data](PRIVACY.md#if-you-used-the-old-browser-demo).

| What you want | Google Desktop app registration |
| --- | --- |
| Read mail in the bar or terminal | One read-only client |
| Send, manage mail and use contacts | One terminal client shared by the TUI and CLI |
| Bar and full terminal access | Two client IDs in the same project. Keep the existing read-only client and grant. |

## Configuration

Open `chrome://version` in the Chrome profile for this account. Copy the last
folder in **Profile Path**, such as `Profile 1`. Chrome’s display name can differ.

Omagma rejects `Default`. If that’s your only profile, add a named Chrome
profile for this account, sign in there and check its new **Profile Path**.

Edit your existing config in place. For a first install, create the private
file below, outside Git and the release directory.

```sh
omagma_dir="${XDG_CONFIG_HOME:-$HOME/.config}/omagma"
mkdir -p "$omagma_dir"
chmod 700 "$omagma_dir"
touch "$omagma_dir/config.json"
chmod 600 "$omagma_dir/config.json"
```

Save the example in `$omagma_dir/config.json` with your address and profile.

- For read-only `omagma auth`, set `oauthClientFile` to the absolute path of
  the read-only JSON once downloaded, even if you only use the terminal.
- For a fresh `terminal-auth` setup without a bar client, leave it empty.
  If a read-only client already exists, keep its path.

```json
{
  "oauthClientFile": "",
  "refreshIntervalSeconds": 0,
  "accounts": [
    {
      "address": "personal@example.com",
      "profile": "Profile 1",
      "enabled": true,
      "required": true
    }
  ]
}
```

Use one to three distinct addresses and profiles. The bar starts on the first
enabled account marked `required`. Disabled accounts appear unavailable.

### Credential storage

- With the default store, unlock Secret Service on Linux or your user Keychain on Mac.
- For [Agent-enabled setup](MACOS.md#choose-interactive-or-agent-enabled-setup),
  configure private **unencrypted token files** before first consent.
- To switch stores later, [migrate credentials](MACOS.md#switch-credential-stores)
  from a session with access to the source. Migration keeps the original copies.

## Register Omagma with Google

1. Open [Google Cloud Console](https://console.cloud.google.com/) and select
   or create a project. Under **APIs & services → Library**, enable **Gmail API**.
   Add **People API** if you use contacts.
2. In **Google Auth Platform**, [configure consent](https://developers.google.com/workspace/guides/configure-oauth-consent).
   Keep existing branding and audience. Choose **External** for personal
   accounts or multiple organizations. **Internal** covers only your organization.
3. For External **Testing**, add every account under **Audience → Test users**.
   These [sign-ins expire after seven days](DISTRIBUTION.md).
4. Under **Data access → Add or remove scopes → Manually add scopes**, paste
   the URLs for your choice. Keep any existing scopes.

   **Read-only** for the bar or terminal, including [mail and attachments](PRIVACY.md#bar-access)

   ```text
   https://www.googleapis.com/auth/gmail.readonly
   ```

   **Full terminal access** for mail and contacts

   ```text
   https://www.googleapis.com/auth/gmail.modify
   https://www.googleapis.com/auth/contacts
   ```

   For [fewer permissions](#smaller-permission-sets), [Calendar](CALENDAR-PERMISSIONS.md)
   or [Drive](#optional-google-drive-delivery), adjust the list here.
   Choose **Add to table → Update**, then **Save** if shown.
5. Under **Clients → Create client**, choose [Desktop app](https://developers.google.com/workspace/guides/create-credentials#desktop-app).
   Name the client, choose **Create → Download JSON** and save it outside Git
   in a private folder. Use `chmod 600` on the downloaded file.

### Connect each enabled account

Replace the example address and paths. Use `omagma` on `PATH` or
`zig-out/bin/omagma` from the extracted bundle. For a custom config, pass
`--config /absolute/private/config.json` consistently.

Choose [read-only](#read-only-google-oauth-registration) or [full terminal access](#full-tuicli-permissions).
Run its command, then approve access in the matching Chrome profile within
**three minutes**. Wait for confirmation before repeating with another account.

## Read-only Google OAuth registration

Set `oauthClientFile` in your [config](#configuration) to the absolute path
of the read-only JSON. To connect or reconnect, run the following command.

```sh
omagma auth --account personal@example.com
```

In the [bar](INSTALL.md#add-the-bar-entry), set `fixtures` to `false`, select
**Refresh** and check **Open inbox** and a message link in Chrome.
For terminal reading, run `omagma tui`.

## Full TUI/CLI permissions

After [Google registration](#register-omagma-with-google), use the terminal
client for mail, labels, invitation replies and contacts.

### Fresh terminal-only installation

Use the Desktop app client you just created. Pass its JSON with
`--client-file` below. Leave `oauthClientFile` empty in your [config](#configuration).

### Existing working bar installation

Keep the bar’s `gmail.readonly` scope, JSON and `oauthClientFile`.
Use a second Desktop app client in the same project. A copy of the
original JSON still has the same client ID and fails with
`SeparateTerminalClientRequired`.

### Authorize and check the account

Use the [consent steps](#connect-each-enabled-account) and approve both Gmail
and contacts. For existing accounts, include **every permission you want to
keep**, including any Calendar or Drive access.

```sh
omagma terminal-auth authorize --account personal@example.com \
  --client-file /absolute/private/path/terminal-registration.json \
  --capabilities mail-read,mail-send,mail-modify,contacts-read,contacts-write,calendar-rsvp
```

Verify the grant and live reads privately. Empty result pages are valid.
Check that `mail open` opens Gmail in the right Chrome profile.
Restart an open TUI after changing permissions.

```sh
omagma terminal-auth status --account personal@example.com
omagma mail list --account personal@example.com --limit 1
omagma contacts list --account personal@example.com --limit 1
omagma mail open --account personal@example.com
omagma tui --account personal@example.com
```

For Agent-enabled setup, [run the CLI checks from the agent](AGENT-CLI.md#verify-agent-access).
No test send or contact change is needed. The default grant registry is
`${XDG_CONFIG_HOME:-$HOME/.config}/omagma/terminal-grants.json`. Use a custom
`--grant-file` consistently if you chose one.

### Smaller permission sets

Start with `mail-read`. Add only the capabilities you need to
`--capabilities` and prefix each scope below with
`https://www.googleapis.com/auth/` in **Data access**.

| Local capability | Google scope |
| --- | --- |
| `mail-read` | `gmail.readonly` |
| `mail-send` or `calendar-rsvp` | Add `gmail.send`. RSVP alone allows invitation replies only. |
| `mail-drafts` for Gmail draft handoff | Add `gmail.compose` in place of `gmail.send` |
| `mail-modify` | `gmail.modify` covers the Gmail scopes above |
| `contacts-read` | Add `contacts.readonly` |
| `contacts-write` | Use `contacts` in place of `contacts.readonly` |

Keep `mail-send` for ordinary sending and `contacts-read` for browsing contacts
even with broader Google scopes. See [Gmail scopes](https://developers.google.com/workspace/gmail/api/auth/scopes)
and [People scopes](https://developers.google.com/identity/protocols/oauth2/scopes#people).

### Optional Google Drive delivery

Enable **Google Drive API**, add `https://www.googleapis.com/auth/drive.file`
and use **Connect Drive** in the TUI for the command that adds `drive-upload`.
[Drive delivery](TERMINAL.md#google-drive-delivery) uses [per-file access](https://developers.google.com/workspace/drive/api/guides/api-specific-auth).
Workspace policy can block sharing.

Planning and saving drafts leave Drive untouched. After an upload, files and
sharing permissions can survive cancellation or a failed send. Review them
in the sender’s Drive.

### Background cache with a terminal-only installation

The [optional Linux timer](TERMINAL-BACKGROUND.md) requires
[read-only authorization](#read-only-google-oauth-registration) for each account
even without a widget. A terminal grant alone cannot run it.

## Reconnect or change permissions

### Reconnect an expired sign-in from the TUI

1. Press **Ctrl+O** on the expired account or run `:reconnect`. Check the
   account, reason and permissions, then press **Enter** on **Reconnect**.
2. Approve access in the matching Chrome profile. **Esc** cancels while
   waiting. Once Google answers, let storage finish. Mail and Calendar
   refresh in place on success.
3. If the result is unknown, check `omagma terminal-auth status --account personal@example.com`
   and try a read before repeating consent.

Reconnect keeps the original terminal client, capabilities and credential
store. For bar-only access, repeat [`omagma auth`](#read-only-google-oauth-registration).

### Change permissions

Repeat [terminal authorization](#authorize-and-check-the-account) with the
complete desired list. A new list replaces the old one. Editing Console
scopes alone leaves the current grant unchanged.

If consent fails, check enabled APIs and test users in the selected project.
For a Workspace policy block, ask your administrator about the client ID and
requested scopes.

## Optional settings

- Use absolute paths in JSON. Expand `~` and `$HOME` yourself.
- `chrome` overrides the executable. `chromeUserData` sets the profile parent
  directory for opening links. Google consent passes only the profile folder
  name to Chrome. Check the profile and account before approving.
- Set `refreshIntervalSeconds` to `0` for no [background bar refresh](BACKGROUND-REFRESH.md)
  or an integer from `60` to `86400` seconds. Use `300` for five minutes.
- Each account can include `"senderName": "Alex Example"` and
  `"signature": "Alex\nExample team"`. Only signatures accept tabs and line breaks.

## Optional Google Cloud CLI

Project administrators can [enable APIs](https://docs.cloud.google.com/sdk/gcloud/reference/services/enable)
with `gcloud`. Still configure Google Auth Platform and approve each account.

```sh
gcloud auth login admin@example.com --no-activate
gcloud services enable gmail.googleapis.com people.googleapis.com \
  --project=YOUR_PROJECT_ID --account=admin@example.com
```
