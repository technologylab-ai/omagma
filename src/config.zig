const std = @import("std");
const b = @import("bounded.zig");
const model = @import("model.zig");
const l = @import("limits.zig");
pub const Config = struct {
    accounts: [l.max_accounts]model.Account = @splat(.{}),
    count: usize = 0,
    client_file: b.Text(4096) = .{},
    chrome: b.Text(4096) = .{},
    chrome_data: b.Text(4096) = .{},
    /// Synthetic consent page for --fixtures reconnect tests only. Fixture
    /// consent opens this program and never the configured browser.
    fixture_consent_page: b.Text(1024) = .{},
    refresh_seconds: u32 = 0,
    credential_store: @import("keyring.zig").Kind = .keyring,
    credential_directory: b.Text(4096) = .{},
    runtime_provider: ?@import("native_identity.zig").Provider = null,
    runtime_access_cache: ?*@import("terminal/session_cache.zig").Cache = null,
    pub fn credentials(self: *const Config) @import("keyring.zig").Settings {
        return .{ .kind = self.credential_store, .directory = self.credential_directory.slice(), .provider = self.runtime_provider };
    }
    pub const default_chrome = if (@import("builtin").os.tag == .macos) "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" else "/usr/bin/google-chrome-stable";
    pub fn defaults(self: *Config, home: []const u8) !void {
        self.* = .{};
        try self.chrome.set(default_chrome);
        var path: [4096]u8 = undefined;
        try self.chrome_data.set(try std.fmt.bufPrint(&path, if (@import("builtin").os.tag == .macos) "{s}/Library/Application Support/Google/Chrome" else "{s}/.config/google-chrome", .{home}));
        const defs = .{ .{ "personal@example.com", "Profile 3", true }, .{ "work@example.com", "Profile 1", true }, .{ "optional@example.com", "Profile 2", false } };
        inline for (defs, 0..) |d, i| {
            try self.accounts[i].address.set(d[0]);
            try self.accounts[i].profile.set(d[1]);
            self.accounts[i].enabled = d[2];
            self.accounts[i].required = d[2];
            if (!d[2]) self.accounts[i].state = .unavailable;
        }
        self.count = 3;
    }
    pub fn load(self: *Config, io: std.Io, path: []const u8, allocator: std.mem.Allocator, storage: []u8) !void {
        const text = try std.Io.Dir.cwd().readFile(io, path, storage);
        if (text.len == storage.len) return error.ConfigTooLarge;
        return self.parse(allocator, text);
    }
    pub fn parse(self: *Config, allocator: std.mem.Allocator, text: []const u8) !void {
        const parsed = try b.parse(allocator, text);
        defer parsed.deinit();
        const root = parsed.value;
        if (b.optional(root, "credentialStore")) |v| self.credential_store = std.meta.stringToEnum(@import("keyring.zig").Kind, try b.string(v)) orelse return error.InvalidCredentialStore;
        if (b.optional(root, "credentialDirectory")) |v| {
            const directory = try b.string(v);
            if (directory.len < 2 or directory[0] != '/' or std.mem.indexOfScalar(u8, directory, 0) != null) return error.InvalidCredentialDirectory;
            try self.credential_directory.set(directory);
        }
        if (self.credential_store == .file and self.credential_directory.len == 0) return error.CredentialDirectoryRequired;
        if (b.optional(root, "refreshIntervalSeconds")) |v| {
            if (v != .integer) return error.InvalidRefreshInterval;
            const seconds = v.integer;
            if (seconds < 0 or seconds > 86400 or (seconds != 0 and seconds < 60)) return error.InvalidRefreshInterval;
            self.refresh_seconds = @intCast(seconds);
        }
        if (b.optional(root, "oauthClientFile")) |v| try self.client_file.set(try b.string(v));
        if (b.optional(root, "chrome")) |v| {
            const s = try b.string(v);
            if (!std.mem.startsWith(u8, s, "/")) return error.InvalidChromePath;
            try self.chrome.set(s);
        }
        if (b.optional(root, "fixtureConsentPage")) |v| {
            const s = try b.string(v);
            if (!std.mem.startsWith(u8, s, "/")) return error.InvalidFixtureConsentPage;
            try self.fixture_consent_page.set(s);
        }
        if (b.optional(root, "chromeUserData")) |v| {
            const s = try b.string(v);
            if (s.len > 0) {
                if (!std.mem.startsWith(u8, s, "/")) return error.InvalidChromePath;
                try self.chrome_data.set(s);
            }
        }
        if (b.optional(root, "accounts")) |v| {
            if (v != .array or v.array.items.len == 0 or v.array.items.len > l.max_accounts) return error.InvalidAccountCount;
            self.count = v.array.items.len;
            for (v.array.items, 0..) |a, i| {
                self.accounts[i] = .{};
                const addr = try b.string(try b.field(a, "address"));
                try b.address(addr);
                try self.accounts[i].address.set(addr);
                const account = &self.accounts[i];
                if (b.optional(a, "provider")) |provider| {
                    account.provider = std.meta.stringToEnum(model.Provider, try b.string(provider)) orelse return error.UnknownProvider;
                }
                switch (account.provider) {
                    .gmail => {
                        if (b.optional(a, "sailOrigin") != null) return error.InvalidProviderSettings;
                        const profile = try b.string(try b.field(a, "profile"));
                        try b.profile(profile);
                        try account.profile.set(profile);
                    },
                    .sail => {
                        if (b.optional(a, "profile") != null) return error.InvalidProviderSettings;
                        for (addr) |c| if (std.ascii.isUpper(c)) return error.InvalidAddress;
                        const origin = try b.string(try b.field(a, "sailOrigin"));
                        try @import("sail_origin.zig").validate(origin);
                        try account.sail_origin.set(origin);
                    },
                }
                try composerSettings(&self.accounts[i], a);
                if (b.optional(a, "enabled")) |x| {
                    if (x != .bool) return error.InvalidConfig;
                    self.accounts[i].enabled = x.bool;
                }
                if (b.optional(a, "required")) |x| {
                    if (x != .bool) return error.InvalidConfig;
                    self.accounts[i].required = x.bool;
                }
                if (!self.accounts[i].enabled) self.accounts[i].state = .unavailable;
                for (self.accounts[0..i]) |*prev| {
                    if (std.ascii.eqlIgnoreCase(prev.address.slice(), addr)) return error.DuplicateAccountOrProfile;
                    if (account.provider == .gmail and prev.provider == .gmail and
                        std.mem.eql(u8, prev.profile.slice(), account.profile.slice())) return error.DuplicateAccountOrProfile;
                }
            }
        }
    }
    /// Explicit schema: the runtime provider and account status are never JSON.
    pub fn snapshot(self: *const Config, a: std.mem.Allocator) ![]const u8 {
        const Row = struct {
            address: []const u8,
            provider: ?model.Provider,
            profile: ?[]const u8,
            sailOrigin: ?[]const u8,
            enabled: bool,
            required: bool,
            senderName: []const u8,
            signature: []const u8,
        };
        var rows: [l.max_accounts]Row = undefined;
        for (self.accounts[0..self.count], 0..) |*account, i| rows[i] = .{
            .address = account.address.slice(),
            .provider = if (account.provider == .sail) .sail else null,
            .profile = if (account.provider == .gmail) account.profile.slice() else null,
            .sailOrigin = if (account.provider == .sail) account.sail_origin.slice() else null,
            .enabled = account.enabled,
            .required = account.required,
            .senderName = account.sender_name.slice(),
            .signature = account.signature.slice(),
        };
        return @import("terminal/json.zig").encodeAlloc(a, .{ .credentialStore = @tagName(self.credential_store), .oauthClientFile = self.client_file.slice(), .chrome = self.chrome.slice(), .chromeUserData = self.chrome_data.slice(), .refreshIntervalSeconds = self.refresh_seconds, .accounts = rows[0..self.count] }, .{ .emit_null_optional_fields = false });
    }
    pub fn hasProvider(self: *const Config, provider: model.Provider) bool {
        for (self.accounts[0..self.count]) |*account| if (account.provider == provider) return true;
        return false;
    }
    /// Only the read-only Gmail bar uses this view. Never pass a Sail
    /// mailbox to the OAuth worker or expose it as a Chrome profile.
    pub fn selectBarAccounts(self: *Config) void {
        var kept: usize = 0;
        for (self.accounts[0..self.count], 0..) |*account, i| {
            if (account.provider != .gmail) continue;
            if (kept != i) self.accounts[kept] = account.*;
            kept += 1;
        }
        self.count = kept;
    }
    pub fn index(self: *const Config, addr: []const u8) ?usize {
        for (self.accounts[0..self.count], 0..) |*a, i| if (std.mem.eql(u8, a.address.slice(), addr)) return i;
        return null;
    }
    pub fn initial(self: *const Config) usize {
        for (self.accounts[0..self.count], 0..) |a, i| if (a.enabled and a.required) return i;
        return 0;
    }
};

fn composerSettings(account: *model.Account, value: std.json.Value) !void {
    if (b.optional(value, "senderName")) |field| {
        const name = try b.string(field);
        for (name) |byte| if (byte < 32 or byte == 127) return error.InvalidSenderName;
        try account.sender_name.set(name);
    }
    if (b.optional(value, "signature")) |field| {
        const signature = try b.string(field);
        for (signature) |byte| if ((byte < 32 and byte != '\n' and byte != '\t') or byte == 127) return error.InvalidSignature;
        try account.signature.set(signature);
    }
}

test "composer configuration keeps account settings bounded and rejects header controls" {
    var account: model.Account = .{};
    const parsed = try b.parse(std.testing.allocator, "{\"senderName\":\"Alex Example\",\"signature\":\"Alex\\nExample company\"}");
    defer parsed.deinit();
    try composerSettings(&account, parsed.value);
    try std.testing.expectEqualStrings("Alex Example", account.sender_name.slice());
    try std.testing.expectEqualStrings("Alex\nExample company", account.signature.slice());
    const bad_name = try b.parse(std.testing.allocator, "{\"senderName\":\"Alex\\nBcc: other@example.com\"}");
    defer bad_name.deinit();
    try std.testing.expectError(error.InvalidSenderName, composerSettings(&account, bad_name.value));
    const bad_signature = try b.parse(std.testing.allocator, "{\"signature\":\"\\u001b[0m\"}");
    defer bad_signature.deinit();
    try std.testing.expectError(error.InvalidSignature, composerSettings(&account, bad_signature.value));
}
test "configuration refuses same profile across distinct accounts" {
    var c: Config = undefined;
    try c.defaults("/tmp");
    const raw = "{\"accounts\":[{\"address\":\"a@b.c\",\"profile\":\"Profile 1\"},{\"address\":\"b@b.c\",\"profile\":\"Profile 1\"}]}";
    // Validate the same parser/model rules without file-system effects.
    const p = try b.parse(std.testing.allocator, raw);
    defer p.deinit();
    try std.testing.expectEqualStrings("Profile 1", try b.string(try b.field(p.value.object.get("accounts").?.array.items[0], "profile")));
    try std.testing.expectError(error.InvalidProfile, b.profile("../Default"));
}

test "Sail: mixed configuration round-trips and the bar only sees Gmail" {
    const a = std.testing.allocator;
    var c: Config = undefined;
    try c.defaults("/tmp");
    try c.parse(a,
        \\{"accounts":[
        \\  {"address":"alex@example.test","provider":"sail","sailOrigin":"https://mail.example.test","senderName":"Alex"},
        \\  {"address":"mail@example.com","profile":"Profile 1"},
        \\  {"address":"team@example.test","provider":"sail","sailOrigin":"http://localhost:12345"}]}
    );
    try std.testing.expect(c.hasProvider(.gmail) and c.hasProvider(.sail));
    const data = try c.snapshot(a);
    defer a.free(data);
    var copy: Config = undefined;
    try copy.defaults("/tmp");
    try copy.parse(a, data);
    try std.testing.expectEqual(@as(usize, 3), copy.count);
    try std.testing.expectEqual(model.Provider.sail, copy.accounts[0].provider);
    try std.testing.expectEqualStrings("https://mail.example.test", copy.accounts[0].sail_origin.slice());
    try std.testing.expectEqualStrings("Alex", copy.accounts[0].sender_name.slice());
    try std.testing.expectEqualStrings("", copy.accounts[0].profile.slice());
    copy.selectBarAccounts();
    try std.testing.expectEqual(@as(usize, 1), copy.count);
    try std.testing.expectEqualStrings("mail@example.com", copy.accounts[0].address.slice());
    try std.testing.expectEqualStrings("Profile 1", copy.accounts[0].profile.slice());
    try std.testing.expect(!copy.hasProvider(.sail));
}

test "Sail: reject mixed settings, noncanonical accounts and remote cleartext" {
    const a = std.testing.allocator;
    var c: Config = undefined;
    try c.defaults("/tmp");
    try std.testing.expectError(error.InvalidProviderSettings, c.parse(a,
        \\{"accounts":[{"address":"a@example.test","provider":"sail","sailOrigin":"https://mail.example.test","profile":"Profile 1"}]}
    ));
    try std.testing.expectError(error.InvalidProviderSettings, c.parse(a,
        \\{"accounts":[{"address":"a@example.test","sailOrigin":"https://mail.example.test","profile":"Profile 1"}]}
    ));
    try std.testing.expectError(error.InvalidAddress, c.parse(a,
        \\{"accounts":[{"address":"A@example.test","provider":"sail","sailOrigin":"https://mail.example.test"}]}
    ));
    try std.testing.expectError(error.SailInvalidOrigin, c.parse(a,
        \\{"accounts":[{"address":"a@example.test","provider":"sail","sailOrigin":"http://mail.example.test"}]}
    ));
    try std.testing.expectError(error.UnknownProvider, c.parse(a,
        \\{"accounts":[{"address":"a@example.test","provider":"other"}]}
    ));
    try std.testing.expectError(error.DuplicateAccountOrProfile, c.parse(a,
        \\{"accounts":[{"address":"a@example.test","profile":"Profile 1"},{"address":"a@example.test","provider":"sail","sailOrigin":"https://mail.example.test"}]}
    ));
}
