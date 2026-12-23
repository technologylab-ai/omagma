# Public screenshots

The Calendar screenshots below show the released **Omagma v0.2.22 native TUI**
with fictional accounts and fixtures. They contain real application output,
including its theme colours, controls and video-camera glyph.

| Image | View |
| --- | --- |
| [Combined Calendar Week](omagma-calendar-week.png) | Selected calendars across three accounts, with source colours and overlapping events. |
| [New meeting review](omagma-calendar-review.png) | Two guests selected from Contacts and Google Meet generation requested, before confirmation. |
| [Meeting reminder](omagma-meeting-reminder.png) | Automatic countdown with Join, shown over Mail. |
| [Invitation in Mail](omagma-mail-invitation.png) | A native invitation card in the reader, with the Mail sidebar in view. |

Google creates a Meet URL after the event is saved. The review image does not
claim an invitation has already been sent or a link has already been generated.
The screenshots send no mail, write no Calendar events and open no live accounts.

The `omagma-guide-*.png` close-ups show the same release with fixture mail
and events. Each crop renders the relevant cells from a terminal session
recorded with [the PTY test helper](../../tests/terminal_file_dialog.py) at
double resolution. The `-narrow` variants use 44 columns for discard and 48
for event selection. Keep only the reviewed PNGs in this directory.

See the [reproduction recipe](../../scripts/public-captures/README.md) and the
[production truth and privacy rules](../../video/PRODUCTION-NOTES.md). Raw PTY
tapes, fixture state, temporary profiles and receipts remain gitignored.

[Gmail + Calendar social preview](omagma-social-calendar.png) is a 1200 × 630
composition of the approved logo, product copy and genuine combined Week
capture. It is rendered from [the social template](../../website/templates/social.html).
`omagma-social.png` and `omagma-social-preview.png` are compatibility copies.
Historical Mail and bar captures remain available alongside these new views.
