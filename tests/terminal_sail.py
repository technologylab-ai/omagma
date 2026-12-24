#!/usr/bin/env python3
"""Exercise the native Sail client against a fictional loopback mailbox.

Run with the cooperative host lock. OpenSSL checks the two kinds of Ed25519
signatures independently. No private device key is read by this fixture.
"""
from __future__ import annotations

import argparse
import base64
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import re
import resource
import secrets
import shutil
import struct
import subprocess
import tempfile
import threading
import time

if not __debug__:
    raise RuntimeError("Run acceptance checks without Python optimization")

ACCOUNT = "alex@example.test"
REPLY = "reply@example.test"
GMAIL = "other@example.test"
CONTACTS = [dict(name="Ada Example", address="ada@example.test"),
            dict(name="Zoë Example", address="zoe@example.test")]
HEX = re.compile("[0-9a-f]{64}")
FOLDERS = ("inbox", "starred", "review", "junk", "drafts", "outbox", "sent")
ROLES = ("to", "cc", "bcc")


def sha(data):
    return hashlib.sha256(data).digest()


def source_digest(request):
    extended = "cc" in request
    data = b"sail/terminal-source/v2\0" if extended else b"sail/terminal-source/v1\0"
    data += struct.pack("<Q", int(request.get("replyToId") or 0))
    roles = ROLES if extended else ("to",)
    for value in (ACCOUNT, *(request[role] for role in roles), request["subject"], request["format"], request["body"]):
        raw = value.encode()
        data += struct.pack("<Q", len(raw)) + raw
    return sha(data)


def destinations(request):
    entries = [dict(role=role, address=address, delivery="draft", attempts=0)
               for role in ROLES if request.get(role) for address in request[role].split(",")]
    assert 1 <= len(entries) <= 32
    for row in entries:
        address = row["address"]
        assert address.isascii() and len(address) <= 254 and re.fullmatch(r'[^@<>\s",]+@[^@<>\s",]+', address)
    assert len({row["address"].lower() for row in entries}) == len(entries)
    expected = {"operation", "to", "subject", "format", "body"}
    if len(entries) != 1 or entries[0]["role"] != "to":
        expected.update(("cc", "bcc"))
    assert set(request) - {"replyToId"} == expected
    return entries


def partial_delivery(message):
    message["delivery"] = "partial"
    for row in message["recipients"]:
        row.update(delivery="rejected" if row["role"] == "cc" else "delivered", attempts=1)


def incoming(index):
    address = ACCOUNT if index == 34 else "ada@example.test"
    sender = "Alex Example" if index == 34 else "Ada Example"
    subject = {35: "Lunch in Vienna", 36: "Review newsletter"}.get(index, f"Sail note {index:02}")
    text = "Meet at noon by the river." if index == 35 else f"Fictional message {index}."
    summary = dict(id=str(index), subject=subject, sender=f"{sender} <{address}>", snippet=text,
                   date="2026-04-07T10:00:00Z", unread=True, starred=False, hasAttachment=False,
                   folder="review" if index == 36 else "inbox")
    source = {35: "replyTo", 33: "manual"}.get(index, "from")
    target = {35: REPLY, 33: ""}.get(index, address)
    return dict(summary=summary, to=ACCOUNT, body=text, plain=text, format="plain", quotable=index != 32,
                reply={"from": address, "address": target, "source": source}, thread="", attachments=[],
                localCopy=False, screening="", senderCheck=None, delivery=None)


class Mailbox:
    def __init__(self, root, openssl, env):
        self.root, self.openssl, self.env = root, openssl, env
        self.messages = {str(i): incoming(i) for i in range(1, 37)}
        self.nonces, self.operations = {}, {}
        self.calls, self.releases = [], []
        self.active = self.can_send = self.self_trial = self.drop_receipt = False
        self.mismatch = False
        self.legacy_receipt = False
        self.failure = None

    def pair(self, public):
        assert HEX.fullmatch(public)
        self.public = public
        # Public Ed25519 SubjectPublicKeyInfo, followed by the raw 32-byte key.
        (self.root / "public.der").write_bytes(bytes.fromhex("302a300506032b6570032100" + public))
        self.active = True

    def verify(self, message, signature):
        assert len(signature) == 64
        (self.root / "signed").write_bytes(message)
        (self.root / "signature").write_bytes(signature)
        subprocess.run([self.openssl, "pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER",
                        "-inkey", "public.der", "-in", "signed", "-sigfile", "signature"],
                       env=self.env, cwd=self.root, timeout=5, capture_output=True, check=True)

    def verify_request(self, path, headers, body):
        proof = headers["Signature-Input"]
        nonce = re.search(r';nonce="([0-9a-f]{64})"', proof).group(1)
        assert time.monotonic() < self.nonces.pop(nonce)
        digest = "sha-256=:" + base64.b64encode(sha(body)).decode() + ":"
        params = ('("@method" "@target-uri" "content-digest" "x-sail-account");'
                  f'keyid="{self.public}";nonce="{nonce}";alg="ed25519";tag="sail-v1"')
        assert proof == "sail=" + params and headers["Content-Digest"] == digest
        assert headers["X-Sail-Account"] == ACCOUNT
        signed = (f'"@method": POST\n"@target-uri": {self.origin}{path}\n'
                  f'"content-digest": {digest}\n"x-sail-account": {ACCOUNT}\n'
                  f'"@signature-params": {params}')
        signature = re.fullmatch(r"sail=:([A-Za-z0-9+/]{86}==):", headers["Signature"]).group(1)
        self.verify(signed.encode(), base64.b64decode(signature, validate=True))

    def folder(self, name):
        assert name in FOLDERS
        rows = [m["summary"] for m in self.messages.values()]
        return sorted((row for row in rows if (row["starred"] if name == "starred" else row["folder"] == name)),
                      key=lambda row: int(row["id"]), reverse=True)

    def prepare(self, request):
        assert self.can_send and HEX.fullmatch(request["operation"])
        entries = destinations(request)
        assert not self.self_trial or [row["address"] for row in entries] == [ACCOUNT]
        assert request["format"] in ("plain", "markdown") and len(request["body"].encode()) <= 32768
        op = request["operation"]
        if op not in self.operations:
            identity = str(len(self.messages) + 1)
            now = int(time.time())
            source = source_digest(request)
            fields = sha(source + bytes.fromhex(op)) + struct.pack("<QQ", now, now + 5 * 86400) + sha(b"fixture-pin")
            receipt = dict(id=identity, delivery="draft", accepted=False, sourceDigest=source.hex(),
                           permissionDigest=sha(b"fixture-delegation").hex(), fields=fields.hex())
            self.operations[op] = (request, receipt)
            summary = dict(id=identity, subject=request["subject"], sender=entries[0]["address"],
                           firstRole=entries[0]["role"], snippet="Saved note",
                           date="2026-04-07T10:15:00Z", unread=False, starred=False, hasAttachment=False, folder="drafts")
            self.messages[identity] = dict(summary=summary, to=request["to"], body=request["body"],
                                           plain=request["body"], format=request["format"], quotable=True,
                                           reply=None, attachments=[], thread="", delivery="draft")
            if "cc" in request:
                self.messages[identity].update(cc=request["cc"], bcc=request["bcc"], recipients=entries)
        original, receipt = self.operations[op]
        assert original == request, "A retry changed the reviewed draft"
        if self.mismatch:
            return dict(receipt, sourceDigest="00" * 32)
        if self.legacy_receipt:
            # A server recognizing only the single To field cannot confirm
            # a reviewed message that also includes Cc and Bcc.
            legacy = {key: value for key, value in request.items() if key not in ("cc", "bcc")}
            return dict(receipt, sourceDigest=source_digest(legacy).hex())
        return receipt

    def release(self, request):
        original, receipt = self.operations[request["operation"]]
        assert self.can_send and not receipt["accepted"], "Repeated or unauthorized terminal release"
        assert request["id"] == receipt["id"] and request["fields"] == receipt["fields"]
        assert request.get("replyToId") == original.get("replyToId")
        assert re.fullmatch("[0-9a-f]{128}", request["signature"])
        signed = (b"sail/terminal-send/v1\0" + bytes.fromhex(receipt["fields"]) +
                  bytes.fromhex(receipt["permissionDigest"]) + source_digest(original))
        self.verify(signed, bytes.fromhex(request["signature"]))
        self.releases.append(original)
        receipt.update(accepted=True, delivery="signing", fields=None)
        message = self.messages[receipt["id"]]
        message["summary"]["folder"] = "outbox"
        message["delivery"] = "signing"
        for row in message.get("recipients", []):
            row["delivery"] = "signing"
        if original["subject"] == "Picnic plans":
            partial_delivery(message)
        if self.drop_receipt:
            self.drop_receipt = False
            return None  # The message was accepted, but the client never received a receipt.
        return receipt

    def answer(self, op, data):
        if op == "account":
            return dict(account=ACCOUNT, reviewOrigin=None, canSend=self.can_send, selfTrial=self.self_trial)
        if op == "counts":
            return {folder: min(51, len(self.folder(folder))) for folder in FOLDERS}
        if op == "list":
            limit = data["limit"]
            assert 1 <= limit <= 50
            before, after = int(data.get("before") or 0), int(data.get("after") or 0)
            rows = [row for row in self.folder(data["folder"])
                    if after < int(row["id"]) and (not before or int(row["id"]) < before)]
            return dict(messages=rows[:limit])
        if op == "contacts":
            return dict(contacts=CONTACTS)
        if op == "prepare":
            return self.prepare(data)
        if op == "release":
            return self.release(data)
        row = self.messages[data["id"]]
        summary = row["summary"]
        if op in ("read", "peek"):
            if op == "read":
                summary["unread"] = False
            return row
        if op == "headers":
            return dict(headers=f"To: {ACCOUNT}\r\nFrom: {summary['sender']}\r\nReply-To: {REPLY}")
        if op == "delivery":
            result = dict(folder=summary["folder"], delivery=row["delivery"])
            if "recipients" in row:
                result["recipients"] = row["recipients"]
            return result
        field = {"mark": "unread", "star": "starred", "move": "folder"}[op]
        assert data[field] in ("inbox", "review", "junk") if op == "move" else type(data[field]) is bool
        summary[field] = data[field]
        return dict(ok=True)

    def handle(self, path, headers, body):
        assert headers["Host"] == self.authority and headers["Origin"] == self.origin
        assert headers["Content-Type"] == "application/json" and headers["X-Sail"] == "1"
        assert "Cookie" not in headers and "Authorization" not in headers
        op = re.fullmatch("/native/v1/([a-z]+)", path).group(1)
        data = json.loads(body)
        self.calls.append((op, data))
        if op == "challenge":
            assert data == dict(account=ACCOUNT, publicKey=self.public)
            if not self.active:
                return 401, dict(error="Pair this terminal")
            nonce = secrets.token_hex(32)
            self.nonces[nonce] = time.monotonic() + 60
            return 200, dict(nonce=nonce)
        assert self.active
        self.verify_request(path, headers, body)
        return 200, self.answer(op, data)


class Handler(BaseHTTPRequestHandler):
    timeout = 10

    def log_message(self, *_):
        pass

    def do_POST(self):
        mailbox = self.server.mailbox
        try:
            length = int(self.headers["Content-Length"])
            assert 2 <= length <= 208 * 1024
            status, reply = mailbox.handle(self.path, self.headers, self.rfile.read(length))
        except Exception as exc:
            mailbox.failure = exc
            status, reply = 500, dict(error="Check the test server")
        if reply is None:
            self.close_connection = True
            return
        raw = json.dumps(reply, ensure_ascii=False).encode()
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
        except (BrokenPipeError, ConnectionResetError):
            pass  # The TUI may cancel a preview when the selection changes.


@contextmanager
def serve(mailbox, tls=None):
    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        server.mailbox = mailbox
        if tls is None:
            mailbox.authority = f"localhost:{server.server_port}"
            mailbox.origin = "http://" + mailbox.authority
        else:
            server.socket = tls.wrap_socket(server.socket, server_side=True)
            mailbox.authority = f"mail.example.test:{server.server_port}"
            mailbox.origin = "https://" + mailbox.authority
        worker = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": .025})
        worker.start()
        try:
            yield
        finally:
            server.shutdown()
            worker.join(timeout=5)
            assert not worker.is_alive()
            if mailbox.failure is not None:
                raise mailbox.failure


class CLI:
    """Restart for every command, including after a lost release receipt."""
    def __init__(self, binary, env, root, origin, mixed):
        self.binary, self.env, self.root = binary, env, root
        self.config = root / "config.json"
        self.credentials = root / "credentials"
        accounts = [dict(provider="sail", address=ACCOUNT, sailOrigin=origin, senderName="Alex Example")]
        if mixed:
            accounts.append(dict(address=GMAIL, profile="Fictional profile"))
        browser = root / "browser"
        browser.write_text('#!/bin/sh\n: > "$HOME/browser-attempted"\nexit 1\n')
        browser.chmod(0o700)
        self.config.write_text(json.dumps(dict(accounts=accounts, chrome=str(browser), credentialStore="file",
                                                credentialDirectory=str(self.credentials))))
        self.config.chmod(0o600)

    def call(self, cmd, *, error=None, one_shot=False, fixtures=False, account=ACCOUNT, **params):
        if one_shot:
            argv = [*cmd.split("."), "--account", account]
            if params:
                assert set(params) == {"messageId"}
                argv.extend(["--message-id", params["messageId"]])
            body = b""
        else:
            argv = ["cli"]
            request = dict(id="test", cmd=cmd, **params)
            if account is not None:
                request["account"] = account
            body = (json.dumps(request, ensure_ascii=False) + "\n").encode()
        if fixtures:
            argv.append("--fixtures")
        result = subprocess.run([self.binary, *argv, "--config", self.config], input=body,
                                capture_output=True, timeout=15, cwd=self.root, env=self.env)
        assert not (Path(self.env["HOME"]) / "browser-attempted").exists()
        assert len(result.stdout.splitlines()) == 1, (cmd, result.returncode, result.stderr[:240])
        frame = json.loads(result.stdout)
        assert frame.get("version") == 1 and (one_shot or frame.get("id") == "test")
        if account:
            assert frame["account"] == account
        assert frame["ok"] is (error is None), (cmd, error, frame.get("error"))
        assert (result.returncode != 0) == (one_shot and error is not None), (cmd, result.returncode)
        if error is not None:
            assert frame["error"]["code"] == error, (cmd, error, frame["error"])
            return
        return frame["data"]

    def reviewed(self, draft, operation):
        saved = self.call("draft.read", draftId=draft["id"])
        assert saved["bodyText"] == draft["bodyText"] and saved["subject"] == draft["subject"]
        preview = self.call("draft.preview", draftId=draft["id"])
        assert preview["bodyText"] == draft["bodyText"]
        args = dict(draftId=draft["id"], operationId=operation)
        measure = self.call("draft.measure", **args)
        assert measure["sendable"] and measure["bytes"] == len(draft["bodyText"].encode())
        assert HEX.fullmatch(measure["contentDigest"])
        args["expectedContentDigest"] = measure["contentDigest"]
        plan = self.call("draft.send", **args, dryRun=True)
        assert plan["dryRun"] and plan["status"] == "planned" and plan["contentDigest"] == measure["contentDigest"]
        for role in ROLES:
            assert plan[role] == saved[role]
        return args


def setup(cli, mailbox, mixed):
    call = cli.call
    accounts = call("accounts.list", account=None)["accounts"]
    assert accounts[0]["address"] == ACCOUNT and accounts[0]["provider"] == "sail"
    if mixed:
        assert len(accounts) == 2 and accounts[1]["address"] == GMAIL
        call("sail.status", account=GMAIL, error="SailAccountRequired")
    call("sail.status", error="SailPairingRequired")
    call("sail.pair", fixtures=True, error="SailUnsupported")
    assert not cli.credentials.exists()
    pairing = call("sail.pair", one_shot=True)
    assert pairing["origin"] == mailbox.origin
    assert call("sail.pair")["publicKey"] == pairing["publicKey"]
    credential, = cli.credentials.rglob("*.token")
    assert credential.stat().st_mode & 0o777 == 0o600
    mailbox.pair(pairing["publicKey"])
    call("mail.list", fixtures=True, error="SailUnsupported")
    call("mail.list", cacheOnly=True, error="SailUnsupported")
    call("auth.status", error="SailUnsupported")
    assert not mailbox.calls
    assert call("sail.status", one_shot=True) == dict(account=ACCOUNT, canSend=False, selfTrial=False)


def mailbox_checks(cli, mailbox):
    call = cli.call
    counts = call("sail.counts")
    assert counts["inbox"] == 35 and counts["review"] == 1
    first = call("mail.list", label="INBOX", limit=32)
    second = call("mail.list", label="INBOX", limit=32, cursor=first["nextCursor"])
    assert len(first["messages"]) == 32 and not second.get("nextCursor")
    assert [int(r["id"]) for r in first["messages"] + second["messages"]] == list(range(35, 0, -1))
    narrow = call("mail.list", label="INBOX", limit=1, fields=["id", "subject"])
    assert narrow["messages"] == [dict(id="35", subject="Lunch in Vienna")]
    preview = call("sail.peek", messageId="35")
    assert preview["unread"] and preview["subject"] == "Lunch in Vienna"
    assert preview["from"]["address"] == "ada@example.test" and preview["replyTo"][0]["address"] == REPLY
    headers = call("sail.headers", messageId="35")["headers"]
    assert f"To: {ACCOUNT}" in headers and f"Reply-To: {REPLY}" in headers
    row = mailbox.messages["35"]["summary"]
    assert row["unread"]
    message = call("mail.read", messageId="35")
    assert row["unread"] and message["unread"] and "Meet at noon" in message["bodyText"]
    assert call("mail.thread", threadId="35")["messages"][0]["id"] == "35"
    assert call("mail.read", messageId="35", fields=["id"]) == dict(id="35")
    call("sail.open", messageId="35", fields=["id"], error="UnknownField")
    assert row["unread"]
    opened = call("sail.open", messageId="35")
    assert not row["unread"] and not opened["unread"]
    assert call("mail.mark", messageId="35", unread=True)["ok"] and row["unread"]
    assert call("mail.mark", messageId="35", starred=True)["ok"] and row["starred"]
    assert call("mail.list", label="STARRED")["messages"][0]["id"] == "35"
    for folder in ("review", "junk", "inbox"):
        assert call("sail.move", messageId="35", folder=folder)["ok"] and row["folder"] == folder
    contacts = call("contacts.list", limit=1)
    assert contacts["contacts"][0]["emails"][0]["address"] == CONTACTS[0]["address"]
    zoe, = call("contacts.list", limit=1, cursor=contacts["nextCursor"])["contacts"]
    assert zoe["name"] == "Zoë Example"
    assert call("contacts.search", query="zoe@")["contacts"] == [zoe]
    assert not call("mail.reply", messageId="33")["to"]
    assert call("mail.reply", messageId="34")["to"][0]["address"] == ACCOUNT
    incomplete = call("mail.reply", messageId="32", bodyText="No quote")
    assert incomplete["bodyText"] == "No quote" and incomplete["quoteOmitted"] == "incomplete"
    assert not mailbox.releases


def local_checks(cli, mailbox):
    call = cli.call
    before = len(mailbox.calls)
    original = dict(to=[ACCOUNT], subject="Reviewed once", bodyText="Written locally")
    draft = call("draft.create", draft=original)
    args = cli.reviewed(draft, "terminal-edits")
    call("draft.send", draftId=draft["id"], operationId="missing-review", error="SailReviewRequired")
    copy = call("draft.create", draft=original)
    call("draft.send", **dict(args, draftId=copy["id"]), error="ReviewedDraftChanged")
    plan = call("draft.send", draftId=draft["id"], operationId="terminal-edits", dryRun=True)
    assert plan["contentDigest"] == args["expectedContentDigest"]
    # Simulate another terminal saving a changed recipient or message after review.
    for fields in (dict(to=[REPLY]), dict(cc=[REPLY]), dict(bcc=[REPLY]), dict(subject="Changed"), dict(bodyText="Extra line"),
                   dict(bodyFormat="markdown")):
        call("draft.update", draftId=draft["id"], replace=True, draft=dict(original, **fields))
        call("draft.send", **args, error="ReviewedDraftChanged")
    # Byte limits count the source, including multibyte text, before any provider I/O.
    boundary = dict(original, bodyText="é" * 16384, subject="é" * 100)
    ok = call("mail.send", operationId="boundary", draft=boundary, dryRun=True)
    assert ok["sendable"] and ok["bytes"] == ok["maxBytes"] == 32768
    for fields, code in ((dict(bodyText=boundary["bodyText"] + "."), "SailTooLarge"),
                         (dict(subject=boundary["subject"] + "."), "SailInvalidSubject"),
                         (dict(to=[]), "MissingRecipient"),
                         (dict(to=[ACCOUNT, ACCOUNT.upper()]), "SailDuplicateRecipient"),
                         (dict(to=f"{ACCOUNT}, {ACCOUNT}"), "SailDuplicateRecipient"),
                         (dict(cc=[ACCOUNT.upper()]), "SailDuplicateRecipient"),
                         (dict(cc=[REPLY], bcc=[REPLY.upper()]), "SailDuplicateRecipient"),
                         (dict(bcc=["café@example.test"]), "SailInvalidRecipient"),
                         (dict(to=[f"u{i}@example.test" for i in range(31)], cc=[ACCOUNT], bcc=[REPLY]), "SailTooManyRecipients")):
        call("mail.send", operationId="local-check", draft=dict(original, **fields), error=code)
    call("draft.open-preview", draftId=draft["id"], error="SailUnsupported")
    assert len(mailbox.calls) == before
    # The same address at a different origin must start with an empty local
    # store and no key. Restore the original and make sure its data is intact.
    config = json.loads(cli.config.read_bytes())
    other = json.loads(cli.config.read_bytes())
    other["accounts"][0]["sailOrigin"] = "https://other.example.test"
    cli.config.write_text(json.dumps(other))
    try:
        assert not call("draft.list")["drafts"]
        call("draft.read", draftId=draft["id"], error="DraftNotFound")
        call("sail.status", error="SailPairingRequired")
        assert call("sail.pair")["publicKey"] != mailbox.public
    finally:
        cli.config.write_text(json.dumps(config))
    assert call("sail.pair")["publicKey"] == mailbox.public
    assert call("draft.read", draftId=draft["id"])["bodyFormat"] == "markdown"
    assert len(mailbox.calls) == before


def send_checks(cli, mailbox):
    call = cli.call
    draft = call("mail.reply", messageId="35", bodyText="**Thanks** from Zürich!", bodyFormat="markdown")
    assert draft["to"][0]["address"] == REPLY and draft["replySourceMessageId"] == "35"
    assert draft["subject"] == "Re: Lunch in Vienna" and "\n> Meet at noon" in draft["bodyText"]
    assert "<strong>Thanks</strong>" in call("draft.preview", draftId=draft["id"])["bodyHtml"]
    prior = len(mailbox.calls)
    args = cli.reviewed(draft, "terminal-reply")
    call("draft.send", **dict(args, expectedContentDigest="0" * 64), error="ReviewedDraftChanged")
    assert len(mailbox.calls) == prior, "Local review contacted the provider"
    call("draft.send", **args, error="SailSendPermissionRequired")
    assert not mailbox.operations
    mailbox.can_send = True
    mailbox.self_trial = True
    status = call("sail.status")
    assert status["canSend"] and status["selfTrial"]
    call("draft.send", **args, error="SailTrialRecipient")
    assert not mailbox.operations
    mailbox.self_trial = False
    mailbox.mismatch = True
    call("draft.send", **args, error="SailSourceMismatch")
    assert not mailbox.releases
    mailbox.mismatch = False
    result = call("draft.send", **args)
    assert result["outcome"] == "applied" and result["operationId"] == args["operationId"]
    sent, = mailbox.releases
    assert sent["to"] == REPLY and sent["replyToId"] == "35" and sent["body"] == draft["bodyText"]
    assert sent["format"] == "markdown" and sent["operation"] == sha(b"terminal-reply").hex()
    assert call("sail.delivery", messageId=result["messageId"]) == dict(folder="outbox", delivery="signing")
    assert call("sail.counts")["sent"] == 0
    assert draft["id"] not in [row["id"] for row in call("draft.list")["drafts"]]

    # Lose the HTTP response after the fixture durably accepted the message.
    # A new command with the original operation can recover that receipt.
    mailbox.self_trial = True
    note = dict(to=[ACCOUNT], subject="Receipt recovery", bodyText="Hello again", bodyFormat="plain")
    draft = call("draft.create", draft=note)
    args = cli.reviewed(draft, "terminal-receipt")
    mailbox.drop_receipt = True
    lost = call("draft.send", **args)
    assert lost["outcome"] == "unknown" and lost["operationId"] == args["operationId"]
    assert len(mailbox.releases) == 2 and not mailbox.drop_receipt
    assert mailbox.releases[-1]["to"] == ACCOUNT and not mailbox.releases[-1].get("replyToId")
    prior = len(mailbox.calls)
    call("draft.send", **dict(args, operationId="different-operation"), error="UnknownOutcome")
    assert len(mailbox.calls) == prior
    settled = call("draft.send", **args)
    assert settled["outcome"] == "applied" and settled["messageId"] == lost["messageId"]
    assert [op for op, _ in mailbox.calls[prior:] if op != "challenge"] == ["account", "prepare"]
    assert len(mailbox.releases) == 2 and len(mailbox.operations) == 2
    assert call("draft.send", **args)["messageId"] == settled["messageId"]
    assert len(mailbox.releases) == 2
    direct = dict(operationId="terminal-direct", draft=dict(note, bodyText="From the CLI"))
    before = call("draft.list")["drafts"]
    mailbox.mismatch = True
    for _ in range(2):
        call("mail.send", **direct, error="SailSourceMismatch")
    assert call("draft.list")["drafts"] == before and len(mailbox.releases) == 2
    mailbox.mismatch = False
    posted = call("mail.send", **direct)
    assert posted["outcome"] == "applied" and len(mailbox.releases) == 3
    assert call("mail.send", **direct)["messageId"] == posted["messageId"]
    assert call("draft.list")["drafts"] == before
    call("mail.send", operationId=direct["operationId"], draft=note, error="OperationConflict")
    assert len(mailbox.releases) == 3
    group_checks(cli, mailbox)
    mailbox.active = False
    call("sail.status", one_shot=True, error="SailPairingRequired")
    call("mail.list", error="SailPairingRequired")


def group_checks(cli, mailbox):
    call = cli.call
    before = len(mailbox.releases)
    assert mailbox.self_trial
    for role in ("cc", "bcc"):
        call("mail.send", operationId=f"trial-{role}", draft={"to": [ACCOUNT], role: [REPLY], "subject": "Trial",
                                                            "bodyText": "Check every role."}, error="SailTrialRecipient")
    assert len(mailbox.releases) == before
    for role in ("cc", "bcc"):
        posted = call("mail.send", operationId=f"self-{role}", draft={role: [ACCOUNT], "subject": "Self only",
                                                                     "bodyText": "No To address."})
        assert posted["outcome"] == "applied"
        item = call("sail.peek", messageId=posted["messageId"])
        row = call("mail.list", label="OUTBOX", limit=1)["messages"][0]
        assert row["id"] == posted["messageId"] and row["to"] == []
        assert [addr["address"] for addr in row[role]] == [ACCOUNT]
        assert item["to"] == [] and [row["address"] for row in item[role]] == [ACCOUNT]
        assert item["recipients"] == [dict(role=role, address=ACCOUNT, delivery="signing", attempts=0)]
        sent = mailbox.releases[-1]
        assert sent["to"] == "" and sent[role] == ACCOUNT
    mailbox.self_trial = False

    # A reply expands to a list. A single-To digest from an old server must
    # never authorize this envelope. A lost receipt must never send it twice.
    reply = call("mail.reply", messageId="35", bodyText="**Lunch tomorrow**", bodyFormat="markdown")
    updated = call("draft.patch", draftId=reply["id"], set=dict(
        cc='"Example, Ada" <ada@example.test>, zoe@example.test',
        bcc=[dict(address="ben@example.test", name="Ben")]))
    args = cli.reviewed(updated, "group-reply")
    assert updated["replySourceMessageId"] == "35"
    prior = len(mailbox.releases)
    mailbox.legacy_receipt = True
    call("draft.send", **args, error="SailSourceMismatch")
    assert len(mailbox.releases) == prior
    mailbox.legacy_receipt = False
    mailbox.drop_receipt = True
    lost = call("draft.send", **args)
    assert lost["outcome"] == "unknown"
    sent = mailbox.releases[-1]
    assert sent["to"] == REPLY and sent["cc"] == "ada@example.test,zoe@example.test"
    assert sent["bcc"] == "ben@example.test" and sent["replyToId"] == "35"
    call("draft.send", **dict(args, operationId="different-group"), error="UnknownOutcome")
    receipt = call("draft.send", **args)
    assert receipt["outcome"] == "applied" and receipt["messageId"] == lost["messageId"]
    assert len(mailbox.releases) == prior + 1
    identity = receipt["messageId"]
    message = mailbox.messages[identity]
    partial_delivery(message)
    status = call("sail.delivery", messageId=identity)
    assert status == dict(folder="outbox", delivery="partial", recipients=message["recipients"])
    read = call("mail.read", messageId=identity)
    assert read["recipients"] == status["recipients"] and read["delivery"] == "partial"
    assert call("mail.thread", threadId=identity)["messages"][0]["recipients"] == read["recipients"]
    # This array belongs to one item. A projection must not return the
    # message body or the Bcc list merely because recipients are present.
    for cmd in ("mail.read", "sail.peek"):
        assert call(cmd, messageId=identity, fields=["id"]) == dict(id=identity)
        assert call(cmd, messageId=identity, fields=["recipients"]) == dict(recipients=read["recipients"])
    assert call("sail.delivery", messageId=identity, fields=["delivery"]) == dict(delivery="partial")
    assert call("sail.delivery", one_shot=True, messageId=identity) == status
    assert call("sail.peek", one_shot=True, messageId=identity)["recipients"] == read["recipients"]
    for role in ROLES:
        assert [addr["address"] for addr in read[role]] == sent[role].split(",")
    assert call("draft.send", **args)["messageId"] == identity and len(mailbox.releases) == prior + 1

    # Never present a state against the wrong mailbox or silently drop a
    # field when the response is inconsistent.
    original = message["bcc"]
    message["bcc"] = "other@example.test"
    call("sail.peek", messageId=identity, error="SailInvalidResponse")
    message["bcc"] = original
    message["recipients"][-1]["attempts"] = -1
    call("sail.delivery", messageId=identity, error="SailInvalidResponse")
    message["recipients"][-1]["attempts"] = 1

    # Thirty-two ordinary long addresses produce a status response larger
    # than the original 4 KiB used by the single-recipient client.
    domain = ".".join(["y" * 60, "z" * 60, "example", "test"])
    group = [f"person{i}@{domain}" for i in range(32)]
    draft = dict(to=group, subject="Whole group", bodyText="One submission for all.")
    direct = dict(operationId="group-32", draft=draft)
    plan = call("mail.send", **direct, dryRun=True)
    assert plan["sendable"] and len(plan["to"]) == len(group)
    receipt = call("mail.send", **direct, expectedContentDigest=plan["contentDigest"])
    assert receipt["outcome"] == "applied"
    outgoing = mailbox.releases[-1]
    assert outgoing["to"] == ",".join(group) and outgoing["cc"] == outgoing["bcc"] == ""
    identity = receipt["messageId"]
    item = mailbox.messages[identity]
    item.update(delivery="delivered")
    item["summary"]["folder"] = "sent"
    for entry in item["recipients"]:
        entry.update(delivery="delivered", attempts=1)
    delivered = call("sail.delivery", messageId=identity)
    assert delivered["folder"] == "sent" and delivered["delivery"] == "delivered"
    assert [entry["address"] for entry in delivered["recipients"]] == group
    assert [entry["address"] for entry in call("sail.peek", messageId=identity)["to"]] == group

    # One-shot CLI arguments must preserve every occurrence, even when
    # roles are interleaved or a display name contains a quoted comma.
    flags = ["--to", '"Example, Lee" <lee@example.test>', "--bcc", "one@example.test",
             "--cc", "jo@example.test", "--to", "pat@example.test, max@example.test",
             "--bcc", "two@example.test", "--cc", "ari@example.test"]
    def one_shot(*parts):
        return subprocess.run([cli.binary, "mail", "send", "--account", ACCOUNT, "--config", cli.config,
                               "--subject", "One list", "--body", "Check every address.",
                               "--operation-id", "repeat-flags", *parts], input=b"", capture_output=True,
                              timeout=15, cwd=cli.root, env=cli.env)

    before = len(mailbox.releases)
    for bad in (["--to", "same@example.test", "--to", "SAME@example.test"],
                ["--to", '"unclosed', "--to", 'label" <x@example.test>'],
                ["--cc", "", "--cc", "ok@example.test"]):
        assert one_shot(*bad).returncode != 0
        assert len(mailbox.releases) == before
    result = one_shot(*flags)
    assert result.returncode == 0, (result.stderr[:200], result.stdout[:200])
    assert json.loads(result.stdout)["data"]["outcome"] == "applied"
    assert len(mailbox.releases) == before + 1
    submitted = mailbox.releases[-1]
    assert submitted["to"] == "lee@example.test,pat@example.test,max@example.test"
    assert submitted["cc"] == "jo@example.test,ari@example.test"
    assert submitted["bcc"] == "one@example.test,two@example.test"


def run(binary, openssl, tui):
    with tempfile.TemporaryDirectory(prefix="omagma-sail-") as directory:
        root = Path(directory).resolve()
        env = dict(PATH=os.defpath, LANG="C.UTF-8", TZ="UTC", TERM="xterm-256color")
        for key in ("HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_RUNTIME_DIR"):
            path = root / key
            path.mkdir(mode=0o700)
            env[key] = str(path)
        mailbox = Mailbox(root, openssl, env)
        with serve(mailbox):
            cli = CLI(binary, env, root, mailbox.origin, mixed=not tui)
            setup(cli, mailbox, mixed=not tui)
            if tui:
                import terminal_sail_tui
                subprocess.run([binary, "updates", "automatic", "off"], cwd=root, env=env, stdin=subprocess.DEVNULL,
                               capture_output=True, check=True, timeout=10)
                mailbox.can_send = True

                def queue_latest():
                    item = mailbox.messages[mailbox.folder("outbox")[0]["id"]]
                    assert item["delivery"] == "signing"
                    item["delivery"] = "ready"

                terminal_sail_tui.run(binary, env, cli.config, ACCOUNT, queue_latest)
                reply, note, group = mailbox.releases
                assert reply["to"] == REPLY and reply["replyToId"] == "35" and "Meet you at noon." in reply["body"]
                assert reply["subject"] == "Re: Lunch in Vienna"
                assert note["to"] == ACCOUNT and not note.get("replyToId") and "Written in Omagma." in note["body"]
                assert note["subject"] == "Terminal postcard"
                assert group["to"] == "ada@example.test,alex@example.test"
                assert group["cc"] == "zoe@example.test" and group["bcc"] == "ben@example.test"
                assert group["subject"] == "Picnic plans" and "Bring the blanket." in group["body"]
                assert mailbox.messages["36"]["summary"]["folder"] == "junk"
                assert mailbox.messages["35"]["summary"]["starred"]
                assert mailbox.messages["35"]["summary"]["unread"]
                assert {"mark", "read", "star", "move", "contacts"} <= {op for op, _ in mailbox.calls}
                assert not (Path(env["HOME"]) / "browser-attempted").exists()
            else:
                mailbox_checks(cli, mailbox)
                local_checks(cli, mailbox)
                send_checks(cli, mailbox)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    parser.add_argument("--skip-tui", action="store_true")
    options = parser.parse_args()
    binary = options.binary.resolve(strict=True)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    candidates = ("/opt/homebrew/opt/openssl@3/bin/openssl", "/usr/local/opt/openssl@3/bin/openssl", "openssl")
    openssl = next((shutil.which(path) for path in candidates if shutil.which(path)), None)
    if not openssl:
        parser.error("OpenSSL 3 or later is required for Ed25519 verification")
    run(binary, openssl, tui=False)
    print("Sail CLI passed pairing, mailbox changes, group send, per-recipient delivery, receipt recovery and revocation.")
    if not options.skip_tui:
        run(binary, openssl, tui=True)
        print("Sail TUI passed a signed reply, a new message and a group send with no browser.")


if __name__ == "__main__":
    main()
