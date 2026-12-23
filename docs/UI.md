# Check Gmail from the Omarchy bar

Click the magma icon and choose an account. Each unread count covers that account’s whole Inbox. The list shows up to 30 recent messages.

![Omarchy bar with three accounts and a message preview](images/omagma.png)

## Read a message

Click a row or press `↑` or `↓` to preview the snippet. The bar leaves read status unchanged.
Double-click or press `Enter` to open the conversation in that account’s Chrome profile.

## Switch accounts or open Mail

| Action | Key or button |
| --- | --- |
| Choose an account | `Ctrl+1`, `Ctrl+2` or `Ctrl+3` |
| Refresh that account | `Ctrl+R` |
| Open Gmail in Chrome | **Open inbox** |
| Continue in [terminal Mail](TERMINAL.md) | **Open TUI** |
| Close the dropdown | `Esc` |

## Check how fresh the list is

| Status | What to do |
| --- | --- |
| Never checked | Press `Ctrl+R`. |
| Loading… | Wait for the check to finish. |
| Current | The last check succeeded within the past minute. |
| Cached | Check the timestamp. Errors appear separately. |
| Partial page | Some rows or details could not load. Press `Ctrl+R`. |
| Disconnected | [Reconnect the account](SETUP.md#read-only-google-oauth-registration). |
| Unavailable | Check whether the account is enabled or use **Open inbox**. |

## Keep checking while closed

Turn on [background refresh](BACKGROUND-REFRESH.md). The bar keeps its last successful results in memory until its backend exits. [Terminal Mail](TUI-CACHE.md) has a separate disk cache.
