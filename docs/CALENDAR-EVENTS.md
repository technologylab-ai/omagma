# Calendar and meetings

Press `C` in [Mail](TERMINAL.md) to open Calendar and `q` to return. If you need access, [connect Calendar](CALENDAR-PERMISSIONS.md) for that account.

## Find a meeting

Press `1` for Agenda, `2` for Day or `3` for Week. Select an event with `j` or `k` and press `Enter` for details. A `↻` marks a repeating meeting.

![Agenda with tomorrow’s Daily review selected](images/omagma-guide-agenda.png)

| Action | Keys |
| --- | --- |
| Move back or forward | `h` or `l` |
| Return to today | `t` |
| Jump to a date | `Ctrl+G`, then `fri`, `+3d` or `2026-12-24` |
| Search the loaded dates | `/` |
| Retry an incomplete calendar | `Ctrl+R` |

## Join a meeting

Press `o` on an event with a camera icon to join in that account’s Chrome profile. Use `b` to open the event in Google Calendar or `O` to open the calendar itself.

### Join from a reminder

Leave Omagma open for a reminder ten minutes before a timed meeting. Click **Join** or press `M` then `o`. With the card focused, `n` shows the next reminder and `Ctrl+D` dismisses this one for the session.

![Meeting reminder with Join and Dismiss](images/omagma-meeting-reminder.png)

## Copy a meeting ID or passcode

1. Open the event with `Enter`, press `V` and move to the first digit with the arrows.
2. Press `V` again or `Space` to mark it, then move to the last digit.
3. Press `y` to copy.

![Meeting ID selected in event details](images/omagma-guide-copy.png)

If the ID ends the line, `$` selects through the last digit. With a mouse, drag across the text and click **Copy**.

## Show calendars together

Press `g` and use `a` to switch between one account and all accounts. Mark calendars with `Space`, then press `Enter` to apply. To open just one calendar immediately, press `o` instead.

![Calendar picker with two writable calendars and read-only holidays](images/omagma-guide-picker.png)

### See every meeting in a busy hour

In Week, click `+N` or press `Space` on a meeting to see the others. Press `Enter` to select one and `Enter` again to open it. In the `g` picker, `p` gives a calendar priority in crowded rows and `c` changes its colour.

![A week across three accounts with Briefing selected](images/omagma-calendar-week.png)

## Create or move a meeting

Press `n` to create a meeting or `e` to edit one you organize. Use `Tab` to move between fields. Press `Ctrl+S` to review, then `y` to save.

To reuse the selected event’s title, place and times, press `c`.

### Set the time

Enter `tomorrow` and `2pm` for Start, then `+45m` for End. Changing Start keeps the duration until you edit End yourself. For all-day events, enter the **last included date**.

### Invite guests

Paste comma-separated addresses or type a name, then press `↓` and `Enter` to add a suggestion. Use `Ctrl+Space` to browse recent recipients and contacts, then `Ctrl+F` to search beyond the loaded list.

### Add a video link

Choose **Google Meet** to generate a link when you save, or **Paste link** for an existing HTTPS meeting URL. If Meet is still creating the link, refresh the saved event.

### Review and save

Check the calendar, time zone and guests. Adding people emails all guests. Scroll to the end of the review to confirm, or press `Esc` to keep editing.

![New event review before emailing two guests](images/omagma-calendar-review.png)

## Delete events and answer invitations

### RSVP in Calendar

Press `r` on the invitation and choose `a` Accept, `m` Maybe or `x` Decline. Check whether to email the organizer, then press `y` to confirm. The organizer can still see your answer in Google Calendar with email turned off.

### Answer a moved or repeating invitation

Press `r` and compare **Moved from** with the new time. Keep **This event only** for that date or use `Tab` and `Enter` to choose **All events in the series**. Check the email choice before pressing `y`.

### Delete or cancel a meeting

Press `D` and check the calendar, date and series choice. `Esc` cancels. **Omagma cannot undo a deletion.**

| Your role | What happens when you confirm with `y` |
| --- | --- |
| Organizer | Cancels the event. Guests outside Google Calendar may keep their copy if you skip the cancellation email. |
| Guest | Removes your copy without sending a decline. Use `r` to decline instead. |
| Shared calendar editor | Removing the shared copy affects everyone using that calendar. |

## Add an appointment from Mail

Press `A` in Mail, then `Enter` on **Review**. Check the calendar and dates, scroll to the end with `j` and confirm with `y` when offered. This doesn’t send an RSVP. To send a reply, [answer the invitation in Mail](TERMINAL.md#invitation-replies).

A booking without guests creates a personal copy on your primary calendar. Later changes to the booking need a separate check.

### Resolve a missing time zone

Compare the times as written with the proposed zone. Press `z` to accept it or `Z` to type a zone such as `Europe/Vienna`, then review the resulting times before confirming.

## Check an unconfirmed change

| What happened | What to do |
| --- | --- |
| Lost connection | Press `r` in the unconfirmed dialog to check without sending again. |
| RSVP sent but Calendar failed | Use `C` **Check status** on the reply card to check Calendar without another email. |
| Omagma restarted | Reopen the same action on the event. For a new event, choose the same calendar. |
| Still uncertain | Check Google Calendar first. When offered, `Ctrl+R` reviews an identical retry. `Ctrl+D` stops tracking after confirmation, even if the change later takes effect. |

An unconfirmed change blocks overlapping changes, including changes to the whole series. An unconfirmed creation blocks another creation on that calendar.

## Automatic Meet AI notes

For a new Google Meet on your **primary calendar**, check **Auto Meet AI notes + transcript**. Google can start both when you or a co-host joins on the web, subject to consent and Workspace policy. This setting also applies when you reuse the link.

### Enable Meet access

Enable the Meet REST API and grant [`meet-settings`](CALENDAR-PERMISSIONS.md). If `Ctrl+S` shows the access guide, press `Enter` to copy the command, run it in a terminal and press `Ctrl+R` to recheck.

### If the link is still pending

Calendar saves the event first. Press `r` to check for the link, then `y` when offered to turn on notes. If Google refuses or leaves the setting unconfirmed, check it in Meet when you join.

## Permissions and CLI

Choose `calendar-read` to view events, `calendar-write-owned` for your own calendars or `calendar-write-shared` for shared calendars you can edit. Keep your existing permissions when [updating account access](CALENDAR-PERMISSIONS.md).

```sh
omagma calendar list --account personal@example.com
omagma calendar event-review --help
omagma cli --help calendar.event-respond-review
omagma cli --help calendar.meet-event-review
```

See the [agent CLI](AGENT-CLI.md) and [Calendar commands and examples](../src/terminal/cli_api_calendar.json) for review, apply and recovery. If a result is `unknown`, reconcile the saved operation before trying anything else.
