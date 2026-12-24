//! Translate one account's terminal requests to Sail. Only explicit commands
//! cross this boundary. In particular no request can fall back to Gmail.
const std = @import("std");
const Client = @import("../sail_client.zig").Client;
const Operation = @import("../sail_origin.zig").Operation;
const conversation = @import("conversation_draft.zig");
const drafts = @import("draft_codec.zig");
const j = @import("json.zig");
const mail = @import("mail_response_value.zig");
const mime = @import("mime.zig");
const recipients = @import("recipients.zig");
const t = @import("types.zig");
const A = std.mem.Allocator;
const Value = std.json.Value;
const Text = []const u8;

const Command = enum {
    @"mail.list",
    @"mail.read",
    @"mail.thread",
    @"mail.reply",
    @"mail.mark",
    @"mail.spam",
    @"mail.unspam",
    @"contacts.list",
    @"contacts.search",
    @"sail.peek",
    @"sail.open",
    @"sail.headers",
    @"sail.counts",
    @"sail.delivery",
    @"sail.move",
};

fn eq(left: Text, right: Text) bool {
    return std.mem.eql(u8, left, right);
}

fn optional(req: Value, field: Text) !Text {
    return if (j.get(req, field)) |value| try j.string(value) else "";
}

fn contains(keys: []const Text, name: Text) bool {
    for (keys) |key| if (eq(key, name)) return true;
    return false;
}

// The shared CLI validates the request envelope and shapes body/view options
// after this call. Refuse features that have no Sail equivalent before I/O.
fn command(req: Value) !Command {
    const cmd = std.meta.stringToEnum(Command, j.text(req, "cmd")) orelse return error.SailUnsupported;
    const allowed: []const Text = switch (cmd) {
        .@"mail.list" => &.{ "limit", "cursor", "label", "query", "cacheOnly", "includeSpamTrash", "view" },
        .@"mail.read" => &.{ "messageId", "cacheOnly", "body", "maxBodyBytes", "stripQuoted", "attachmentData" },
        .@"mail.thread" => &.{ "threadId", "cacheOnly", "progressive", "view", "body", "maxBodyBytes", "stripQuoted", "attachmentData" },
        .@"mail.reply" => &.{ "messageId", "bodyText", "bodyFormat", "all", "preserveFormatting" },
        .@"mail.mark" => &.{ "messageId", "unread", "starred", "view", "dryRun" },
        .@"mail.spam", .@"mail.unspam" => &.{ "messageId", "dryRun" },
        .@"contacts.list", .@"contacts.search" => &.{ "query", "limit", "cursor", "cacheOnly", "view" },
        .@"sail.peek", .@"sail.open", .@"sail.delivery", .@"sail.headers" => &.{"messageId"},
        .@"sail.counts" => &.{},
        .@"sail.move" => &.{ "messageId", "folder", "dryRun" },
    };
    var it = req.object.iterator();
    while (it.next()) |field| {
        const key = field.key_ptr.*;
        if (eq(key, "fields") and @import("cli_contract.zig").projectionAllowed(req)) continue;
        if (!contains(&.{ "cmd", "account", "id", "grantFile" }, key) and !contains(allowed, key)) return error.SailUnsupported;
    }
    for ([_]Text{ "cacheOnly", "progressive", "includeSpamTrash", "all", "preserveFormatting" }) |key| {
        if (try j.boolean(req, key, false)) return error.SailUnsupported;
    }
    if (cmd == .@"mail.list" and (try optional(req, "query")).len != 0) return error.SailUnsupported;
    if (eq(try optional(req, "body"), "html")) return error.SailUnsupported;
    return cmd;
}

fn number(raw: Text) ?u64 {
    if (raw.len == 0 or raw.len > 19 or raw[0] == '0') return null;
    for (raw) |ch| if (!std.ascii.isDigit(ch)) return null;
    const value = std.fmt.parseInt(u64, raw, 10) catch return null;
    return if (value <= std.math.maxInt(i64)) value else null;
}

fn messageId(req: Value, key: Text) !Text {
    const id = try j.required(req, key);
    _ = number(id) orelse return error.InvalidRequest;
    return id;
}

fn limit(req: Value, fallback: i64) !usize {
    const size = try j.integer(req, "limit", fallback);
    if (size < 1 or size > t.Limits.page) return error.InvalidPageLimit;
    return @intCast(size);
}

fn rows(result: Value, key: Text, max: usize) ![]const Value {
    const data = j.get(result, key) orelse return error.SailInvalidResponse;
    if (data != .array or data.array.items.len > max) return error.SailInvalidResponse;
    return data.array.items;
}

fn decode(comptime T: type, a: A, value: Value) !T {
    return j.decode(T, a, value) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.SailInvalidResponse,
    };
}

const Folder = enum {
    inbox,
    sent,
    drafts,
    review,
    outbox,
    junk,
    starred,

    fn label(self: Folder) Text {
        return switch (self) {
            .inbox => "INBOX",
            .sent => "SENT",
            .drafts => "SAIL_DRAFTS",
            .review => "REVIEW",
            .outbox => "OUTBOX",
            .junk => "SPAM",
            .starred => "STARRED",
        };
    }

    fn outgoing(self: Folder) bool {
        return self == .drafts or self == .outbox or self == .sent;
    }

    fn select(value: Text) !Folder {
        if (value.len == 0) return .inbox;
        if (std.ascii.eqlIgnoreCase(value, "DRAFT")) return .drafts;
        for (std.enums.values(Folder)) |folder| {
            if (std.ascii.eqlIgnoreCase(value, folder.label())) return folder;
        }
        return error.SailUnsupported;
    }
};

// Sail returns a UTC instant in whole seconds. Message.receivedAt uses
// milliseconds. Keep the Gregorian validation shared with local date views.
fn receivedAt(raw: Text) !i64 {
    if (raw.len != 20 or raw[4] != '-' or raw[10] != 'T' or raw[13] != ':' or raw[16] != ':' or raw[19] != 'Z')
        return error.SailInvalidResponse;
    var time = @import("timezone.zig").parseDate(raw[0..10]) catch return error.SailInvalidResponse;
    for (raw[11..19], 11..) |ch, i| if (i != 13 and i != 16 and !std.ascii.isDigit(ch)) return error.SailInvalidResponse;
    time.hour = std.fmt.parseInt(u8, raw[11..13], 10) catch return error.SailInvalidResponse;
    time.minute = std.fmt.parseInt(u8, raw[14..16], 10) catch return error.SailInvalidResponse;
    time.second = std.fmt.parseInt(u8, raw[17..19], 10) catch return error.SailInvalidResponse;
    const seconds = time.seconds() catch return error.SailInvalidResponse;
    if (seconds < 0) return error.SailInvalidResponse;
    return seconds * 1000;
}

fn address(raw: Text) !Text {
    recipients.validateIncomingAddress(raw) catch return error.SailInvalidResponse;
    return raw;
}

// Sail already decoded the display name. It may now contain a comma, so a
// second RFC header parse could turn one display name into several people.
// This projection never participates in selecting an outgoing recipient.
fn sender(raw: Text) t.Address {
    if (std.mem.endsWith(u8, raw, ">")) {
        if (std.mem.lastIndexOf(u8, raw, " <")) |i| {
            const mailbox = raw[i + 2 .. raw.len - 1];
            if (address(mailbox)) |valid| return .{ .address = valid, .name = raw[0..i] } else |_| {}
        }
    }
    if (address(raw)) |valid| return .{ .address = valid } else |_| {}
    return .{ .address = "", .name = raw };
}

fn single(a: A, email: Text) ![]const t.Address {
    return a.dupe(t.Address, &.{.{ .address = try address(email) }});
}

const Summary = struct {
    id: Text,
    sender: Text,
    subject: Text,
    snippet: Text,
    date: Text,
    unread: bool,
    starred: bool,
    hasAttachment: bool,
    folder: Folder,

    fn message(self: Summary, a: A, account: Text) !t.Message {
        _ = number(self.id) orelse return error.SailInvalidResponse;
        if (self.folder == .starred or self.sender.len > 400 or self.subject.len > 256 or self.snippet.len > 120)
            return error.SailInvalidResponse;
        const outgoing = self.folder.outgoing();
        if (outgoing and (self.unread or self.starred or self.hasAttachment)) return error.SailInvalidResponse;
        var labels: [3]Text = undefined;
        labels[0] = self.folder.label();
        var count: usize = 1;
        if (self.unread) {
            labels[count] = "UNREAD";
            count += 1;
        }
        if (self.starred) {
            labels[count] = "STARRED";
            count += 1;
        }
        // On outgoing rows Sail displays the recipient in its sender column.
        return .{
            .id = self.id,
            .threadId = self.id,
            .from = if (outgoing) .{ .address = account } else sender(try mime.sanitizeHeaderText(self.sender, a)),
            .to = try single(a, if (outgoing) self.sender else account),
            .subject = try mime.sanitizeHeaderText(self.subject, a),
            .snippet = try mime.sanitizeHeaderText(self.snippet, a),
            .labels = try a.dupe(Text, labels[0..count]),
            .receivedAt = try receivedAt(self.date),
            .unread = self.unread,
        };
    }
};

fn list(client: anytype, a: A, req: Value, account: Text) !Value {
    const folder = try Folder.select(try optional(req, "label"));
    const size = try limit(req, 30);
    const cursor = try optional(req, "cursor");
    var before: Text = if (cursor.len == 0) "0" else cursor;
    var upper: u64 = if (cursor.len == 0) std.math.maxInt(u64) else number(cursor) orelse return error.InvalidCursor;
    var messages: Value = .{ .array = .init(a) };
    var count: usize = 0;
    var next: ?Text = null;
    // At most three requests for 100 visible messages plus one lookahead.
    // The cursor names the last visible row, never the unconsumed extra row.
    pages: for (0..(t.Limits.page / 50 + 1)) |_| {
        const want = @min(size + 1 - count, 50);
        const result = try client.call(a, .list, .{ .folder = @tagName(folder), .limit = want, .before = before });
        const page = try rows(result, "messages", want);
        for (page) |entry| {
            const row = try decode(Summary, a, entry);
            const id = number(row.id) orelse return error.SailInvalidResponse;
            if (id >= upper) return error.SailInvalidResponse;
            if (folder == .starred) {
                if (!row.starred or row.folder.outgoing()) return error.SailInvalidResponse;
            } else if (row.folder != folder) return error.SailInvalidResponse;
            if (count == size) {
                next = before;
                break :pages;
            }
            var message = try mail.borrowed(a, try row.message(a, account));
            try message.object.put(a, "hasAttachment", .{ .bool = row.hasAttachment });
            try messages.array.append(message);
            count += 1;
            before = row.id;
            upper = id;
        }
        if (page.len < want) break;
    }
    var result = try mail.borrowed(a, .{ .cursor = cursor, .nextCursor = next });
    try result.object.put(a, "messages", messages);
    return result;
}

const Reply = struct {
    source: enum { manual, from, replyTo },
    address: Text,
    from: Text,
};

const View = struct {
    message: t.Message,
    target: Text,
    quotable: bool,
    outgoing: bool,
    delivery: ?Text,

    fn value(self: View, a: A) !Value {
        var result = try mail.borrowed(a, self.message);
        try result.object.put(a, "quotable", .{ .bool = self.quotable });
        if (self.delivery) |status| try result.object.put(a, "delivery", .{ .string = status });
        return result;
    }
};

fn deliveryText(text: Text) !Text {
    if (text.len == 0 or text.len > 16) return error.SailInvalidResponse;
    for (text) |ch| if (!std.ascii.isLower(ch) and ch != '_') return error.SailInvalidResponse;
    return text;
}

fn project(a: A, raw: Value, account: Text, id: Text) !View {
    const data = try decode(struct {
        summary: Summary,
        to: Text,
        body: Text,
        format: t.BodyFormat,
        plain: ?Text = null,
        quotable: bool,
        reply: ?Reply,
        delivery: ?Text = null,
    }, a, raw);
    if (!eq(data.summary.id, id) or data.body.len > conversation.sail_body_bytes) return error.SailInvalidResponse;
    const outgoing = data.summary.folder.outgoing();
    var message = try data.summary.message(a, account);
    if (!eq(message.to[0].address, data.to)) return error.SailInvalidResponse;
    const text = switch (data.format) {
        .plain => data.body,
        .markdown => data.plain orelse return error.SailInvalidResponse,
    };
    if (text.len > 256 * 1024) return error.SailInvalidResponse;
    message.bodyText = try mime.sanitizeText(text, a);
    message.bodySource = .plain;
    message.bodyCached = true;
    var target: Text = "";
    if (data.reply) |reply| {
        if (outgoing) return error.SailInvalidResponse;
        if (reply.from.len != 0 and !eq(reply.from, message.from.address))
            message.from = .{ .address = try address(reply.from) };
        switch (reply.source) {
            .manual => {}, // Never substitute the visible From address.
            .from => {
                if (!eq(reply.address, reply.from)) return error.SailInvalidResponse;
                target = try address(reply.address);
            },
            .replyTo => {
                message.replyTo = try single(a, reply.address);
                target = reply.address;
            },
        }
    }
    // Descriptors describe the message. They never name local files.
    const parts = try rows(raw, "attachments", t.Limits.message_attachments);
    const files = try a.alloc(t.Attachment, parts.len);
    for (parts, files, 1..) |part, *file, i| {
        const info = try decode(struct { part: u32, name: Text, size: usize }, a, part);
        if (info.part != i or info.name.len > @import("mail_limits.zig").filename_bytes) return error.SailInvalidResponse;
        file.* = .{
            .id = try std.fmt.allocPrint(a, "{d}", .{i}),
            .filename = try mime.sanitizeHeaderText(info.name, a),
            .size = info.size,
        };
    }
    message.attachments = files;
    return .{
        .message = message,
        .target = target,
        .quotable = data.quotable,
        .outgoing = outgoing,
        .delivery = if (data.delivery) |status| try deliveryText(status) else null,
    };
}

fn fetch(client: anytype, a: A, account: Text, id: Text, op: Operation) !View {
    const data = try client.call(a, op, .{ .id = id });
    return project(a, data, account, id);
}

fn saveReply(s: anytype, client: anytype, a: A, req: Value, account: Text) !Value {
    const format = try drafts.requestBodyFormat(req);
    const note = try optional(req, "bodyText");
    if (note.len > conversation.sail_body_bytes) return error.BodyTooLarge;
    const source = try fetch(client, a, account, try messageId(req, "messageId"), .peek);
    if (source.outgoing) return error.SailUnsupported;
    const reply = try conversation.sailReply(a, source.message, source.target, source.quotable, format, note);
    try drafts.validateDraft(reply.draft, false);
    // No disk lock spans the remote read. Store the ordinary Omagma draft,
    // which preserves the reply's local item ID through edits and recovery.
    var store = try s.openStore(a, account, false);
    defer store.close();
    var result = try mail.borrowed(a, try store.putDraft(reply.draft, null));
    if (reply.quote_omitted) |reason| try result.object.put(a, "quoteOmitted", .{ .string = @tagName(reason) });
    return result;
}

fn contacts(client: anytype, a: A, req: Value) !Value {
    const query = try optional(req, "query");
    if (query.len > 4096) return error.InvalidQuery;
    const cursor = try optional(req, "cursor");
    const skip = if (cursor.len == 0) 0 else number(cursor) orelse return error.InvalidCursor;
    if (skip >= 256) return error.InvalidCursor;
    const size = try limit(req, 100);
    const result = try client.call(a, .contacts, .{});
    const entries = try rows(result, "contacts", 256);
    const page = try a.alloc(t.Contact, @min(entries.len, size));
    var matched: usize = 0;
    var count: usize = 0;
    var next: ?Text = null;
    for (entries) |entry| {
        const contact = try decode(struct { name: Text, address: Text }, a, entry);
        if (contact.name.len > 96) return error.SailInvalidResponse;
        const name = try mime.sanitizeHeaderText(contact.name, a);
        const email = try address(contact.address);
        if (query.len != 0 and std.ascii.findIgnoreCase(name, query) == null and std.ascii.findIgnoreCase(email, query) == null) continue;
        if (matched < skip) {
            matched += 1;
            continue;
        }
        if (count == size) {
            next = try std.fmt.allocPrint(a, "{d}", .{matched});
            break;
        }
        page[count] = .{ .name = name, .emails = try single(a, email) };
        count += 1;
        matched += 1;
    }
    return j.value(a, .{ .contacts = page[0..count], .nextCursor = next, .partial = false });
}

const Change = struct { op: Operation, payload: Value };

fn change(a: A, req: Value, cmd: Command, id: Text) !Change {
    if (cmd == .@"mail.mark") {
        const unread = j.get(req, "unread") != null;
        const star = j.get(req, "starred") != null;
        if (unread == star) return error.InvalidRequest;
        if (unread) return .{ .op = .mark, .payload = try j.value(a, .{ .id = id, .unread = try j.boolean(req, "unread", false) }) };
        return .{ .op = .star, .payload = try j.value(a, .{ .id = id, .starred = try j.boolean(req, "starred", false) }) };
    }
    const folder: Text = switch (cmd) {
        .@"mail.spam" => "junk",
        .@"mail.unspam" => "inbox",
        .@"sail.move" => try j.required(req, "folder"),
        else => return error.SailUnsupported,
    };
    if (!contains(&.{ "inbox", "review", "junk" }, folder)) return error.SailUnsupported;
    return .{ .op = .move, .payload = try j.value(a, .{ .id = id, .folder = folder }) };
}

fn mutate(client: anytype, a: A, req: Value, cmd: Command, account: Text) !Value {
    const id = try messageId(req, "messageId");
    const action = try change(a, req, cmd, id);
    const view = try optional(req, "view");
    if (!contains(&.{ "", "receipt", "message" }, view)) return error.SailUnsupported;
    if (try j.boolean(req, "dryRun", false))
        return j.value(a, .{ .dryRun = true, .action = @tagName(action.op), .messageId = id, .planned = action.payload });
    var receipt = try j.value(a, .{ .ok = true, .messageId = id, .threadId = id });
    const response = try client.call(a, action.op, action.payload);
    if (!(j.boolean(response, "ok", false) catch false)) return error.SailInvalidResponse;
    if (eq(view, "message")) {
        // A refresh failure cannot undo the applied mutation.
        const after = fetch(client, a, account, id, .peek) catch |err| {
            try receipt.object.put(a, "refreshError", .{ .string = @errorName(err) });
            return receipt;
        };
        return after.value(a);
    }
    return receipt;
}

pub fn run(s: anytype, a: A, req: Value, index: usize) !Value {
    const cmd = try command(req);
    if (s.options.fixtures) return error.SailUnsupported;
    if (s.vault_owner != null) return error.SailVaultUnsupported;
    if (index >= s.config.count or s.config.accounts[index].provider != .sail) return error.UnknownAccount;
    const account = s.config.accounts[index].address.slice();
    if (!eq(try j.required(req, "account"), account)) return error.UnknownAccount;
    if (!s.config.accounts[index].enabled) return error.AccountDisabled;
    var client = Client.init(s.io, &s.config, index);
    switch (cmd) {
        .@"mail.list" => return list(&client, a, req, account),
        .@"mail.read", .@"sail.peek", .@"sail.open" => {
            // CLI reads are observational. Only an explicit open marks mail read.
            const op: Operation = if (cmd == .@"sail.open") .read else .peek;
            const view = try fetch(&client, a, account, try messageId(req, "messageId"), op);
            return view.value(a);
        },
        .@"mail.thread" => {
            const view = try fetch(&client, a, account, try messageId(req, "threadId"), .peek);
            return mail.borrowed(a, .{ .messages = try a.dupe(t.Message, &.{view.message}), .partial = false });
        },
        .@"mail.reply" => return saveReply(s, &client, a, req, account),
        .@"mail.mark", .@"mail.spam", .@"mail.unspam", .@"sail.move" => return mutate(&client, a, req, cmd, account),
        .@"contacts.list", .@"contacts.search" => return contacts(&client, a, req),
        .@"sail.counts" => {
            const counts = try client.call(a, .counts, .{});
            for (std.enums.values(Folder)) |folder| {
                const count = j.integer(counts, @tagName(folder), -1) catch return error.SailInvalidResponse;
                if (count < 0 or count > 51) return error.SailInvalidResponse;
            }
            return counts;
        },
        .@"sail.headers" => {
            const result = try client.call(a, .headers, .{ .id = try messageId(req, "messageId") });
            const headers = j.get(result, "headers") orelse return error.SailInvalidResponse;
            if (headers == .null) return result;
            if (headers != .string) return error.SailInvalidResponse;
            return mail.borrowed(a, .{ .headers = try mime.sanitizeText(headers.string, a) });
        },
        .@"sail.delivery" => {
            const result = try client.call(a, .delivery, .{ .id = try messageId(req, "messageId") });
            const folder = std.meta.stringToEnum(Folder, j.text(result, "folder")) orelse return error.SailInvalidResponse;
            if (!folder.outgoing()) return error.SailInvalidResponse;
            _ = try deliveryText(j.text(result, "delivery"));
            return result;
        },
    }
}

const example_account = "alex@example.test";

fn exampleSummary(id: Text) Summary {
    return .{
        .id = id,
        .sender = "Müller, Zoë <editor@example.test>",
        .subject = "Lunch",
        .snippet = "At noon",
        .date = "2000-02-29T12:34:56Z",
        .unread = true,
        .starred = false,
        .hasAttachment = false,
        .folder = .inbox,
    };
}

test "Sail: requests cannot silently change account semantics or drop options" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqual(Command.@"mail.list", try command(try j.value(a, .{
        .cmd = "mail.list",
        .account = example_account,
        .query = "",
        .label = "INBOX",
        .cacheOnly = false,
        .limit = 32,
        .cursor = "",
        .fields = &.{"subject"},
    })));
    try std.testing.expectEqual(Command.@"sail.open", try command(try j.value(a, .{ .cmd = "sail.open", .messageId = "42" })));
    inline for (.{
        .{ .cmd = "mail.search", .query = "lunch" },
        .{ .cmd = "mail.list", .query = "from:editor" },
        .{ .cmd = "mail.list", .cacheOnly = true },
        .{ .cmd = "mail.read", .cacheOnly = true },
        .{ .cmd = "contacts.list", .cacheOnly = true },
        .{ .cmd = "mail.thread", .progressive = true },
        .{ .cmd = "mail.reply", .all = true },
        .{ .cmd = "mail.reply", .preserveFormatting = true },
        .{ .cmd = "mail.mark", .addLabels = &.{"LABEL_1"} },
        .{ .cmd = "sail.move", .dry_run = true },
        .{ .cmd = "sail.peek", .unknown = null },
        .{ .cmd = "sail.open", .cacheOnly = true },
        .{ .cmd = "sail.open", .fields = &.{"id"} },
    }) |request| try std.testing.expectError(error.SailUnsupported, command(try j.value(a, request)));
    try std.testing.expectEqual(Folder.drafts, try Folder.select("DRAFT"));
    try std.testing.expectEqual(Folder.drafts, try Folder.select("SAIL_DRAFTS"));
    try std.testing.expectEqual(Folder.junk, try Folder.select("SPAM"));
    try std.testing.expectError(error.SailUnsupported, Folder.select("TRASH"));
    for ([_]Text{ "", "0", "012", "1_2", "+2", "3a", "9223372036854775808" }) |bad| try std.testing.expect(number(bad) == null);
}

test "Sail: one extra row distinguishes a full last page without losing the next result" {
    const Pages = struct {
        total: usize,
        calls: usize = 0,
        fn call(self: *@This(), a: A, op: Operation, body: anytype) !Value {
            try std.testing.expect(op == .list and body.limit <= 50 and eq(body.folder, "inbox"));
            self.calls += 1;
            const before = if (eq(body.before, "0")) self.total + 1 else try std.fmt.parseInt(usize, body.before, 10);
            const page = try a.alloc(Summary, @min(body.limit, before - 1));
            for (page, 1..) |*row, i| row.* = exampleSummary(try std.fmt.allocPrint(a, "{d}", .{before - i}));
            return j.value(a, .{ .messages = page });
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var client: Pages = .{ .total = 101 };
    const first = try list(&client, a, try j.value(a, .{ .limit = 100 }), example_account);
    const messages = try rows(first, "messages", 100);
    try std.testing.expect(messages.len == 100 and client.calls == 3);
    try std.testing.expectEqualStrings("101", j.text(messages[0], "id"));
    try std.testing.expectEqualStrings("2", j.text(messages[99], "threadId"));
    try std.testing.expectEqualStrings("2", j.text(first, "nextCursor"));
    const last = try list(&client, a, try j.value(a, .{ .limit = 1, .cursor = "2" }), example_account);
    const rest = try rows(last, "messages", 1);
    try std.testing.expect(rest.len == 1 and j.get(last, "nextCursor") == null);
    try std.testing.expectEqualStrings("1", j.text(rest[0], "id"));
    client = .{ .total = 50 };
    const exact = try list(&client, a, try j.value(a, .{ .limit = 50 }), example_account);
    try std.testing.expect(client.calls == 2 and j.get(exact, "nextCursor") == null);
    try std.testing.expectError(error.InvalidCursor, list(&client, a, try j.value(a, .{ .cursor = "00" }), example_account));
    try std.testing.expectError(error.InvalidPageLimit, list(&client, a, try j.value(a, .{ .limit = 101 }), example_account));
    try std.testing.expectEqual(@as(usize, 2), client.calls);
}

test "Sail: UTC seconds, decoded display names and explicit reply addresses stay distinct" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const summary = exampleSummary("12");
    const raw = try j.value(a, .{
        .summary = summary,
        .to = example_account,
        .body = "**At noon**",
        .plain = "At noon\r\n",
        .format = "markdown",
        .quotable = true,
        .reply = Reply{ .source = .manual, .from = "editor@example.test", .address = "" },
        .attachments = @as([]const t.Attachment, &.{}),
    });
    const manual = try project(a, raw, example_account, "12");
    try std.testing.expect(manual.target.len == 0 and manual.message.replyTo.len == 0);
    try std.testing.expectEqualStrings("Müller, Zoë", manual.message.from.name);
    try std.testing.expectEqualStrings("editor@example.test", manual.message.from.address);
    try std.testing.expectEqualStrings("At noon\n", manual.message.bodyText);
    try std.testing.expectEqual(@as(i64, 951827696000), manual.message.receivedAt);
    try std.testing.expectError(error.SailInvalidResponse, project(a, raw, example_account, "13"));
    for ([_]Text{ "2001-02-29T12:00:00Z", "2000-02-29T24:00:00Z", "2000-02-29T12:00:00+0100" }) |bad|
        try std.testing.expectError(error.SailInvalidResponse, receivedAt(bad));
    var direct = try j.copyObject(a, raw);
    try direct.object.put(a, "reply", try j.value(a, Reply{ .source = .replyTo, .from = "editor@example.test", .address = example_account }));
    const explicit = try project(a, direct, example_account, "12");
    try std.testing.expectEqualStrings(example_account, explicit.target);
    try std.testing.expectEqualStrings(example_account, explicit.message.replyTo[0].address);
    var outgoing = summary;
    outgoing.folder = .outbox;
    outgoing.unread = false;
    outgoing.sender = "reader@example.test";
    const sent = try outgoing.message(a, example_account);
    try std.testing.expectEqualStrings(example_account, sent.from.address);
    try std.testing.expectEqualStrings("reader@example.test", sent.to[0].address);
    try std.testing.expectEqualStrings("OUTBOX", sent.labels[0]);
}

test "Sail: dry-run changes validate one action without using the transport" {
    const NoCalls = struct {
        fn call(_: *@This(), _: A, _: Operation, _: anytype) !Value {
            return error.UnexpectedRequest;
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var client = NoCalls{};
    const req = try j.value(a, .{ .cmd = "mail.mark", .messageId = "9", .unread = false, .dryRun = true });
    const result = try mutate(&client, a, req, try command(req), example_account);
    try std.testing.expect(try j.boolean(result, "dryRun", false));
    try std.testing.expect(!try j.boolean(j.get(result, "planned").?, "unread", true));
    try std.testing.expectError(error.InvalidRequest, change(a, try j.value(a, .{ .starred = true, .unread = false }), .@"mail.mark", "9"));
    try std.testing.expectError(error.SailUnsupported, change(a, try j.value(a, .{ .folder = "sent" }), .@"sail.move", "9"));
    const spam = try change(a, j.object(a), .@"mail.spam", "9");
    const restore = try change(a, j.object(a), .@"mail.unspam", "9");
    try std.testing.expectEqualStrings("junk", j.text(spam.payload, "folder"));
    try std.testing.expectEqualStrings("inbox", j.text(restore.payload, "folder"));
}
