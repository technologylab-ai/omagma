//! Sail consumes Omagma's final confirmation of a saved draft. A paired
//! device can sign the precise source only after the owner enables sending.
//! No request to the browser or a second interactive approval is involved.
const std = @import("std");
const j = @import("json.zig");
const t = @import("types.zig");
const core = @import("core.zig");
const storage = @import("store.zig");
const outcome = @import("send_outcome.zig");
const envelope = @import("sail_recipients.zig");
const Client = @import("../sail_client.zig").Client;
const Sha = std.crypto.hash.sha2.Sha256;
const A = std.mem.Allocator;
const Value = j.Value;
const Text = []const u8;
const max_body = 32 * 1024;
const max_subject = 200;

fn eq(a: Text, b: Text) bool {
    return std.mem.eql(u8, a, b);
}

const Status = struct { account: Text, canSend: bool, selfTrial: bool };

fn flag(data: Value, name: Text) !bool {
    const field = j.get(data, name) orelse return error.SailInvalidResponse;
    if (field != .bool) return error.SailInvalidResponse;
    return field.bool;
}

pub fn status(a: A, client: Client, account: Text) !Status {
    const data = try client.call(a, .account, .{});
    if (!eq(j.text(data, "account"), account)) return error.SailInvalidResponse;
    return .{ .account = account, .canSend = try flag(data, "canSend"), .selfTrial = try flag(data, "selfTrial") };
}

fn messageId(raw: Text) !u64 {
    if (raw.len == 0 or raw.len > 19 or raw[0] == '0') return error.SailInvalidResponse;
    for (raw) |c| if (!std.ascii.isDigit(c)) return error.SailInvalidResponse;
    const id = std.fmt.parseInt(u64, raw, 10) catch return error.SailInvalidResponse;
    if (id > std.math.maxInt(i64)) return error.SailInvalidResponse;
    return id;
}

fn validate(draft: t.Draft, account: Text) !void {
    if (draft.recoveryFields != null) return error.UnfinishedDraft;
    try core.validateDraft(draft, true);
    try envelope.validate(draft);
    if (draft.attachments.len != 0 or draft.original != null) return error.SailAttachmentsUnsupported;
    if (draft.from) |from| if (!eq(from.address, account)) return error.SailSenderMismatch;
    if (draft.inReplyTo.len != 0 or draft.threadId.len != 0 or draft.references.len != 0) return error.SailUnsupported;
    if (draft.replySourceMessageId) |id| _ = messageId(id) catch return error.SailUnsupported;
    if (draft.subject.len > max_subject or std.mem.find(u8, draft.subject, "=?") != null) return error.SailInvalidSubject;
    if (draft.bodyText.len > max_body) return error.SailTooLarge;
    for (draft.bodyText) |c| if ((c < 32 and c != '\r' and c != '\n' and c != '\t') or c == 127) return error.InvalidBody;
}

fn operationId(req: Value) !Text {
    const id = try j.required(req, "operationId");
    if (id.len > 256) return error.InvalidOperationId;
    try @import("recipients.zig").validateHeader(id);
    return id;
}

pub fn measure(a: A, store: *storage.Store, req: Value) !Value {
    const operation = try operationId(req);
    const revision = try j.integer(req, "revision", 0);
    if (revision < 0) return error.InvalidRevision;
    const draft = try store.draft(try j.required(req, "draftId"));
    const content = try outcome.digest(a, draft, store.state.account, null);
    const digest = outcome.sailReview(&content, store.state.account, draft.id, draft.replySourceMessageId orelse "");
    var problem: ?Text = null;
    validate(draft, store.state.account) catch |err| {
        problem = @errorName(err);
    };
    return j.value(a, .{
        .draftId = draft.id,
        .operationId = operation,
        .contentDigest = digest[0..],
        .revision = revision,
        .includeOriginal = draft.includeOriginal,
        .bytes = draft.bodyText.len,
        .maxBytes = max_body,
        .exact = true,
        .overLimit = draft.bodyText.len > max_body,
        .admissionError = problem,
        .sendable = problem == null,
    });
}

// The independent wire digest also covers the immutable source of a reply.
// Each variable-length field carries its UTF-8 byte length, not a rune count.
fn sourceDigest(draft: t.Draft, account: Text, recipients: envelope.Wire) ![32]u8 {
    var hash = Sha.init(.{});
    // Absent groups select the legacy profile. In v2 an empty group still
    // contributes a zero length, so moving a recipient changes the digest.
    hash.update(if (recipients.cc == null) "sail/terminal-source/v1\x00" else "sail/terminal-source/v2\x00");
    var word: [8]u8 = undefined;
    std.mem.writeInt(u64, &word, if (draft.replySourceMessageId) |id| try messageId(id) else 0, .little);
    hash.update(&word);
    for ([_]?Text{ account, recipients.to, recipients.cc, recipients.bcc, draft.subject, @tagName(draft.bodyFormat), draft.bodyText }) |field| {
        const value = field orelse continue;
        std.mem.writeInt(u64, &word, value.len, .little);
        hash.update(&word);
        hash.update(value);
    }
    return hash.finalResult();
}

fn unhex(comptime n: usize, raw: Text) ![n]u8 {
    var bytes: [n]u8 = undefined;
    if (raw.len != 2 * n) return error.SailInvalidResponse;
    for (raw) |c| if (!std.ascii.isHex(c) or std.ascii.isUpper(c)) return error.SailInvalidResponse;
    _ = std.fmt.hexToBytes(&bytes, raw) catch return error.SailInvalidResponse;
    return bytes;
}

const Receipt = struct {
    id: Text,
    accepted: bool,
    permission: [32]u8,

    fn check(data: Value, source: [32]u8) !Receipt {
        const id = j.text(data, "id");
        _ = try messageId(id);
        const remote = try unhex(32, j.text(data, "sourceDigest"));
        if (!eq(&source, &remote)) return error.SailSourceMismatch;
        return .{
            .id = id,
            .accepted = try flag(data, "accepted"),
            .permission = try unhex(32, j.text(data, "permissionDigest")),
        };
    }
};

fn result(a: A, store: *storage.Store, op: storage.Operation) !Value {
    var response = try core.Session.settledMutationReceipt(a, store, op, true);
    try response.object.put(a, "operationId", .{ .string = op.id });
    return response;
}

fn record(a: A, store: *storage.Store, op: *storage.Operation, state: Text, reason: Text) !Value {
    op.outcome = state;
    op.errorCode = reason;
    store.save() catch return error.UnknownOutcome;
    return result(a, store, op.*);
}

fn reserve(a: A, store: *storage.Store, operation: Text, hash: [64]u8, draft_id: Text, item: Text) !*storage.Operation {
    for (store.state.operations) |*op| if (eq(op.id, operation)) {
        if (!eq(op.outcome, "unknown") or !eq(op.hash, &hash) or !eq(op.draftId, draft_id) or !eq(op.messageId, item)) return error.OperationConflict;
        return op;
    };
    if (store.state.operations.len >= 1000) return error.OperationJournalFull;
    const index = store.state.operations.len;
    const ops = try a.alloc(storage.Operation, index + 1);
    @memcpy(ops[0..index], store.state.operations);
    ops[index] = .{ .id = operation, .hash = try a.dupe(u8, &hash), .draftId = draft_id, .messageId = item };
    store.state.operations = ops;
    // The local journal must survive an interrupted response before any
    // release request may leave this process. A prepare alone cannot send.
    try store.save();
    return &ops[index];
}

fn plan(a: A, account: Text, draft: t.Draft, operation: Text, digest: [64]u8, old: ?storage.Operation) !Value {
    return j.value(a, .{
        .dryRun = true,
        .status = if (old != null) @as(Text, "recorded") else "planned",
        .sendable = old == null,
        .operationId = operation,
        .contentDigest = digest[0..],
        .draftId = draft.id,
        .from = t.Address{ .address = account },
        .to = draft.to,
        .cc = draft.cc,
        .bcc = draft.bcc,
        .subject = draft.subject,
        .bodyFormat = @tagName(draft.bodyFormat),
        .bytes = draft.bodyText.len,
        .maxBytes = max_body,
        .replay = old,
    });
}

pub fn run(s: anytype, a: A, client: Client, req: Value, account: Text) !Value {
    const saved = eq(j.text(req, "cmd"), "draft.send");
    const dry_run = try j.boolean(req, "dryRun", false);
    const operation = try operationId(req);
    const draft_id = if (saved) try j.required(req, "draftId") else "";
    if (saved and !dry_run and j.get(req, "expectedContentDigest") == null) return error.SailReviewRequired;
    var store = try s.openStore(a, account, dry_run);
    defer store.close();
    const old = try store.findOperation(a, operation);
    if (old) |prior| {
        if (saved and !eq(prior.draftId, draft_id)) return error.OperationConflict;
        if (saved and !dry_run and !eq(prior.outcome, "unknown")) {
            const retained = try store.draft(draft_id);
            try core.requireReviewedDigest(req, &outcome.sailReview(prior.hash, account, draft_id, retained.replySourceMessageId orelse ""));
            return result(a, &store, prior);
        }
    }

    var draft = if (saved) try store.draft(draft_id) else try core.decodeDraft(a, j.get(req, "draft") orelse return error.MissingField);
    const digest = try outcome.digest(a, draft, account, null);
    const review = if (saved) outcome.sailReview(&digest, account, draft_id, draft.replySourceMessageId orelse "") else digest;
    try core.requireReviewedDigest(req, &review);
    try validate(draft, account);
    if (old) |prior| {
        if (!eq(prior.hash, &digest)) return error.OperationConflict;
        if (!dry_run and !eq(prior.outcome, "unknown")) return result(a, &store, prior);
    }
    for (store.state.operations) |op| {
        if (!eq(op.outcome, "unknown") or eq(op.id, operation)) continue;
        if (eq(op.hash, &digest) or (saved and eq(op.draftId, draft_id))) return error.UnknownOutcome;
    }
    if (dry_run) return plan(a, account, draft, operation, review, old);
    if (saved and try @import("operation_history.zig").immutableSource(&store, draft_id)) return error.ArchivedDraftReadOnly;
    if (old == null) {
        try store.compactHistory();
        if (store.state.operations.len >= 1000) return error.OperationJournalFull;
    }
    const current = try status(a, client, account);
    if (!current.canSend) return error.SailSendPermissionRequired;
    if (current.selfTrial) {
        for ([_][]const t.Address{ draft.to, draft.cc, draft.bcc }) |group| {
            for (group) |entry| if (!eq(account, entry.address)) return error.SailTrialRecipient;
        }
    }

    if (!saved) if (old) |prior| {
        const retained = try store.draft(prior.draftId);
        if (!eq(&digest, &(try outcome.digest(a, retained, account, null)))) return error.OperationConflict;
        draft = retained;
    };
    const recipients = try envelope.Wire.encode(a, draft);
    const source = try sourceDigest(draft, account, recipients);
    const key = storage.Store.hash(operation);
    const prepared = try client.call(a, .prepare, .{
        .operation = key[0..],
        .to = recipients.to,
        .cc = recipients.cc,
        .bcc = recipients.bcc,
        .subject = draft.subject,
        .body = draft.bodyText,
        .format = @tagName(draft.bodyFormat),
        .replyToId = draft.replySourceMessageId,
    });
    const first = try Receipt.check(prepared, source);
    // A replacement device key or mailbox must never release a second item
    // while the first device's receipt is still uncertain.
    if (old) |prior| if (!eq(prior.messageId, first.id)) return error.OperationConflict;
    const fields = j.text(prepared, "fields");
    const signature = if (first.accepted) null else try client.signRelease(try unhex(80, fields), first.permission, source);
    // Prepare cannot send. Avoid leaving an orphan for every refused or
    // interrupted direct request. Once prepared, persist the exact source
    // and its recovery identity before any release can leave this process.
    if (!saved and old == null) draft = try store.putPreparedDraft(draft, operation, &digest);
    const op = try reserve(a, &store, operation, digest, draft.id, first.id);
    const proof = signature orelse return record(a, &store, op, "applied", "");
    const released = client.call(a, .release, .{
        .operation = key[0..],
        .id = first.id,
        .fields = fields,
        .replyToId = draft.replySourceMessageId,
        .signature = proof[0..],
    }) catch |err| {
        // A failed attempt at reconciling an older unknown receipt does
        // not resolve that receipt. The next check still needs the same ID.
        const refused = switch (err) {
            error.SailInvalidRequest, error.SailPairingRequired, error.SailAccessDenied, error.SailNotFound, error.SailConflict, error.SailTooLarge, error.SailInvalidMarkdown, error.SailRateLimited => true,
            else => false,
        };
        return record(a, &store, op, if (refused and old == null) "rejected" else "unknown", @errorName(err));
    };
    const last = Receipt.check(released, source) catch |err| return record(a, &store, op, "unknown", @errorName(err));
    if (!last.accepted or !eq(last.id, first.id) or !eq(&first.permission, &last.permission))
        return record(a, &store, op, "unknown", "SailInvalidResponse");
    return record(a, &store, op, "applied", "");
}

test "Sail review binds source bytes and the original message to an explicit send" {
    const expect = std.testing.expect;
    const expectError = std.testing.expectError;
    const address = "alex@example.test";
    var draft: t.Draft = .{
        .to = &.{.{ .address = address }},
        .subject = "Æ",
        .bodyText = "**mail**",
        .bodyFormat = .markdown,
    };
    try validate(draft, address);
    const recipients = try envelope.Wire.encode(std.testing.allocator, draft);
    const first = try sourceDigest(draft, address, recipients);
    try std.testing.expectEqualStrings("7ebeb9ff6203697c311c326331ee25f15eb76b5634b4534157a8242e42436429", &std.fmt.bytesToHex(first, .lower));
    draft.replySourceMessageId = "72";
    try expect(!eq(&first, &(try sourceDigest(draft, address, recipients))));
    draft.replySourceMessageId = "072";
    try expectError(error.SailUnsupported, validate(draft, address));
    draft.replySourceMessageId = null;
    draft.cc = draft.to;
    try expectError(error.SailDuplicateRecipient, validate(draft, address));
    draft.cc = &.{};
    const body: [max_body + 1]u8 = @splat('x');
    draft.bodyText = body[0..max_body];
    try validate(draft, address);
    draft.bodyText = &body;
    try expectError(error.SailTooLarge, validate(draft, address));
}

test "Sail: a reviewed group reply signs recipient roles in order and never accepts a legacy digest" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const account = "alex@example.test";
    var draft: t.Draft = .{
        .to = &.{ .{ .address = account }, .{ .address = "ben@example.test", .name = "Ben Example" } },
        .cc = &.{.{ .address = "pat@example.test" }},
        .bcc = &.{.{ .address = "hidden@example.test" }},
        .subject = "Æ",
        .bodyText = "**mail**",
        .bodyFormat = .markdown,
        .replySourceMessageId = "72",
    };
    const signed = try sourceDigest(draft, account, try envelope.Wire.encode(a, draft));
    try std.testing.expectEqualStrings("64129475e667e0ca480468f6661fadeca2b631e86775503966cf2a728fae8dde", &std.fmt.bytesToHex(signed, .lower));
    std.mem.swap([]const t.Address, &draft.cc, &draft.bcc);
    try std.testing.expect(!eq(&signed, &(try sourceDigest(draft, account, try envelope.Wire.encode(a, draft)))));
    draft.to = draft.to[0..1];
    draft.cc = &.{};
    draft.bcc = &.{};
    const legacy = try sourceDigest(draft, account, try envelope.Wire.encode(a, draft));
    const remote = std.fmt.bytesToHex(legacy, .lower);
    try std.testing.expectError(error.SailSourceMismatch, Receipt.check(try j.value(a, .{
        .id = "23",
        .accepted = false,
        .sourceDigest = remote[0..],
        .permissionDigest = remote[0..],
    }), signed));
}

test "Sail receipts require positive IDs and the exact message source" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const digest: [32]u8 = @splat(0x41);
    const public = std.fmt.bytesToHex(digest, .lower);
    const receipt = try j.value(a, .{
        .id = "200",
        .sourceDigest = public[0..],
        .permissionDigest = public[0..],
        .accepted = true,
    });
    try std.testing.expect((try Receipt.check(receipt, digest)).accepted);
    try std.testing.expectError(error.SailSourceMismatch, Receipt.check(receipt, @splat(0)));
    for ([_]Text{ "", "0", "01", "-1", "9223372036854775808", "one" }) |bad| {
        try std.testing.expectError(error.SailInvalidResponse, messageId(bad));
    }
}
