# Read cached mail

Omagma opens downloaded mail immediately and checks Gmail in the background. If the check fails, you can still read saved messages and work on drafts.

![Inbox showing the progress of a background refresh](images/omagma-fetch.png)

## Check the last refresh

Check **Synced** at the top of the screen. `metadata 1/32` means Omagma has fetched details for one message in this batch. The next stage downloads missing bodies.

```sh
omagma cache stats --account personal@example.com
omagma mail refresh --account personal@example.com
```

## Find older mail

Press `/` to [search](TERMINAL.md#search) downloaded text and message details offline. Press `\` to search Gmail, including mail outside the cache. In the [CLI](AGENT-CLI.md) choose `--cached` or `--server`.

## Change how much to keep

Each account starts with a limit of **2,000 messages and 256 MiB**. Older mail drops out first as space runs low. The terminal, CLI and [Linux timer](TERMINAL-BACKGROUND.md) share these limits.

```sh
omagma tui --metadata-limit 1000 --disk-limit-bytes 134217728 --prefetch-bodies 16
```

This example keeps up to 1,000 messages in 128 MiB and preloads up to 16 bodies. `--prefetch-bodies` accepts 0 to 64. At zero, opening an uncached message in the Inbox can still fetch its body.

## Clear one account’s cached mail

This clears downloaded mail and sync history for the selected account. Gmail, local drafts, contacts, receipts and files you saved separately stay intact. The next refresh downloads recent mail again.

```sh
omagma cache clear --account personal@example.com
```

If you use a custom cache, include the same `--cache-dir`. The default cache lives in `$XDG_CACHE_HOME/omagma/terminal` or `~/.cache/omagma/terminal`. [Vault migration](ENCRYPTION.md) encrypts the new store and leaves these original files in plaintext.
