#!/usr/bin/env python3
"""Portable CLI usage regressions with isolated fictional state and no desktop.

Run under the cooperative host lease. Unknown argv/help/version paths use no
configured account. Protocol checks explicitly use disconnected fixtures; no
credentials, browser, keyring or live provider operation is requested.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shlex
from pathlib import Path
import subprocess
import tempfile
import traceback

from build_info import build_mode, read_build_info
from terminal_integration import ACCOUNTS, FIXTURES, ROOT, no_core_dump, require


HINT = b"Try omagma --help for available commands and options."
CANARY = "fictional-private-argument-canary"
LEGACY_MODES = ("daemon", "auth", "status")
FAMILIES = {
    "calendar": ("list", "agenda", "event", "freebusy", "invitation-plan", "review", "apply", "import", "update", "cancel", "reconcile",
                 "event-review", "event-delete-review", "event-respond-review", "event-apply", "event-reconcile", "open", "event-open",
                 "event-retry", "event-abandon", "event-pending",
                 "meet-event-review", "meet-event-apply", "meet-event-reconcile", "meet-event-pending"),
    "mail": ("list", "search", "read", "thread", "attachment", "attachment-save", "open", "sync", "refresh", "recipients",
             "reply", "forward", "send", "archive", "trash", "restore", "spam", "unspam", "mark", "batch", "undo", "triage-scope", "label-state", "prefetch",
             "drafts", "compose", "labels", "identities", "open-link", "open-attachment"),
    "draft": ("list", "read", "create", "update", "patch", "preview", "open-preview", "recovery-save", "send", "queue", "discard", "restore"),
    "queue": ("list", "read", "cancel", "resume", "process", "send-now"),
    "attachment": ("import", "discard", "open"),
    "labels": ("list", "create", "rename", "delete", "color", "palette"),
    "contacts": ("list", "search", "upsert"),
    "invitations": ("inspect", "reply"),
    "cache": ("stats", "clear", "activity", "refresh-status"),
    "operation": ("list", "read"),
    "terminal-auth": ("status", "authorize", "revoke"),
}
VALUE_FLAGS = (
    "--config", "--metrics-file", "--grant-file", "--client-file", "--capabilities",
    "--fixture-root", "--fixture-scenario", "--cache-dir", "--ui-file", "--editor-mode",
    "--metadata-limit", "--cache-messages", "--prefetch-bodies", "--disk-limit-bytes", "--cache-bytes",
    "--account", "--action", "--undo-token", "--url", "--path", "--message-ids", "--message-id", "--id",
    "--before-message-id", "--after-message-id", "--boundary-received-at", "--format", "--from",
    "--limit", "--cursor", "--query", "--label", "--thread-id", "--draft-id", "--attachment-id",
    "--operation-id", "--status", "--to", "--cc", "--bcc", "--subject", "--body", "--attach-file",
    "--body-file", "--draft-file", "--contact-file", "--expected-etag", "--add-label", "--remove-label",
    "--upload-file", "--file", "--attachment-mode",
)


class Runner:
    def __init__(self, binary, directory):
        self.binary, self.directory = binary, directory
        self.environment = dict(os.environ)
        for key, name in (("HOME", "home"), ("XDG_CONFIG_HOME", "config"), ("XDG_CACHE_HOME", "cache"),
                          ("XDG_DATA_HOME", "data"), ("XDG_STATE_HOME", "state"), ("XDG_RUNTIME_DIR", "runtime")):
            path = directory / name
            path.mkdir(mode=0o700)
            self.environment[key] = str(path)
        for key in ("DISPLAY", "WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "DBUS_SESSION_BUS_ADDRESS"):
            self.environment.pop(key, None)
        self.invalid_config = directory / "malformed-private-config.json"
        self.invalid_config.write_text("not a configured account or valid JSON\n")
        self.invalid_config.chmod(0o600)
        self.calls = 0

    def run(self, arguments, stdin=b"", without_home=False, without_configuration=False, catalogue=False):
        environment = dict(self.environment)
        if without_home:
            environment.pop("HOME", None)
        if without_configuration:
            for key in ("HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_RUNTIME_DIR"):
                environment.pop(key, None)
        result = subprocess.run([str(self.binary), *arguments], input=stdin, capture_output=True,
                                cwd=self.directory, env=environment, timeout=8, preexec_fn=no_core_dump)
        self.calls += 1
        # The complete 91-command catalogue now exceeds 256KiB; match the
        # discovery metadata's finite 512KiB bound only for full disclosure.
        # Ordinary command help and protocol diagnostics keep their old cap.
        stdout_limit = (512 if catalogue else 256) * 1024
        require(len(result.stdout) <= stdout_limit and len(result.stderr) <= 16 * 1024,
                "CLI usage output exceeded its finite diagnostic bound")
        require(b"\x1b" not in result.stdout + result.stderr and b"\x00" not in result.stdout + result.stderr,
                "CLI usage output emitted raw terminal controls")
        require(CANARY.encode() not in result.stdout + result.stderr, "CLI diagnostic echoed raw private argv")
        return result

    def usage(self, arguments, error, **options):
        result = self.run(arguments, **options)
        require(result.returncode != 0 and result.stdout == b"", "argv usage error wrote protocol output or exited successfully")
        require(error.encode() in result.stderr, f"CLI usage error was not classified as {error}")
        require(result.stderr.count(HINT) == 1, "CLI usage error omitted or repeated the fixed help hint")
        return result


def guidance(runner):
    runner.usage(["nonsense"], "UnknownMode")
    runner.usage(["nonsense"], "UnknownMode", without_home=True)
    runner.usage(["--fictional-unknown-option"], "UnknownMode")
    # Development builds must reject the retired mailbox before looking up
    # account state. The separate release check exercises the packaged bytes.
    for arguments, reason in ((["server", "--help"], "UnknownMode"),
                              (["credentials", "export", "--help"], "UnknownCommand"),
                              (["credentials", "status", "--format", "browser"], "UnknownOption"),
                              (["credentials", "migrate", "--output", CANARY], "UnknownOption")):
        refused = runner.usage(arguments, reason, without_configuration=True)
        require(refused.returncode == 2, "retired browser command entered the runtime")
        require(b"omagma server" not in refused.stderr and b"credentials export" not in refused.stderr,
                "diagnostic recommended a retired browser command")
    for family in FAMILIES:
        runner.usage([family], "CommandRequired")
        runner.usage([family, CANARY], "UnknownCommand")
        runner.usage([family, CANARY, "--config", str(runner.invalid_config)], "UnknownCommand")
        runner.usage([family, CANARY, "--body-file", str(runner.directory / "absent-body")], "UnknownCommand")
        runner.usage([family, CANARY], "UnknownCommand", without_home=True)
    require(not list((runner.directory / "cache").iterdir()), "unknown command initialized an account cache")


def options(runner):
    for mode in ("tui", "cli", "agent"):
        runner.usage([mode, "--fictional-unknown-option"], "UnknownOption")
        runner.usage([mode, "--fictional-unknown-option", CANARY], "UnknownOption")
        runner.usage([mode, "--fictional-unknown-option"], "UnknownOption", without_home=True)
    for mode in LEGACY_MODES:
        runner.usage([mode, "--fictional-unknown-option"], "UnknownOption", without_home=True)
        runner.usage([mode, "--fictional-unknown-option", CANARY], "UnknownOption", without_home=True)
        runner.usage([mode, "--config"], "ConfigRequired", without_home=True)
        runner.usage([mode, "--account"], "AccountRequired", without_home=True)
    runner.usage(["mail", "list", "--fictional-unknown-option"], "UnknownOption")
    runner.usage(["mail", "list", "--fictional-unknown-option", CANARY], "UnknownOption")
    runner.usage(["mail", "list", CANARY], "UnknownOption")
    runner.usage(["mail", "list", "--config", str(runner.invalid_config), "--fictional-unknown-option"], "UnknownOption")
    for flag in VALUE_FLAGS:
        runner.usage(["mail", "list", flag], "ValueRequired")
    for arguments in (["cli"], ["tui"], ["mail", "send"], ["invitations", "inspect"]):
        result = runner.run([*arguments, "--rsvp-only"], without_home=True)
        require(result.returncode != 0 and result.stdout == b"" and b"omagma: InvalidRequest" in result.stderr,
                "misplaced RSVP-only override was not rejected before account/configuration access")
    require(not list((runner.directory / "cache").iterdir()), "unknown/missing option initialized an account cache")


def file_option_guidance(runner):
    missing = str(runner.directory / "missing-file-never-opened")
    for prefix in (["mail", "read"], ["draft", "send"], ["queue", "resume"], ["cli"], ["tui"]):
        for flag in ("--attach-file", "--upload-file", "--file", "--attachment-mode"):
            value = "auto" if flag == "--attachment-mode" else missing
            for context in ([], ["--config", str(runner.invalid_config)]):
                runner.usage([*prefix, *context, flag, value], "AttachmentsRequireDraftSource", without_home=True)
        # draft send has the executor's dryRun plan (checked in agent_contract).
        if prefix != ["draft", "send"]:
            runner.usage([*prefix, "--dry-run"], "DryRunRequiresDraftSource", without_home=True)
    for flag in ("--attach-file", "--upload-file", "--file", "--attachment-mode"):
        runner.usage(["mail", "read", flag], "ValueRequired", without_home=True)
        result = runner.run(["mail", "read", flag, missing, "--help"], without_configuration=True)
        require(result.returncode == 0 and b"--message-id" in result.stdout and not result.stderr,
                "misplaced file flags preempted credential-free help")
    runner.usage(["mail", "send", "--attachment-mode", "invalid"], "InvalidAttachmentMode", without_home=True)
    runner.usage(["mail", "send", "--attachment-mode", "auto"], "AttachmentModeRequiresFile", without_home=True)
    runner.usage(["mail", "send", "--attachment-mode", "auto", "--upload-file", missing],
                 "AttachmentModeRequiresFile", without_home=True)
    runner.usage(["mail", "send", "--attachment-mode", "auto", "--attachment-mode", "drive"],
                 "ConflictingAttachmentMode", without_home=True)
    existing = runner.directory / "existing-file.txt"
    existing.write_text("Synthetic attachment\n")
    runner.usage(["mail", "send", "--file", str(existing), "--file", str(existing)],
                 "DuplicateAttachmentFile", without_home=True)
    runner.usage(["mail", "send", "--attach-file", str(existing), "--upload-file", str(existing)],
                 "ConflictingAttachmentDelivery", without_home=True)
    saved_blob = runner.directory / "saved-blob-draft.json"
    saved_blob.write_text(json.dumps({"to": [{"address": "friend@example.org"}], "subject": "Saved source",
                                     "bodyText": "Hello", "attachments": [{"id": "saved-file", "filename": "saved.txt",
                                     "mimeType": "text/plain", "size": 1, "blobId": "a" * 64}]}))
    runner.usage(["mail", "send", "--account", "personal@example.com", "--draft-file", str(saved_blob), "--dry-run"],
                 "DryRunRequiresLocalFiles", without_home=True)
    marker = runner.directory / "config" / "omagma" / "native-vault.json"
    marker.parent.mkdir(mode=0o700, exist_ok=True)
    marker.write_text("not a vault routing marker\n")
    marker.chmod(0o600)
    try:
        for flag, value in (("--attach-file", missing), ("--upload-file", missing),
                            ("--file", missing), ("--attachment-mode", "auto")):
            runner.usage(["mail", "read", flag, value], "AttachmentsRequireDraftSource", without_home=True)
        runner.usage(["mail", "read", "--dry-run"], "DryRunRequiresDraftSource", without_home=True)
        result = runner.run(["mail", "read", "--upload-file", missing, "--help"], without_home=True)
        require(result.returncode == 0 and b"--message-id" in result.stdout and not result.stderr,
                "invalid vault routing hid scoped help")
    finally:
        marker.unlink()
    require(not list((runner.directory / "cache").iterdir()), "misplaced file flags initialized an account cache")


def help_paths(runner):
    for arguments in (["tui", "--help"], ["cli", "--help"], ["agent", "-h"],
                      ["mail", "read", "--help"], ["cli", "--schema", "draft.measure"]):
        result = runner.run(arguments, without_configuration=True)
        require(result.returncode == 0 and result.stdout and not result.stderr,
                "discovery resolved account/vault paths without HOME or XDG directories")
    for arguments in ([], ["--help"], ["help"], ["-h"]):
        result = runner.run(arguments, without_home=True)
        require(result.returncode == 0 and not result.stderr and b"omagma" in result.stdout,
                "top-level help required configuration or wrote an error")
    for mode in LEGACY_MODES:
        for flag in ("--help", "-h"):
            result = runner.run([mode, "--config", str(runner.invalid_config), flag], without_home=True)
            require(result.returncode == 0 and not result.stderr and ("Usage: omagma " + mode).encode() in result.stdout,
                    "legacy command help loaded HOME/configuration or entered its runtime")
    for mode in ("tui", "cli", "agent", *FAMILIES):
        for flag in ("--help", "-h"):
            result = runner.run([mode, flag], without_home=True)
            require(result.returncode == 0 and not result.stderr and b"Experimental terminal mail" in result.stdout,
                    "terminal mode help required a configured account")
            if mode in ("cli", "agent"):
                require(b'"cmd":"accounts.list"' in result.stdout and b"omagma cli --help mail.read" in result.stdout,
                        "agent quickstart lost account discovery or contextual JSONL help")
            elif mode in FAMILIES:
                require(all(verb.encode() in result.stdout for verb in FAMILIES[mode]),
                        "family help omitted an available operation")
    for family, verbs in FAMILIES.items():
        for verb in verbs:
            result = runner.run([family, verb, "--config", str(runner.invalid_config), "--help"])
            require(result.returncode == 0 and not result.stderr and b"Experimental terminal mail" in result.stdout,
                    f"supported one-shot {family}/{verb} was denied or loaded configuration before help")
            require(b"Shell example" in result.stdout and b"--help-all" in result.stdout,
                    "one-shot help omitted an executable example or advanced disclosure path")
    root = runner.run(["--help"]).stdout
    require(len(root.splitlines()) <= 35 and b"omagma cli --help" in root and b"--help-all" in root,
            "root help is not a compact entry point with next steps")
    detailed = runner.run(["mail", "read", "--help"]).stdout
    require(b"--message-id" in detailed and b"messageId" in detailed and b"draft queue" not in detailed,
            "message help omitted its fields or leaked unrelated command details")
    invitation = runner.run(["invitations", "reply", "--help"], without_home=True).stdout
    require(all(value in invitation for value in (b"--rsvp-only", b"rsvpOnly", b"outcome:blocked",
                                                  b"Decline is email-only")),
            "RSVP help omitted Calendar preflight, its explicit override or email-only Decline")
    jsonl_help = runner.run(["cli", "--help", "mail.read"], without_home=True)
    require(jsonl_help.returncode == 0 and b'"messageId"' in jsonl_help.stdout and not jsonl_help.stderr,
            "JSONL operation discovery omitted its actual request field")
    runner.usage(["cli", "--help", "fictional.missing"], "UnknownCommand", without_home=True)
    runner.usage(["cli", "--help", "mail.compose"], "UnknownCommand", without_home=True)
    runner.usage(["cli", "--help", "mail.spam"], "UnknownCommand", without_home=True)
    runner.usage(["cli", "--help", "mail.unspam"], "UnknownCommand", without_home=True)
    for verb in ("status", "check", "guide", "dismiss", "automatic"):
        result = runner.run(["updates", verb, "--help"], without_home=True)
        require(result.returncode == 0 and not result.stderr and verb.encode() in result.stdout,
                "update help entered its runtime or omitted its own operation")
    for mode in ("cache-refresh", "version", "--version", "build-info", "budget", "probe-keyring", "probe-callback", "probe-https"):
        for flag in ("--help", "-h"):
            result = runner.run([mode, flag], without_home=True)
            require(result.returncode == 0 and not result.stderr and b"omagma" in result.stdout,
                    "standalone help entered a probe, refresh or diagnostic instead of showing usage")
    for verb in ("status", "migrate"):
        result = runner.run(["credentials", verb, "--help"], without_home=True)
        require(result.returncode == 0 and not result.stderr and ("omagma credentials " + verb).encode() in result.stdout,
                "credential help omitted its own operation")
    require(b"--to STORE" not in runner.run(["credentials", "status", "--help"], without_home=True).stdout,
            "credential status help still mixes migration-only options")
    expanded = runner.run(["draft", "create", "--help-all"], without_home=True)
    require(expanded.returncode == 0 and b"bare JSON object" in expanded.stdout
            and b"$defs" in expanded.stdout and b"--metadata-limit" in expanded.stdout,
            "expanded one-shot help omitted structured file shape or common advanced flags")
    request_input = runner.run(["mail", "send", "--body-file", str(runner.directory / "missing-body"), "--help"], without_home=True)
    require(request_input.returncode == 0 and b"Shell example" in request_input.stdout and not request_input.stderr,
            "help tried to read a body file before returning")
    environment = dict(runner.environment); environment.pop("HOME", None)
    p = subprocess.Popen([str(runner.binary), "draft", "preview", "--body-stdin", "--help"],
                         cwd=runner.directory, env=environment, stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, preexec_fn=no_core_dump)
    try:
        p.wait(timeout=3)  # Keep stdin open: help must not wait for EOF.
        require(p.returncode == 0 and b"Shell example" in p.stdout.read() and not p.stderr.read(),
                "help consumed stdin or entered a draft operation")
    finally:
        if p.poll() is None: p.kill(); p.wait(timeout=3)
        p.stdin.close(); p.stdout.close(); p.stderr.close()
    literal = runner.run(["draft", "preview", "--fixtures", "--cache-dir", str(runner.directory / "literal-help"),
                          "--account", "personal@example.com", "--subject", "--help", "--body", "Hello"])
    require(literal.returncode == 0 and json.loads(literal.stdout)["ok"],
            "literal help-valued field was mistaken for an option")
    typo = runner.usage(["mail", "read", "--fictional-unknown-option"], "UnknownOption", without_home=True)
    require(b"Details: omagma mail read --help." in typo.stderr,
            "known operation usage error did not point to contextual help")
    bad_verb = runner.usage(["mail", CANARY], "UnknownCommand", without_home=True)
    require(b"Details: omagma mail --help." in bad_verb.stderr,
            "unknown operation did not point to its known family")
    common = runner.run(["cli", "--help-options"], without_home=True)
    require(common.returncode == 0 and b"--cache-messages" in common.stdout and b"--metrics-file" in common.stdout,
            "shared advanced aliases or metrics options are not discoverable")
    full = runner.run(["--help-all"], without_home=True)
    require(full.returncode == 0 and b"recipients" in full.stdout and b"draft preview" in full.stdout,
            "extended help is unavailable without configuration")
    credentials = runner.run(["credentials", "--help"], without_configuration=True)
    require(credentials.returncode == 0 and b"migrate" in credentials.stdout and not credentials.stderr,
            "credential help is unavailable without configuration")
    for text in (root, full.stdout, credentials.stdout):
        require(not any(term in text.lower() for term in (b"  server ", b"omagma server", b"credentials export",
                                                          b"export existing credentials", b"browser connection file")),
                "native help still offers a browser mailbox or connection export")
    require(b"--browser" in runner.run(["draft", "preview", "--help"], without_configuration=True).stdout,
            "retiring the browser mailbox also removed the saved-draft preview")
    # File delivery flags appear only where a draft source is assembled.
    for arguments in (["--help"], ["mail", "--help"], ["mail", "read", "--help"], ["draft", "send", "--help"]):
        require(b"--upload-file" not in runner.run(arguments, without_home=True).stdout,
                "file delivery flags leaked outside draft-source help")
    for family, verb in (("mail", "send"), ("mail", "compose"), ("draft", "create"), ("draft", "update"), ("draft", "preview")):
        text = runner.run([family, verb, "--help"], without_home=True).stdout
        require(all(value in text for value in (b"Files (", b"--attach-file FILE", b"--upload-file FILE",
                                                b"--attachment-mode attach|auto|drive", b"--dry-run",
                                                b"Bcc with Drive is refused", b"drive-upload")),
                f"{family}/{verb} help omitted file delivery choices or their sharing consequences")
    require(b"Update replaces every editable field" in runner.run(["draft", "update", "--help"], without_home=True).stdout,
            "draft update help did not warn that file flags replace the saved draft")
    sending = runner.run(["draft", "send", "--help"], without_home=True).stdout
    require(b"draft.delivery-plan" in sending and b"canRetryPreparation" in sending and b"drive-upload" in sending,
            "saved-draft send help omitted its Drive plan, grant or explicit retry path")


PUBLIC_JSONL = set("""
accounts.list accounts.identities
sail.pair sail.status sail.counts sail.peek sail.open sail.headers sail.delivery sail.move
mail.list mail.search mail.sync mail.read mail.thread mail.recipients mail.refresh mail.prefetch mail.open
mail.triage-scope mail.label-state mail.reply mail.forward mail.send mail.archive mail.trash mail.restore
mail.mark mail.batch mail.undo mail.attachment mail.attachment-save
labels.list labels.palette labels.create labels.rename labels.delete labels.color
contacts.list contacts.search contacts.upsert
cache.stats cache.clear cache.activity cache.refresh-status
browser.open auth.status auth.authorize auth.revoke
draft.list draft.read draft.create draft.update draft.recovery-save draft.preview draft.open-preview
draft.discard draft.restore draft.send draft.queue draft.patch
draft.clone draft.measure draft.delivery-plan draft.selection-plan history.delete-source history.drafts history.operations history.queues
draft.gmail-info draft.gmail-save draft.gmail-status draft.gmail-take-back draft.gmail-import
queue.list queue.read queue.cancel queue.resume queue.process queue.send-now
attachment.import attachment.discard attachment.open
invitation.inspect invitation.reply operation.list operation.read
reminder.list reminder.set reminder.done
calendar.list calendar.agenda calendar.event calendar.freebusy calendar.invitation-plan
calendar.review calendar.apply calendar.import calendar.update calendar.cancel calendar.reconcile
calendar.event-review calendar.event-apply calendar.event-reconcile calendar.open calendar.event-open
calendar.event-retry calendar.event-abandon calendar.event-pending
calendar.event-delete-review calendar.event-respond-review
calendar.meet-event-review calendar.meet-event-apply calendar.meet-event-reconcile calendar.meet-event-pending
""".split())


def discovery(runner):
    result = runner.run(["cli", "--schema"], without_home=True, catalogue=True)
    require(result.returncode == 0 and not result.stderr, "schema discovery required account setup")
    require(b"browser demo" not in result.stdout.lower(), "the native catalogue still advertises demo limits")
    catalogue = json.loads(result.stdout)
    commands = {s["properties"]["cmd"]["const"]: s for s in catalogue["oneOf"]}
    require(set(commands) == PUBLIC_JSONL and len(commands) == len(catalogue["oneOf"]),
            "JSONL catalogue omitted a public command, included an argv alias or repeated a command")
    def references(value, definitions):
        if isinstance(value, dict):
            if "$ref" in value:
                ref = value["$ref"]
                require(ref.startswith("#/$defs/") and ref[8:] in definitions,
                        "schema depends on an external or missing definition")
            if "properties" in value:
                require(all(k in value["properties"] for k in value.get("required", [])),
                        "schema requires an undocumented property")
            for child in value.values(): references(child, definitions)
        elif isinstance(value, list):
            for child in value: references(child, definitions)
    references(catalogue, catalogue["$defs"])
    for command in ("mail.read", "mail.list", "mail.send", "draft.update", "contacts.upsert", "invitation.reply",
                    "calendar.agenda", "calendar.review", "calendar.event-review", "calendar.event-apply",
                    "calendar.event-reconcile", "calendar.open", "calendar.event-open", "calendar.event-retry",
                    "calendar.event-abandon", "calendar.event-pending", "calendar.event-delete-review",
                    "calendar.event-respond-review", "calendar.meet-event-review",
                    "calendar.meet-event-apply", "calendar.meet-event-reconcile", "calendar.meet-event-pending",
                    "draft.gmail-save", "reminder.set", "sail.pair", "sail.open", "sail.move"):
        result = runner.run(["cli", "--config", str(runner.invalid_config), "--schema", command], without_home=True)
        require(result.returncode == 0 and not result.stderr, "command schema loaded private configuration")
        selected = json.loads(result.stdout)
        require(selected["title"] == command and selected["properties"]["cmd"]["const"] == command,
                "selected schema changed the requested method")
        references(selected, selected.get("$defs", {}))
        human = runner.run(["cli", "--help", command], without_home=True)
        require(human.returncode == 0 and b"Complete request fields" in human.stdout and not human.stderr,
                "human command help is not self-contained")
    require("anchorMessageId" in commands["mail.list"]["properties"]
            and "beforeMessageId" in commands["mail.list"]["properties"]
            and "includeSpamTrash" in commands["mail.search"]["properties"],
            "schema omitted ordinary optional navigation/search fields")
    reply_fields = commands["invitation.reply"]["properties"]
    require(reply_fields.get("rsvpOnly", {}).get("type") == "boolean"
            and "rsvpOnly" not in commands["invitation.reply"].get("required", []),
            "RSVP schema omitted the optional explicit mail-only override")
    require("Draft" in catalogue["$defs"] and "Contact" in catalogue["$defs"]
            and "original" in catalogue["$defs"]["Draft"]["properties"],
            "schema omitted nested compose/contact/original fields")
    listing = runner.run(["cli", "--help", "commands"], without_home=True)
    require(listing.returncode == 0 and all(c.encode() in listing.stdout for c in PUBLIC_JSONL),
            "human JSONL catalogue omitted actual cmd names")
    family = runner.run(["cli", "--help", "mail"], without_home=True)
    require(family.returncode == 0 and b"mail.read" in family.stdout and b"contacts.upsert" not in family.stdout,
            "JSONL namespace help did not narrow the catalogue")
    expanded = runner.run(["cli", "--help-all"], without_home=True, catalogue=True)
    require(expanded.returncode == 0 and b"$defs" in expanded.stdout
            and all(c.encode() in expanded.stdout for c in PUBLIC_JSONL),
            "offline full reference omitted commands or shared object fields")
    # Every catalogue method reaches an actual executor branch, not UnknownCommand.
    # Missing required values remain errors; requests use a disconnected fixture only.
    frames = [{"id": str(i), "cmd": c, **({} if c == "accounts.list" else {"account": "personal@example.com"})}
              for i, c in enumerate(sorted(PUBLIC_JSONL))]
    for frame in frames:
        if frame["cmd"] == "mail.recipients": frame["cacheOnly"] = True
    frames.append({"id": "negative-control", "cmd": "fictional.not-a-command", "account": "personal@example.com"})
    result = runner.run(["cli", "--fixtures", "--cache-dir", str(runner.directory / "catalogue-fixtures")],
                        "".join(json.dumps(f) + "\n" for f in frames).encode())
    replies = [json.loads(line) for line in result.stdout.splitlines()]
    require(result.returncode == 0 and len(replies) == len(frames), "catalogue fixture dispatcher lost frames")
    unsupported = {"UnknownCommand", "UnsupportedCommand"}
    absent = {frame["cmd"]: reply["error"]["code"] for frame, reply in zip(frames[:-1], replies[:-1])
              if reply.get("error", {}).get("code") in unsupported}
    require(not absent, f"catalogue advertises a command absent from the public executor: {absent}")
    require(replies[-1].get("error", {}).get("code") in unsupported,
            "catalogue dispatcher oracle failed to detect its unknown-command control")
    runner.usage(["cli", "--schema", "mail.spam"], "UnknownCommand", without_home=True)
    runner.usage(["cli", "--help", "fictional_namespace"], "UnknownCommand", without_home=True)


def help_examples(runner):
    # Execute the help's literal JSON examples through the real fixture dispatcher.
    # Feed returned message IDs into later examples instead of inventing provider IDs.
    common = ["--fixtures", "--cache-dir", str(runner.directory / "help-example-cache")]
    quickstart = runner.run(["cli", "--help"], without_home=True).stdout.decode()
    discovery = next(line for line in quickstart.splitlines() if "printf '%s" in line)
    request = json.loads(discovery.split("'", 3)[3].split("'", 1)[0])
    result = runner.run(["cli", *common], (json.dumps(request) + "\n").encode())
    discovered = json.loads(result.stdout)
    require(discovered["ok"] and discovered["data"]["accounts"], "help's account-discovery example failed")
    account = discovered["data"]["accounts"][0]["address"]
    returned_id = None
    for family, verb in (("mail", "list"), ("mail", "read"), ("mail", "search"), ("draft", "preview")):
        text = runner.run([family, verb, "--help"], without_home=True).stdout.decode()
        example = next(json.loads(line) for line in text.splitlines() if line.startswith('{"id"'))
        example["account"] = account
        if family == "mail" and verb == "read":
            require(returned_id is not None, "help's list example returned no usable message")
            example["messageId"] = returned_id
        result = runner.run(["cli", *common], (json.dumps(example) + "\n").encode())
        response = json.loads(result.stdout)
        require(result.returncode == 0 and response["ok"] and response["id"] == example["id"],
                f"help's {family}/{verb} example is not executable")
        if family == "mail" and verb == "list":
            returned_id = response["data"]["messages"][0]["id"]
        if family == "draft":
            require("<strong>Hello</strong>" in response["data"]["bodyHtml"],
                    "help's Markdown preview example did not render")
    # Execute the printed shell syntax separately, proving one-shot discovery
    # is usable without translating its JSONL examples.
    for family, verb in (("mail", "list"), ("mail", "read"), ("mail", "search"), ("draft", "preview"),
                         ("contacts", "list"), ("labels", "palette"), ("cache", "stats")):
        text = runner.run([family, verb, "--help"], without_home=True).stdout.decode()
        shell = text.split("Shell example", 1)[1].splitlines()[1].strip()
        argv = shlex.split(shell)
        require(argv[0] == "omagma" and argv[1:3] == [family, verb], "printed shell example changed its operation")
        argv = [returned_id if v == "RETURNED_MESSAGE_ID" else v for v in argv[1:]]
        result = runner.run([*argv, *common])
        require(result.returncode == 0 and json.loads(result.stdout)["ok"],
                f"printed {family}/{verb} shell example is not executable")
    # The send example is a --dry-run: it plans local files offline and sends nothing.
    text = runner.run(["mail", "send", "--help"], without_home=True).stdout.decode()
    argv = shlex.split(text.split("Shell example", 1)[1].splitlines()[1].strip())
    require(argv[:3] == ["omagma", "mail", "send"] and argv[-1] == "--dry-run",
            "printed send example is not a non-sending dry run")
    for name, data in (("note.md", b"Quarterly report attached.\n"), ("report.pdf", b"%PDF-synthetic\n")):
        (runner.directory / name).write_bytes(data)
    result = runner.run(argv[1:], without_home=True)
    planned = json.loads(result.stdout)
    require(result.returncode == 0 and planned["ok"] and planned["data"]["dryRun"]
            and planned["data"]["status"] == "planned",
            "printed send dry-run example is not executable offline")


def meet_help_examples(runner):
    from terminal_calendar import Invitations

    root = runner.directory / "meet-help-examples"
    fixture = Invitations(root)
    cache = root / "cache"
    common = ["--fixtures", *fixture.options(), "--fixture-scenario", "meet-ready", "--cache-dir", str(cache)]

    def run(arguments):
        result = runner.run([*arguments, *common])
        require(result.returncode == 0, f"Meet help example failed: {result.stderr.decode()}")
        response = json.loads(result.stdout)
        require(response.get("ok") is True, f"Meet help example was refused: {response}")
        return response["data"]

    account = ACCOUNTS[0]
    calendars = run(["calendar", "list", "--account", account])["calendars"]
    calendar_id = next(row["calendar"]["target"]["calendar_id"] for row in calendars if row["calendar"]["primary"])
    event_file = root / "meeting.json"
    event_file.write_text(json.dumps(dict(summary="Fictional help-example meeting", start="2026-11-10T12:30",
        end="2026-11-10T13:00", timeZone="Europe/Vienna", attendees=["maya@example.org"], conference="google_meet")))
    reviewed = None

    def example(verb):
        text = runner.run(["calendar", verb, "--help"], without_configuration=True).stdout.decode()
        argv = shlex.split(text.split("Shell example", 1)[1].splitlines()[1].strip())
        require(argv[:3] == ["omagma", "calendar", verb], "Meet shell example changed its operation")
        argv = argv[1:]
        if verb == "meet-event-pending":
            require("--operation-id" not in argv and "--review-hash" not in argv,
                    "local pending discovery incorrectly requires a saved apply confirmation")
        replacements = {"--account": account, "--calendar-id": calendar_id,
                        "--event-file": str(event_file), "--operation-id": "meet-help-example"}
        if reviewed is not None:
            replacements["--operation-id"] = reviewed["operationId"]
            replacements["--review-hash"] = reviewed["reviewHash"]
        for index, value in enumerate(argv[:-1]):
            if value in replacements:
                argv[index + 1] = replacements[value]
        return run(argv)

    def states():
        calendar = next(json.loads(path.read_text()) for path in cache.rglob("calendar-provider-fixture.json")
                        if json.loads(path.read_text())["account"] == account)
        paths = list(cache.rglob("meet-provider-fixture.json"))
        meet = json.loads(paths[0].read_text()) if paths else {"writes": 0, "patch_attempts": 0}
        return calendar, meet

    reviewed = example("meet-event-review")
    require(reviewed["event"]["attendees"] == ["maya@example.org"] and reviewed["sendUpdates"] == "all",
            "Meet review example lost its exact guest notification choice")
    require(states()[0]["writes"] == states()[1]["writes"] == 0, "Meet review example performed a provider write")
    example("meet-event-pending")
    require(states()[0]["writes"] == states()[1]["writes"] == 0, "Meet pending example performed a provider write")
    applied = example("meet-event-apply")
    calendar, meet = states()
    require(applied["state"] == "applied" and applied["current"]["notes"] == applied["current"]["transcription"] == "on",
            "Meet apply example did not confirm both Google settings")
    require(calendar["writes"] == meet["writes"] == 1 and len(meet["spaces"]) == 1
            and meet["spaces"][0]["notes"] and meet["spaces"][0]["transcription"],
            "Meet examples did not create exactly one event with both settings")
    before = (calendar["writes"], meet["writes"], meet["patch_attempts"])
    example("meet-event-reconcile")
    example("meet-event-apply")
    calendar, meet = states()
    require((calendar["writes"], meet["writes"], meet["patch_attempts"]) == before,
            "Meet reconcile or repeated exact confirmation replayed a provider write")
    stats = run(["cache", "stats", "--account", account])
    require(stats["fixtureSends"] == 0, "Meet help examples sent a separate email")

    # The schema examples are a second discovery path, with independent state.
    cache = root / "schema-cache"
    common = ["--fixtures", *fixture.options(), "--fixture-scenario", "meet-ready", "--cache-dir", str(cache)]
    reviewed = None

    def schema_example(verb):
        schema = runner.run(["cli", "--schema", "calendar." + verb], without_configuration=True)
        request = json.loads(schema.stdout)["examples"][0]
        request.update(account=account, calendarId=calendar_id)
        if reviewed is not None and "reviewHash" in request:
            request.update(operationId=reviewed["operationId"], reviewHash=reviewed["reviewHash"])
        result = runner.run(["cli", *common], (json.dumps(request) + "\n").encode())
        response = json.loads(result.stdout)
        require(result.returncode == 0 and response.get("ok") is True,
                f"printed {verb} schema example was refused: {response}")
        return response["data"]

    reviewed = schema_example("meet-event-review")
    schema_example("meet-event-pending")
    require(states()[0]["writes"] == states()[1]["writes"] == 0, "schema review/pending example wrote provider state")
    applied = schema_example("meet-event-apply")
    require(applied["state"] == "applied" and applied["current"]["notes"] == applied["current"]["transcription"] == "on",
            "schema example did not enable and confirm both settings")
    calendar, meet = states()
    require(calendar["writes"] == meet["writes"] == 1 and meet["spaces"][0]["notes"] and meet["spaces"][0]["transcription"],
            "schema examples lack independent exact-once/settings proof")
    before = (calendar["writes"], meet["writes"], meet["patch_attempts"])
    schema_example("meet-event-reconcile")
    schema_example("meet-event-apply")
    calendar, meet = states()
    require((calendar["writes"], meet["writes"], meet["patch_attempts"]) == before,
            "schema reconcile or duplicate apply repeated a provider write")


def agent_contract(runner):
    """Strict JSONL fields, dry runs, lean views, documented recipes and process exits."""
    account = ACCOUNTS[0]
    counter = iter(range(1, 1000))

    def session(name, lines, *extra):
        common = ["--fixtures", "--fixture-root", str(FIXTURES), "--cache-dir", str(runner.directory / name)]
        result = runner.run(["cli", *common, *extra], "".join(json.dumps(line) + "\n" for line in lines).encode())
        return result, [json.loads(line) for line in result.stdout.splitlines()]

    def sends(name):
        return session(name, [{"cmd": "cache.stats", "account": account}])[1][0]["data"]["fixtureSends"]

    # The three formerly silent failures: none may submit mail.
    draft = {"to": ["alex@example.org"], "subject": "Never sent", "bodyText": "Plan only"}
    _, replies = session("dangerous", [
        {"id": "dry", "cmd": "mail.send", "account": account, "operationId": "op-dry", "dryRun": True, "draft": draft},
        {"id": "body", "cmd": "draft.create", "account": account, "draft": {"to": ["alex@example.org"], "body": "Hi"}},
        {"id": "all", "cmd": "mail.reply", "account": account, "messageId": "shared-msg-005", "replyAll": True},
        {"id": "drafts", "cmd": "draft.list", "account": account}])
    require(replies[0]["ok"] and replies[0]["data"]["dryRun"] and replies[0]["data"]["status"] == "planned",
            "mail.send dryRun did not return a plan")
    require(replies[1]["error"]["code"] == "UnknownField" and replies[1]["error"]["didYouMean"] == "draft.bodyText",
            "misspelled draft body was not refused with its intended field")
    require(len(replies[2]["data"]["to"]) + len(replies[2]["data"]["cc"]) > 1, "replyAll alias produced a plain reply")
    require(len(replies[3]["data"]["drafts"]) == 1, "a refused draft.create still saved a draft")
    require(sends("dangerous") == 0, "a dry run or refused request sent mail")
    # Every other dry-run spelling or placement is refused before execution.
    _, created = session("spellings", [{"cmd": "draft.create", "account": account, "draft": draft}])
    draft_id = created[0]["data"]["id"]
    lines = []
    for index, key in enumerate(("dry_run", "dry-run", "dryrun", "simulate", "validateOnly", "noSend")):
        lines += [{"cmd": "mail.send", "account": account, "operationId": f"top-{index}", key: True, "draft": draft},
                  {"cmd": "mail.send", "account": account, "operationId": f"nested-{index}", "draft": {**draft, key: True}},
                  {"cmd": "draft.send", "account": account, "draftId": draft_id, "operationId": f"saved-{index}", key: True},
                  {"cmd": "draft.queue", "account": account, "draftId": draft_id, "operationId": f"queue-{index}", key: True}]
    _, replies = session("spellings", lines)
    require(all(reply["error"]["code"] == "UnknownField" for reply in replies), "a dry-run spelling was not refused")
    require(sends("spellings") == 0 and not session("spellings", [{"cmd": "queue.list", "account": account}])[1][0]["data"]["queue"],
            "a refused dry-run spelling sent or queued mail")

    # The documented recipes run unchanged against the fixtures.
    text = (ROOT / "docs/AGENT-CLI.md").read_text()
    recipes = [json.loads(line) for line in text.split("## Agent recipes", 1)[1].split("```jsonl", 1)[1].split("```", 1)[0].strip().splitlines()]
    require(len(recipes) == 15, "agent recipes block changed size")
    returned = {}
    for recipe in recipes:
        line = json.loads(json.dumps(recipe).replace("RETURNED_DRAFT_ID", returned.get("draft", "")).replace("RETURNED_CONTENT_DIGEST", returned.get("digest", "")))
        _, (reply,) = session("recipes", [line])
        require(reply.get("ok") is True and reply["id"] == recipe["id"], f"documented recipe {recipe['id']} failed: {reply}")
        if recipe["cmd"] == "mail.reply":
            returned["draft"] = reply["data"]["id"]
        if recipe.get("dryRun") and recipe["cmd"] == "draft.send":
            returned["digest"] = reply["data"]["contentDigest"]
    require(sends("recipes") == 1, "recipes sent other than exactly the reviewed reply")

    # Discovery stays compact.
    card = runner.run(["cli", "--help", "mail.send"], without_home=True)
    require(card.returncode == 0 and len(card.stdout) < 800 and b"dryRun:bool" in card.stdout, "mail.send card is not compact")
    compact = runner.run(["cli", "--schema", "mail.send", "--compact"], without_home=True)
    schema = json.loads(compact.stdout)
    require(b"\n" not in compact.stdout.strip() and "grantFile" not in schema["properties"] and "dryRun" in schema["properties"],
            "compact schema kept the shared block or lost dryRun")
    manifest = json.loads(runner.run(["cli", "--manifest"], without_home=True, catalogue=True).stdout)
    rows = {row["cmd"]: row for row in manifest["commands"]}
    require(set(rows) == PUBLIC_JSONL and rows["mail.send"]["mutates"] and rows["mail.send"]["idempotency"] == "operationId"
            and not rows["mail.read"]["mutates"], "manifest omitted commands or mutation/idempotency facts")
    for name in ("pair", "status", "counts", "peek", "open", "headers", "delivery", "move"):
        require(rows["sail." + name]["mutates"] is (name in {"pair", "open", "move"}),
                f"incorrect Sail mutation classification for {name}")

    # Process composition: default account, strict status and one-shot exits.
    result, replies = session("process", [{"cmd": "mail.list", "limit": 1}, {"cmd": "mail.read"}], "--account", account, "--strict")
    require(replies[0]["ok"] and replies[0]["account"] == account and replies[1]["error"]["code"] == "MissingField"
            and replies[1]["error"]["field"] == "messageId" and result.returncode == 3, "--account default or --strict exit failed")
    common = ["--fixtures", "--fixture-root", str(FIXTURES), "--cache-dir", str(runner.directory / "exits"), "--account", account]
    for arguments, status in ((["mail", "list", "--limit", "1"], 0), (["mail", "list", "--cache-only", "--limit", "1"], 0),
                              (["mail", "list", "--limit", "500"], 3), (["mail", "read", "--message-id", "missing-message"], 5),
                              (["mail", "list", "--limt", "1"], 2)):
        result = runner.run([*arguments, *common])
        require(result.returncode == status, f"{arguments} exited {result.returncode}, expected {status}")
        require(b"CommandFailed" not in result.stderr, "a JSON error reply also printed a redundant stderr line")
    require(b"Unknown option --limt; did you mean --limit?" in runner.run(["mail", "list", "--limt", "1"]).stderr,
            "unknown option was not named with its nearest valid option")
    send_outcomes(runner, session, sends)


def send_outcomes(runner, session, sends):
    """fields never hides a write; one-shot and --strict exits follow outcomes."""
    account = ACCOUNTS[0]
    draft = {"to": [{"address": "alex@example.org"}], "subject": "Outcome", "bodyText": "Body"}
    _, replies = session("projection", [
        {"cmd": "mail.send", "account": account, "operationId": "op-p1", "draft": draft, "fields": ["messageId"]},
        {"cmd": "mail.send", "account": account, "operationId": "op-p2", "dryRun": True, "draft": draft, "fields": ["sendable"]},
        {"cmd": "mail.archive", "account": account, "messageId": "shared-msg-010", "fields": ["messageId"]},
        {"cmd": "mail.read", "account": account, "messageId": "shared-msg-003", "body": "text", "maxBodyBytes": 8, "fields": ["id"]}])
    require(all(reply["error"]["code"] == "UnknownField" and reply["error"]["field"] == "fields" for reply in replies[:3]),
            "a write or dry run accepted the fields projection")
    require(replies[3]["ok"] and replies[3]["data"]["bodyTruncated"] and "bodyText" not in replies[3]["data"],
            "a read projection dropped its truncation marker")
    require(sends("projection") == 0, "a refused projection still sent mail")

    def one_shot(name, scenario, *arguments):
        common = ["--fixtures", "--fixture-root", str(FIXTURES), "--cache-dir", str(runner.directory / name), "--account", account]
        if scenario:
            common += ["--fixture-scenario", scenario]
        return runner.run([*arguments, *common])

    send = ["mail", "send", "--to", "alex@example.org", "--subject", "Outcome", "--body", "Body"]
    for scenario, status, outcome in ((None, 0, "applied"), ("rejected-mutation", 3, "rejected"), ("unknown-send", 6, "unknown")):
        result = one_shot(f"outcome-{status}", scenario, *send, "--operation-id", f"op-{status}")
        reply = json.loads(result.stdout)
        require(reply["ok"] and reply["data"]["outcome"] == outcome and result.returncode == status,
                f"send outcome {outcome} exited {result.returncode}, expected {status}")
        require(b"CommandFailed" not in result.stderr, "an outcome exit printed a redundant stderr line")
    # A saved-draft --dry-run is the JSONL plan: nothing is sent.
    created = json.loads(one_shot("saved-dry", None, "draft", "create", "--to", "alex@example.org", "--subject", "S", "--body", "B").stdout)
    draft_id = created["data"]["id"]
    planned = one_shot("saved-dry", None, "draft", "send", "--draft-id", draft_id, "--operation-id", "op-plan", "--dry-run")
    plan = json.loads(planned.stdout)
    require(planned.returncode == 0 and plan["data"]["dryRun"] and plan["data"]["status"] == "planned" and len(plan["data"]["contentDigest"]) == 64,
            "draft send --dry-run did not return the JSONL plan")
    require(json.loads(one_shot("saved-dry", None, "cache", "stats").stdout)["data"]["fixtureSends"] == 0, "a dry run sent mail")
    sent = one_shot("saved-dry", None, "draft", "send", "--draft-id", draft_id, "--operation-id", "op-plan",
                    "--expected-content-digest", plan["data"]["contentDigest"])
    require(sent.returncode == 0 and json.loads(sent.stdout)["data"]["outcome"] == "applied", "reviewed digest send failed")
    archived = one_shot("label-dry", None, "mail", "archive", "--message-id", "shared-msg-010", "--dry-run")
    require(archived.returncode == 0 and json.loads(archived.stdout)["data"]["dryRun"], "mail archive --dry-run did not plan")
    # Reply notes, patches and the replacement guard in one-shot form.
    reply = one_shot("reply-body", None, "mail", "reply", "--message-id", "shared-msg-005", "--all", "--body", "Thursday works.")
    data = json.loads(reply.stdout)["data"]
    require(reply.returncode == 0 and data["bodyText"].startswith("Thursday works."), "mail reply --body was not the note")
    patched = one_shot("reply-body", None, "draft", "patch", "--draft-id", data["id"], "--subject", "Patched subject")
    patch = json.loads(patched.stdout)["data"]
    require(patched.returncode == 0 and patch["subject"] == "Patched subject" and patch["threadId"] == data["threadId"],
            "draft patch did not keep threading")
    guarded = one_shot("reply-body", None, "draft", "update", "--draft-id", data["id"], "--body", "Only text")
    require(guarded.returncode == 3 and json.loads(guarded.stdout)["error"]["code"] == "DraftReplaceWouldDropThreading",
            "draft update dropped threading without --replace")
    replaced = one_shot("reply-body", None, "draft", "update", "--draft-id", data["id"], "--body", "Only text", "--replace")
    require(replaced.returncode == 0 and json.loads(replaced.stdout)["data"]["threadId"] == "", "draft update --replace failed")
    for arguments, error in ((["mail", "forward", "--message-id", "shared-msg-005", "--reply-all"], "ReplyAllRequiresReply"),
                             (["mail", "reply", "--message-id", "shared-msg-005", "--to", "x@example.org"], "ReplyAcceptsOnlyBody"),
                             (["cli", "--account", "not an address"], "InvalidAccountOption"),
                             (["mail", "list", "--limit", "many"], "InvalidOptionValue")):
        result = runner.run([*arguments, "--fixtures", "--cache-dir", str(runner.directory / "usage-exits")])
        require(result.returncode == 2 and error.encode() in result.stderr and result.stdout == b"", f"{arguments} was not a usage error")
    # --strict: unknown beats failure beats success.
    result, _ = session("strict-unknown", [{"cmd": "mail.send", "account": account, "operationId": "op-s", "draft": draft}],
                        "--strict", "--fixture-scenario", "unknown-send")
    require(result.returncode == 6, f"--strict with an unknown send exited {result.returncode}")
    result, _ = session("strict-rejected", [{"cmd": "mail.send", "account": account, "operationId": "op-r", "draft": draft},
                                             {"cmd": "mail.list", "account": account, "limit": 1}],
                        "--strict", "--fixture-scenario", "rejected-mutation")
    require(result.returncode == 3, f"--strict with a rejected send exited {result.returncode}")
    # Discovery nits: nearest command, offline schema with process options.
    suggestion = runner.run(["cli", "--help", "mail.reed"], without_home=True)
    require(suggestion.returncode == 2 and b"did you mean: omagma cli --help mail.read" in suggestion.stderr,
            "unknown command help did not name the nearest command")
    schema = runner.run(["cli", "--schema", "mail.read", "--fixtures", "--compact"], without_home=True)
    require(schema.returncode == 0 and json.loads(schema.stdout)["title"] == "mail.read", "--schema rejected a process option")
    reply_help = runner.run(["mail", "reply", "--help"], without_home=True)
    require(b"--body TEXT" in reply_help.stdout, "mail reply help omitted --body")


def protocol(runner):
    fixture_cache = runner.directory / "fixture-cache"
    common = ["--fixtures", "--cache-dir", str(fixture_cache)]
    failed = runner.run(["mail", "read", *common])
    reply = json.loads(failed.stdout)
    require(failed.returncode != 0 and reply.get("version") == 1 and reply.get("ok") is False
            and reply.get("error", {}).get("code") == "MissingField", "valid one-shot command lost its JSON error contract")
    require(HINT not in failed.stderr, "ordinary one-shot command error received an unrelated argv help hint")
    preview = runner.run(["draft", "preview", *common, "--account", "personal@example.com",
                          "--body", "**Hello**", "--format", "markdown"])
    reply = json.loads(preview.stdout)
    require(preview.returncode == 0 and not preview.stderr and reply.get("ok") is True
            and reply["data"]["bodyFormat"] == "markdown" and reply["data"]["bodyText"] == "**Hello**"
            and "<strong>Hello</strong>" in reply["data"]["bodyHtml"], "draft.preview was denied or lost Markdown source/rendered output")
    drafts = runner.run(["mail", "drafts", *common, "--account", "personal@example.com"])
    require(drafts.returncode == 0 and not drafts.stderr and json.loads(drafts.stdout)["data"]["drafts"] == [],
            "mail drafts alias was denied or preview saved an unsolicited draft")
    requests = (b"invalid JSON\n" + json.dumps({"id": "unknown", "cmd": "fictional.unknown",
                "account": "personal@example.com"}).encode() + b"\n" +
                json.dumps({"id": "accounts", "cmd": "accounts.list"}).encode() + b"\n")
    frames = runner.run(["cli", *common], stdin=requests)
    replies = [json.loads(line) for line in frames.stdout.splitlines()]
    require(frames.returncode == 0 and not frames.stderr and len(replies) == 3,
            "JSONL frame error broke framing or stopped the following request")
    require(replies[0]["error"]["code"] == "InvalidRequest" and replies[1]["error"]["code"] == "UnsupportedCommand"
            and replies[1]["id"] == "unknown" and replies[2]["ok"] is True and replies[2]["id"] == "accounts",
            "JSONL command errors changed to argv usage errors")
    require(all(reply.get("version") == 1 for reply in replies) and HINT not in frames.stdout,
            "JSONL stdout contains human usage diagnostics")
    missing_config = runner.run(["mail", "list", "--config", str(runner.directory / "absent-config.json")])
    require(missing_config.returncode != 0 and not missing_config.stdout and HINT not in missing_config.stderr,
            "known operational configuration failure received an unrelated argv hint")


def rsvp_contract(runner):
    cache = runner.directory / "rsvp-cache"
    common = ["--fixtures", "--fixture-root", str(FIXTURES), "--cache-dir", str(cache),
              "--account", ACCOUNTS[0]]
    invitation = ["--message-id", "shared-msg-009"]

    def request(family, verb, *arguments, status=0):
        result = runner.run([family, verb, *common, *arguments])
        reply = json.loads(result.stdout)
        # ok:true carries the receipt; the exit status follows its outcome
        # (a blocked RSVP was not sent: 3).
        require(result.returncode == status and not result.stderr and reply.get("ok") is True,
                "one-shot RSVP command lost its successful JSON result contract")
        return reply["data"]

    def counts(sends):
        require(request("cache", "stats")["fixtureSends"] == sends,
                "one-shot RSVP did not preserve its explicit send count")
        states = [json.loads(path.read_text()) for path in cache.rglob("calendar-provider-fixture.json")]
        require(all(state["writes"] == 0 for state in states), "one-shot mail-only RSVP wrote Calendar")

    for status in ("accepted", "tentative"):
        blocked = request("invitations", "reply", *invitation, "--status", status,
                          "--operation-id", "one-shot-" + status,
                          "--fixture-scenario", "calendar-no-grant", status=3)
        require(blocked["outcome"] == "blocked"
                and blocked["calendarSync"]["errorCode"] == "CalendarPermissionRequired",
                "one-shot RSVP did not return its known Calendar blocker before submission")
        counts(0)

    reply_args = [*invitation, "--status", "tentative", "--operation-id", "one-shot-tentative", "--rsvp-only"]
    sent = request("invitations", "reply", *reply_args, "--fixture-scenario", "calendar-no-grant")
    require(sent["outcome"] == "applied" and sent["calendarSync"]["errorCode"] == "RsvpOnlyRequested"
            and "PARTSTAT=TENTATIVE:mailto:" + ACCOUNTS[0] in sent["icalendar"],
            "--rsvp-only lost its explicit response or persisted Calendar policy")
    require(request("invitations", "reply", *reply_args) == sent,
            "one-shot mail-only replay changed after Calendar access recovered")
    checked = request("invitations", "inspect", *invitation, "--reconcile")
    require(checked["confirmedResponse"] == "TENTATIVE" and checked["calendarSync"] == sent["calendarSync"],
            "one-shot reconciliation changed its durable mail-only response")
    counts(1)

    declined = request("invitations", "reply", *invitation, "--status", "declined",
                       "--operation-id", "one-shot-declined", "--fixture-scenario", "calendar-no-grant")
    require(declined["outcome"] == "applied" and declined["calendarSync"]["errorCode"] == "DeclinedReplyOnly",
            "default Decline incorrectly required Calendar access or lost its email-only policy")
    counts(2)


def calendar_actions_contract(runner):
    """One-shot delete/RSVP reviews: dry runs, exact apply, refusals and the
    differentiated exit statuses (0 applied, 2 usage, 3 refused, 4 permission,
    6 unknown) through the synthetic provider."""
    from terminal_calendar import Invitations

    root = runner.directory / "calendar-actions"
    fixture = Invitations(root)
    cache = root / "cache"
    account = ACCOUNTS[0]

    def run(family, verb, *arguments, scenario="calendar-actions", status=0, ok=True):
        result = runner.run([family, verb, "--fixtures", *fixture.options(), "--fixture-scenario", scenario,
                             "--cache-dir", str(cache), "--account", account, *arguments])
        reply = json.loads(result.stdout)
        require(result.returncode == status and reply.get("ok") is ok,
                f"calendar {verb} exited {result.returncode} with {reply}")
        return reply["data"] if ok else reply["error"]

    def writes():
        states = [json.loads(path.read_text()) for path in cache.rglob("calendar-provider-fixture.json")]
        return sum(state["writes"] for state in states if state["account"] == account)

    def last_sent():
        """The newest mutating request as it reached the synthetic wire."""
        states = [json.loads(path.read_text()) for path in cache.rglob("calendar-provider-fixture.json")]
        return [state for state in states if state["account"] == account][0]["requests"][-1]

    target = ["--calendar-id", account]
    plan = run("calendar", "event-delete-review", *target, "--event-id", "fixture-hosted", "--scope", "event",
               "--send-updates", "none", "--operation-id", "plan-1", "--dry-run")
    require(plan["dryRun"] and not plan["saved"] and "reviewHash" not in plan and plan["guestCount"] == 2,
            "a delete dry run saved a review or lost its guest facts")
    etag = run("calendar", "event", *target, "--event-id", "fixture-hosted")["event"]["etag"]
    # The printed shell example is executable once its returned IDs are filled in.
    text = runner.run(["calendar", "event-delete-review", "--help"], without_configuration=True).stdout.decode()
    argv = shlex.split(text.split("Shell example", 1)[1].splitlines()[1].strip())
    require(argv[:3] == ["omagma", "calendar", "event-delete-review"], "delete shell example changed its operation")
    values = {"--account": account, "--calendar-id": account, "--event-id": "fixture-hosted",
              "--expected-etag": etag, "--operation-id": "delete-hosted"}
    for index, value in enumerate(argv[:-1]):
        if value in values:
            argv[index + 1] = values[value]
    result = runner.run([*argv[1:], "--fixtures", *fixture.options(), "--fixture-scenario", "calendar-actions",
                         "--cache-dir", str(cache)])
    require(result.returncode == 0, f"the printed delete example failed: {result.stdout[:400]!r}")
    reviewed = json.loads(result.stdout)["data"]
    require(reviewed["sendUpdates"] == "all" and "emails 2 guests" in reviewed["consequence"],
            "the delete review hid its guest email consequence")
    confirm = [*target, "--operation-id", "delete-hosted", "--review-hash", reviewed["reviewHash"]]
    planned = run("calendar", "event-apply", *confirm, "--dry-run")
    require(planned["state"] == "not_sent" and planned["wouldSend"]["method"] == "DELETE"
            and planned["wouldSend"]["ifMatch"] == etag and writes() == 0,
            "an apply dry run wrote Calendar or misreported its request")
    require(run("calendar", "event-apply", *confirm)["state"] == "applied" and writes() == 1,
            "the reviewed delete was not applied exactly once")
    wire = last_sent()
    require(wire["method"] == "DELETE" and wire["eventId"] == "fixture-hosted" and wire["ifMatch"] == etag
            and wire["query"] == "sendUpdates=all", f"the delete reached the wire as {wire}")
    require(run("calendar", "event-apply", *confirm)["state"] == "applied" and writes() == 1,
            "replaying the receipt deleted again")
    # Flags that do not belong to the verb are usage errors (2), with words.
    for arguments, words in ((["event-delete-review", *target, "--event-id", "fixture-focus", "--scope", "event", "--response", "accepted",
                               "--send-updates", "none", "--operation-id", "bad-response", "--dry-run"], b"--response is not valid here"),
                             (["event", *target, "--event-id", "fixture-focus", "--scope", "series"], b"--scope is not valid here"),
                             (["event-reconcile", *confirm, "--dry-run"], b"event-delete-review, event-respond-review and event-apply")):
        result = runner.usage(["calendar", *arguments, "--fixtures", *fixture.options(), "--fixture-scenario", "calendar-actions",
                               "--cache-dir", str(cache), "--account", account], "omagma:")
        require(result.returncode == 2 and words in result.stderr, f"calendar {arguments[0]} misuse: {result.stderr!r}")
    # A review without the version it binds is refused with the field and the next step.
    for etag_arguments in ([], ["--expected-etag", ""]):
        missing = run("calendar", "event-delete-review", *target, "--event-id", "fixture-focus", *etag_arguments, "--scope", "event",
                      "--send-updates", "none", "--operation-id", "no-etag", status=3, ok=False)
        require(missing["code"] == "CalendarExpectedEtagRequired" and missing.get("field") == "expectedEtag"
                and missing.get("hint") and "must be of type" not in missing["message"],
                f"a missing or empty expected etag was explained as {missing}")
    stranger = run("calendar", "event-respond-review", *target, "--event-id", "fixture-planning", "--scope", "event",
                   "--send-updates", "none", "--operation-id", "stranger", "--dry-run", status=3, ok=False)
    require(stranger["code"] == "NotAnAttendee" and stranger.get("hint"), "NotAnAttendee has no next step")
    refused = run("calendar", "event-respond-review", *target, "--event-id", "fixture-focus", "--scope", "event",
                  "--response", "accepted", "--send-updates", "all", "--operation-id", "host-rsvp", "--dry-run",
                  status=3, ok=False)
    require(refused["code"] == "CalendarOrganizerCannotRespond" and refused.get("hint"),
            "an organizer RSVP was not refused with a next step")
    runner.usage(["calendar", "event-delete-review", "--fixtures", "--account", account, *target, "--event-id", "x",
                  "--scope", "following", "--send-updates", "none", "--operation-id", "bad"], "InvalidCalendarScope")
    denied = run("calendar", "event-delete-review", *target, "--event-id", "fixture-focus", "--scope", "event",
                 "--send-updates", "none", "--operation-id", "no-scope", "--dry-run",
                 scenario="calendar-actions-readonly", status=4, ok=False)
    require(denied["code"] == "CalendarWritePermissionRequired" and "calendar-write" in denied.get("hint", ""),
            "missing write permission lacks its status or enabling hint")
    # A concurrent change is refused by If-Match (3); a lost answer is unknown (6) until reconciled.
    focus = run("calendar", "event", *target, "--event-id", "fixture-focus")["event"]["etag"]
    stale = run("calendar", "event-delete-review", *target, "--event-id", "fixture-focus", "--expected-etag", focus,
                "--scope", "event", "--send-updates", "none", "--operation-id", "conflict")
    rejected = run("calendar", "event-apply", *target, "--operation-id", "conflict", "--review-hash", stale["reviewHash"],
                   scenario="calendar-actions-conflict", status=3)
    require(rejected["state"] == "rejected" and rejected["errorCode"] == "CalendarVersionConflict",
            "a concurrently changed event was not refused")
    invite = run("calendar", "event", *target, "--event-id", "fixture-invite")["event"]["etag"]
    answer = run("calendar", "event-respond-review", *target, "--event-id", "fixture-invite", "--expected-etag", invite,
                 "--scope", "event", "--response", "declined", "--send-updates", "none", "--operation-id", "lost-rsvp")
    lost = ["--operation-id", "lost-rsvp", "--review-hash", answer["reviewHash"]]
    require(run("calendar", "event-apply", *target, *lost, scenario="calendar-actions-lost-response", status=6)["state"] == "unknown",
            "a lost answer was not reported as unknown")
    require(run("calendar", "event-reconcile", *target, *lost)["state"] == "applied",
            "reconcile did not prove the saved answer")
    wire = last_sent()
    require(wire["method"] == "PATCH" and wire["eventId"] == "fixture-invite" and wire["ifMatch"] == invite
            and wire["query"] == "sendUpdates=none" and json.loads(wire["body"])["attendeesOmitted"] is True,
            f"the answer reached the wire as {wire}")
    # Calendar answered but the outcome could not be recorded: unknown (6), then proven by reconcile.
    copy_tag = run("calendar", "event", *target, "--event-id", "fixture-planning")["event"]["etag"]
    journal = run("calendar", "event-delete-review", *target, "--event-id", "fixture-planning", "--expected-etag", copy_tag,
                  "--scope", "event", "--send-updates", "none", "--operation-id", "journal-fail")
    unrecorded = ["--operation-id", "journal-fail", "--review-hash", journal["reviewHash"]]
    before = writes()
    failed = run("calendar", "event-apply", *target, *unrecorded, scenario="calendar-actions-journal-fail", status=6, ok=False)
    require(failed["code"] == "UnknownOutcome" and writes() == before + 1, "a write whose record failed was not reported unknown")
    require(run("calendar", "event-reconcile", *target, *unrecorded)["state"] == "applied" and writes() == before + 1,
            "reconcile did not prove the unrecorded delete without resending it")
    # An unconfirmed series delete: a review on another occurrence is refused
    # and names it; event-pending opens it by ID or finds it from the event.
    import datetime
    today = datetime.datetime.now(datetime.UTC).date().isoformat()
    week = run("calendar", "agenda", *target, "--date", today, "--view", "week", "--time-zone", "UTC")["snapshot"]["events"]
    standups = sorted((event for event in week if event["summary"] == "Standup"), key=lambda event: event["start"]["value"])
    first, second = standups[0], standups[1]
    series = run("calendar", "event-delete-review", *target, "--event-id", first["id"], "--expected-etag", first["etag"],
                 "--scope", "series", "--send-updates", "none", "--operation-id", "series-unknown")
    require(run("calendar", "event-apply", *target, "--operation-id", "series-unknown", "--review-hash", series["reviewHash"],
                scenario="calendar-prewrite-unavailable", status=6)["state"] == "unknown", "the series delete was not unknown")
    held = run("calendar", "event-delete-review", *target, "--event-id", second["id"], "--scope", "event",
               "--send-updates", "none", "--operation-id", "held", "--dry-run", status=3, ok=False)
    require(held["code"] == "CalendarOperationPending" and held.get("blockingOperationId") == "series-unknown"
            and held.get("blockingKind") == "event", f"the refusal does not name the blocking write: {held}")
    by_id = run("calendar", "event-pending", *target, "--operation-id", "series-unknown")
    require(by_id["pending"]["review"]["operationId"] == "series-unknown", "event-pending did not open the write by ID")
    for extra in ([], ["--series-event-id", second["recurring_event_id"]]):
        found = run("calendar", "event-pending", *target, "--event-id", second["id"], *extra)
        require(found["pending"] and found["pending"]["review"]["operationId"] == "series-unknown" and found["seriesChecked"],
                f"event-pending from another occurrence missed the series delete: {found}")
    # The series alone finds the writes on it (not a creation lookup); ""
    # alone ("does not repeat") means nothing and is refused.
    alone = run("calendar", "event-pending", *target, "--series-event-id", second["recurring_event_id"])
    require(alone["pending"] and alone["pending"]["review"]["operationId"] == "series-unknown",
            f"event-pending by the series alone missed its write: {alone}")
    refused = run("calendar", "event-pending", *target, "--series-event-id", "", status=3, ok=False)
    require(refused["code"] == "InvalidCalendarRequest", f"an empty series alone was accepted: {refused}")
    result = runner.usage(["calendar", "event", *target, "--event-id", second["id"], "--series-event-id", "x", "--fixtures",
                           *fixture.options(), "--fixture-scenario", "calendar-actions", "--cache-dir", str(cache), "--account", account], "omagma:")
    require(result.returncode == 2 and b"--series-event-id is not valid here" in result.stderr, "--series-event-id outside event-pending was accepted")
    require(run("cache", "stats")["fixtureSends"] == 0, "Calendar actions sent mail")


def version(runner, expected):
    results = [runner.run([verb], without_home=True) for verb in ("version", "--version")]
    require(all(result.returncode == 0 and not result.stderr for result in results), "version alias needed configured accounts")
    require(results[0].stdout == results[1].stdout == f"omagma {expected}\n".encode(),
            "version and --version disagreed with the binary-reported application version")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", required=True, type=Path)
    parser.add_argument("--build-mode", type=build_mode)
    parser.add_argument("--receipt", type=Path)
    args = parser.parse_args()
    binary = args.binary.resolve()
    info = read_build_info(binary, args.build_mode)
    digest = hashlib.sha256(binary.read_bytes()).hexdigest()
    receipt = {"schemaVersion": 1, "suite": "terminal-cli-usage", "synthetic": True,
               "liveProviderWrites": 0, "binarySha256": digest, **info, "cases": []}

    def save():
        if args.receipt:
            args.receipt.parent.mkdir(parents=True, exist_ok=True)
            args.receipt.write_text(json.dumps(receipt, indent=2) + "\n")

    with tempfile.TemporaryDirectory(prefix="omagma-cli-usage-") as temporary:
        runner = Runner(binary, Path(temporary))
        for name, exercise in (("guidance", guidance), ("options", options), ("file-option-guidance", file_option_guidance), ("help", help_paths), ("discovery", discovery), ("help-examples", help_examples),
                               ("meet-help-examples", meet_help_examples), ("agent-contract", agent_contract), ("protocol", protocol), ("rsvp-contract", rsvp_contract),
                               ("calendar-actions-contract", calendar_actions_contract),
                               ("version", lambda runner: version(runner, info["appVersion"]))):
            try:
                exercise(runner)
            except Exception:
                receipt["cases"].append({"name": name, "status": "failed", "traceback": traceback.format_exc()})
                save()
                raise
            receipt["cases"].append({"name": name, "status": "passed"})
            save()
            print(f"PASS CLI usage {name}: isolated argv/help/protocol contract")
        receipt["subprocessCalls"] = runner.calls
    require(hashlib.sha256(binary.read_bytes()).hexdigest() == digest, "tested binary changed during usage checks")
    receipt["binaryUnchanged"] = True
    save()


if __name__ == "__main__":
    main()
