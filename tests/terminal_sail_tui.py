"""Drive the real terminal against the caller's isolated paired Sail account."""

import fcntl
import os
from pathlib import Path
import re
import selectors
import struct
import subprocess
import termios
import time

from terminal_pty import Terminal, child_session, require
from terminal_screen import Screen


class SailTerminal(Terminal):
    def __init__(self, binary, env, config, account):
        # Reuse the PTY frame and query handling without --fixtures. The
        # transport must authenticate each request to the loopback server.
        self.start_app([str(binary), "tui", "--config", str(config), "--account", account], env)

    def start_app(self, argv, env, *, columns=170, rows=48):
        """Run an isolated client directly or through its trial launcher."""
        self.directory = Path(env["HOME"])
        self.editor_log = self.directory / "editor.json"
        self.master, self.slave = os.openpty()
        self.columns, self.rows = columns, rows
        fcntl.ioctl(self.slave, termios.TIOCSWINSZ,
                    struct.pack("HHHH", self.rows, self.columns, self.rows * 20, self.columns * 10))
        self.settings = termios.tcgetattr(self.slave)
        self.output, self.output_total, self.history_limit = bytearray(), 0, 1 << 20
        self.screen = Screen(self.columns, self.rows)
        self.query_replies = 0
        env = dict(env, TERM="xterm-256color", LANG="C.UTF-8", LC_ALL="C.UTF-8")
        for key in ("DISPLAY", "WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "DBUS_SESSION_BUS_ADDRESS"):
            env.pop(key, None)
        self.process = subprocess.Popen(argv,
                                        stdin=self.slave, stdout=self.slave, stderr=self.slave,
                                        cwd=self.directory, env=env, preexec_fn=child_session)
        os.set_blocking(self.master, False)
        self.selector = selectors.DefaultSelector()
        self.selector.register(self.master, selectors.EVENT_READ)

    def see(self, *expected, absent=()):
        def matches():
            text = self.text()
            return all(part in text for part in expected) and not any(part in text for part in absent)

        try:
            self.until(matches)
        except AssertionError as error:
            raise AssertionError(f"Expected {expected!r}, excluding {absent!r}\n{self.text()}") from error

    def quit_mailbox(self):
        self.send(b"q")
        deadline = time.monotonic() + 5
        while self.process.poll() is None and time.monotonic() < deadline:
            self.pump()
        require(self.process.poll() == 0, "Sail mailbox did not exit cleanly")
        require(termios.tcgetattr(self.slave) == self.settings, "Sail mailbox left the terminal in raw mode")

    def confirm(self, recipient, subject, body):
        self.send(b"\x13")  # Ctrl+S must stop at a review of this exact draft.
        self.see("Review send", "Send submits immediately", "[y Send]", "/ 32768 bytes",
                 recipient, subject, body, absent=("Send unavailable", "Gmail", "Drive links"))
        require(re.search(r"To: [^\n]*" + re.escape(recipient), self.text()), "Unexpected Sail recipient")
        self.send(b"y")
        self.see("Sail accepted the message", absent=("Review send",))


def run(binary, env, config, account, queue_latest):
    inbox = ("Lunch in Vienna", "Meet at noon by the river.")
    reply = ("reply@example.test", "Re: Lunch in Vienna", "Meet you at noon.")
    new = ("alex@example.test", "Terminal postcard", "Written in Omagma.")
    terminal = SailTerminal(binary, env, config, account)
    try:
        terminal.see("Sail", "Server drafts", "Review", "Outbox", *inbox)
        terminal.send(b"]")
        terminal.see("Sail note 01", absent=("Lunch in Vienna",))
        terminal.send(b"[")
        terminal.see(*inbox)
        terminal.send(b"gr")
        terminal.see("Review newsletter", absent=("Lunch in Vienna",))
        terminal.send(b"m")
        terminal.see("inbox / review / junk")
        terminal.send(b"junk\r")
        terminal.see("Change applied", absent=("Review newsletter",))
        terminal.send(b"gj")
        terminal.see("Review newsletter")
        terminal.send(b"gi")
        terminal.see(*inbox)
        terminal.send(b"a")
        terminal.see("Contacts", "ada@example.test", "zoe@example.test")
        terminal.send(b"q")
        terminal.see(*inbox)
        terminal.send(b"\r")
        terminal.see("H Headers", "reply@example.test", *inbox, absent=("f Forward",))
        terminal.until(lambda: re.search(r"▏ +Lunch in Vienna", terminal.text()))
        terminal.send(b"q")
        terminal.see("Enter Read", *inbox)
        terminal.send(b"s")
        terminal.see("Change applied", "★", *inbox)
        terminal.send(b"gf")
        terminal.see(*inbox, absent=("Sail note 34",))
        terminal.send(b"gi")
        terminal.see("Sail note 34", *inbox)
        terminal.send(b"u")
        terminal.see("Change applied", *inbox)
        terminal.until(lambda: re.search(r"▌ +● +Lunch in Vienna", terminal.text()))
        terminal.send(b"r")
        terminal.see("Subject:", *reply[:2], inbox[1], "i Edit")
        terminal.send(b"\x07i" + reply[2].encode())  # Ctrl+G, insert before the quote
        terminal.see("INSERT", reply[2])
        terminal.send(b"\x1b")
        terminal.see("i Edit", reply[2])
        terminal.send(b"q")
        terminal.see("Enter Read", *inbox)
        terminal.send(b"gd")
        terminal.see("Edit local draft", reply[1])
        terminal.quit_mailbox()
    finally:
        terminal.close()

    # A reply reopened after restart must preserve its parent and recipient.
    # The caller independently checks submissions and reply IDs on the server.
    terminal = SailTerminal(binary, env, config, account)
    try:
        terminal.see("Sail", "Server drafts")
        terminal.send(b"gd")
        terminal.see("Edit local draft", reply[1])
        terminal.send(b"\r")
        terminal.see("i Edit", *reply)
        terminal.confirm(*reply)
        terminal.send(b"go")
        terminal.see("Enter Read", "waiting for a signature", reply[1], absent=("r Reply", "f Forward"))
        terminal.send(b"r")
        terminal.see("Open received mail to reply")
        terminal.send(b"gs")
        terminal.see("No mail in Sent", absent=("r Reply",))
        terminal.send(b"gb")
        terminal.see("No mail in Server drafts", "Server drafts are read-only")
        terminal.send(b"gi")
        terminal.see(*inbox)
        terminal.send(b"j")
        terminal.see("Fictional message 34.")
        terminal.send(b"r")
        terminal.see("i Edit", "Re: Sail note 34")
        require(re.search(r"To: [^\n]*alex@example\.test", terminal.text()), "Self-reply lost its recipient")
        terminal.send(b"q")
        terminal.see("Enter Read", "Sail note 34")
        terminal.send(b"c")
        terminal.see("i Edit", "To:", "Cc:", "Bcc:", "Subject:")
        terminal.send(b"i" + b"\t".join(value.encode() for value in (new[0], "", "", *new[1:])))
        terminal.see("INSERT", *new)
        terminal.confirm(*new)
        terminal.send(b"go")
        terminal.see("Enter Read", "waiting for a signature", new[1], reply[1])
        queue_latest()
        terminal.send(b"\x12")  # Ctrl+R updates status even though the row IDs stay the same.
        terminal.see("Queued for delivery", new[1], reply[1], absent=("waiting for a signature",))

        # A duplicate in Bcc should leave the user editing the same draft.
        # Fix it and confirm all four addresses in one terminal review.
        terminal.send(b"gi")
        terminal.see("Enter Read", "Lunch in Vienna")
        terminal.send(b"c")
        terminal.see("i Edit", "To:", "Cc:", "Bcc:", "Subject:")
        duplicate = b"ADA@EXAMPLE.TEST"
        terminal.send(b'i"Example, Ada" <ada@example.test>, alex@example.test\tzoe@example.test\t' + duplicate)
        terminal.see("INSERT", "zoe@example.test", duplicate.decode())
        terminal.send(b"\x13")
        terminal.see("Remove the duplicate address", duplicate.decode(), absent=("[y Send]",))
        terminal.send(b"\x7f" * len(duplicate) + b"ben@example.test\tPicnic plans\tBring the blanket.")
        terminal.see("INSERT", "ben@example.test", "Picnic plans", "Bring the blanket.")
        terminal.send(b"\x13")
        terminal.see("Review send", "[y Send]", "/ 32768 bytes", "Recipients: 4",
                     "To: ada@example.test", "To: alex@example.test", "Cc: zoe@example.test",
                     "Bcc: ben@example.test", "Picnic plans", "Bring the blanket.",
                     absent=("Send unavailable", "Gmail", "Drive links", "Example, Ada"))
        terminal.send(b"y")
        terminal.see("Sail accepted the message", absent=("Review send",))
        terminal.send(b"go")
        terminal.see("Enter Read", "Picnic plans", "Mixed results", "Bring the blanket.", "Delivery refused · 1 attempt")
        for role, name, status in (("To", "ada", "Accepted"), ("To", "alex", "Accepted"),
                                   ("Cc", "zoe", "Delivery refused"), ("Bcc", "ben", "Accepted")):
            require(re.search(rf"\b{role}\s+{name}@example\.test · {status}", terminal.text()),
                    f"Wrong Sail delivery status for {role} {name}\n{terminal.text()}")
        terminal.send(b"gd")
        terminal.see("No local drafts", "No draft selected", absent=("Fetching mail", "Picnic plans"))
        terminal.quit_mailbox()
    finally:
        terminal.close()

    # Restoring the local Drafts folder need not fetch any remote mailbox.
    terminal = SailTerminal(binary, env, config, account)
    try:
        terminal.see("No local drafts", "No draft selected", absent=("Fetching mail", "Picnic plans"))
        terminal.send(b"go")
        terminal.see("Mixed results", "Picnic plans", "Delivery refused")
        terminal.quit_mailbox()
    finally:
        terminal.close()
