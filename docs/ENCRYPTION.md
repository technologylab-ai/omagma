# Encrypt the terminal store

The optional vault encrypts mail, drafts, attachments, Calendar data, operation
records, preferences, config, grants, OAuth clients and refresh tokens. The
native TUI and CLI share one unlocked service, including over SSH.

**Migration keeps the original plaintext.** The bar continues to use its
separate config and credentials. Exports, saved attachments, external editor
files and old backups can still contain plaintext.

## Inspect and migrate

Close Omagma and stop other writers, including any [background cache timer](TERMINAL-BACKGROUND.md).
Choose a new, permanent vault directory outside the cache. Substitute your
actual paths in both commands. Omit `--source-ui` if you have no UI file.

```sh
omagma vault inventory \
  --source-config /private/omagma/config.json \
  --source-grants /private/omagma/terminal-grants.json \
  --source-cache /private/omagma-cache/terminal \
  --source-ui /private/omagma/ui.json
```

Inventory checks metadata and files without reading client secrets or refresh
tokens. Review unexpected files, missing accounts and unfinished sends or
downloads before proceeding.

```sh
omagma vault migrate --vault-dir /private/omagma-vault \
  --source-config /private/omagma/config.json \
  --source-grants /private/omagma/terminal-grants.json \
  --source-cache /private/omagma-cache/terminal \
  --source-ui /private/omagma/ui.json
```

1. Check the account, mail, draft, queue and credential counts. Migration
   reads only your selected credential store and checks available space.
2. Enter your new password twice at the private terminal prompt. Keep
   passwords and keys out of commands, environment variables, logs and chat.
3. **Save the recovery key separately. It unlocks every account.** Re-enter
   the key when prompted. Keep the originals until you verify the vault and
   your recovery copy.

Only for intentionally absent data, use the matching `--allow-empty-cache`,
`--allow-missing-grants` or `--allow-missing-tokens` option.

### Resume an interrupted migration

Repeat the same migration command and options with `--resume`. Enter the
existing password. If the source changed, keep the incomplete vault for
recovery and migrate into a new directory. Incomplete vaults cannot activate.

## Activate, serve and unlock

Activate only after the copy completes. Activation verifies the encrypted
records and checks available source indexes for changes.

```sh
omagma vault activate --vault-dir /private/omagma-vault
omagma vault start
omagma vault unlock
omagma vault status
printf '%s\n' '{"cmd":"accounts.list"}' | omagma cli --strict
omagma tui
```

If you deliberately moved the source, `--allow-unavailable-source` accepts
that freshness cannot be checked. It cannot override a changed source or a
different active vault.

Check that the reply lists the expected accounts, then restart previous
sessions. Native clients require the unlocked service. For a foreground
service use `omagma vault serve` in place of `start`.

**Review migrated queued sends individually.** They stay paused until
`queue.resume` or `queue.send-now`. Never repeat a submission with an unknown
result without checking its receipt and the sending account.

### Who can use the unlocked vault

Programs running as your operating-system user can access the unlocked service.
Local and SSH clients use the same private socket at `/tmp/omagma-UID/daemon.sock`
on Linux or `/private/tmp/omagma-UID/daemon.sock` on macOS.

The vault uses Argon2id for passwords and XChaCha20-Poly1305 for authenticated
encryption of keys and records.

## Lock or stop the service

Use `omagma vault lock` to clear the unlocked key and cached tokens.
Use `omagma vault stop` to shut down the service. Start it again if needed,
then run `omagma vault unlock`.

Locking interrupts network activity. If a change reports `UnknownOutcome`,
inspect its saved receipt. A disconnected client cannot undo a submitted change.

## Password and recovery changes

| Task | Service state | Command |
| --- | --- | --- |
| Change password | Unlocked | `omagma vault password` |
| Replace recovery key | Unlocked | `omagma vault recovery-key` |
| Reset forgotten password | Running and locked | `omagma vault recover` |

Confirm a new key after storing it separately. For recovery, enter your saved
key locally, then choose and confirm a new password.

### Back up the vault

Copy the **entire locked vault directory**, including both headers, records
and migration journal. Password and recovery changes keep the same data key.
Older backups still accept their old credentials.

### Reset interrupted initialization

Only if initialization stopped before either header existed, run the command
below and confirm locally. It moves the incomplete records to a private
sibling directory and reports the retained path. Existing headers or an
unrecognized layout block the reset.

```sh
omagma vault discard-init --vault-dir /private/omagma-vault
```
