# Calendar service

The CLI and TUI use the same [Calendar service](../src/terminal/calendar_service.zig). For keyboard controls and meeting setup, see [Calendar events](CALENDAR-EVENTS.md).

## Select a calendar

Start with `calendar.list` for the chosen account. Use the returned calendar ID and check `canRead`, `canWrite` and `canFreeBusy` separately. A calendar that only exposes busy times cannot receive an import.

Before treating a gap as free, check `snapshot.complete`, `snapshot.stale` and `refreshError` in the `calendar.agenda` result. A failed refresh can return the last complete snapshot for that exact account, calendar and date range.

## Review and save

| Task | Review | Apply | Check an uncertain result |
| --- | --- | --- | --- |
| Import an invitation | `calendar.review` | `calendar.apply` | `calendar.reconcile` |
| Create or edit an event | `calendar.event-review` | `calendar.event-apply` | `calendar.event-reconcile` |

Review the target, times and guest notifications before confirming. Pass the original account, calendar ID, operation ID and review hash. The service checks the event version again and saves an `unknown` receipt before sending the write to Google.

If a response is lost, use the matching read-only check. An `unknown` result can mean Google already saved the change. [Recovery rules](https://github.com/technologylab-ai/omagma/blob/main/docs/CALENDAR-SERVICE.md#durable-account-storage) cover interrupted saves and cancellations.

## Replies to recurring invitations

Match a moved occurrence by its **original** start time. A reply to one occurrence must never change the whole series. For a series reply, verify the recurring event and its rules separately.

Both paths require a fresh read that confirms the organizer, event version and attendee. Only the selected attendee's answer and private receipt fields change.
