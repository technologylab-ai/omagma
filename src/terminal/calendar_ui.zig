//! Bounded presentation state and civil-date projection for the native Calendar.
//! Provider dates stay civil days; instants use the selected calendar's zone.
const std = @import("std");
const j = @import("json.zig");
const b = @import("../bounded.zig");
const tz = @import("timezone.zig");
const t = @import("calendar_types.zig");
pub const View = enum { agenda, day, week };
pub const Page = enum { compose, event_review, main, calendars, detail, review, permissions, help, actions, overlaps };
pub const Document = struct {
    // Value.array retains its allocator. Keep its arena at a stable address
    // when Documents move during catalogue growth or transactional replacement.
    arena: ?*std.heap.ArenaAllocator = null,
    value: j.Value = .null,
    bytes: usize = 0,
    /// A replacement can enrich the same event ID while its card is open.
    /// Text selections belong to exactly one successful replacement.
    revision: u64 = 0,
    pub fn deinit(self: *Document) void {
        if (self.arena) |arena| {
            const backing = arena.child_allocator;
            arena.deinit();
            backing.destroy(arena);
        }
        self.* = .{};
    }
    pub fn replace(self: *Document, a: std.mem.Allocator, value: j.Value) !void {
        // Count the wire representation without retaining a serialized copy.
        // Event descriptions often contain escaped newlines or HTML, so the
        // old stringify + parse path could retain several copies of each one.
        var scratch: [4096]u8 = undefined;
        var counter = std.Io.Writer.Discarding.init(&scratch);
        try std.json.Stringify.value(value, .{}, &counter.writer);
        const bytes = counter.fullCount();
        if (bytes > t.Limits.snapshot_bytes) return error.CalendarTooLarge;
        const arena = try a.create(std.heap.ArenaAllocator);
        arena.* = .init(a);
        var next: Document = .{ .arena = arena, .revision = self.revision +% 1 };
        errdefer next.deinit();
        const owned = next.arena.?.allocator();
        next.bytes = @intCast(bytes);
        next.value = try ownValue(owned, value, 0);
        self.deinit();
        self.* = next;
    }
    fn ownValue(a: std.mem.Allocator, value: j.Value, depth: usize) !j.Value {
        if (depth > 128) return error.CalendarTooDeep;
        return switch (value) {
            .string => .{ .string = try a.dupe(u8, value.string) },
            .number_string => .{ .number_string = try a.dupe(u8, value.number_string) },
            .array => result: {
                var out: std.json.Array = .init(a);
                try out.ensureTotalCapacity(value.array.items.len);
                for (value.array.items) |item| out.appendAssumeCapacity(try ownValue(a, item, depth + 1));
                break :result .{ .array = out };
            },
            .object => result: {
                var out = j.object(a);
                try out.object.ensureTotalCapacity(a, value.object.count());
                var it = value.object.iterator();
                while (it.next()) |entry| try out.object.put(a, try a.dupe(u8, entry.key_ptr.*), try ownValue(a, entry.value_ptr.*, depth + 1));
                break :result out;
            },
            else => value,
        };
    }
};
pub const State = struct {
    open: bool = false,
    view: View = .agenda,
    page: Page = .main,
    help_return: Page = .main,
    help_focus_back: bool = false,
    help_return_scroll: usize = 0,
    help_return_focus: ?usize = null,
    day: i64 = 0,
    selected: usize = 0,
    /// Only explicit navigation/reveal promotes a hidden selection in Week.
    week_reveal_selected: bool = false,
    picker: usize = 0,
    top: usize = 0,
    scroll: usize = 0,
    focus: ?usize = null,
    searching: bool = false,
    entering_date: bool = false,
    ready: bool = false,
    stale: bool = false,
    card_stale: bool = false,
    complete: bool = false,
    review_ready: bool = false,
    confirmed_review: bool = false,
    unknown: bool = false,
    outcome: b.Text(32) = .{},
    account: b.Text(254) = .{},
    calendar_id: b.Text(1024) = .{},
    calendar_name: b.Text(1024) = .{},
    zone_name: b.Text(512) = .{},
    source_message: b.Text(1024) = .{},
    /// A zone the user explicitly assumed for an invitation without usable
    /// time-zone rules. Every plan/review request repeats it; nothing else
    /// infers it. `assumed_floating` also consents to fixing floating times.
    assumed_zone: b.Text(512) = .{},
    assumed_floating: bool = false,
    /// Which endpoints the assumed zone binds: only an unresolved or
    /// floating endpoint; a valid endpoint zone is never overridden.
    assume_start: bool = false,
    assume_end: bool = false,
    /// The chosen zone replaces a named TZID (z/Z is that explicit consent).
    assume_reinterpret: bool = false,
    /// The zone `z` offers: a resolvable candidate computed when the plan
    /// arrives (suggestion first, then the destination calendar's zone).
    zone_candidate: b.Text(512) = .{},
    zone_entry: bool = false,
    /// z/Z pressed in the Mail drawer: once the plan shows a zone problem,
    /// assume the suggestion (`suggested`) or open zone entry (`typed`).
    zone_intent: enum { none, suggested, typed } = .none,
    /// Opened by A/z/Z from a message: `q` from its review returns to that
    /// Mail reader (never into the RSVP drawer), also after the action ran.
    /// `picker_chosen` instead returns to the destination picker.
    from_mail: bool = false,
    picker_chosen: bool = false,
    /// The first Calendar plan's zone suggestion (a mapped Windows/vendor
    /// TZID). Re-plans that name a zone no longer report it; the review keeps
    /// offering it for its whole life.
    zone_suggestion: b.Text(512) = .{},
    /// Opened at "today" before the calendar's own zone was known: the
    /// first default source recomputes today in that zone, then clears it.
    day_follows_today: bool = false,
    /// Compact (3-day) Week: the first visible day after h/l. Week windows
    /// stay Monday-aligned once the grid is wide again.
    week_anchor: ?i64 = null,
    /// `v` reveals protocol identifiers in an invitation review.
    review_details: bool = false,
    /// Select this provider event ID once the next window loads (after
    /// "Already in", a save or a duplicate), instead of the first upcoming.
    select_event: b.Text(1024) = .{},
    /// After Ctrl+G, select the first event on or after this civil day.
    select_day: ?i64 = null,
    /// The previous range stays visible (dimmed) until the next one arrives.
    dimmed: bool = false,
    /// Rows of the last drawn event list; Ctrl+D/U move half of it.
    list_rows: usize = 10,
    /// Status shown once the next window finishes loading ("Saved · …").
    pending_notice: b.Text(256) = .{},
    /// A single `g` opens Calendars at once; a second `g` within 750 ms
    /// closes that untouched picker and selects the first event (`gg`).
    g_at_ms: i64 = 0,
    /// Selection and filter before `/`; Esc restores them exactly.
    search_return_selected: usize = 0,
    search_return_top: usize = 0,
    search_return_query: b.Text(256) = .{},
    booking_copy: bool = false,
    booking_details: bool = false,
    booking_lines: usize = 0,
    booking_height: usize = 0,
    provider_error: Document = .{},
    mail_primary_pending: bool = false,
    destination_primary: bool = false,
    primary_issue: b.Text(2048) = .{},
    primary_reason_rows: usize = 0,
    primary_reason_lines: usize = 0,
    operation: b.Text(128) = .{},
    hash: b.Text(64) = .{},
    error_code: b.Text(128) = .{},
    notice: b.Text(256) = .{},
    calendars: Document = .{},
    source_lists: [3]Document = @splat(.{}),
    source_snapshots: []Document = &.{},
    source_errors: []b.Text(128) = &.{},
    list_errors: [3]b.Text(128) = @splat(.{}),
    list_cursor: usize = 0,
    source_cursor: usize = 0,
    source_loading: bool = false,
    resume_sources: bool = false,
    resume_lists: bool = false,
    pending_card: bool = false,
    listing_all: bool = false,
    single_source: bool = false,
    selection_dirty: bool = false,
    pending_selection: ?@import("calendar_sources.zig").Selection = null,
    list_for_picker: bool = false,
    selection_initialized: bool = false,
    sources_cache_only: bool = false,
    picker_return: Page = .main,
    actions_return: Page = .main,
    request_window: ?t.Window = null,
    agenda: Document = .{},
    card: Document = .{},
    review: Document = .{},
    zone: tz.Zone = .{},
    card_zone: tz.Zone = .{},
    card_zone_name: b.Text(512) = .{},
    /// Allocate before changing the active catalogue; allocation failure leaves
    /// its prior documents and index mapping intact.
    pub fn resizeSources(self: *State, a: std.mem.Allocator, count: usize) !void {
        if (count == self.source_snapshots.len) return;
        if (count > @import("calendar_sources.zig").max_sources) return error.TooManyCalendarSources;
        const snapshots = try a.alloc(Document, count);
        errdefer a.free(snapshots);
        const errors = try a.alloc(b.Text(128), count);
        @memset(snapshots, .{});
        @memset(errors, .{});
        for (self.source_snapshots) |*document| document.deinit();
        a.free(self.source_snapshots);
        a.free(self.source_errors);
        self.source_snapshots = snapshots;
        self.source_errors = errors;
    }
    pub fn clearPendingSelection(self: *State) void {
        if (self.pending_selection) |*pending| pending.deinit();
        self.pending_selection = null;
    }
    pub fn deinit(self: *State, a: std.mem.Allocator) void {
        self.calendars.deinit();
        for (&self.source_lists) |*document| document.deinit();
        for (self.source_snapshots) |*document| document.deinit();
        a.free(self.source_snapshots);
        a.free(self.source_errors);
        self.clearPendingSelection();
        self.agenda.deinit();
        self.card.deinit();
        self.review.deinit();
        self.provider_error.deinit();
        self.zone.deinit(a);
        self.card_zone.deinit(a);
        self.* = .{};
    }
};
pub fn dayText(a: std.mem.Allocator, day: i64) ![]const u8 {
    const utc: tz.Zone = .{};
    const value = try utc.format(a, day * 86400000);
    return value[0..@min(value.len, 10)];
}
pub fn viewName(view: View) []const u8 {
    return switch (view) {
        .agenda => "Agenda",
        .day => "Day",
        .week => "Week",
    };
}
pub fn period(view: View) i64 {
    return if (view == .day) 1 else 7;
}
pub fn visiblePeriod(view: View, width: u16) i64 {
    return if (view == .week and gridDays(width) == 3) 3 else period(view);
}
/// Civil minute coverage for a single column. Endpoints remain instants; this
/// projection only determines the occupied rows, including a repeated DST hour.
pub const Coverage = struct { first: u16, end: u16 };
pub fn coverage(start: t.time.Point, end: t.time.Point, day: i64, zone: *const tz.Zone) !?Coverage {
    if (start.kind != .instant or end.kind != .instant or end.value < start.value or !try touchesDay(start, end, day, zone)) return null;
    const first_seconds = @divFloor(start.value, 1000);
    const last_value = @max(end.value - 1, start.value);
    const last_seconds = @divFloor(last_value, 1000);
    const first: u16 = if (try pointDay(start, zone) < day) 0 else @intCast(@divFloor(@mod(first_seconds + try zone.offsetSeconds(first_seconds), 86400), 60));
    const last: u16 = if (try zone.localDay(last_value) > day) 1439 else @intCast(@divFloor(@mod(last_seconds + try zone.offsetSeconds(last_seconds), 86400), 60));
    return .{ .first = @min(first, last), .end = @max(first, last) + 1 };
}

test "calendar UI: minute coverage retains duration midnight and hour overlaps" {
    const zone: tz.Zone = .{};
    const start: t.time.Point = .{ .kind = .instant, .value = (10 * 60 + 30) * 60000 };
    const end: t.time.Point = .{ .kind = .instant, .value = 12 * 3600000 };
    const span = (try coverage(start, end, 0, &zone)).?;
    try std.testing.expectEqual(@as(u16, 630), span.first);
    try std.testing.expectEqual(@as(u16, 720), span.end);
    const overnight: t.time.Point = .{ .kind = .instant, .value = 25 * 3600000 };
    try std.testing.expectEqual(@as(u16, 1440), (try coverage(start, overnight, 0, &zone)).?.end);
    try std.testing.expectEqual(@as(u16, 0), (try coverage(start, overnight, 1, &zone)).?.first);
    try std.testing.expectEqual(@as(u16, 60), (try coverage(start, overnight, 1, &zone)).?.end);
    try std.testing.expect((try coverage(start, end, 1, &zone)) == null);
    try std.testing.expectEqual(@as(i64, 3), visiblePeriod(.week, 82));
    try std.testing.expectEqual(@as(u16, 630), (try coverage(start, start, 0, &zone)).?.first);
}
pub fn responseMark(raw: []const u8) []const u8 {
    if (std.mem.eql(u8, raw, "needs_action")) return "?";
    if (std.mem.eql(u8, raw, "tentative")) return "~";
    if (std.mem.eql(u8, raw, "declined")) return "×";
    return " ";
}
/// Every camera badge and Join control uses the same launchable-link policy.
pub fn canJoin(event: j.Value) bool {
    if (j.get(event, "cancelled")) |value| if (value == .bool and value.bool) return false;
    const url = j.text(event, "join_url");
    return std.mem.startsWith(u8, url, "https://") and @import("reader_tools.zig").safeUrl(url);
}
pub fn responseLabel(raw: []const u8) []const u8 {
    if (std.mem.eql(u8, raw, "needs_action")) return "Not answered";
    if (std.mem.eql(u8, raw, "accepted")) return "Accepted";
    if (std.mem.eql(u8, raw, "tentative")) return "Tentative";
    if (std.mem.eql(u8, raw, "declined")) return "Declined";
    return "";
}
pub fn cardWidth(width: u16) u16 {
    return @min(width, 88);
}
/// Display only: reuse the bounded inert mail parser for Calendar's HTML prose.
pub fn descriptionText(a: std.mem.Allocator, raw: []const u8, join_url: []const u8) ![]const u8 {
    var markup = false;
    for ([_][]const u8{ "<p", "<div", "<br", "<a ", "<b>", "<strong", "<table", "<ul", "<ol", "<script", "<style" }) |tag| {
        if (std.ascii.findIgnoreCase(raw, tag) != null) markup = true;
    }
    var output: std.ArrayList(u8) = .empty;
    if (markup) {
        const document = @import("html_document.zig").parse(raw, a) catch return raw;
        for (document.blocks) |block| {
            if (output.items.len > 0) try output.append(a, '\n');
            for (block.spans) |span| try output.appendSlice(a, span.text);
            if (block.table) |table| for (table.rows) |row| {
                if (output.items.len > 0) try output.append(a, '\n');
                for (row.cells, 0..) |cell, i| {
                    if (i > 0) try output.appendSlice(a, " · ");
                    for (cell.spans) |span| try output.appendSlice(a, span.text);
                }
            };
        }
    } else try output.appendSlice(a, raw);
    const value = std.mem.trim(u8, output.items, " \t\r\n");
    // Import appends this exact trailer; the card already has a dedicated link.
    if (join_url.len > 0) {
        const trailer = try std.fmt.allocPrint(a, "Join: {s}", .{join_url});
        if (std.mem.endsWith(u8, value, trailer) and (value.len == trailer.len or value[value.len - trailer.len - 1] == '\n')) return std.mem.trimEnd(u8, value[0 .. value.len - trailer.len], " \t\r\n");
    }
    return value;
}

test "calendar UI: description displays inert HTML and omits the repeated Join trailer" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rendered = try descriptionText(a, "<p>Planning &amp; notes</p><p><b>Discuss</b><br>Next steps</p><script>hidden()</script>", "");
    try std.testing.expect(std.mem.indexOf(u8, rendered, "Planning & notes") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "Discuss") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "hidden") == null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "<") == null);
    try std.testing.expectEqualStrings("Bring notes", try descriptionText(a, "Bring notes\n\nJoin: https://meet.example.test/room", "https://meet.example.test/room"));
}

test "calendar UI: camera and Join require one safe HTTPS noncancelled event" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "", "http://meet.example.test/room", "javascript:alert(1)", "https://user:pass@meet.example.test/room", "https://meet.example.test/room\n" }) |url| {
        try std.testing.expect(!canJoin(try j.value(a, .{ .join_url = url, .cancelled = false })));
    }
    try std.testing.expect(canJoin(try j.value(a, .{ .join_url = "https://meet.example.test/room", .cancelled = false })));
    try std.testing.expect(!canJoin(try j.value(a, .{ .join_url = "https://meet.example.test/room", .cancelled = true })));
    try std.testing.expectEqual(@as(u16, 88), cardWidth(140));
    try std.testing.expectEqual(@as(u16, 82), cardWidth(82));
    try std.testing.expectEqual(@as(u16, 48), cardWidth(48));
}
pub fn gridDays(width: u16) usize {
    return if (width >= 104) 7 else if (width >= 60) 3 else 0;
}
pub fn pointDay(point: t.time.Point, zone: *const tz.Zone) !i64 {
    return if (point.kind == .date) point.value else zone.localDay(point.value);
}
pub fn touchesDay(start: t.time.Point, end: t.time.Point, day: i64, zone: *const tz.Zone) !bool {
    if (start.kind != end.kind) return error.InvalidCalendarTime;
    const first = try pointDay(start, zone);
    // End is exclusive for DATE and timed intervals, including local midnight.
    var last = end;
    last.value = @max(start.value, last.value - 1);
    return day >= first and day <= try pointDay(last, zone);
}
pub fn clock(a: std.mem.Allocator, point: t.time.Point, zone: *const tz.Zone) ![]const u8 {
    if (point.kind == .date) return "all-day";
    const value = try zone.format(a, point.value);
    return if (value.len >= 16) value[11..16] else "--:--";
}
pub fn matches(event: j.Value, query: []const u8) bool {
    if (j.get(event, "cancelled")) |value| if (value == .bool and value.bool) return false;
    if (query.len == 0) return true;
    for ([_][]const u8{ "summary", "description", "location", "organizer" }) |field| {
        const value = j.get(event, field) orelse continue;
        if (value == .string and @import("unicode_search.zig").find(value.string, query) != null) return true;
    }
    return false;
}
test "calendar UI: width breakpoints preserve readable week columns" {
    try std.testing.expectEqual(@as(usize, 0), gridDays(59));
    try std.testing.expectEqual(@as(usize, 3), gridDays(60));
    try std.testing.expectEqual(@as(usize, 7), gridDays(104));
}
test "calendar UI: all-day civil spans use exclusive end and ignore display zone" {
    const zone: tz.Zone = .{ .unavailable = true };
    const start: t.time.Point = .{ .kind = .date, .value = 20000 };
    const end: t.time.Point = .{ .kind = .date, .value = 20003 };
    try std.testing.expect(try touchesDay(start, end, 20002, &zone));
    try std.testing.expect(!try touchesDay(start, end, 20003, &zone));
    try std.testing.expectEqualStrings("?", responseMark("needs_action"));
    try std.testing.expectEqual(@as(i64, 1), period(.day));
    try std.testing.expectEqual(@as(i64, 7), period(.week));
}

test "calendar UI: replaced view owns its source and never appends event history" {
    const a = std.testing.allocator;
    var view: Document = .{};
    defer view.deinit();
    {
        var arena: std.heap.ArenaAllocator = .init(a);
        defer arena.deinit();
        const source = try j.value(arena.allocator(), .{ .summary = "Synthetic meeting", .cancelled = false });
        try view.replace(a, source);
    }
    try std.testing.expect(matches(view.value, "MEETING"));
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    try view.replace(a, try j.value(arena.allocator(), .{ .summary = "Removed", .cancelled = true }));
    try std.testing.expect(!matches(view.value, ""));
}

test "memory UX: Calendar owns escaped descriptions once without a serialized duplicate" {
    const a = std.testing.allocator;
    const description = try a.alloc(u8, 1024 * 1024);
    defer a.free(description);
    @memset(description, '\n');
    // Arena growth needs slack, but this is still smaller than the escaped
    // JSON plus its decoded string (over three times the description length).
    const backing = try a.alloc(u8, description.len * 2);
    defer a.free(backing);
    var fixed: std.heap.FixedBufferAllocator = .init(backing);
    var input = j.object(a);
    defer input.object.deinit(a);
    try input.object.put(a, "description", .{ .string = description });
    var view: Document = .{};
    defer view.deinit();
    try view.replace(fixed.allocator(), input);
    try std.testing.expectEqual(description.len * 2 + "{\"description\":\"\"}".len, view.bytes);
    @memset(description, 'x');
    const saved = j.text(view.value, "description");
    try std.testing.expectEqual(description.len, saved.len);
    for (saved) |byte| try std.testing.expectEqual(@as(u8, '\n'), byte);
}

test "memory UX: Calendar replacement allocation failure preserves the old owned snapshot" {
    const Probe = struct {
        fn run(a: std.mem.Allocator) !void {
            var view: Document = .{};
            defer view.deinit();
            var input_arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
            defer input_arena.deinit();
            const inputs = input_arena.allocator();
            try view.replace(std.testing.allocator, try j.value(inputs, .{ .summary = "Kept", .events = .{.{ .id = "old" }} }));
            const next = try j.value(inputs, .{ .summary = "Replacement", .events = .{ .{ .id = "new-a" }, .{ .id = "new-b" } } });
            view.replace(a, next) catch |err| {
                try std.testing.expectEqualStrings("Kept", j.text(view.value, "summary"));
                return err;
            };
            try std.testing.expectEqualStrings("Replacement", j.text(view.value, "summary"));
        }
    };
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Probe.run, .{});
}

test "memory UX: moved Calendar documents keep a stable allocator for later array growth" {
    const a = std.testing.allocator;
    var source: std.json.Array = .init(a);
    defer source.deinit();
    try source.append(.{ .string = "Owned event" });
    var original: Document = .{};
    try original.replace(a, .{ .array = source });
    var moved = original;
    original = .{};
    defer moved.deinit();
    for (0..64) |_| try moved.value.array.append(.{ .integer = 42 });
    try std.testing.expectEqual(@as(usize, 65), moved.value.array.items.len);
    try std.testing.expectEqualStrings("Owned event", moved.value.array.items[0].string);
    for (moved.value.array.items[1..]) |item| try std.testing.expectEqual(@as(i64, 42), item.integer);
}

/// User-facing wording stays independent of persistence/command enum names.
pub fn actionLabel(raw: []const u8) []const u8 {
    const labels = [_]struct { []const u8, []const u8 }{
        .{ "import_missing", "Add to Calendar" },                                 .{ "import_event", "Add to Calendar" },
        .{ "review_update", "Apply organizer's update" },                         .{ "update_event", "Apply organizer's update" },
        .{ "review_cancel", "Apply organizer's cancellation" },                   .{ "cancel_event", "Apply organizer's cancellation" },
        .{ "existing", "Already in this calendar" },                              .{ "previously_cancelled", "Already cancelled" },
        .{ "no_event_to_cancel", "No matching event to cancel" },                 .{ "reconcile_unknown", "Reconcile unknown outcome" },
        .{ "reconciled", "Previous action verified" },                            .{ "ambiguous", "Multiple matches need review" },
        .{ "lookup_incomplete", "Lookup incomplete; no action allowed" },         .{ "identity_conflict", "Invitation identity conflict" },
        .{ "stale_source", "A newer invitation was already processed" },          .{ "unsupported_recurrence", "Recurring invitation requires manual review" },
        .{ "time_review_required", "Resolve invitation timezone before adding" },
    };
    for (labels) |label| if (std.mem.eql(u8, raw, label[0])) return label[1];
    return if (raw.len > 0) raw else "Checking invitation…";
}

/// Copyable grant guides are shell text. Treat even a valid email atom as data.
pub fn shellQuoted(a: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var result: std.ArrayList(u8) = .empty;
    try result.append(a, '\'');
    for (raw) |byte| {
        if (byte == '\'') try result.appendSlice(a, "'\\''") else try result.append(a, byte);
    }
    try result.append(a, '\'');
    return result.toOwnedSlice(a);
}

test "calendar UI: grant command quotes preserve literal apostrophes and substitutions" {
    const a = std.testing.allocator;
    const quoted = try shellQuoted(a, "o'neil$(literal)@example.test");
    defer a.free(quoted);
    try std.testing.expectEqualStrings("'o'\\''neil$(literal)@example.test'", quoted);
}
