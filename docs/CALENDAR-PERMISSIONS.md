# Connect Google Calendar

Choose Calendar access per account after [setting up Gmail](SETUP.md).
Reading invitations in mail needs only Gmail access. Sending an RSVP email
needs `calendar-rsvp`. Saving the event also needs Calendar write access.

## Choose the access needed

Every option below uses the calendar list scope for your subscriptions.

```text
https://www.googleapis.com/auth/calendar.calendarlist.readonly
```

Add the scope for each action you need.

| Action | Omagma capability | Google scope |
| --- | --- | --- |
| See events on subscribed calendars, including holidays | `calendar-read` | `https://www.googleapis.com/auth/calendar.events.readonly` |
| Create, import or change events on calendars you own | `calendar-write-owned` | `https://www.googleapis.com/auth/calendar.events.owned` |
| Also change events on shared calendars where you can edit | `calendar-write-shared` | `https://www.googleapis.com/auth/calendar.events` |
| Check availability without requesting event details | `calendar-freebusy` | `https://www.googleapis.com/auth/calendar.events.freebusy` |

Combine `calendar-write-owned` and `calendar-read` to edit your own events
and see shared calendars. Shared write already covers both event scopes.
[Free/busy access](https://developers.google.com/workspace/calendar/api/v3/reference/freebusy/query)
is separate.

**Write access includes deletion.** Google offers no add-only scope for
an existing calendar. [Sharing rules](https://developers.google.com/workspace/calendar/api/concepts/sharing)
still apply. An `owner` role can mean management access without data ownership.

## Enable Calendar API in your existing Google project

1. In [Google Cloud Console](https://console.cloud.google.com/), select your
   terminal client’s project. Open **APIs & services → Library → Google Calendar API**
   and choose **Enable**.
2. In **Google Auth Platform → Data access → Add or remove scopes**, add the
   calendar list URL and your selected [event scopes](https://developers.google.com/workspace/calendar/api/auth).
   Save without removing existing scopes.
3. Reuse your terminal **Desktop app** client. If you only have a bar client,
   [create a separate terminal client](SETUP.md#existing-working-bar-installation).
   Preserve the bar’s `oauthClientFile`.

## Reauthorize the complete terminal capability set

Check the account’s current permissions first. Adding scopes in Console alone
leaves the existing grant unchanged.

```sh
omagma terminal-auth status --account personal@example.com
```

Use the command offered by the TUI’s Calendar permission screen, or adapt an
example below. **Include every capability you want to keep.** Supply the
same custom `--config` and `--grant-file` throughout if you use them.

For read-only mail and Calendar access, add
`https://www.googleapis.com/auth/gmail.readonly` and the two read-only
Calendar scope URLs to **Data access**. Use your terminal client below.

```sh
omagma terminal-auth authorize --account personal@example.com \
  --client-file /absolute/private/path/terminal-registration.json \
  --capabilities mail-read,calendar-read
```

For full mail, contacts, RSVP email, a shared agenda and changes to your own
calendars, use this set.

```sh
omagma terminal-auth authorize --account personal@example.com \
  --client-file /absolute/private/path/terminal-registration.json \
  --capabilities mail-read,mail-send,mail-modify,contacts-read,contacts-write,calendar-rsvp,calendar-read,calendar-write-owned
```

Approve one account at a time in its configured Chrome profile. Wait for CLI
confirmation. Declining leaves the old local grant in place, though Google can
still revoke it.

## Check the account and calendar

Repeat the status check and list your calendars with
`omagma calendar list --account personal@example.com`.

For event access, restart the TUI and press **C**, then **g**. Check the
account, calendar and access level before [editing an event](CALENDAR-EVENTS.md).
No test event or invitation is needed.

For a Workspace policy block, ask your administrator about the terminal
client ID and the selected scopes. Keep the existing mail setup.

[Save an invitation from Mail](CALENDAR-EVENTS.md#add-an-appointment-from-mail)
without replying. [Accept and Tentative](TERMINAL.md#invitation-replies)
normally email the organizer and save the event unless you choose email only.

## Optional automatic Meet notes

[Creating a Meet link](https://developers.google.com/workspace/calendar/api/v3/reference/events/insert)
uses event write access on a supported calendar. For automatic AI notes and
transcription, also enable **Google Meet REST API**, add the scope below and
reauthorize with `meet-settings` alongside your current capabilities.

```text
https://www.googleapis.com/auth/meetings.space.settings
```

[Workspace plan, administrator policy](https://support.google.com/meet/answer/12849897)
and participant consent still apply.

## Protect Calendar data

Calendar snapshots, invitations and operation records share the
[private terminal store](PRIVACY.md#terminal-client). It uses plaintext by
default. [Vault migration](ENCRYPTION.md) leaves original copies intact.
