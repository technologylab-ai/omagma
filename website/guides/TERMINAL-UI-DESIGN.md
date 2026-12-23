# Terminal UI design

For keyboard shortcuts, see [using the terminal](TERMINAL.md). Reproduce display bugs with `omagma tui --fixtures` at the same window size.

## Reproduce the layout

The TUI can keep navigation visible at 120 columns. A side-by-side reader needs 80 available columns. A stacked reader needs 48 columns and 16 content rows. Smaller windows show the focused pane. Below 30 columns or 10 rows, Omagma asks for a resize.

Check the current screen after resizing, including long names, emoji and wrapped lines. [HTML layout](../src/terminal/html_view.zig) recalculates line breaks when the pane width changes.

## Check which message owns the view

During a refresh, cached rows remain usable. [Loading previews](../src/terminal/loading.zig) become clickable only when the replacement list is ready. Ignore old results after a change of account, query or selection.

A reply captures the account and message ID when requested. Moving the cursor while it loads must leave the reply target unchanged.

## External editor

Omagma tries `$EDITOR`, then `$VISUAL`, then an available `nvim`, `vi` or `nano`. The editor takes over the terminal. Configure a wait option for GUI editors.

- **Received message** — Press `e` to open a disposable text copy. Save a separate file to keep edits.
- **Draft** — Valid edits return to the composer even after a nonzero editor exit. Sending still needs confirmation.

[Test editor return](TERMINAL-VERIFICATION.md) in an isolated terminal. Check the saved text, foreground process, terminal settings and absence of automatic sends.
