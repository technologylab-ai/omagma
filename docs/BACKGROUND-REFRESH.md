# Refresh the bar while it’s closed

The [Omarchy bar](UI.md) normally checks for new mail when you open it or switch to an account whose last check is at least a minute old. Use `Ctrl+R` to check now.

## Check every five minutes

1. Open your [account configuration](SETUP.md), normally `~/.config/omagma/config.json`.
2. Set the top-level field `"refreshIntervalSeconds": 300`. Keep the rest of the file unchanged.
3. Restart the bar backend. On Omarchy, `omarchy restart shell` restarts the entire bar.

Use a whole number from `60` to `86400` seconds. Set it back to `0` and restart to stop scheduled checks.

## Verify the schedule

Open the dropdown after the next interval and check **Last checked**. The bar checks connected accounts one at a time and skips disabled accounts. If a check fails, the previous result stays visible while the bar waits to retry.

## Keep terminal mail current

The bar keeps only recent snippets in memory. Use the separate [Linux cache timer](TERMINAL-BACKGROUND.md) to fetch message bodies while the terminal is closed.
