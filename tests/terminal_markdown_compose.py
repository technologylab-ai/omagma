#!/usr/bin/env python3
"""Owned fixture PTYs: Markdown defaults, source/preview, recovery and send.

Runs only against synthetic providers in isolated homes/cache/terminals. Every
fixture submission requires the real TUI's explicit review and y confirmation.
No desktop window/input, credentials, real mailbox or live provider is used.
"""
from __future__ import annotations

import argparse
import base64
import copy
import hashlib
import json
from pathlib import Path
import tempfile
import traceback

from build_info import read_build_info
from terminal_cache import ProviderFixture
from terminal_integration import ACCOUNTS, Client, require
from terminal_mouse import click, point, start
from terminal_polish_compose import panel_text
from terminal_file_dialog import capture, rectangle
from terminal_pty import wait_saved_compose, send_review_ready

ORIGINAL = "ORIGINAL-MARKDOWN-MARKER\nLiteral **stars** and [unsafe](javascript:alert(1)).\nSecond original line.\n"
FILE_BYTES = b"\x00\xff\x80\r\n"


def direct_send_settings(directory):
    # These established cases verify the explicit rendered submission itself.
    # Separate grace cases retain the real ten-second default and cancellation.
    path = directory / "fixture-ui.json"
    path.write_text(json.dumps({"schema": 1, "sendGraceSeconds": 0}) + "\n")
    path.chmod(0o600)
    return ("--ui-file", str(path))


NEW_BODY = "# New heading 🌋\n\n**Bold new** body.\n\n- first\n  - child\n- second\n\n| Key | Value |\n| :--- | ---: |\n| Alpha | 42 |\n\n```zig\nconst count = 42; // <literal>\n```\n\nLiteral "


def fixture_setup(binary, directory):
    fixture = ProviderFixture(directory)
    for account in ACCOUNTS:
        message = next(value for value in fixture.data[account]["baseline"]["messages"] if value["id"] == "shared-msg-096")
        message["labelIds"] = ["INBOX", "UNREAD", "STARRED"]
        plain = copy.deepcopy(message["payload"])
        plain.update(partId="0", mimeType="text/plain", filename="", parts=[],
                     headers=[{"name": "Content-Type", "value": "text/plain; charset=utf-8"}],
                     body={"size": len(ORIGINAL.encode()), "data": base64.urlsafe_b64encode(ORIGINAL.encode()).decode().rstrip("=")})
        mixed = message["payload"]
        mixed.update(mimeType="multipart/mixed", body={"size": 0, "data": ""}, parts=[plain,
            {"partId": "1", "mimeType": "application/octet-stream", "filename": "original-fixture.bin",
             "headers": [{"name": "Content-Disposition", "value": "attachment; filename=original-fixture.bin"}],
             "body": {"size": len(FILE_BYTES), "data": base64.urlsafe_b64encode(FILE_BYTES).decode().rstrip("=")}}])
        for header in mixed["headers"]:
            if header["name"].lower() == "content-type":
                header["value"] = "multipart/mixed; boundary=markdown-original"
        fixture.stage(account, "baseline")
    with Client(binary, directory, extra=fixture.options()) as client:
        client.request("mail.refresh", limit=32, prefetchLimit=32)
        original = client.request("mail.read", messageId="shared-msg-096")
        require(original["bodyText"] == ORIGINAL and original["unread"], "expected an unread plain source")
    return fixture, original


def latest_draft(client):
    entries = client.request("draft.list")["drafts"]
    require(len(entries) == 1, "workflow unexpectedly created/replaced its draft identity")
    return client.request("draft.read", draftId=entries[0]["id"])


def paste(terminal, text):
    terminal.send(b"\x1b[200~" + text.encode() + b"\x1b[201~")


def normal(terminal):
    terminal.send(b"\x1b")
    terminal.gap(.08)


def wait_compose(terminal):
    terminal.until(lambda: "Compose" in terminal.text() and "Subject:" in terminal.text() and "Body:" in terminal.text())


def resize_compose(terminal, columns, rows):
    terminal.resize(columns, rows)
    clears = terminal.screen.full_physical_clears
    def ready():
        current = terminal.text()
        bounds = rectangle(terminal, "Compose ·", required=False)
        if (terminal.screen.full_physical_clears <= clears
                or bounds is None or bounds[0] != 0 or bounds[2:] != (2, terminal.rows - 5)
                or "Compose" not in terminal.screen.lines()[0]
                or "Subject:" not in current or "Body:" not in current
                or "Preview in browser" not in terminal.screen.lines()[-3]
                or "Continue in Gmail" not in terminal.screen.lines()[-3]
                or not terminal.screen.lines()[-4].startswith(("Message size", "MIME:"))
                or "Ctrl+S Review" not in terminal.screen.lines()[-2]):
            return False
        # Physical resize preserves old cells. The previous Compose/Body text
        # alone cannot prove the app has switched its width-dependent p action.
        if terminal.columns < 90:
            return bounds[1] == terminal.columns - 1
        return any(rectangle(terminal, title, required=False)
                   == (bounds[1] + 1, terminal.columns - 1, 2, terminal.rows - 5)
                   for title in ("Outgoing preview", "Draft preview", "Original message", "Plain-text alternative"))
    terminal.until(ready)


def rendered(terminal, literal):
    terminal.until(lambda: "Outgoing preview" in terminal.text() and literal in panel_text(terminal, "Outgoing preview"))
    return panel_text(terminal, "Outgoing preview")


def check_source(client, unread, sibling_unread=True):
    source = client.request("mail.read", messageId="shared-msg-096")
    require(source["unread"] is unread and ("UNREAD" in source["labels"]) is unread
            and {"INBOX", "STARRED"}.issubset(source["labels"]), "wrong read state or unrelated labels changed")
    sibling = client.request("mail.read", messageId="shared-msg-095")
    require(sibling["threadId"] == source["threadId"] and sibling["unread"] is sibling_unread and
            ("UNREAD" in sibling["labels"]) is sibling_unread, "wrong message was marked in the conversation")
    require(client.request("mail.read", ACCOUNTS[1], messageId="shared-msg-096")["unread"],
            "a reply marked another account's message")
    require(client.request("mail.read", ACCOUNTS[1], messageId="shared-msg-095")["unread"],
            "reply-all crossed account boundaries")


def confirm_and_check(terminal, client, expected_source, original, kind, expected_file, capture_dir):
    terminal.html_stage = f"{kind}: await complete rendered review"
    terminal.send(b"\x13")
    rendered_body = "Bold new body." if kind == "new" else f"{kind.title()} rendered body."
    raw_body = "**Bold new**" if kind == "new" else "Reply *rendered* body." if kind == "reply" else "Forward **rendered** body."
    # The guardian PTY can deliver one VT frame in several reads. Its first
    # account rows alone do not prove the old source pane has been repainted.
    terminal.until(lambda: "| Review send |" in terminal.screen.lines()[0]
                   and "Format: Markdown → HTML + plain text" in terminal.text()
                   and rendered_body in terminal.text() and raw_body not in terminal.text()
                   and "y Explicit send" in terminal.text() and send_review_ready(terminal))
    terminal.html_stage = f"{kind}: validate complete rendered review"
    saved = latest_draft(client)
    require(saved["bodyFormat"] == "markdown" and saved["bodyText"] == expected_source, "review changed Markdown source or interpretation")
    require("Markdown" in terminal.text() and "HTML + plain text" in terminal.text(), "review omitted actual outgoing format")
    if kind == "new":
        require("Bold new" in terminal.text() and "**Bold new**" not in terminal.text(), "send review showed raw source instead of rendered outgoing body")
    else:
        require(f"{kind.title()} rendered body." in terminal.text(), "send review omitted rendered new reply/forward prose")
    preview = client.request("draft.preview", draftId=saved["id"])
    capture(terminal, capture_dir, f"{kind}-review")
    require(client.request("cache.stats")["fixtureSends"] == 0, "mail was submitted before explicit confirmation")
    if kind != "new":
        check_source(client, True)
        require(saved.get("replySourceMessageId") == (original["id"] if kind == "reply" else None),
                "draft did not preserve the exact reply target")
    terminal.send(b"y")
    terminal.until(lambda: "Saved by mock provider" in terminal.text())
    if kind == "reply":
        terminal.until(lambda: not client.request("mail.read", messageId=original["id"])["unread"])
    if kind != "new":
        check_source(client, kind == "forward")
    history = client.request("history.operations")
    require(not client.request("operation.list")["operations"] and not history["nextCursor"]
            and len(history["items"]) == 1, "explicit confirmation did not retain exactly one applied fixture operation")
    applied = history["items"][0]
    require(applied["outcome"] == "applied" and applied["draftId"] == saved["id"]
            and client.request("operation.read", operationId=applied["id"]) == applied,
            "retained operation lost its exact source association or receipt")
    require(client.request("draft.read", draftId=saved["id"]) == saved,
            "submission changed the exact retained Markdown source")
    sent = client.request("mail.read", messageId=applied["messageId"])
    require(sent["bodyHtml"] == preview["bodyHtml"] and sent["bodyText"] == preview["plainText"], "rendered review/send alternatives differed")
    require(len(sent["attachments"]) == (1 if expected_file else 0), "submission changed genuine user attachment count")
    if expected_file:
        file = sent["attachments"][0]
        from terminal_ux_batch_files_contacts import attachment_bytes
        require(file["filename"] == expected_file and attachment_bytes(terminal.directory, file) == FILE_BYTES,
                "outgoing binary attachment changed filename or bytes")
    if kind == "reply":
        require(sent["threadId"] == original["threadId"] and sent["inReplyTo"] == original["messageId"], "reply submission lost original conversation headers")
    elif kind == "forward":
        require(sent["threadId"] != original["threadId"] and not sent["inReplyTo"] and not sent["references"], "forward joined the original conversation")
    require(client.request("cache.stats")["fixtureSends"] == 1, "submission was repeated")
    return terminal.finish(expected_sends=1)


def new_case(binary, directory, capture_dir=None):
    fixture, original = fixture_setup(binary, directory)
    attachment = directory / "new-fixture.bin"
    attachment.write_bytes(FILE_BYTES)
    terminal = start(binary, directory, fixture, extra=direct_send_settings(directory), columns=160, rows=42)
    try:
        terminal.until(lambda: "ORIGINAL-MARKDOWN-MARKER" in terminal.text())
        terminal.send(b"c")
        wait_compose(terminal)
        with Client(binary, directory, extra=fixture.options()) as client:
            fresh = latest_draft(client)
            require(fresh["bodyFormat"] == "markdown" and not fresh["bodyText"], "native new composer did not explicitly default to Markdown")
            terminal.send(b"ipeer@example.test\t\t\tMarkdown new fixture\t")
            paste(terminal, NEW_BODY)
            terminal.send(b"p")
            terminal.until(lambda: "Body: INSERT" in terminal.text() and "Literal p" in terminal.text())
            require("Outgoing preview" in terminal.text(), "printable p in INSERT switched away from outgoing preview")
            terminal.send(b"\x14")
            terminal.until(lambda: "Plain · Body:" in terminal.text() and "[Markdown Ctrl+T]" in terminal.text())
            normal(terminal)
            terminal.send(b"\x13")
            terminal.until(lambda: "Review send" in terminal.text() and "Format: Plain text" in terminal.text())
            plain = latest_draft(client)
            require(plain["bodyFormat"] == "plain" and plain["bodyText"] == NEW_BODY + "p", "Ctrl+T in INSERT changed source or was not persisted")
            normal(terminal)
            wait_compose(terminal)
            terminal.send(b"\x14")
            terminal.until(lambda: "MD · Body:" in terminal.text() and "[Plain Ctrl+T]" in terminal.text())
            html_panel = rendered(terminal, "Bold new")
            require("**Bold new**" not in html_panel and "const count = 42" in html_panel, "outgoing preview showed source markers or lost fenced code")
            capture(terminal, capture_dir, "new-source-and-outgoing-wide")
            # At narrow width, the actual preview is a temporary full pane.
            # Returning preserves the source field and insertion point.
            resize_compose(terminal, 80, 28)
            terminal.send(b"p")
            rendered(terminal, "Bold new")
            capture(terminal, capture_dir, "new-outgoing-narrow")
            terminal.send(b"jk")
            normal(terminal)
            wait_compose(terminal)
            resize_compose(terminal, 160, 42)
            terminal.send(b"i typed")
            terminal.until(lambda: "Literal p typed" in terminal.text())
            normal(terminal)
            terminal.send(b"A")
            terminal.until(lambda: "Attach file · local draft" in terminal.text() and "Path:" in terminal.text())
            terminal.send(str(attachment).encode() + b"\r")
            terminal.until(lambda: "Attachments 1" in terminal.text())
            wait_saved_compose(terminal, 1)
            result = confirm_and_check(terminal, client, NEW_BODY + "p typed", original, "new", attachment.name, capture_dir)
        return result
    except Exception:
        print(terminal.text())
        raise
    finally:
        terminal.close()


def conversation_case(binary, directory, kind, capture_dir=None):
    fixture, original = fixture_setup(binary, directory)
    terminal = start(binary, directory, fixture, extra=direct_send_settings(directory), columns=160, rows=42)
    try:
        terminal.until(lambda: "ORIGINAL-MARKDOWN-MARKER" in terminal.text())
        terminal.send(b"r" if kind == "reply" else b"f")
        if kind == "forward":
            terminal.until(lambda: "Forward · original format" in terminal.text()
                           and "[Text quote t]" in terminal.text()
                           and "[Attach original .eml e]" in terminal.text()
                           and "[Back Esc/q]" in terminal.text())
            terminal.send(b"t")
        wait_compose(terminal)
        with Client(binary, directory, extra=fixture.options()) as client:
            fresh = latest_draft(client)
            require(fresh["bodyFormat"] == "markdown", "native reply/forward composer did not default to Markdown")
            original_source = fresh["bodyText"]
            require("\\*\\*stars\\*\\*" in original_source, "literal original Markdown was not escaped in quote source")
            if kind == "reply":
                require(fresh["threadId"] == original["threadId"], "reply draft lost threading")
            else:
                require(not fresh["threadId"] and len(fresh["attachments"]) == 1, "forward draft lost independent conversation or original file")
            terminal.send(b"p")
            terminal.html_stage = f"{kind}: await original literal body"
            terminal.until(lambda: "Original message" in terminal.text()
                           and "Literal **stars**" in panel_text(terminal, "Original message"))
            require("Literal **stars**" in panel_text(terminal, "Original message"), "Original selector rendered or rewrote incoming literal Markdown")
            terminal.send(b"p")
            terminal.until(lambda: "Plain-text alternative" in terminal.text())
            terminal.send(b"p")
            rendered(terminal, "ORIGINAL-MARKDOWN-MARKER")
            capture(terminal, capture_dir, f"{kind}-source-and-outgoing-wide")
            if kind == "forward":
                terminal.send(b"iforward-peer@example.test")
                normal(terminal)
            # All actual field focus stops remain accessible with Tab.
            terminal.send(b"\t\t\t\ti")
            # Fresh reply/forward caret must already be above the quotation.
            prefix = "Reply *rendered* body.\n\n" if kind == "reply" else "Forward **rendered** body.\n\n"
            paste(terminal, prefix)
            terminal.until(lambda: "Body: INSERT" in terminal.text() and "rendered" in terminal.text())
            normal(terminal)
            result = confirm_and_check(terminal, client, prefix + original_source, original, kind, "original-fixture.bin" if kind == "forward" else None, capture_dir)
        return result
    except Exception:
        print(terminal.text())
        raise
    finally:
        terminal.close()


def reply_receipt_case(binary, directory, scenario):
    """Only a successful reply-all clears the original, even after a restart."""
    fixture, original = fixture_setup(binary, directory)
    delayed = scenario == "reply-all"
    extra = () if delayed else direct_send_settings(directory)
    if scenario in ("unknown-send", "rejected-mutation"):
        extra += ("--fixture-scenario", scenario)
    terminal = start(binary, directory, fixture, extra=extra, columns=160, rows=42)
    try:
        terminal.until(lambda: "ORIGINAL-MARKDOWN-MARKER" in terminal.text())
        if delayed:
            # Reply to the older card. The underlying inbox row still belongs
            # to 096 and reopening the draft later has no reader context.
            terminal.send(b"\r")
            terminal.until(lambda: "3/3 mails" in terminal.text())
            terminal.send(b"{")
            terminal.until(lambda: "▸ 2/3" in terminal.text())
            with Client(binary, directory, extra=fixture.options()) as client:
                original = client.request("mail.read", messageId="shared-msg-095")
        terminal.send(b"R")
        wait_compose(terminal)
        terminal.send(b"\t\t\t\ti")
        paste(terminal, "Thanks everyone.\n\n")
        terminal.until(lambda: "Thanks everyone." in terminal.text())
        normal(terminal)
        terminal.send(b"\x13")
        terminal.until(lambda: send_review_ready(terminal))
        if scenario == "missing-original":
            # The outgoing bytes are frozen. Lose only the original message
            # before the label change to exercise the second write failing.
            rows = fixture.data[ACCOUNTS[0]]["baseline"]["messages"]
            rows[:] = [row for row in rows if row["id"] != original["id"]]
            fixture.stage(ACCOUNTS[0], "baseline")
        terminal.send(b"y")
        if scenario == "missing-original":
            terminal.until(lambda: "Reply sent · marking the original as read was not confirmed" in terminal.text())
            with Client(binary, directory, extra=fixture.options()) as client:
                history = client.request("history.operations")["items"]
                require(len(history) == 1 and history[0]["outcome"] == "applied",
                        "read failure changed the settled reply")
            return terminal.finish(expected_sends=1)
        if delayed:
            terminal.until(lambda: "Sending in " in terminal.text() and "[Undo" in terminal.text())
            terminal.send(b"\x1a")
            terminal.until(lambda: "Send cancelled" in terminal.text())
        else:
            expected = "Outcome unknown" if scenario == "unknown-send" else "Submission rejected"
            terminal.until(lambda: expected in terminal.text())
        with Client(binary, directory, extra=fixture.options()) as client:
            check_source(client, True)
            saved = latest_draft(client)
            require(saved["replySourceMessageId"] == original["id"], "draft lost its reply target")
        cleanup = terminal.finish()
        if not delayed:
            return cleanup
    except Exception:
        print(terminal.text())
        raise
    finally:
        terminal.close()

    terminal = start(binary, directory, fixture, columns=160, rows=42)
    try:
        terminal.until(lambda: terminal.screen.locate("Drafts") is not None)
        click(terminal, *point(terminal, "Drafts"))
        terminal.until(lambda: "Drafts" in terminal.screen.lines()[0] and saved["subject"] in terminal.text())
        terminal.send(b"\r")
        wait_saved_compose(terminal)
        terminal.send(b"\x13")
        terminal.until(lambda: send_review_ready(terminal))
        terminal.send(b"y")
        terminal.until(lambda: "Sending in " in terminal.text() and "[Send now" in terminal.text())
        with Client(binary, directory, extra=fixture.options()) as client:
            check_source(client, True)
            terminal.send(b"\x13")
            terminal.until(lambda: "Sent to " in terminal.text())
            terminal.until(lambda: not client.request("mail.read", messageId=original["id"])["unread"])
            check_source(client, True, sibling_unread=False)
        return terminal.finish(expected_sends=1)
    except Exception:
        print(terminal.text())
        raise
    finally:
        terminal.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    cases = ("new", "reply", "forward", "reply-all", "unknown-send", "rejected-mutation", "missing-original")
    parser.add_argument("--case", choices=("all", *cases), default="all")
    parser.add_argument("--receipt", type=Path)
    parser.add_argument("--capture-dir", type=Path, help="Optional synthetic current-cell JSON/SVG/PNG captures")
    args = parser.parse_args()
    binary = args.binary.resolve()
    digest = hashlib.sha256(binary.read_bytes()).hexdigest()
    receipt = {"schemaVersion": 1, "suite": "terminal-markdown-compose", "synthetic": True, "liveProviderWrites": 0,
               "binarySha256": digest, **read_build_info(binary, None), "cases": []}
    def save():
        if args.receipt:
            args.receipt.parent.mkdir(parents=True, exist_ok=True)
            args.receipt.write_text(json.dumps(receipt, indent=2) + "\n")
    with tempfile.TemporaryDirectory(prefix="omagma-markdown-compose-") as temporary:
        for name in cases:
            if args.case not in ("all", name):
                continue
            directory = Path(temporary) / name
            directory.mkdir(mode=0o700)
            try:
                if name == "new":
                    cleanup = new_case(binary, directory, args.capture_dir)
                elif name in ("reply", "forward"):
                    cleanup = conversation_case(binary, directory, name, args.capture_dir)
                else:
                    cleanup = reply_receipt_case(binary, directory, name)
            except Exception:
                receipt["cases"].append({"name": name, "status": "failed", "traceback": traceback.format_exc()})
                save()
                raise
            receipt["cases"].append({"name": name, "status": "passed", **cleanup})
            save()
            print(f"PASS Markdown TUI {name}: native defaults, source/rendered preview and explicit fixture confirmation")
    require(hashlib.sha256(binary.read_bytes()).hexdigest() == digest, "tested binary changed during the suite")
    receipt["binaryUnchanged"] = True
    save()


if __name__ == "__main__":
    main()
