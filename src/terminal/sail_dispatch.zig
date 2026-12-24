//! Keep provider selection ahead of Gmail authorization, caching and writes.
//! Only the named local composer/history operations share Session's dispatch.
const std = @import("std");
const j = @import("json.zig");
const Client = @import("../sail_client.zig").Client;
const send = @import("sail_send.zig");
const A = std.mem.Allocator;
const Value = j.Value;

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

pub fn run(s: anytype, a: A, req: Value, index: usize) !?Value {
    if (!@import("send_memory.zig").native or s.options.fixtures) return error.SailUnsupported;
    if (s.vault_owner != null or s.config.credential_store == .vault) return error.SailVaultUnsupported;
    const account = &s.config.accounts[index];
    const address = account.address.slice();
    if (!eq(address, try j.required(req, "account"))) return error.UnknownAccount;
    const cmd = try j.required(req, "cmd");
    if (eq(cmd, "accounts.identities")) {
        const primary = @import("store.zig").Identity{
            .address = address,
            .name = account.sender_name.slice(),
            .signature = account.signature.slice(),
            .isDefault = true,
        };
        return try j.value(a, .{ .identities = [_]@TypeOf(primary){primary}, .cached = true });
    }
    if (try j.boolean(req, "cacheOnly", false)) return error.SailUnsupported;
    const client = Client.init(s.io, &s.config, index);
    if (eq(cmd, "sail.pair")) {
        const public = try client.pair();
        return try j.value(a, .{
            .publicKey = public[0..],
            .origin = account.sail_origin.slice(),
            .steps = "In Sail, open Devices and add Omagma. Compare the public key before confirming. To send from the terminal, enable sending there once.",
        });
    }
    if (eq(cmd, "sail.status")) return try j.value(a, try send.status(a, client, address));
    // Check address-list strings before shared parsing can merge identical
    // entries. Structured recipients stay distinct until send validation.
    if (eq(cmd, "mail.send") or eq(cmd, "draft.create") or eq(cmd, "draft.update") or eq(cmd, "draft.patch") or eq(cmd, "draft.preview")) {
        if (j.get(req, if (eq(cmd, "draft.patch")) "set" else "draft")) |input| {
            for ([_][]const u8{ "to", "cc", "bcc" }) |field| {
                if (j.get(input, field)) |value| if (value == .string) try @import("sail_recipients.zig").checkField(value.string);
            }
        }
    }
    if (eq(cmd, "mail.send") or eq(cmd, "draft.send")) return try send.run(s, a, client, req, address);
    if (eq(cmd, "draft.measure")) {
        var store = try s.openStore(a, address, true);
        defer store.close();
        return try send.measure(a, &store, req);
    }
    const local = [_][]const u8{
        "draft.list",          "draft.read",     "draft.create",       "draft.update",   "draft.preview",
        "draft.recovery-save", "draft.discard",  "draft.restore",      "draft.patch",    "draft.clone",
        "operation.list",      "operation.read", "history.operations", "history.drafts", "history.delete-source",
    };
    for (local) |name| if (eq(cmd, name)) {
        if (try j.boolean(req, "dryRun", false)) return error.DryRunUnsupported;
        return null;
    };
    return try @import("sail_provider.zig").run(s, a, req, index);
}
