//! Sail signs the configured origin verbatim. Accept only the canonical
//! spelling, and route the local trial without a hostname lookup.
const std = @import("std");

pub const Operation = enum {
    challenge,
    account,
    counts,
    list,
    peek,
    read,
    headers,
    delivery,
    contacts,
    star,
    mark,
    move,
    draft,
    prepare,
    release,

    pub fn bodyLimit(self: Operation) usize {
        return switch (self) {
            .draft, .prepare => 208 * 1024,
            else => 16 * 1024,
        };
    }
};

const trial = "http://localhost:";
const secure = "https://";
pub const path = "/native/v1/";

fn checkPort(text: []const u8, default: u16) !void {
    if (text.len == 0 or text.len > 5 or text[0] == '0') return error.SailInvalidOrigin;
    for (text) |c| if (!std.ascii.isDigit(c)) return error.SailInvalidOrigin;
    const port = std.fmt.parseInt(u16, text, 10) catch return error.SailInvalidOrigin;
    if (port == default) return error.SailInvalidOrigin;
}

pub fn validate(origin: []const u8) !void {
    if (std.mem.startsWith(u8, origin, trial)) return checkPort(origin[trial.len..], 80);
    if (!std.mem.startsWith(u8, origin, secure)) return error.SailInvalidOrigin;
    const authority = origin[secure.len..];
    const end = std.mem.indexOfScalar(u8, authority, ':') orelse authority.len;
    if (end != authority.len) try checkPort(authority[end + 1 ..], 443);
    const host = authority[0..end];
    if (host.len > 253 or std.mem.indexOfScalar(u8, host, '.') == null) return error.SailInvalidOrigin;
    var labels = std.mem.splitScalar(u8, host, '.');
    var suffix_letter = false;
    while (labels.next()) |label| {
        if (label.len == 0 or label.len > 63 or label[0] == '-' or label[label.len - 1] == '-') return error.SailInvalidOrigin;
        suffix_letter = false;
        for (label) |c| {
            if (std.ascii.isLower(c)) {
                suffix_letter = true;
            } else if (c != '-' and !std.ascii.isDigit(c)) return error.SailInvalidOrigin;
        }
    }
    if (!suffix_letter) return error.SailInvalidOrigin;
}

pub const Endpoint = struct { uri: std.Uri, authority: []const u8 };

pub fn endpoint(origin: []const u8, op: Operation, buf: *[320]u8) !Endpoint {
    try validate(origin);
    const local = std.mem.startsWith(u8, origin, trial);
    const url = if (local)
        try std.fmt.bufPrint(buf, "http://127.0.0.1:{s}" ++ path ++ "{s}", .{ origin[trial.len..], @tagName(op) })
    else
        try std.fmt.bufPrint(buf, "{s}" ++ path ++ "{s}", .{ origin, @tagName(op) });
    return .{
        .uri = try std.Uri.parse(url),
        .authority = origin[if (local) @as(usize, "http://".len) else secure.len..],
    };
}

test "Sail: the trial dials IPv4 loopback but signs the literal localhost origin" {
    var buf: [320]u8 = undefined;
    const local = try endpoint("http://localhost:17301", .peek, &buf);
    try std.testing.expectEqualStrings("127.0.0.1", local.uri.host.?.percent_encoded);
    try std.testing.expectEqual(@as(u16, 17301), local.uri.port.?);
    try std.testing.expectEqualStrings("localhost:17301", local.authority);
    try std.testing.expectEqualStrings("/native/v1/peek", local.uri.path.percent_encoded);
    const service = try endpoint("https://mail.example.test:8443", .prepare, &buf);
    try std.testing.expectEqualStrings("mail.example.test", service.uri.host.?.percent_encoded);
    try std.testing.expectEqualStrings("mail.example.test:8443", service.authority);
    try validate("https://mail.example.test");
}

test "Sail: reject noncanonical destinations before reading credentials" {
    for ([_][]const u8{
        "",                                "http://example.test",            "http://localhost",               "http://localhost:80",      "http://localhost:0080",
        "http://localhost:0",              "http://localhost:65536",         "http://localhost:7/",            "http://127.0.0.1:8000",    "https://mail.example.test/",
        "https://mail.example.test?query", "https://mail.example.test#part", "https://user@mail.example.test", "https://example.test:443", "https://mail.example.test:001",
        "https://Mail.example.test",       "HTTPS://example.test",           "https://127.0.0.1",              "https://example.test.",
        "https://máil.example.test",
        "https://mail..test",              "https://example.-test",          "https://example.test\r\n",
    }) |url| try std.testing.expectError(error.SailInvalidOrigin, validate(url));
}
