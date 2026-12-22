const std = @import("std");
const t = @import("terminal/calendar_types.zig");
const provider = @import("terminal/calendar_provider.zig");
const plan = @import("terminal/calendar_plan.zig");
const svc = @import("terminal/calendar_service.zig");
const invitation = @import("terminal/calendar_invitation.zig");
const j = @import("terminal/json.zig");

test {
    std.testing.refAllDecls(svc);
}

const target: t.Target = .{ .account = "self@example.test", .calendar_id = "self@example.test" };
const calendar: t.Calendar = .{ .target = target, .summary = "Personal", .time_zone = "UTC", .access = .owner, .primary = true, .owned_scope_verified = true };
const empty = "{\"items\":[]}";
const Step = struct {
    kind: provider.OperationKind,
    body: []const u8 = empty,
    status: u16 = 200,
    lost: bool = false,
    account: []const u8 = target.account,
};
const Host = struct {
    steps: []const Step,
    index: usize = 0,
    writes: usize = 0,
    claims: usize = 0,
    preserves: usize = 0,
    cached_writes: usize = 0,
    state: svc.State = .{},
    cached: ?t.Snapshot = null,
    fail_claim: bool = false,
    fail_record: bool = false,
    fail_preserve: bool = false,
    fail_cache: bool = false,
    last_request: ?provider.Request = null,

    fn send(context: *anyopaque, a: std.mem.Allocator, request: provider.Request) anyerror!svc.Response {
        const self: *@This() = @ptrCast(@alignCast(context));
        _ = a;
        if (self.index == self.steps.len) return error.UnexpectedCalendarRequest;
        const step = self.steps[self.index];
        self.index += 1;
        try std.testing.expectEqual(step.kind, request.kind);
        try std.testing.expect(request.target.eql(target) or request.kind == .calendar_list or request.kind == .free_busy);
        self.last_request = request;
        if (request.kind.mutating()) {
            try std.testing.expect(self.state.operation != null);
            try std.testing.expectEqual(.unknown, self.state.operation.?.state);
            try std.testing.expectEqual(@as(usize, 1), self.claims);
            try std.testing.expectEqual(@as(usize, 1), self.preserves);
            try std.testing.expect((try request.bindIntent(self.state.operation.?.intent)).eql(self.state.operation.?.intent));
            self.writes += 1;
        }
        if (step.lost) return error.ConnectionResetByPeer;
        return .{ .account = step.account, .status = step.status, .body = step.body };
    }
    fn load(context: *anyopaque, a: std.mem.Allocator, identity: plan.Identity) anyerror!svc.State {
        const self: *@This() = @ptrCast(@alignCast(context));
        _ = a;
        _ = identity;
        return self.state;
    }
    fn preserve(context: *anyopaque, review: svc.Review) anyerror!void {
        const self: *@This() = @ptrCast(@alignCast(context));
        if (self.fail_preserve) return error.StorageUnavailable;
        try std.testing.expect(review.source.source.len != 0);
        self.preserves += 1;
    }
    fn claim(context: *anyopaque, intent: plan.Intent) anyerror!plan.Claim {
        const self: *@This() = @ptrCast(@alignCast(context));
        if (self.fail_claim) return error.StorageUnavailable;
        if (self.state.operation) |operation| {
            if (std.mem.eql(u8, operation.intent.operation_id, intent.operation_id)) return .{ .operation = operation, .fresh = false };
            if (operation.state == .unknown) return error.CalendarOperationPending;
        }
        self.claims += 1;
        self.state.operation = .{ .intent = intent };
        return .{ .operation = self.state.operation.?, .fresh = true };
    }
    fn record(context: *anyopaque, operation: plan.Operation) anyerror!void {
        const self: *@This() = @ptrCast(@alignCast(context));
        if (self.fail_record) return error.StorageUnavailable;
        self.state.operation = operation;
        if (operation.state == .applied) self.state.tracked = .{ .identity = operation.intent.identity, .event_id = operation.provider_id, .version = operation.intent.version, .source_hash = operation.intent.source_hash };
    }
    fn cacheLoad(context: *anyopaque, a: std.mem.Allocator, requested_target: t.Target, window: t.Window) anyerror!?t.Snapshot {
        const self: *@This() = @ptrCast(@alignCast(context));
        _ = a;
        _ = requested_target;
        _ = window;
        return self.cached;
    }
    fn cacheSave(context: *anyopaque, snapshot: t.Snapshot) anyerror!void {
        const self: *@This() = @ptrCast(@alignCast(context));
        try std.testing.expect(snapshot.complete and !snapshot.stale);
        if (self.fail_cache) return error.DiskQuotaExceeded;
        self.cached = snapshot;
        self.cached_writes += 1;
    }
    fn service(self: *@This(), a: std.mem.Allocator) svc.Service {
        return .{ .a = a, .grants = .{ .account = target.account, .calendar_list = true, .read_events = true, .write_owned = true }, .transport = .{ .context = self, .sendFn = send }, .persistence = .{ .context = self, .journal = .{ .context = self, .claimFn = claim, .recordFn = record }, .loadFn = load, .preserveFn = preserve }, .cache = .{ .context = self, .loadFn = cacheLoad, .saveFn = cacheSave }, .now_ms = 1000 };
    }
};
fn fixture(a: std.mem.Allocator, name: []const u8) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, try std.fmt.allocPrint(a, "tests/fixtures/terminal/calendar/{s}", .{name}), a, .limited(t.Limits.response_bytes));
}
fn prepare(host: *Host, a: std.mem.Allocator) !svc.Review {
    const service = host.service(a);
    return service.prepareReview(try service.invitationPlan(calendar, try fixture(a, "single-utc.ics"), &.{}, .{}), "calendar-service-1");
}
fn tracked(a: std.mem.Allocator) !plan.Tracked {
    const source = try invitation.parse(a, try fixture(a, "single-utc.ics"), target.account, &.{});
    return .{ .identity = .{ .target = target, .uid = source.uid }, .event_id = "fixture-imported-event", .version = source.version, .source_hash = source.source_hash };
}
fn page(a: std.mem.Allocator, event_bytes: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a, "{{\"items\":[{s}]}}", .{event_bytes});
}
fn dayWindow() !t.Window {
    return .{ .start_ms = try t.time.rfc3339("2026-10-13T00:00:00Z"), .end_ms = try t.time.rfc3339("2026-10-14T00:00:00Z"), .time_zone = "UTC" };
}

test "calendar service: calendar ownership and freebusy remain separate permission evidence" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var host: Host = .{ .steps = &.{.{ .kind = .calendar_list, .body = try fixture(a, "service-calendars.json") }} };
    var service = host.service(a);
    service.grants.read_events = false;
    const list = try service.list();
    try std.testing.expect(list.complete);
    try std.testing.expectEqual(@as(usize, 5), list.calendars.len);
    try std.testing.expect(service.grants.canWrite(list.calendars[0]));
    try std.testing.expect(service.grants.canWrite(list.calendars[1]));
    try std.testing.expect(!service.grants.canWrite(list.calendars[2]));
    try std.testing.expect(!service.grants.canRead(list.calendars[2]));
    service.grants.write_shared = true;
    try std.testing.expect(service.grants.canWrite(list.calendars[2]));
    try std.testing.expect(service.grants.canRead(list.calendars[3]));
    try std.testing.expect(!service.grants.canWrite(list.calendars[3]));
    try std.testing.expectError(error.CalendarReadPermissionRequired, service.agenda(list.calendars[4], try dayWindow()));
    try std.testing.expectError(error.CalendarFreeBusyPermissionRequired, service.freeBusy(list.calendars[4], try dayWindow()));
    var foreign = calendar;
    foreign.target.account = "other@example.test";
    try std.testing.expectError(error.CalendarAccountMismatch, service.event(foreign, "event"));
    try std.testing.expectEqual(@as(usize, 1), host.index);
}

test "calendar service: claim precedes dispatch and a repeated applied import never writes again" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup }, .{ .kind = .event_lookup }, .{ .kind = .import_event, .body = try fixture(a, "service-imported.json") } } };
    const review = try prepare(&host, a);
    try std.testing.expectEqual(@as(usize, 0), host.claims);
    try std.testing.expectEqual(@as(usize, 0), host.writes);
    const result = try host.service(a).apply(review, review.confirmation());
    try std.testing.expectEqual(.applied, result.operation.state);
    try std.testing.expectEqualStrings("fixture-imported-event", host.state.tracked.?.event_id);
    try std.testing.expectEqual(.applied, (try host.service(a).apply(review, review.confirmation())).operation.state);
    try std.testing.expectEqual(@as(usize, 1), host.writes);
    try std.testing.expectEqual(@as(usize, 3), host.index);
}

test "calendar service: source account destination version and bytes bind the reviewed write" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var host: Host = .{ .steps = &.{.{ .kind = .event_lookup }} };
    const review = try prepare(&host, a);
    var confirmation = review.confirmation();
    confirmation.target.calendar_id = "different-calendar";
    try std.testing.expectError(error.CalendarReviewMismatch, host.service(a).apply(review, confirmation));
    var changed = review;
    changed.intent.version.sequence += 1;
    try std.testing.expectError(error.CalendarReviewMismatch, host.service(a).apply(changed, review.confirmation()));
    changed = review;
    changed.request.body = "{}";
    try std.testing.expectError(error.CalendarReviewMismatch, host.service(a).apply(changed, review.confirmation()));
    changed = review;
    changed.source.source = "changed source bytes";
    try std.testing.expectError(error.CalendarReviewMismatch, host.service(a).apply(changed, review.confirmation()));
    changed = review;
    changed.previous = .{ .target = review.calendar.target, .id = "fabricated", .summary = "Misleading previous state" };
    try std.testing.expectError(error.CalendarReviewMismatch, host.service(a).apply(changed, review.confirmation()));
    confirmation = review.confirmation();
    confirmation.target.account = "another@example.test";
    try std.testing.expectError(error.CalendarReviewMismatch, host.service(a).apply(review, confirmation));
    try std.testing.expectEqual(@as(usize, 0), host.claims);
    try std.testing.expectEqual(@as(usize, 0), host.writes);
}

test "calendar service: interrupted import stays unknown across missing lookup then reconciles exactly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup }, .{ .kind = .event_lookup }, .{ .kind = .import_event, .lost = true }, .{ .kind = .event_lookup }, .{ .kind = .event_lookup, .body = try page(a, try fixture(a, "service-imported.json")) } } };
    const review = try prepare(&host, a);
    try std.testing.expectEqual(.unknown, (try host.service(a).apply(review, review.confirmation())).operation.state);
    try std.testing.expectEqual(.unknown, (try host.service(a).apply(review, review.confirmation())).operation.state);
    const resolved = try host.service(a).reconcile(review);
    try std.testing.expectEqual(.applied, resolved.operation.state);
    try std.testing.expect(resolved.reconciled);
    try std.testing.expectEqual(@as(usize, 1), host.writes);
    try std.testing.expectEqual(@as(usize, 1), host.claims);
}

test "calendar service: storage failures prevent dispatch and preserve unknown after provider success" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]enum { preserve, claim, record }{ .preserve, .claim, .record }) |failure| {
        var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup }, .{ .kind = .event_lookup }, .{ .kind = .import_event, .body = try fixture(a, "service-imported.json") } }, .fail_preserve = failure == .preserve, .fail_claim = failure == .claim, .fail_record = failure == .record };
        const review = try prepare(&host, a);
        if (failure == .record) {
            try std.testing.expectError(error.UnknownOutcome, host.service(a).apply(review, review.confirmation()));
            try std.testing.expectEqual(@as(usize, 1), host.writes);
            try std.testing.expectEqual(.unknown, host.state.operation.?.state);
            try std.testing.expect(host.state.tracked == null);
        } else {
            try std.testing.expectError(error.StorageUnavailable, host.service(a).apply(review, review.confirmation()));
            try std.testing.expectEqual(@as(usize, 0), host.writes);
            try std.testing.expect(host.state.operation == null);
        }
    }
}

test "calendar service: lookup exhausts empty pages and rejects cycles without inferring absence" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var steps: [t.Limits.pages]Step = undefined;
    for (&steps, 0..) |*step, index| step.* = .{ .kind = .event_lookup, .body = try std.fmt.allocPrint(a, "{{\"items\":[],\"nextPageToken\":\"page-{d}\"}}", .{index}) };
    var host: Host = .{ .steps = &steps };
    const planned = try host.service(a).invitationPlan(calendar, try fixture(a, "single-utc.ics"), &.{}, .{});
    try std.testing.expectEqual(.lookup_incomplete, std.meta.activeTag(planned.decision));
    try std.testing.expectError(error.CalendarActionUnavailable, host.service(a).prepareReview(planned, "no-absent-import"));
    try std.testing.expectEqual(t.Limits.pages, host.index);
    try std.testing.expect(std.mem.indexOf(u8, host.last_request.?.url, "showHiddenInvitations=true&showDeleted=true") != null);
    var cycling: Host = .{ .steps = &.{ .{ .kind = .event_lookup, .body = "{\"items\":[],\"nextPageToken\":\"A\"}" }, .{ .kind = .event_lookup, .body = "{\"items\":[],\"nextPageToken\":\"B\"}" }, .{ .kind = .event_lookup, .body = "{\"items\":[],\"nextPageToken\":\"A\"}" } } };
    try std.testing.expectError(error.CalendarPageMismatch, cycling.service(a).lookup(calendar, "uid"));
}

test "calendar service: Calendar HTTP errors and credential identity are never Gmail errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var host: Host = .{ .steps = &.{ .{ .kind = .event_get, .status = 404, .body = "{\"error\":{\"errors\":[{\"reason\":\"notFound\"}]}}" }, .{ .kind = .event_get, .status = 403, .body = "{\"error\":{\"errors\":[{\"reason\":\"userRateLimitExceeded\"}]}}" }, .{ .kind = .event_get, .account = "other@example.test" } } };
    try std.testing.expectError(error.CalendarNotFound, host.service(a).event(calendar, "missing"));
    try std.testing.expectError(error.CalendarRateLimited, host.service(a).event(calendar, "limited"));
    try std.testing.expectError(error.CalendarAccountMismatch, host.service(a).event(calendar, "cross-account"));
}

test "calendar service: failed agenda refresh retains complete stale cache with explicit error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const window = try dayWindow();
    const old: t.Event = .{ .target = target, .id = "old-event", .summary = "Retained" };
    var host: Host = .{ .steps = &.{ .{ .kind = .agenda, .body = "{\"items\":[],\"nextPageToken\":\"next\"}" }, .{ .kind = .agenda, .status = 503 }, .{ .kind = .agenda } }, .cached = .{ .target = target, .window = window, .events = &.{old}, .fetched_at_ms = 100, .complete = true } };
    const result = try host.service(a).agenda(calendar, window);
    try std.testing.expect(result.snapshot.stale);
    try std.testing.expectEqualStrings("CalendarUnavailable", result.refresh_error);
    try std.testing.expectEqualStrings("old-event", result.snapshot.events[0].id);
    try std.testing.expectEqual(@as(usize, 0), host.cached_writes);
    const fresh = try host.service(a).agenda(calendar, window);
    try std.testing.expect(!fresh.snapshot.stale and fresh.snapshot.complete);
    try std.testing.expectEqual(@as(usize, 0), fresh.snapshot.events.len);
    try std.testing.expectEqual(@as(usize, 1), host.cached_writes);
    try std.testing.expect(std.mem.indexOf(u8, host.last_request.?.url, "singleEvents=true&orderBy=startTime") != null);
}

test "calendar service: day and week retain civil boundaries across DST" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zone = try @import("terminal/timezone.zig").Zone.fromPosix("CET-1CEST,M3.5.0/2,M10.5.0/3");
    const binding: t.time.Binding = .{ .id = "Europe/Vienna", .zone = &zone };
    const spring = try svc.windowForDays(a, "2026-03-29", .day, binding);
    const autumn = try svc.windowForDays(a, "2026-10-25", .day, binding);
    const week = try svc.windowForDays(a, "2026-10-19", .week, binding);
    try std.testing.expectEqual(@as(i64, 23 * 3600000), spring.end_ms - spring.start_ms);
    try std.testing.expectEqual(@as(i64, 25 * 3600000), autumn.end_ms - autumn.start_ms);
    try std.testing.expectEqual(@as(i64, (7 * 24 + 1) * 3600000), week.end_ms - week.start_ms);
}

test "calendar service: cache quota failure retains a complete fresh provider snapshot" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const window = try dayWindow();
    const old: t.Event = .{ .target = target, .id = "old-event", .summary = "Retained on disk" };
    var host: Host = .{ .steps = &.{.{ .kind = .agenda, .body = try page(a, try fixture(a, "service-imported.json")) }}, .fail_cache = true, .cached = .{ .target = target, .window = window, .events = &.{old}, .fetched_at_ms = 100, .complete = true } };
    const result = try host.service(a).agenda(calendar, window);
    try std.testing.expect(result.snapshot.complete and !result.snapshot.stale);
    try std.testing.expectEqualStrings("fixture-imported-event", result.snapshot.events[0].id);
    try std.testing.expectEqualStrings("DiskQuotaExceeded", result.cache_error);
    try std.testing.expectEqualStrings("", result.refresh_error);
    try std.testing.expectEqualStrings("old-event", host.cached.?.events[0].id);
    try std.testing.expectEqual(@as(usize, 0), host.cached_writes);
}

test "calendar service: nonpersistent reads skip failing saves and retain explicit stale errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const window = try dayWindow();
    const old: t.Event = .{ .target = target, .id = "old-event", .summary = "Foreground cache" };
    var host: Host = .{
        .steps = &.{ .{ .kind = .agenda }, .{ .kind = .agenda, .lost = true }, .{ .kind = .agenda, .lost = true } },
        .fail_cache = true,
        .cached = .{ .target = target, .window = window, .events = &.{old}, .fetched_at_ms = 100, .complete = true },
    };
    var instance = host.service(a);
    instance.persist_cache = false;
    const fresh = try instance.agenda(calendar, window);
    try std.testing.expect(fresh.snapshot.complete and !fresh.snapshot.stale);
    try std.testing.expectEqualStrings("", fresh.cache_error);
    try std.testing.expectEqualStrings("", fresh.refresh_error);
    try std.testing.expectEqualStrings("old-event", host.cached.?.events[0].id);
    const stale = try instance.agenda(calendar, window);
    try std.testing.expect(stale.snapshot.complete and stale.snapshot.stale);
    try std.testing.expectEqualStrings("ConnectionResetByPeer", stale.refresh_error);
    try std.testing.expectEqualStrings("old-event", stale.snapshot.events[0].id);
    host.cached = null;
    try std.testing.expectError(error.ConnectionResetByPeer, instance.agenda(calendar, window));
    try std.testing.expectEqual(@as(usize, 0), host.cached_writes);
}

test "calendar service: freebusy uses readonly POST and per-calendar failures remain incomplete" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const busy_calendar: t.Calendar = .{ .target = .{ .account = target.account, .calendar_id = "busy-team@example.test" }, .summary = "Busy", .time_zone = "UTC", .access = .free_busy };
    var host: Host = .{ .steps = &.{ .{ .kind = .free_busy, .body = try fixture(a, "service-busy.json") }, .{ .kind = .free_busy, .body = "{\"timeMin\":\"2026-10-13T00:00:00Z\",\"timeMax\":\"2026-10-14T00:00:00Z\",\"calendars\":{\"busy-team@example.test\":{\"errors\":[{\"reason\":\"internalError\"}]}}}" } } };
    var service = host.service(a);
    service.grants.free_busy = true;
    const busy = try service.freeBusy(busy_calendar, try dayWindow());
    try std.testing.expect(busy.complete);
    try std.testing.expectEqual(@as(usize, 1), busy.ranges.len);
    try std.testing.expectEqual(std.http.Method.POST, host.last_request.?.method);
    const unavailable = try service.freeBusy(busy_calendar, try dayWindow());
    try std.testing.expect(!unavailable.complete);
    try std.testing.expectEqualStrings("internalError", unavailable.reason);
    try std.testing.expectEqual(@as(usize, 0), host.writes);
    try std.testing.expectEqual(@as(usize, 0), host.claims);
}

test "calendar service: cancellation binds fresh etag and reconciles tombstone without replay" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const imported = try fixture(a, "service-imported.json");
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup, .body = try page(a, imported) }, .{ .kind = .event_get, .body = imported }, .{ .kind = .event_get, .body = imported }, .{ .kind = .cancel_event, .lost = true }, .{ .kind = .event_get, .status = 404 }, .{ .kind = .event_get, .body = "{\"id\":\"fixture-imported-event\",\"status\":\"cancelled\"}" } }, .state = .{ .tracked = try tracked(a) } };
    const service = host.service(a);
    const planned = try service.invitationPlan(calendar, try fixture(a, "cancellation.ics"), &.{}, .{});
    try std.testing.expectEqual(.review_cancel, std.meta.activeTag(planned.decision));
    const review = try service.prepareReview(planned, "calendar-service-cancel");
    try std.testing.expectEqualStrings("\"imported-version-4\"", review.request.if_match.?);
    try std.testing.expectEqual(std.http.Method.DELETE, review.request.method);
    try std.testing.expect(std.mem.endsWith(u8, review.request.url, "?sendUpdates=none"));
    try std.testing.expectEqual(.unknown, (try service.apply(review, review.confirmation())).operation.state);
    try std.testing.expectEqual(.unknown, (try service.reconcile(review)).operation.state);
    const resolved = try service.reconcile(review);
    try std.testing.expect(resolved.reconciled);
    try std.testing.expectEqual(.applied, resolved.operation.state);
    try std.testing.expectEqual(@as(usize, 1), host.writes);
}

test "calendar service: organizer updates preserve provider properties and conditional conflicts never retry" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const imported = try fixture(a, "service-imported.json");
    const old_source = try fixture(a, "single-utc.ics");
    const source = try std.mem.replaceOwned(u8, a, old_source, "SEQUENCE:4", "SEQUENCE:5");
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup, .body = try page(a, imported) }, .{ .kind = .event_get, .body = imported }, .{ .kind = .event_get, .body = imported }, .{ .kind = .update_event, .status = 412 } }, .state = .{ .tracked = try tracked(a) } };
    const service = host.service(a);
    const planned = try service.invitationPlan(calendar, source, &.{}, .{});
    try std.testing.expectEqual(.review_update, std.meta.activeTag(planned.decision));
    const review = try service.prepareReview(planned, "calendar-service-update");
    const changes = try std.json.parseFromSliceLeaky(j.Value, a, review.request.body.?, .{});
    try std.testing.expect(j.get(changes, "attendees") == null);
    try std.testing.expect(j.get(changes, "conferenceData") == null);
    const properties = j.get(changes, "extendedProperties").?;
    try std.testing.expectEqualStrings("retained", j.text(j.get(properties, "private").?, "unrelated"));
    try std.testing.expectEqualStrings("retained", j.text(j.get(properties, "shared").?, "otherClient"));
    const result = try service.apply(review, review.confirmation());
    try std.testing.expectEqual(.rejected, result.operation.state);
    try std.testing.expectEqual(provider.Failure.version_conflict, result.failure.?);
    try std.testing.expectEqual(.rejected, (try service.apply(review, review.confirmation())).operation.state);
    try std.testing.expectEqual(@as(usize, 1), host.writes);
}

test "calendar service: reconciliation needs exact source version marker and unique provider identity" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const imported = try fixture(a, "service-imported.json");
    const wrong_source = try std.mem.replaceOwned(u8, a, imported, "8ce15e0ad4c0ae0f8a68bc83660a24118ad3f53e3373c2a07d7b8ee435a2edb9", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
    const wrong_version = try std.mem.replaceOwned(u8, a, imported, "\"sequence\":4", "\"sequence\":3");
    const duplicate = try std.mem.replaceOwned(u8, a, imported, "fixture-imported-event", "another-imported-event");
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup }, .{ .kind = .event_lookup }, .{ .kind = .import_event, .body = wrong_source }, .{ .kind = .event_lookup, .body = try page(a, wrong_version) }, .{ .kind = .event_lookup, .body = try std.fmt.allocPrint(a, "{{\"items\":[{s},{s}]}}", .{ imported, duplicate }) }, .{ .kind = .event_lookup, .body = try page(a, imported) } } };
    const review = try prepare(&host, a);
    const service = host.service(a);
    try std.testing.expectEqual(.unknown, (try service.apply(review, review.confirmation())).operation.state);
    try std.testing.expectEqual(.unknown, (try service.reconcile(review)).operation.state);
    try std.testing.expectEqual(.unknown, (try service.reconcile(review)).operation.state);
    try std.testing.expectEqual(.applied, (try service.reconcile(review)).operation.state);
    try std.testing.expectEqual(@as(usize, 1), host.writes);
}

test "calendar service: a fresh operation ID cannot bypass an unknown receipt for the same UID" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var host: Host = .{ .steps = &.{.{ .kind = .event_lookup }} };
    const service = host.service(a);
    const planned = try service.invitationPlan(calendar, try fixture(a, "single-utc.ics"), &.{}, .{});
    const first = try service.prepareReview(planned, "calendar-pending-first");
    const second = try service.prepareReview(planned, "calendar-pending-second");
    host.state.operation = .{ .intent = first.intent };
    try std.testing.expectError(error.CalendarOperationPending, service.apply(second, second.confirmation()));
    try std.testing.expectEqual(@as(usize, 1), host.index);
    try std.testing.expectEqual(@as(usize, 0), host.claims);
    try std.testing.expectEqual(@as(usize, 0), host.writes);
}

test "calendar service: recurring source can locate an existing master without rewriting source rules" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const master = "{\"items\":[{\"id\":\"recurring-master\",\"iCalUID\":\"weekly-2026@example.test\",\"status\":\"confirmed\",\"organizer\":{\"email\":\"host@example.test\"},\"start\":{\"dateTime\":\"2026-10-13T10:00:00+02:00\"},\"end\":{\"dateTime\":\"2026-10-13T11:00:00+02:00\"}}]}";
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup }, .{ .kind = .event_lookup, .body = master } } };
    const service = host.service(a);
    const raw = try fixture(a, "recurring-zone.ics");
    const absent = try service.invitationPlan(calendar, raw, &.{}, .{});
    try std.testing.expectEqual(.unsupported_recurrence, std.meta.activeTag(absent.decision));
    try std.testing.expectError(error.CalendarActionUnavailable, service.prepareReview(absent, "cannot-import-recurrence"));
    const existing = try service.invitationPlan(calendar, raw, &.{}, .{});
    try std.testing.expectEqual(.existing, std.meta.activeTag(existing.decision));
    try std.testing.expectEqualStrings("recurring-master", existing.decision.existing.id);
    try std.testing.expectEqualStrings(raw, existing.source.source);
    try std.testing.expectEqual(@as(usize, 3), existing.source.recurrence.len);
    try std.testing.expectEqual(@as(usize, 0), host.writes);
}

test "calendar service: provider rejection preserves detailed response and settles once even if diagnostics run out of memory" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rejected = "{\"error\":{\"message\":\"Bad Request\",\"errors\":[{\"reason\":\"invalid\",\"message\":\"Invalid event field\",\"location\":\"start.timeZone\"}]}}";
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup }, .{ .kind = .event_lookup }, .{ .kind = .import_event, .status = 400, .body = rejected } } };
    const review = try prepare(&host, a);
    const result = try host.service(a).apply(review, review.confirmation());
    try std.testing.expectEqual(.rejected, result.operation.state);
    try std.testing.expectEqual(.rejected, host.state.operation.?.state);
    try std.testing.expectEqualStrings("Invalid event field", result.provider_error.?.message);
    try std.testing.expectEqualStrings("invalid", result.provider_error.?.reason);
    try std.testing.expectEqualStrings("start.timeZone", result.provider_error.?.location);
    try std.testing.expectEqual(@as(u16, 400), result.provider_error.?.status);
    _ = try host.service(a).apply(review, review.confirmation());
    try std.testing.expectEqual(@as(usize, 1), host.writes);
    var saw_diagnostic_oom = false;
    for (0..256) |failure_index| {
        var current: Host = .{ .steps = &.{ .{ .kind = .event_lookup }, .{ .kind = .event_lookup }, .{ .kind = .import_event, .status = 400, .body = rejected } } };
        const saved = try prepare(&current, a);
        var failing: std.testing.FailingAllocator = .init(a, .{ .fail_index = failure_index });
        const applied = current.service(failing.allocator()).apply(saved, saved.confirmation()) catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            try std.testing.expectEqual(@as(usize, 0), current.writes);
            continue;
        };
        if (current.writes == 1 and failing.has_induced_failure) {
            try std.testing.expectEqual(.rejected, applied.operation.state);
            try std.testing.expectEqual(.rejected, current.state.operation.?.state);
            saw_diagnostic_oom = true;
            break;
        }
    }
    try std.testing.expect(saw_diagnostic_oom);
}

test "calendar booking: a wrong UID cannot settle a personal-copy success or reconciliation" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]bool{ false, true }) |lost| {
        var host: Host = .{ .steps = &.{.{ .kind = .event_lookup }} };
        const raw = try fixture(a, "booking-no-attendees.ics");
        const zone = try @import("terminal/timezone.zig").Zone.fromPosix("CET-1CEST,M3.5.0/2,M10.5.0/3");
        const binding: t.time.Binding = .{ .id = "Europe/Vienna", .zone = &zone, .embedded_rules_verified = true };
        const planned = try host.service(a).invitationPlan(calendar, raw, &.{}, .{ .start = binding, .end = binding });
        try std.testing.expectError(error.NotAnAttendee, host.service(a).prepareRsvpReview(planned, "no-booking-rsvp", .accepted));
        const review = try host.service(a).prepareReview(planned, "wrong-uid-copy");
        try std.testing.expectError(error.NotAnAttendee, provider.withRsvpResponse(a, review.request, "", .accepted, null));
        const hash = std.fmt.bytesToHex(review.intent.source_hash, .lower);
        const returned = try j.encodeAlloc(a, .{ .id = "wrong-uid-event", .iCalUID = "another-source@example.test", .etag = "etag1", .organizer = .{ .email = target.account }, .summary = "Wrong source", .start = .{ .dateTime = "2026-11-10T09:15:00Z" }, .end = .{ .dateTime = "2026-11-10T10:05:00Z" }, .sequence = review.intent.version.sequence, .privateCopy = true, .extendedProperties = .{ .private = .{ .omagmaOperation = review.intent.operation_id, .omagmaSource = hash[0..] } } }, .{});
        host.steps = &.{ .{ .kind = .event_lookup }, .{ .kind = .event_lookup }, .{ .kind = .import_event, .lost = lost, .body = returned }, .{ .kind = .event_lookup, .body = try page(a, returned) } };
        const result = try host.service(a).apply(review, review.confirmation());
        try std.testing.expectEqual(.unknown, result.operation.state);
        try std.testing.expectEqual(.unknown, (try host.service(a).reconcile(review)).operation.state);
        try std.testing.expectEqual(@as(usize, 1), host.writes);
    }
}

fn agendaItems(a: std.mem.Allocator, prefix: []const u8, count: usize, token: []const u8, padding: usize) ![]const u8 {
    var body: std.ArrayList(u8) = .empty;
    try body.appendSlice(a, "{\"items\":[");
    const notes = try a.alloc(u8, padding);
    @memset(notes, 'n');
    for (0..count) |index| try body.appendSlice(a, try std.fmt.allocPrint(a, "{s}{{\"id\":\"{s}{d}\",\"status\":\"confirmed\",\"description\":\"{s}\",\"start\":{{\"dateTime\":\"2026-10-13T10:00:00Z\"}},\"end\":{{\"dateTime\":\"2026-10-13T11:00:00Z\"}}}}", .{ if (index == 0) "" else ",", prefix, index, notes }));
    try body.appendSlice(a, "]");
    if (token.len != 0) try body.appendSlice(a, try std.fmt.allocPrint(a, ",\"nextPageToken\":\"{s}\"", .{token}));
    try body.appendSlice(a, "}");
    return body.items;
}

test "calendar service: agenda bounds return the collected events as an incomplete uncached window" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const window = try dayWindow();
    // Six full pages exceed the retained event bound on the last one.
    var steps: [6]Step = undefined;
    for (&steps, 0..) |*step, index| step.* = .{ .kind = .agenda, .body = try agendaItems(a, try std.fmt.allocPrint(a, "p{d}-", .{index}), t.Limits.page_events, "more", 0) };
    for (&steps, 0..) |*step, index| step.body = try std.mem.replaceOwned(u8, a, step.body, "\"more\"", try std.fmt.allocPrint(a, "\"page-{d}\"", .{index}));
    const old: t.Event = .{ .target = target, .id = "old-event", .summary = "Retained" };
    var host: Host = .{ .steps = &steps, .cached = .{ .target = target, .window = window, .events = &.{old}, .fetched_at_ms = 100, .complete = true } };
    const result = try host.service(a).agenda(calendar, window);
    try std.testing.expectEqual(@as(usize, t.Limits.snapshot_events), result.snapshot.events.len);
    try std.testing.expect(!result.snapshot.complete and !result.snapshot.stale);
    try std.testing.expectEqualStrings("", result.refresh_error);
    try std.testing.expectEqualStrings("", result.cache_error);
    try std.testing.expectEqualStrings("p4-99", result.snapshot.events[t.Limits.snapshot_events - 1].id);
    try result.snapshot.validate();
    // The last complete cache is neither replaced nor claimed as fresh.
    try std.testing.expectEqual(@as(usize, 0), host.cached_writes);
    try std.testing.expectEqualStrings("old-event", host.cached.?.events[0].id);
    try std.testing.expectEqual(@as(usize, 6), host.index);
    // Retained bytes: large notes end the read with what already fits.
    var heavy: [8]Step = undefined;
    for (&heavy, 0..) |*step, index| step.* = .{ .kind = .agenda, .body = try agendaItems(a, try std.fmt.allocPrint(a, "h{d}-", .{index}), 16, try std.fmt.allocPrint(a, "heavy-{d}", .{index}), 60 * 1024) };
    var heavy_host: Host = .{ .steps = &heavy };
    const cut = (try heavy_host.service(a).agenda(calendar, window)).snapshot;
    try std.testing.expect(!cut.complete and cut.events.len >= 48 and cut.events.len < 8 * 16);
    try std.testing.expectEqual(@as(usize, 0), heavy_host.cached_writes);
    // Every continuation page used: incomplete, not CalendarSnapshotIncomplete.
    var endless: [t.Limits.pages]Step = undefined;
    for (&endless, 0..) |*step, index| step.* = .{ .kind = .agenda, .body = try agendaItems(a, try std.fmt.allocPrint(a, "e{d}-", .{index}), 1, try std.fmt.allocPrint(a, "endless-{d}", .{index}), 0) };
    var endless_host: Host = .{ .steps = &endless };
    const paged = (try endless_host.service(a).agenda(calendar, window)).snapshot;
    try std.testing.expect(!paged.complete);
    try std.testing.expectEqual(@as(usize, t.Limits.pages), paged.events.len);
    // An availability answer needs a complete window.
    try std.testing.expect(!(try @import("terminal/calendar_agenda.zig").availability(&.{paged}, .{ .kind = .instant, .value = window.start_ms }, .{ .kind = .instant, .value = window.end_ms }, "")).complete);
}

test "calendar service: an oversized agenda response is retried with smaller pages and defects stay per event" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const window = try dayWindow();
    const oversized = try a.alloc(u8, t.Limits.response_bytes + 1);
    @memset(oversized, ' ');
    const placeholder_page = "{\"items\":[{\"id\":\"good\",\"status\":\"confirmed\",\"start\":{\"date\":\"2026-10-13\"},\"end\":{\"date\":\"2026-10-14\"}},{\"id\":\"odd\",\"status\":\"confirmed\",\"sequence\":\"x\",\"start\":{\"date\":\"2026-10-13\"},\"end\":{\"date\":\"2026-10-14\"}}],\"nextPageToken\":\"second\"}";
    var host: Host = .{ .steps = &.{ .{ .kind = .agenda, .body = oversized }, .{ .kind = .agenda, .body = placeholder_page }, .{ .kind = .agenda, .body = oversized }, .{ .kind = .agenda } } };
    const result = try host.service(a).agenda(calendar, window);
    try std.testing.expectEqual(@as(usize, 4), host.index);
    try std.testing.expect(std.mem.indexOf(u8, host.last_request.?.url, "&maxResults=6&") != null);
    try std.testing.expect(std.mem.indexOf(u8, host.last_request.?.url, "pageToken=second") != null);
    // A placeholder keeps the window complete: every event is accounted for.
    try std.testing.expect(result.snapshot.complete);
    try std.testing.expectEqual(@as(usize, 2), result.snapshot.events.len);
    try std.testing.expect(!result.snapshot.events[0].locked and result.snapshot.events[1].locked);
    try std.testing.expectEqualStrings(provider.unavailable_summary, result.snapshot.events[1].summary);
    try std.testing.expectEqual(@as(usize, 1), host.cached_writes);
    // The smallest page still too large is a real provider failure.
    var hopeless: Host = .{ .steps = &.{ .{ .kind = .agenda, .body = oversized }, .{ .kind = .agenda, .body = oversized }, .{ .kind = .agenda, .body = oversized } } };
    try std.testing.expectError(error.CalendarResponseTooLarge, hopeless.service(a).agenda(calendar, window));
    try std.testing.expectEqual(@as(usize, 3), hopeless.index);
    // An event with neither a usable id nor a time cannot be shown at all:
    // the rest of the window is, and the window says it is incomplete.
    // Later pages are still read.
    var dropping: Host = .{ .steps = &.{ .{ .kind = .agenda, .body = "{\"items\":[{\"id\":\"good\",\"status\":\"confirmed\",\"start\":{\"date\":\"2026-10-13\"},\"end\":{\"date\":\"2026-10-14\"}},{\"status\":\"confirmed\",\"summary\":\"No identity\"}],\"nextPageToken\":\"after-drop\"}" }, .{ .kind = .agenda, .body = "{\"items\":[{\"id\":\"later\",\"status\":\"confirmed\",\"start\":{\"date\":\"2026-10-13\"},\"end\":{\"date\":\"2026-10-14\"}}]}" } } };
    const dropped = try dropping.service(a).agenda(calendar, window);
    try std.testing.expectEqual(@as(usize, 2), dropped.snapshot.events.len);
    try std.testing.expectEqualStrings("later", dropped.snapshot.events[1].id);
    try std.testing.expect(!dropped.snapshot.complete);
    try std.testing.expectEqual(@as(usize, 0), dropping.cached_writes);
    // Lookup decides writes: the same defective page refuses there.
    var looking: Host = .{ .steps = &.{.{ .kind = .event_lookup, .body = placeholder_page }} };
    if (looking.service(a).lookup(calendar, "uid")) |_| return error.LookupAcceptedDefect else |_| {}
}

test "calendar service: a repaired event is viewable but its review re-reads strictly and refuses" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const truncated = try std.fmt.allocPrint(a, "{{\"id\":\"event\",\"etag\":\"\\\"v1\\\"\",\"status\":\"confirmed\",\"organizer\":{{\"email\":\"self@example.test\",\"self\":true}},\"summary\":\"Notes\",\"description\":\"{s}\",\"start\":{{\"dateTime\":\"2026-10-13T10:00:00Z\"}},\"end\":{{\"dateTime\":\"2026-10-13T11:00:00Z\"}}}}", .{&@as([64 * 1024 + 1]u8, @splat('n'))});
    var host: Host = .{ .steps = &.{ .{ .kind = .event_get, .body = truncated }, .{ .kind = .event_get, .body = truncated } } };
    const shown = try host.service(a).documentForRead(calendar, "event");
    try std.testing.expect(shown.event.locked);
    try std.testing.expectEqual(@as(usize, 64 * 1024), shown.event.description.len);
    try std.testing.expect(!host.service(a).eventEditable(calendar, shown));
    // The write path never sees the shortened notes it could copy back.
    if (host.service(a).document(calendar, "event")) |_| return error.StrictDocumentAcceptedDefect else |_| {}
    try std.testing.expectEqual(@as(usize, 0), host.writes + host.claims);
}

test "calendar RSVP: only a complete exact occurrence can answer, a changed slot cannot reuse the review" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const raw = try std.mem.replaceOwned(u8, a, try fixture(a, "single-utc.ics"), "DTSTART:", "RECURRENCE-ID:20261015T140000Z\r\nDTSTART:");
    const item =
        \\{"id":"instance","recurringEventId":"series","iCalUID":"planning-2026@example.test","etag":"\"v4\"","sequence":4,
        \\"status":"confirmed","organizer":{"email":"host@example.test"},"originalStartTime":{"dateTime":"2026-10-15T16:00:00+02:00"},
        \\"start":{"dateTime":"2026-10-13T14:00:00Z"},"end":{"dateTime":"2026-10-13T15:00:00Z"},
        \\"attendees":[{"email":"self@example.test","self":true,"responseStatus":"declined"}]}
    ;
    const lookup: Step = .{ .kind = .event_lookup, .body = try page(a, item) };
    const get: Step = .{ .kind = .event_get, .body = item };
    var host: Host = .{ .steps = &.{ lookup, get, get, .{ .kind = .event_get, .body = try std.mem.replaceOwned(u8, a, item, "2026-10-15", "2026-10-16") } } };
    const service = host.service(a);
    const planned = try service.invitationPlan(calendar, raw, &.{}, .{});
    try std.testing.expectEqual(.existing, std.meta.activeTag(planned.decision));
    const url = host.last_request.?.url;
    for ([_][]const u8{ "iCalUID=planning-2026%40example.test", "singleEvents=true", "showHiddenInvitations=true", "timeMin=2026-10-13", "timeMax=2026-10-13" }) |part| try std.testing.expect(std.mem.indexOf(u8, url, part) != null);
    try std.testing.expectError(error.CalendarActionUnavailable, service.prepareReview(planned, "no-import"));
    const review = try service.prepareRsvpReview(planned, "review-instance", .accepted);
    try std.testing.expectEqualStrings("2026-10-15T14:00:00.000Z", review.intent.identity.recurrence_key);
    try std.testing.expectEqualStrings("instance", review.intent.event_id);
    try std.testing.expectEqualStrings("series", svc.reach(review).series);
    try std.testing.expectEqualStrings("", svc.reach(review).whole_series);
    try std.testing.expect(try service.check(review, review.confirmation()) == null);
    try std.testing.expectError(error.CalendarReviewStale, service.apply(review, review.confirmation()));
    try std.testing.expectEqual(0, host.claims);
    try std.testing.expectEqual(0, host.writes);

    const event = planned.decision.existing;
    var input: plan.Input = .{ .invitation = planned.source, .target = target, .lookup = planned.lookup, .occurrence = planned.occurrence, .times_resolved = true };
    input.lookup.complete = false;
    try std.testing.expectEqual(.lookup_incomplete, std.meta.activeTag(try plan.plan(input)));
    input.lookup.complete = true;
    var candidates = [_]t.Event{ event, event };
    const other = &candidates[1];
    other.id = "sibling";
    input.lookup.events = &candidates;
    try std.testing.expectEqual(.ambiguous, std.meta.activeTag(try plan.plan(input)));
    other.original_start.?.value += 86400000;
    try std.testing.expectEqualStrings("instance", (try plan.plan(input)).existing.id);
    input.lookup.events = candidates[1..];
    try std.testing.expectEqual(.unsupported_recurrence, std.meta.activeTag(try plan.plan(input)));
    other.* = event;
    other.sequence += 1;
    try std.testing.expectEqual(.stale_source, std.meta.activeTag(try plan.plan(input)));
    other.* = event;
    other.start.?.value += 1000;
    try std.testing.expectEqual(.stale_source, std.meta.activeTag(try plan.plan(input)));
    other.* = event;
    other.cancelled = true;
    try std.testing.expectEqual(.previously_cancelled, std.meta.activeTag(try plan.plan(input)));
    other.* = event;
    other.organizer = "unrelated@example.test";
    try std.testing.expectEqual(.identity_conflict, std.meta.activeTag(try plan.plan(input)));
    other.* = event;
    other.recurring_event_id = "";
    try std.testing.expectEqual(.identity_conflict, std.meta.activeTag(try plan.plan(input)));
    for ([_][2][]const u8{ .{ "series", "different-series" }, .{ "2026-10-15", "2026-10-16" }, .{ "15:00:00Z", "16:00:00Z" } }) |change| {
        var changed: Host = .{ .steps = &.{.{ .kind = .event_get, .body = try std.mem.replaceOwned(u8, a, item, change[0], change[1]) }} };
        try std.testing.expectError(error.CalendarReviewStale, changed.service(a).prepareRsvpReview(planned, "changed", .accepted));
    }
    var wrong: Host = .{ .steps = &.{.{ .kind = .event_get, .body = try std.mem.replaceOwned(u8, a, item, "self@example.test", "peer@example.test") }} };
    try std.testing.expectError(error.CalendarAttendeeMismatch, wrong.service(a).prepareRsvpReview(planned, "wrong", .tentative));
    const ranged = try std.mem.replaceOwned(u8, a, raw, "RECURRENCE-ID:", "RECURRENCE-ID;RANGE=THISANDFUTURE:");
    const unsafe = try service.invitationPlan(calendar, ranged, &.{}, .{});
    try std.testing.expectEqual(.unsupported_recurrence, std.meta.activeTag(unsafe.decision));
    try std.testing.expectError(error.UnsupportedCalendarRecurrence, service.prepareRsvpReview(unsafe, "range", .accepted));
}

test "calendar RSVP: all-day moved occurrences keep civil dates and a separate journal identity" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = try std.mem.replaceOwned(u8, a, try fixture(a, "single-utc.ics"), "DTSTART:20261013T140000Z", "RECURRENCE-ID;VALUE=DATE:20261015\r\nDTSTART;VALUE=DATE:20261013");
    const raw = try std.mem.replaceOwned(u8, a, base, "DTEND:20261013T150000Z", "DTEND;VALUE=DATE:20261014");
    const item =
        \\{"id":"day","recurringEventId":"series","iCalUID":"planning-2026@example.test","etag":"\"v4\"","sequence":4,
        \\"status":"confirmed","organizer":{"email":"host@example.test"},"originalStartTime":{"date":"2026-10-15"},
        \\"start":{"date":"2026-10-13"},"end":{"date":"2026-10-14"},
        \\"attendees":[{"email":"self@example.test","self":true,"responseStatus":"needsAction"}]}
    ;
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup, .body = try page(a, item) }, .{ .kind = .event_get, .body = item } } };
    const service = host.service(a);
    const planned = try service.invitationPlan(calendar, raw, &.{}, .{});
    try std.testing.expectEqual(.date, planned.occurrence.?.original.kind);
    const review = try service.prepareRsvpReview(planned, "civil", .tentative);
    try std.testing.expectEqualStrings("2026-10-15", review.intent.identity.recurrence_key);
    var master_key = review.intent.identity;
    master_key.recurrence_key = "";
    try std.testing.expect(!review.intent.identity.eql(master_key));
    master_key.recurrence_key = "2026-10-15T00:00:00.000Z";
    try std.testing.expect(!review.intent.identity.eql(master_key));
    try std.testing.expectEqual(0, host.writes);
}

test "calendar RSVP: series tolerates reordered rules but never changes or ignores an exception" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const raw = try std.mem.replaceOwned(u8, a, try fixture(a, "single-utc.ics"), "DTSTART:", "RRULE:FREQ=WEEKLY;COUNT=7;BYDAY=TU\r\nEXDATE:20261020T140000Z\r\nDTSTART:");
    const item =
        \\{"id":"master","iCalUID":"planning-2026@example.test","etag":"\"v4\"","sequence":4,
        \\"status":"confirmed","organizer":{"email":"host@example.test"},"recurrence":["EXDATE:20261020T140000Z","RRULE:FREQ=WEEKLY;BYDAY=TU;COUNT=7"],
        \\"start":{"dateTime":"2026-10-13T14:00:00Z"},"end":{"dateTime":"2026-10-13T15:00:00Z"},
        \\"attendees":[{"email":"self@example.test","self":true,"responseStatus":"needsAction"}]}
    ;
    const changed = try std.mem.replaceOwned(u8, a, item, "20261020", "20261027");
    var host: Host = .{ .steps = &.{ .{ .kind = .event_lookup, .body = try page(a, item) }, .{ .kind = .event_get, .body = item }, .{ .kind = .event_get, .body = changed } } };
    const service = host.service(a);
    const planned = try service.invitationPlan(calendar, raw, &.{}, .{});
    const review = try service.prepareRsvpReview(planned, "reply-series", .accepted);
    try std.testing.expectEqualStrings("", review.intent.identity.recurrence_key);
    try std.testing.expectEqualStrings("master", svc.reach(review).whole_series);
    try std.testing.expect(std.mem.indexOf(u8, review.request.body.?, "recurrence") == null);
    try std.testing.expectError(error.CalendarReviewStale, service.apply(review, review.confirmation()));
    try std.testing.expectEqual(0, host.claims);
    try std.testing.expectEqual(0, host.writes);
}
