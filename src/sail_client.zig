//! Native Sail transport. Pairing is offline. One API call performs one
//! challenge and one signed POST, with no automatic retries or browser state.
const std = @import("std");
const bounded = @import("bounded.zig");
const Config = @import("config.zig").Config;
const http = @import("http_client.zig");
const keyring = @import("keyring.zig");
const limits = @import("limits.zig");
const Account = @import("model.zig").Account;
const site = @import("sail_origin.zig");
const Ed = std.crypto.sign.Ed25519;
const Sha = std.crypto.hash.sha2.Sha256;
const base64 = std.base64.standard.Encoder;
const Allocator = std.mem.Allocator;
const Value = std.json.Value;
const Hex = [64]u8;
pub const Operation = site.Operation;

fn digest(data: []const u8) [32]u8 {
    var hash: [32]u8 = undefined;
    Sha.hash(data, &hash, .{});
    return hash;
}

fn lowerHex(value: []const u8) bool {
    if (value.len != 64) return false;
    for (value) |c| if (!std.ascii.isDigit(c) and (c < 'a' or c > 'f')) return false;
    return true;
}

// The terminal store can clear all grants belonging to a Gmail address.
// Use a disjoint storage identity, even when both providers use that address.
const Identity = struct {
    const suffix = "@sail.invalid";
    account: [64 + suffix.len]u8,
    client: [keyring.sail_client_prefix.len + 64]u8,
    grant: Hex,

    fn forAccount(origin: []const u8, address: []const u8) Identity {
        var hash = Sha.init(.{});
        hash.update("omagma-sail-device/v1\x00");
        hash.update(origin);
        hash.update("\x00");
        hash.update(address);
        const id = std.fmt.bytesToHex(hash.finalResult(), .lower);
        return .{
            .account = id ++ suffix.*,
            .client = keyring.sail_client_prefix.* ++ std.fmt.bytesToHex(digest(origin), .lower),
            .grant = id,
        };
    }

    fn lookup(self: *const Identity, io: std.Io, store: keyring.Settings, buffer: []u8) !?[]const u8 {
        return keyring.lookupTerminal(io, store, &self.account, &self.client, &self.grant, buffer) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => return error.SailCredentialUnavailable,
        };
    }

    fn keys(self: *const Identity, io: std.Io, store: keyring.Settings, create: bool, out: *Ed.KeyPair) !void {
        var secret: [limits.secret]u8 = undefined;
        defer std.crypto.secureZero(u8, &secret);
        var seed: [Ed.KeyPair.seed_length]u8 = undefined;
        defer std.crypto.secureZero(u8, &seed);
        if (try self.lookup(io, store, &secret)) |stored| {
            if (!lowerHex(stored)) return error.SailInvalidKey;
            _ = std.fmt.hexToBytes(&seed, stored) catch return error.SailInvalidKey;
        } else {
            if (!create) return error.SailPairingRequired;
            try io.randomSecure(&seed);
            var encoded = std.fmt.bytesToHex(seed, .lower);
            defer std.crypto.secureZero(u8, &encoded);
            keyring.storeTerminal(io, store, &self.account, &self.client, &self.grant, &encoded) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                else => return error.SailCredentialUnavailable,
            };
            // Only advertise a public key after confirming the selected
            // credential store can actually return its matching private seed.
            const saved = try self.lookup(io, store, &secret) orelse return error.SailCredentialUnavailable;
            if (saved.len != encoded.len or !std.crypto.timing_safe.eql(Hex, saved[0..64].*, encoded))
                return error.SailCredentialUnavailable;
        }
        out.* = Ed.KeyPair.generateDeterministic(seed) catch return error.SailInvalidKey;
    }
};

const label = "sail=";
const parameters = "(\"@method\" \"@target-uri\" \"content-digest\" \"x-sail-account\");keyid=\"";
const between = "\";nonce=\"";
const tail = "\";alg=\"ed25519\";tag=\"sail-v1\"";
const release_purpose = "sail/terminal-send/v1\x00";

const Proof = struct {
    hash: [54]u8,
    input: [label.len + parameters.len + 64 + between.len + 64 + tail.len]u8,
    signature: [95]u8,

    fn make(keys: *const Ed.KeyPair, origin: []const u8, address: []const u8, op: Operation, nonce: Hex, body: []const u8) !Proof {
        var hash: [44]u8 = undefined;
        _ = base64.encode(&hash, &digest(body));
        const content = "sha-256=:".* ++ hash ++ ":".*;
        const public = std.fmt.bytesToHex(keys.public_key.toBytes(), .lower);
        const params = parameters.* ++ public ++ between.* ++ nonce ++ tail.*;
        var buffer: [1024]u8 = undefined;
        const signed = try std.fmt.bufPrint(&buffer,
            \\"@method": POST
            \\"@target-uri": {s}/native/v1/{s}
            \\"content-digest": {s}
            \\"x-sail-account": {s}
            \\"@signature-params": {s}
        , .{ origin, @tagName(op), content, address, params });
        const signature = keys.sign(signed, null) catch return error.SailInvalidKey;
        var encoded: [88]u8 = undefined;
        _ = base64.encode(&encoded, &signature.toBytes());
        return .{ .hash = content, .input = label.* ++ params, .signature = "sail=:".* ++ encoded ++ ":".* };
    }

    fn headers(self: *const Proof, address: []const u8) http.SailHeaders {
        return .{ .account = address, .digest = &self.hash, .input = &self.input, .signature = &self.signature };
    }
};

fn checkStatus(status: u16) !void {
    switch (status) {
        200 => {},
        400 => return error.SailInvalidRequest,
        401 => return error.SailPairingRequired,
        403 => return error.SailAccessDenied,
        404 => return error.SailNotFound,
        409 => return error.SailConflict,
        413 => return error.SailTooLarge,
        422 => return error.SailInvalidMarkdown,
        429 => return error.SailRateLimited,
        507 => return error.SailStorageFull,
        500...506, 508...599 => return error.SailUnavailable,
        else => return error.SailInvalidResponse,
    }
}

fn post(client: *http.Client, origin: []const u8, op: Operation, headers: ?http.SailHeaders, payload: []u8, out: []u8) ![]const u8 {
    const response = client.requestSail(origin, op, headers, payload, out) catch |err| switch (err) {
        error.Canceled, error.SailTooLarge, error.SailInvalidRequest, error.SailInvalidOrigin => return err,
        error.SailInvalidResponse, error.ResponseTooLarge, error.RedirectRejected, error.CompressionRejected => return error.SailInvalidResponse,
        else => return error.SailTransport,
    };
    try checkStatus(response.status);
    return response.body;
}

// Borrow only from a response buffer with the same lifetime as the output.
fn parse(a: Allocator, raw: []const u8) !Value {
    bounded.preflight(raw) catch return error.SailInvalidResponse;
    const value = std.json.parseFromSliceLeaky(Value, a, raw, .{
        .allocate = .alloc_if_needed,
        .max_value_len = limits.response,
        .duplicate_field_behavior = .@"error",
    }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.SailInvalidResponse,
    };
    if (value != .object) return error.SailInvalidResponse;
    return value;
}

fn challenge(client: *http.Client, origin: []const u8, address: []const u8, public: Hex) !Hex {
    var buf: [512]u8 = undefined;
    var request = std.Io.Writer.fixed(&buf);
    try std.json.Stringify.value(.{ .account = address, .publicKey = @as([]const u8, &public) }, .{}, &request);
    var out: [512]u8 = undefined;
    const raw = try post(client, origin, .challenge, null, request.buffered(), &out);
    var scratch: [4096]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&scratch);
    const result = try parse(fixed.allocator(), raw);
    const nonce = result.object.get("nonce") orelse return error.SailInvalidResponse;
    if (nonce != .string or !lowerHex(nonce.string)) return error.SailInvalidResponse;
    return nonce.string[0..64].*;
}

fn encode(a: Allocator, op: Operation, body: anytype) ![]u8 {
    // Anonymous .{} is a zero-length tuple, but empty operations use {}.
    if (comptime @TypeOf(body) == @TypeOf(.{})) return a.dupe(u8, "{}");
    const options: std.json.Stringify.Options = .{ .emit_null_optional_fields = false };
    var buffer: [4096]u8 = undefined;
    var count = std.Io.Writer.Discarding.init(&buffer);
    try std.json.Stringify.value(body, options, &count.writer);
    if (count.fullCount() > op.bodyLimit()) return error.SailTooLarge;
    const raw = try a.alloc(u8, @intCast(count.fullCount()));
    errdefer a.free(raw);
    var writer = std.Io.Writer.fixed(raw);
    try std.json.Stringify.value(body, options, &writer);
    if (writer.end != raw.len or raw.len < 2 or raw[0] != '{' or raw[raw.len - 1] != '}') return error.SailInvalidRequest;
    return raw;
}

pub const Client = struct {
    io: std.Io,
    config: *const Config,
    index: usize,

    pub fn init(io: std.Io, config: *const Config, index: usize) Client {
        return .{ .io = io, .config = config, .index = index };
    }

    fn account(self: Client) !*const Account {
        if (self.index >= self.config.count or self.index >= self.config.accounts.len) return error.UnknownAccount;
        const row = &self.config.accounts[self.index];
        if (row.provider != .sail) return error.SailAccessDenied;
        if (!row.enabled) return error.AccountDisabled;
        if (self.config.credential_store == .vault or self.config.runtime_provider != null) return error.SailVaultUnsupported;
        try site.validate(row.sail_origin.slice());
        try bounded.address(row.address.slice());
        for (row.address.slice()) |c| if (std.ascii.isUpper(c)) return error.InvalidAddress;
        return row;
    }

    pub fn pair(self: Client) !Hex {
        const row = try self.account();
        const identity = Identity.forAccount(row.sail_origin.slice(), row.address.slice());
        var keys: Ed.KeyPair = undefined;
        defer std.crypto.secureZero(u8, std.mem.asBytes(&keys));
        try identity.keys(self.io, self.config.credentials(), true, &keys);
        return std.fmt.bytesToHex(keys.public_key.toBytes(), .lower);
    }

    pub fn signRelease(self: Client, fields: [80]u8, permission: [32]u8, source: [32]u8) ![128]u8 {
        const row = try self.account();
        const identity = Identity.forAccount(row.sail_origin.slice(), row.address.slice());
        var keys: Ed.KeyPair = undefined;
        defer std.crypto.secureZero(u8, std.mem.asBytes(&keys));
        try identity.keys(self.io, self.config.credentials(), false, &keys);
        const signed = keys.sign(&(release_purpose.* ++ fields ++ permission ++ source), null) catch return error.SailInvalidKey;
        return std.fmt.bytesToHex(signed.toBytes(), .lower);
    }

    pub fn call(self: Client, a: Allocator, op: Operation, body: anytype) !Value {
        if (op == .challenge) return error.SailInvalidRequest;
        const row = try self.account();
        const payload = try encode(a, op, body);
        defer {
            std.crypto.secureZero(u8, payload);
            a.free(payload);
        }
        return self.callEncoded(a, row, op, payload);
    }

    fn callEncoded(self: Client, a: Allocator, row: *const Account, op: Operation, payload: []u8) !Value {
        const origin = row.sail_origin.slice();
        const address = row.address.slice();
        const identity = Identity.forAccount(origin, address);
        var client = http.Client.init(self.io) catch return error.SailTransport;
        defer client.deinit();
        const proof = blk: {
            var keys: Ed.KeyPair = undefined;
            defer std.crypto.secureZero(u8, std.mem.asBytes(&keys));
            try identity.keys(self.io, self.config.credentials(), false, &keys);
            const public = std.fmt.bytesToHex(keys.public_key.toBytes(), .lower);
            const nonce = try challenge(&client, origin, address, public);
            break :blk try Proof.make(&keys, origin, address, op, nonce, payload);
        };
        const size: usize = switch (op) {
            .list, .peek, .read, .headers, .contacts => limits.response,
            .delivery => 16 * 1024, // 32 status records with up to 254 mailbox bytes each.
            else => 4096,
        };
        const out = try a.alloc(u8, size);
        const raw = try post(&client, origin, op, proof.headers(address), payload, out);
        const result = try parse(a, raw);
        if (op == .account) {
            const owner = result.object.get("account") orelse return error.SailInvalidResponse;
            if (owner != .string or !std.mem.eql(u8, owner.string, address)) return error.SailInvalidResponse;
        }
        return result;
    }
};

test "Sail: a signed request covers the exact public URL, body and account" {
    const t = std.testing;
    var keys = try Ed.KeyPair.generateDeterministic(@splat(1));
    defer std.crypto.secureZero(u8, std.mem.asBytes(&keys));
    const nonce: Hex = @splat('a');
    const body = "{\"id\":\"17\"}";
    const proof = try Proof.make(&keys, "http://localhost:17301", "owner@example.test", .peek, nonce, body);
    const public = std.fmt.bytesToHex(keys.public_key.toBytes(), .lower);
    const expected = "(\"@method\" \"@target-uri\" \"content-digest\" \"x-sail-account\");keyid=\"".* ++
        public ++ "\";nonce=\"".* ++ nonce ++ "\";alg=\"ed25519\";tag=\"sail-v1\"".*;
    try t.expectEqualStrings(&("sail=".* ++ expected), &proof.input);
    var hash: [32]u8 = undefined;
    try std.base64.standard.Decoder.decode(&hash, proof.hash[9..53]);
    try t.expectEqual(digest(body), hash);
    var signature: [64]u8 = undefined;
    try std.base64.standard.Decoder.decode(&signature, proof.signature[6..94]);
    const canonical = "\"@method\": POST\n\"@target-uri\": http://localhost:17301/native/v1/peek\n\"content-digest\": ".* ++
        proof.hash ++ "\n\"x-sail-account\": owner@example.test\n\"@signature-params\": ".* ++ expected;
    try Ed.Signature.fromBytes(signature).verifyStrict(&canonical, keys.public_key);
}

test "Sail: pairing is offline, scoped and stable, release signs all three reviewed fields" {
    const t = std.testing;
    const a = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const parent = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(parent);
    const directory = try std.fmt.allocPrint(a, "{s}/credentials", .{parent});
    defer a.free(directory);
    const config = try a.create(Config);
    defer a.destroy(config);
    config.* = .{ .count = 1, .credential_store = .file };
    try config.credential_directory.set(directory);
    const row = &config.accounts[0];
    row.provider = .sail;
    try row.address.set("owner@example.test");
    try row.sail_origin.set("https://mail.example.test");
    const client = Client.init(io, config, 0);
    const fields: [80]u8 = @splat(11);
    const delegation: [32]u8 = @splat(12);
    const source: [32]u8 = @splat(13);
    try t.expectError(error.SailPairingRequired, client.signRelease(fields, delegation, source));
    const public = try client.pair();
    try t.expect(lowerHex(&public));
    try keyring.clearTerminal(io, config.credentials(), row.address.slice());
    try t.expectEqual(public, try client.pair());
    var key: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&key, &public);
    var signature: [64]u8 = undefined;
    _ = try std.fmt.hexToBytes(&signature, &try client.signRelease(fields, delegation, source));
    const message = "sail/terminal-send/v1\x00".* ++ fields ++ delegation ++ source;
    try Ed.Signature.fromBytes(signature).verifyStrict(&message, try Ed.PublicKey.fromBytes(key));
    try row.sail_origin.set("https://another.example.test");
    try t.expectError(error.SailPairingRequired, client.signRelease(fields, delegation, source));
    try t.expect(!std.mem.eql(u8, &public, &try client.pair()));
    try row.address.set("another@example.test");
    try t.expectError(error.SailPairingRequired, client.signRelease(fields, delegation, source));

    // A malformed existing record must survive a failed pair attempt.
    const id = Identity.forAccount(row.sail_origin.slice(), row.address.slice());
    try keyring.storeTerminal(io, config.credentials(), &id.account, &id.client, &id.grant, "fixture-bad-record");
    try t.expectError(error.SailInvalidKey, client.pair());
    var buffer: [64]u8 = undefined;
    defer std.crypto.secureZero(u8, &buffer);
    try t.expectEqualStrings("fixture-bad-record", (try id.lookup(io, config.credentials(), &buffer)).?);
    config.credential_store = .vault;
    try t.expectError(error.SailVaultUnsupported, client.pair());
    row.provider = .gmail;
    try t.expectError(error.SailAccessDenied, client.pair());
}

test "Sail: native request and response shapes and status codes" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try t.expectEqualStrings("{}", try encode(a, .account, .{}));
    try t.expectEqualStrings("{\"id\":\"17\"}", try encode(a, .read, .{ .id = "17" }));
    try t.expectError(error.SailInvalidResponse, parse(a, "[]"));
    try t.expectError(error.SailInvalidResponse, parse(a, "{\"id\":\"1\",\"id\":\"2\"}"));
    try t.expectError(error.SailPairingRequired, checkStatus(401));
    try t.expectError(error.SailAccessDenied, checkStatus(403));
    try t.expectError(error.SailRateLimited, checkStatus(429));
    try t.expectError(error.SailUnavailable, checkStatus(503));
}
