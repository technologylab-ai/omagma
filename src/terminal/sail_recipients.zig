//! Sail has a smaller, ASCII-only envelope. Display names remain available
//! in local drafts. Only ordered bare mailboxes cross the wire.
const std = @import("std");
const mailbox = @import("recipients.zig");
const t = @import("types.zig");
const Text = []const u8;
const A = std.mem.Allocator;
pub const limit = 32;
const address_bytes = 254;

pub fn checkAddress(value: Text) !void {
    if (value.len == 0 or value.len > address_bytes) return error.SailInvalidRecipient;
    for (value) |c| if (c <= ' ' or c >= 127 or c == '"' or c == '[' or c == ',') return error.SailInvalidRecipient;
    const at = std.mem.findScalar(u8, value, '@') orelse return error.SailInvalidRecipient;
    if (at > 64) return error.SailInvalidRecipient;
    mailbox.validateAddress(value) catch return error.SailInvalidRecipient;
    const domain = value[at + 1 ..];
    const dot = std.mem.lastIndexOfScalar(u8, domain, '.') orelse return error.SailInvalidRecipient;
    for (domain[dot + 1 ..]) |c| if (std.ascii.isAlphabetic(c)) return;
    return error.SailInvalidRecipient;
}

pub const Seen = struct {
    addresses: [limit]Text = undefined,
    count: usize = 0,

    pub fn add(self: *Seen, value: Text) !void {
        if (self.count == limit) return error.SailTooManyRecipients;
        try checkAddress(value);
        for (self.addresses[0..self.count]) |old| {
            if (std.ascii.eqlIgnoreCase(value, old)) return error.SailDuplicateRecipient;
        }
        self.addresses[self.count] = value;
        self.count += 1;
    }
};

/// Check strings before the common Gmail parser deduplicates them. Scanner
/// tokens last one callback, so preserve at most 32 bare addresses here.
pub fn checkField(text: Text) !void {
    if (text.len == 0) return;
    const Scanner = struct {
        seen: Seen = .{},
        scratch: [limit][address_bytes]u8 = undefined,

        pub fn visit(self: *@This(), value: Text) !void {
            if (self.seen.count == limit) return error.SailTooManyRecipients;
            if (value.len > address_bytes) return error.SailInvalidRecipient;
            const copy = self.scratch[self.seen.count][0..value.len];
            @memcpy(copy, value);
            try self.seen.add(copy);
        }
    };
    var scanner: Scanner = .{};
    try mailbox.scanAddresses(text, &scanner);
}

pub fn validate(draft: t.Draft) !void {
    var seen: Seen = .{};
    for ([_][]const t.Address{ draft.to, draft.cc, draft.bcc }) |group| {
        for (group) |entry| try seen.add(entry.address);
    }
    if (seen.count == 0) return error.MissingRecipient;
}

fn join(a: A, group: []const t.Address) !Text {
    if (group.len == 0) return "";
    if (group.len == 1) return group[0].address;
    if (group.len > limit) return error.SailTooManyRecipients;
    var parts: [limit]Text = undefined;
    for (group, 0..) |entry, i| parts[i] = entry.address;
    return std.mem.join(a, ",", parts[0..group.len]);
}

pub const Wire = struct {
    to: Text,
    cc: ?Text,
    bcc: ?Text,

    /// Omit both optional fields for a legacy single To. All other
    /// envelopes include all three fields, even when a group is empty.
    pub fn encode(a: A, draft: t.Draft) !Wire {
        try validate(draft);
        const legacy = draft.to.len == 1 and draft.cc.len == 0 and draft.bcc.len == 0;
        return .{
            .to = try join(a, draft.to),
            .cc = if (legacy) null else try join(a, draft.cc),
            .bcc = if (legacy) null else try join(a, draft.bcc),
        };
    }
};

test "Sail: validate ASCII mailboxes and all three recipient fields before submission" {
    const expectError = std.testing.expectError;
    const one = [_]t.Address{.{ .address = "alex@example.test" }};
    const same = [_]t.Address{.{ .address = "ALEX@EXAMPLE.TEST" }};
    try expectError(error.MissingRecipient, validate(.{}));
    try validate(.{ .cc = &one });
    try validate(.{ .bcc = &same });
    try expectError(error.SailDuplicateRecipient, validate(.{ .to = &one, .bcc = &same }));
    try expectError(error.SailDuplicateRecipient, checkField("Alex <alex@example.test>, alex@example.test"));
    try checkField("\"Example, Alex\" <alex@example.test>, other@example.test");
    const local: [65]u8 = @splat('a');
    for ([_]Text{ "", "a@b,cc@d", "a@b c", "café@example.test", "\"a,b\"@example.test", "a@[127.0.0.1]", "a@single", "a@domain.123", "a@127.0.0.1", &(local ++ "@example.test".*) }) |bad| {
        try expectError(error.SailInvalidRecipient, checkAddress(bad));
    }
    try checkAddress(&(local[0..64].* ++ "@example.test".*));
}

test "Sail: role order survives wire encoding and only a single To omits Cc and Bcc" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var group: [limit + 1]t.Address = undefined;
    for (&group, 0..) |*entry, i| entry.* = .{ .address = try std.fmt.allocPrint(a, "n{d}@example.test", .{i}) };
    const one = try Wire.encode(a, .{ .to = group[0..1] });
    try std.testing.expect(one.cc == null and one.bcc == null);
    const blind = try Wire.encode(a, .{ .bcc = group[0..2] });
    try std.testing.expectEqualStrings("", blind.to);
    try std.testing.expectEqualStrings("", blind.cc.?);
    try std.testing.expectEqualStrings("n0@example.test,n1@example.test", blind.bcc.?);
    try validate(.{ .to = group[0..30], .cc = group[30..31], .bcc = group[31..32] });
    try std.testing.expectError(error.SailTooManyRecipients, validate(.{ .to = group[0..30], .cc = group[30..31], .bcc = group[31..] }));
}
