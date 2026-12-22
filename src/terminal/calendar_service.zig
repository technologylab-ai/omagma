//! Shared Calendar command service for native TUI and CLI hosts.
//! Host callbacks use the selected account's verified grant and encrypted store.
//! No credentials, filesystem policy, worker, or UI state live in this module.
const std = @import("std");
const t = @import("calendar_types.zig");
const p = @import("calendar_provider.zig");
const planner = @import("calendar_plan.zig");
const invitation = @import("calendar_invitation.zig");
const agenda_builder = @import("calendar_agenda.zig");
const timezone = @import("timezone.zig");
const j = @import("json.zig");
const ordinary = @import("calendar_event.zig");
const action = @import("calendar_event_action.zig");

pub const Grants = struct {
    account: []const u8,
    calendar_list: bool = false,
    read_events: bool = false,
    write_owned: bool = false,
    write_shared: bool = false,
    free_busy: bool = false,

    pub fn canRead(self: Grants, calendar: t.Calendar) bool {
        return self.sameAccount(calendar.target) and calendar.access != .none and calendar.access != .free_busy and
            (self.read_events or self.write_shared or (self.write_owned and calendar.owned_scope_verified));
    }
    pub fn canWrite(self: Grants, calendar: t.Calendar) bool {
        return self.sameAccount(calendar.target) and calendar.writable() and
            (self.write_shared or (self.write_owned and calendar.owned_scope_verified));
    }
    fn sameAccount(self: Grants, target: t.Target) bool {
        return std.ascii.eqlIgnoreCase(self.account, target.account);
    }
};

pub const Response = struct {
    /// The verified credential identity, not merely a copy of request.account.
    account: []const u8,
    status: u16,
    body: []const u8 = "",
};
pub const Transport = struct {
    context: *anyopaque,
    /// Return bounded response bytes owned by a. Do not retry mutating requests,
    /// follow redirects, or translate Calendar 404 into a Gmail/auth error.
    sendFn: *const fn (*anyopaque, std.mem.Allocator, p.Request) anyerror!Response,
};
pub const State = struct {
    tracked: ?planner.Tracked = null,
    /// The latest operation for this identity; pending unknown takes priority.
    operation: ?planner.Operation = null,
};
pub const Persistence = struct {
    context: *anyopaque,
    journal: planner.Journal,
    loadFn: *const fn (*anyopaque, std.mem.Allocator, planner.Identity) anyerror!State,
    /// Preserve the complete source and exact prepared request in encrypted
    /// account storage before claim. This callback does not authorize dispatch.
    preserveFn: *const fn (*anyopaque, Review) anyerror!void,
    /// The first unknown event write (other than this operation ID) whose
    /// reach overlaps `reach`: the same event, its series, or a series'
    /// occurrences. Null when none.
    pendingFn: ?*const fn (*anyopaque, std.mem.Allocator, t.Target, action.Reach, []const u8) anyerror!?Pending = null,

    /// Journal.claim must atomically serialize writes for the entire identity,
    /// including different operation IDs. Journal.record(applied) must retain
    /// tracked identity/version/hash and the operation in one durable commit.
    pub fn load(self: Persistence, a: std.mem.Allocator, identity: planner.Identity) !State {
        const state = try self.loadFn(self.context, a, identity);
        if (state.tracked) |tracked| if (!tracked.identity.eql(identity)) return error.CalendarIdentityMismatch;
        if (state.operation) |operation| {
            try operation.intent.validate();
            if (!operation.intent.identity.eql(identity)) return error.OperationConflict;
        }
        return state;
    }
};
pub const Cache = struct {
    context: *anyopaque,
    loadFn: *const fn (*anyopaque, std.mem.Allocator, t.Target, t.Window) anyerror!?t.Snapshot,
    /// Replace one exact account/calendar/window snapshot, never append history.
    saveFn: *const fn (*anyopaque, t.Snapshot) anyerror!void,
    loadCalendarsFn: ?*const fn (*anyopaque, std.mem.Allocator) anyerror!?CalendarList = null,
    saveCalendarsFn: ?*const fn (*anyopaque, CalendarList) anyerror!void = null,
    saveCalendarFn: ?*const fn (*anyopaque, t.Calendar) anyerror!void = null,
};
pub const CalendarList = struct { calendars: []const t.Calendar, complete: bool, cache_error: []const u8 = "" };
pub const Agenda = struct { snapshot: t.Snapshot, refresh_error: []const u8 = "", cache_error: []const u8 = "" };
pub const Bindings = struct { start: ?t.time.Binding = null, end: ?t.time.Binding = null, original: ?t.time.Binding = null };
pub const InvitationPlan = struct {
    calendar: t.Calendar,
    source: t.Invitation,
    span: ?invitation.Span,
    time_error: []const u8,
    lookup: planner.Lookup,
    state: State,
    decision: planner.Decision,
    writable: bool,
    occurrence: ?planner.Occurrence = null,
    /// A zoneinfo name derived from an unloadable source TZID (a Windows
    /// zone name or vendor path) which nothing in the source proves. It is
    /// offered for an explicit reinterpretation and never applied silently.
    zone_suggestion: []const u8 = "",
};
pub const Review = struct {
    calendar: t.Calendar,
    source: t.Invitation,
    span: ?invitation.Span,
    intent: planner.Intent,
    request: p.Request,
    review_hash: [32]u8,
    previous: ?t.Event = null,
    rsvp_response: ?p.RsvpResponse = null,
    response_only: bool = false,
    ordinary_event: ?ordinary.Prepared = null,
    /// A reviewed delete or attendee response on an existing event. It uses
    /// the ordinary-event journal: receipts, reconcile, retry and archive.
    event_action: ?action.Prepared = null,

    pub fn confirmation(self: Review) Confirmation {
        return .{ .target = self.intent.identity.target, .operation_id = self.intent.operation_id, .review_hash = self.review_hash };
    }
    /// Ordinary event writes (create/edit/delete/respond) share one durable
    /// journal contract, distinct from invitation imports.
    pub fn journaledEvent(self: Review) bool {
        return self.ordinary_event != null or self.event_action != null;
    }
};
/// A delete or respond request as the caller chose it. `expected_etag` binds
/// the version the caller saw; only a dry run may omit it.
pub const ActionRequest = struct {
    action: action.Action,
    scope: action.Scope,
    send_updates: ordinary.UpdatePolicy,
    response: ?action.Response = null,
    event_id: []const u8,
    expected_etag: []const u8 = "",
    dry_run: bool = false,
};
/// `review` is null only for a dry-run response plan that chose no answer.
pub const ActionReview = struct {
    prepared: action.Prepared,
    original_start: ?t.time.Point = null,
    /// Null when rendered from a saved review rather than fresh reads.
    options: ?action.Options,
    calendar: t.Calendar,
    target_etag: []const u8,
    review: ?Review = null,
};
/// Which unconfirmed write refused a request with CalendarOperationPending,
/// so a client can open exactly that one (`blockingOperationId`).
pub const Blocked = struct {
    bytes: [128]u8 = undefined,
    len: u8 = 0,
    /// An event write (event-pending shows it) rather than an invitation's.
    journaled: bool = false,
    pub fn set(self: *Blocked, operation_id: []const u8, journaled: bool) void {
        const n = @min(operation_id.len, self.bytes.len);
        @memcpy(self.bytes[0..n], operation_id[0..n]);
        self.len = @intCast(n);
        self.journaled = journaled;
    }
    pub fn slice(self: *const Blocked) []const u8 {
        return self.bytes[0..self.len];
    }
    pub fn clear(self: *Blocked) void {
        self.len = 0;
    }
};

/// What a saved Calendar write (of any kind) can change, from the provider's
/// own facts recorded with it: the event written, the occurrence a series
/// action was chosen on, and its series (`recurringEventId`). Only a
/// master invitation changes the whole series.
pub fn reach(review: Review) action.Reach {
    const id = review.intent.event_id;
    const previous_series = if (review.previous) |previous| previous.recurring_event_id else "";
    if (review.event_action) |prepared| {
        const whole = prepared.scope == .series;
        const series = if (prepared.series_event_id.len != 0) prepared.series_event_id else if (whole) id else previous_series;
        return .{ .events = .{ id, prepared.selected_event_id }, .series = series, .whole_series = if (whole) id else "" };
    }
    const repeating = !review.journaledEvent() and review.source.recurrence.len != 0;
    return .{ .events = .{ id, "" }, .series = previous_series, .whole_series = if (repeating) id else "" };
}

pub const Receipt = struct { operation: planner.Operation, review_hash: [32]u8, ordinary: bool = true };
pub const Pending = struct { review: Review, operation: planner.Operation };
pub const Confirmation = struct { target: t.Target, operation_id: []const u8, review_hash: [32]u8 };
pub const Applied = struct {
    operation: planner.Operation,
    event: ?t.Event = null,
    reconciled: bool = false,
    failure: ?p.Failure = null,
    provider_error: ?p.ErrorDetail = null,
    retry_possible: bool = false,
    recovery_reason: []const u8 = "",
};
pub const BusyRange = struct { start_ms: i64, end_ms: i64 };
pub const FreeBusy = struct {
    target: t.Target,
    window: t.Window,
    ranges: []const BusyRange,
    complete: bool,
    reason: []const u8 = "",
};

pub const Service = struct {
    a: std.mem.Allocator,
    grants: Grants,
    transport: Transport,
    persistence: ?Persistence = null,
    cache: ?Cache = null,
    /// Background reads retain cache fallback without replacing the user's
    /// saved calendars or agenda windows with polling snapshots.
    persist_cache: bool = true,
    now_ms: i64,
    /// Receives the operation behind a CalendarOperationPending refusal.
    blocked: ?*Blocked = null,

    pub fn list(self: Service) !CalendarList {
        if (!self.grants.calendar_list) return error.CalendarPermissionRequired;
        var calendars: std.ArrayList(t.Calendar) = .empty;
        var pages: Pages = .{};
        var bytes: usize = 0;
        var skipped: usize = 0;
        while (try pages.next()) |token| {
            const response = try self.read(try p.listCalendars(self.a, self.grants.account, token));
            bytes += response.body.len;
            if (bytes > t.Limits.snapshot_bytes) return .{ .calendars = calendars.items, .complete = false };
            const page = try p.decodeCalendars(self.a, self.grants.account, response.body);
            skipped += page.skipped;
            for (page.calendars) |calendar| {
                for (calendars.items) |previous| if (calendar.target.eql(previous.target)) return error.CalendarPageOverlap;
                if (calendars.items.len == t.Limits.calendars) return .{ .calendars = calendars.items, .complete = false };
                try calendars.append(self.a, calendar);
            }
            try pages.advance(page.next_page_token);
        }
        // An entry without a usable id cannot be listed; say so rather than
        // present, or cache, the remainder as the account's whole catalogue.
        var result: CalendarList = .{ .calendars = calendars.items, .complete = pages.complete and skipped == 0 };
        if (result.complete and self.persist_cache) if (self.cache) |cache| if (cache.saveCalendarsFn) |save| {
            save(cache.context, result) catch |err| {
                result.cache_error = @errorName(err);
            };
        };
        return result;
    }

    pub fn loadCalendar(self: Service, target: t.Target) !t.Calendar {
        if (!self.grants.calendar_list) return error.CalendarPermissionRequired;
        try self.requireAccount(target);
        const response = try self.read(try p.getCalendar(self.a, target));
        // Reads and writes share this value. A tolerated defect leaves the
        // calendar at most readable, so requireWrite still refuses it.
        const value = try p.decodeCalendarForRead(self.a, target, response.body);
        if (self.persist_cache) if (self.cache) |cache| if (cache.saveCalendarFn) |save| {
            // Metadata caching must not turn a usable provider read into a
            // failure. The agenda's snapshot save reports its own cache error.
            save(cache.context, value) catch {};
        };
        return value;
    }

    /// UID lookup includes hidden invitations and deleted records. Reaching any
    /// bound returns complete=false; it can never authorize an absent import.
    pub fn lookup(self: Service, calendar: t.Calendar, uid: []const u8) !planner.Lookup {
        return self.lookupEvents(calendar, uid, null);
    }

    fn lookupEvents(self: Service, calendar: t.Calendar, uid: []const u8, occurrence: ?planner.Occurrence) !planner.Lookup {
        try self.requireRead(calendar);
        var events: std.ArrayList(t.Event) = .empty;
        var pages: Pages = .{};
        var bytes: usize = 0;
        while (try pages.next()) |token| {
            const request = if (occurrence) |slot| try p.lookupOccurrence(self.a, calendar.target, uid, slot.start, token) else try p.lookup(self.a, calendar.target, uid, token);
            const response = try self.read(request);
            bytes += response.body.len;
            if (bytes > t.Limits.snapshot_bytes) return .{ .target = calendar.target, .uid = uid, .events = events.items, .complete = false };
            const page = try p.decodePage(self.a, calendar.target, response.body, self.now_ms);
            for (page.events) |item| {
                for (events.items) |previous| if (std.mem.eql(u8, item.id, previous.id)) return error.CalendarPageOverlap;
                if (events.items.len == t.Limits.snapshot_events) return .{ .target = calendar.target, .uid = uid, .events = events.items, .complete = false };
                try events.append(self.a, item);
            }
            try pages.advance(page.next_page_token);
        }
        return .{ .target = calendar.target, .uid = uid, .events = events.items, .complete = pages.complete };
    }

    pub fn agenda(self: Service, calendar: t.Calendar, window: t.Window) !Agenda {
        try self.requireRead(calendar);
        try window.validate();
        const snapshot = self.refreshAgenda(calendar, window) catch |err| {
            if (self.cache) |cache| if (try cache.loadFn(cache.context, self.a, calendar.target, window)) |previous| {
                try previous.validate();
                if (!previous.target.eql(calendar.target) or !sameWindow(previous.window, window) or !previous.complete) return error.CalendarCacheMismatch;
                var stale = previous;
                stale.stale = true;
                return .{ .snapshot = stale, .refresh_error = @errorName(err) };
            };
            return err;
        };
        var cache_error: []const u8 = "";
        // Only a fully fetched window may replace the last complete cache.
        if (snapshot.complete and self.persist_cache) if (self.cache) |cache| cache.saveFn(cache.context, snapshot) catch |err| {
            cache_error = @errorName(err);
        };
        return .{ .snapshot = snapshot, .cache_error = cache_error };
    }

    fn refreshAgenda(self: Service, calendar: t.Calendar, window: t.Window) !t.Snapshot {
        var builder = try agenda_builder.Builder.init(calendar.target, window);
        var pages: Pages = .{};
        var bytes: usize = 0;
        var page_events: usize = t.Limits.page_events;
        while (try pages.next()) |token| {
            // A few very large events can exceed the response budget at the
            // default page size. Ask for fewer per page before giving up.
            const response = while (true) {
                break self.read(try p.agendaSized(self.a, calendar.target, window, token, page_events)) catch |err| {
                    if (err != error.CalendarResponseTooLarge or page_events <= 6) return err;
                    page_events /= 4;
                    continue;
                };
            };
            bytes += response.body.len;
            // Bounds end the read, not the view: what was collected is shown
            // as an incomplete window instead of failing every event in it.
            if (bytes > t.Limits.snapshot_bytes) break;
            const page = try p.decodeAgendaPage(self.a, calendar.target, response.body, self.now_ms);
            try builder.append(self.a, page, token);
            if (builder.truncated) break;
            try pages.advance(page.next_page_token);
        }
        return builder.partial();
    }
    /// Read-only detail view: presentation defects are repaired and lock the
    /// event. Every write path keeps the strict `document`.
    pub fn documentForRead(self: Service, calendar: t.Calendar, event_id: []const u8) !p.EventDocument {
        try self.requireRead(calendar);
        const response = try self.read(try p.get(self.a, calendar.target, event_id));
        const result = try p.decodeDocumentForRead(self.a, calendar.target, response.body);
        if (!std.mem.eql(u8, result.event.id, event_id)) return error.CalendarIdentityMismatch;
        return result;
    }

    pub fn event(self: Service, calendar: t.Calendar, event_id: []const u8) !t.Event {
        return (try self.document(calendar, event_id)).event;
    }

    pub fn document(self: Service, calendar: t.Calendar, event_id: []const u8) !p.EventDocument {
        try self.requireRead(calendar);
        const response = try self.read(try p.get(self.a, calendar.target, event_id));
        const result = try p.decodeDocument(self.a, calendar.target, response.body);
        if (!std.mem.eql(u8, result.event.id, event_id)) return error.CalendarIdentityMismatch;
        return result;
    }

    /// Ordinary organizer events share the same durable single-dispatch journal
    /// as invitation imports, while retaining a separate draft/review contract.
    pub const EventFields = struct { description_present: bool = true, location_present: bool = true };
    pub fn prepareEventReview(self: Service, calendar: t.Calendar, initial: ordinary.Prepared, operation_id: []const u8, event_id: []const u8, expected_etag: []const u8) !Review {
        return self.prepareEventReviewFields(calendar, initial, operation_id, event_id, expected_etag, .{});
    }
    pub fn prepareEventReviewFields(self: Service, calendar: t.Calendar, initial: ordinary.Prepared, operation_id: []const u8, event_id: []const u8, expected_etag: []const u8, fields: EventFields) !Review {
        try self.requireRead(calendar);
        try self.requireWrite(calendar);
        const current = if (event_id.len != 0) try self.document(calendar, event_id) else null;
        // An unconfirmed write to this event or its whole series comes first.
        if (current) |document_value| try self.requireNoPending(calendar.target, .{ .events = .{ document_value.event.id, "" }, .series = document_value.event.recurring_event_id }, operation_id);
        var prepared = initial;
        if (current) |document_value| {
            if (!fields.description_present) prepared.draft.description = document_value.event.description;
            if (!fields.location_present) prepared.draft.location = document_value.event.location;
            if (ordinary.htmlDescription(document_value.event.description) and prepared.draft.conference == .link) return error.CalendarHtmlNotesReadOnly;
            if (ordinary.htmlDescription(document_value.event.description) and !std.mem.eql(u8, prepared.draft.description, document_value.event.description)) return error.CalendarHtmlNotesReadOnly;
            const link = document_value.event.join_url;
            // Notes/location links are the conference identity when Google has
            // no conferenceData. Editing surrounding text must retain Join.
            if (prepared.draft.conference == .none and !ordinary.htmlDescription(document_value.event.description) and link.len != 0 and j.get(document_value.value, "conferenceData") == null and j.text(document_value.value, "hangoutLink").len == 0 and std.mem.indexOf(u8, prepared.draft.description, link) == null and std.mem.indexOf(u8, prepared.draft.location, link) == null) {
                prepared.draft.description = try std.fmt.allocPrint(self.a, "{s}\n\nJoin: {s}", .{ prepared.draft.description, link });
            }
        }
        if (current) |document_value| {
            if (!std.mem.eql(u8, document_value.event.etag, expected_etag)) return error.CalendarReviewStale;
        } else if (expected_etag.len != 0) return error.InvalidCalendarConfirmation;
        const id = if (current) |value| value.event.id else try ordinary.eventId(self.a, calendar.target, operation_id);
        const identity: planner.Identity = .{ .target = calendar.target, .uid = try std.fmt.allocPrint(self.a, "event:{s}", .{id}) };
        const source_bytes = try std.json.Stringify.valueAlloc(self.a, prepared, .{});
        if (source_bytes.len > t.Limits.source_bytes) return error.CalendarTooLarge;
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source_bytes, &hash, .{});
        const version: t.Version = .{ .sequence = if (current) |value| value.event.sequence else 0, .dtstamp_ms = 0 };
        const source: t.Invitation = .{ .account = calendar.target.account, .source = source_bytes, .unfolded = source_bytes, .source_hash = hash, .method = .request, .uid = identity.uid, .organizer = calendar.target.account, .attendee = calendar.target.account, .version = version, .summary = prepared.draft.summary };
        var intent: planner.Intent = .{ .operation_id = operation_id, .identity = identity, .version = version, .kind = if (current != null) .update_event else .insert_event, .source_hash = hash, .payload_hash = @splat(0), .event_id = id, .expected_etag = expected_etag };
        const request = try ordinary.prepare(self.a, calendar, prepared, intent, current);
        intent = try request.bindIntent(intent);
        var review: Review = .{ .calendar = calendar, .source = source, .span = prepared.span, .intent = intent, .request = request, .review_hash = undefined, .previous = if (current) |value| value.event else null, .ordinary_event = prepared };
        review.review_hash = try reviewHash(self.a, review);
        return review;
    }

    pub fn eventEditable(self: Service, calendar: t.Calendar, document_value: p.EventDocument) bool {
        return self.grants.canWrite(calendar) and ordinary.canEdit(calendar, document_value);
    }

    /// Prepare one exact delete or attendee response from fresh strict reads.
    /// No provider mutation and no journal claim; the caller preserves the
    /// returned review unless this is a dry run. A recurring occurrence is
    /// answered or deleted alone unless the series scope is chosen; the
    /// series master is then re-read and its own ETag bound.
    pub fn prepareEventActionReview(self: Service, calendar: t.Calendar, request: ActionRequest, operation_id: []const u8) !ActionReview {
        try self.requireRead(calendar);
        try self.requireWrite(calendar);
        if (request.expected_etag.len == 0 and !request.dry_run) return error.CalendarExpectedEtagRequired;
        if (request.action == .delete and request.response != null) return error.InvalidCalendarRequest;
        if (request.action == .respond and request.response == null and !request.dry_run) return error.CalendarResponseRequired;
        // An uncertain earlier write to this event, its series or (for a
        // series) any of its occurrences is resolved first (reads only, then
        // an explicit decision), never overtaken by a new one. Before the
        // read only the exact event is known; its provider series follows.
        try self.requireNoPending(calendar.target, action.Reach.lookup(request.event_id, ""), operation_id);
        const selected = try self.document(calendar, request.event_id);
        if (request.expected_etag.len != 0 and !std.mem.eql(u8, selected.event.etag, request.expected_etag)) return error.CalendarReviewStale;
        const master_selected = action.isSeries(selected);
        const occurrence = selected.event.recurring_event_id.len != 0;
        const series_id = if (occurrence) selected.event.recurring_event_id else if (master_selected) selected.event.id else "";
        var options: action.Options = .{};
        var master: ?p.EventDocument = if (master_selected) selected else null;
        if (occurrence and (request.dry_run or request.scope == .series)) {
            master = self.document(calendar, selected.event.recurring_event_id) catch |err| blk: {
                if (request.scope == .series or err == error.OutOfMemory) return err;
                options.series.reason = @errorName(err);
                break :blk null;
            };
        }
        if (master) |value| {
            // The series' own facts: an occurrence can have its own guests,
            // answer, title and time. A dialog shows these for the series.
            if (action.check(request.action, calendar, value, self.grants.account)) |found| {
                options.series = .{ .available = true, .eventId = value.event.id, .etag = value.event.etag, .summary = value.event.summary, .role = @tagName(found.role), .guestCount = found.guest_count, .guestsOmitted = found.guests_omitted, .response = found.response, .attendee = found.attendee, .organizer = found.organizer, .start = value.event.start, .end = value.event.end, .recurrence = action.recurrenceLabel(value) };
                // A series write would overtake an unconfirmed write to any
                // of its occurrences; offer it once that is resolved.
                if (request.scope == .event) if (try self.findPending(calendar.target, .{ .events = .{ selected.event.id, value.event.id }, .series = series_id, .whole_series = value.event.id }, operation_id)) |_| {
                    options.series.available = false;
                    options.series.reason = "CalendarOperationPending";
                };
            } else |err| options.series.reason = @errorName(err);
        } else if (!occurrence) options.series.reason = "not_recurring";
        const target = switch (request.scope) {
            .event => if (master_selected) return error.CalendarSeriesScopeRequired else selected,
            .series => master orelse return error.CalendarNotRecurring,
        };
        try self.requireNoPending(calendar.target, .{ .events = .{ selected.event.id, target.event.id }, .series = series_id, .whole_series = if (request.scope == .series) target.event.id else "" }, operation_id);
        // A locked or cancelled occurrence is no basis for its series either.
        const selected_facts = try action.check(request.action, calendar, selected, self.grants.account);
        const facts = if (request.scope == .series) try action.check(request.action, calendar, target, self.grants.account) else selected_facts;
        options.notify = switch (request.action) {
            .delete => if (facts.role != .organizer) .{ .reason = "not_organizer" } else if (facts.guest_count == 0 and !facts.guests_omitted) .{ .reason = "no_guests" } else .{ .available = true, .recipients = "guests" },
            .respond => .{ .available = true, .recipients = "organizer" },
        };
        if (request.send_updates == .all and !options.notify.available) return error.CalendarNotificationUnavailable;
        if (request.response) |response| if (std.mem.eql(u8, facts.response, action.wire(response))) return error.CalendarResponseUnchanged;
        // Every fact comes from the event written: the occurrence for this
        // event only, the series itself for the whole series.
        const prepared: action.Prepared = .{
            .action = request.action,
            .scope = request.scope,
            .send_updates = request.send_updates,
            .response = request.response,
            .role = facts.role,
            .attendee = facts.attendee,
            .previous_response = facts.response,
            .selected_event_id = selected.event.id,
            .selected_etag = selected.event.etag,
            .target_event_id = target.event.id,
            .summary = target.event.summary,
            .start = target.event.start,
            .end = target.event.end,
            .recurring = occurrence or master_selected,
            .guest_count = facts.guest_count,
            .guests_omitted = facts.guests_omitted,
            .organizer = facts.organizer,
            .series_event_id = series_id,
            .recurrence = if (request.scope == .series) action.recurrenceLabel(target) else "",
            .own_calendar = calendar.primary or std.ascii.eqlIgnoreCase(calendar.target.calendar_id, self.grants.account),
        };
        var result: ActionReview = .{ .prepared = prepared, .original_start = target.event.original_start, .options = options, .calendar = calendar, .target_etag = target.event.etag };
        if (prepared.response == null and request.action == .respond) return result;
        const source_bytes = try std.json.Stringify.valueAlloc(self.a, prepared, .{});
        if (source_bytes.len > t.Limits.source_bytes) return error.CalendarTooLarge;
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source_bytes, &hash, .{});
        const identity: planner.Identity = .{ .target = calendar.target, .uid = try std.fmt.allocPrint(self.a, "event:{s}", .{target.event.id}) };
        const version: t.Version = .{ .sequence = target.event.sequence, .dtstamp_ms = 0 };
        const source: t.Invitation = .{ .account = calendar.target.account, .source = source_bytes, .unfolded = source_bytes, .source_hash = hash, .method = .request, .uid = identity.uid, .organizer = calendar.target.account, .attendee = calendar.target.account, .version = version, .summary = target.event.summary };
        var intent: planner.Intent = .{ .operation_id = operation_id, .identity = identity, .version = version, .kind = if (request.action == .delete) .cancel_event else .update_event, .source_hash = hash, .payload_hash = @splat(0), .event_id = target.event.id, .expected_etag = target.event.etag };
        const request_value = switch (request.action) {
            .delete => try action.prepareDelete(self.a, intent, request.send_updates),
            .respond => try action.prepareRespond(self.a, intent, target, facts.attendee, prepared.response.?, request.send_updates),
        };
        intent = try request_value.bindIntent(intent);
        var review: Review = .{ .calendar = calendar, .source = source, .span = null, .intent = intent, .request = request_value, .review_hash = undefined, .previous = target.event, .event_action = prepared };
        review.review_hash = try reviewHash(self.a, review);
        result.review = review;
        return result;
    }
    /// Refuse while another unconfirmed Calendar write could have changed
    /// what `reach` covers (the event, its series, or a series'
    /// occurrences). The blocking operation is reported to `blocked`.
    fn requireNoPending(self: Service, target: t.Target, covered: action.Reach, operation_id: []const u8) !void {
        const found = try self.findPending(target, covered, operation_id) orelse return;
        if (self.blocked) |slot| slot.set(found.intent.operation_id, found.journaled);
        return error.CalendarOperationPending;
    }
    pub const Blocking = struct { intent: planner.Intent, journaled: bool };
    fn findPending(self: Service, target: t.Target, covered: action.Reach, operation_id: []const u8) !?Blocking {
        const store = self.persistence orelse return null;
        if (store.pendingFn) |find| {
            const found = try find(store.context, self.a, target, covered, operation_id) orelse return null;
            return .{ .intent = found.operation.intent, .journaled = found.review.journaledEvent() };
        }
        // Hosts without an index of unknown writes check each exact event.
        for ([_][]const u8{ covered.events[0], covered.events[1], covered.whole_series }) |event_id| {
            if (event_id.len == 0) continue;
            // A minimal host may keep one identity only; another is absent.
            const state = store.load(self.a, .{ .target = target, .uid = try std.fmt.allocPrint(self.a, "event:{s}", .{event_id}) }) catch |err| switch (err) {
                error.CalendarIdentityMismatch, error.OperationConflict => continue,
                else => return err,
            };
            if (state.operation) |operation| if (operation.state == .unknown and !std.mem.eql(u8, operation.intent.operation_id, operation_id)) return .{ .intent = operation.intent, .journaled = true };
        }
        return null;
    }

    pub fn invitationPlan(self: Service, calendar: t.Calendar, raw: []const u8, verified_aliases: []const []const u8, bindings: Bindings) !InvitationPlan {
        try self.requireRead(calendar);
        const source = try invitation.parseForCalendar(self.a, raw, self.grants.account, verified_aliases);
        var time_error: []const u8 = "";
        const span: ?invitation.Span = invitation.resolveSpan(source, bindings.start, bindings.end) catch |err| blk: {
            time_error = @errorName(err);
            break :blk null;
        };
        const occurrence: ?planner.Occurrence = if (source.singleOccurrence() and span != null) blk: {
            const original = t.time.resolve(source.recurrence_id.?, bindings.original, source.has_timezones) catch |err| {
                time_error = @errorName(err);
                break :blk null;
            };
            break :blk .{ .original = original, .start = span.?.start, .end = span.?.end };
        } else null;
        const identity: planner.Identity = .{ .target = calendar.target, .uid = source.uid, .recurrence_key = if (occurrence) |slot| try t.time.format(self.a, slot.original) else "" };
        const unbound = source.recurrence_id != null and occurrence == null;
        const state = if (!unbound and self.persistence != null) try self.persistence.?.load(self.a, identity) else State{};
        const found = if (unbound) planner.Lookup{ .target = calendar.target, .uid = source.uid, .events = &.{}, .complete = false } else try self.lookupEvents(calendar, source.uid, occurrence);
        return .{ .calendar = calendar, .source = source, .span = span, .time_error = time_error, .lookup = found, .state = state, .occurrence = occurrence, .decision = try planner.plan(.{ .invitation = source, .target = calendar.target, .lookup = found, .tracked = state.tracked, .operation = state.operation, .times_resolved = span != null, .occurrence = occurrence, .personal_copy_owner = if (calendar.primary and source.method != .cancel and source.attendee.len == 0) self.grants.account else null }), .writable = self.grants.canWrite(calendar) and (source.method == .cancel or source.attendee.len != 0 or calendar.primary) };
    }

    /// Prepare exact bytes for review; no Calendar mutation or journal claim.
    /// Updates/cancellations use a fresh GET and bind its current ETag.
    pub fn prepareReview(self: Service, planned: InvitationPlan, operation_id: []const u8) !Review {
        if (self.persistence == null) return error.CalendarPersistenceRequired;
        try self.requireWrite(planned.calendar);
        const source = planned.source;
        var prior_event: ?t.Event = null;
        var intent: planner.Intent = .{ .operation_id = operation_id, .identity = .{ .target = planned.calendar.target, .uid = source.uid }, .version = source.version, .kind = .import_event, .source_hash = source.source_hash, .payload_hash = @splat(0) };
        const request = switch (planned.decision) {
            .import_missing => blk: {
                if (source.attendee.len == 0 and !planned.calendar.primary) return error.CalendarBookingPrimaryRequired;
                break :blk try p.prepareResolvedImport(self.a, source, intent, planned.span orelse return error.CalendarTimeReviewRequired);
            },
            .review_update, .review_cancel => |previous| blk: {
                const current = try self.document(planned.calendar, previous.id);
                // An unconfirmed write to this event or its series comes first.
                try self.requireNoPending(planned.calendar.target, .{ .events = .{ current.event.id, "" }, .series = current.event.recurring_event_id, .whole_series = if (source.recurrence.len != 0) current.event.id else "" }, operation_id);
                if (!sameEventIdentity(current.event, source) or current.event.cancelled or current.event.locked or !std.mem.eql(u8, current.event.etag, previous.etag) or current.event.sequence > source.version.sequence) return error.CalendarReviewStale;
                intent.kind = if (planned.decision == .review_cancel) .cancel_event else .update_event;
                intent.event_id = current.event.id;
                intent.expected_etag = current.event.etag;
                prior_event = current.event;
                break :blk if (intent.kind == .cancel_event) try p.prepareCancel(self.a, intent) else try p.prepareInvitationPatch(self.a, source, intent, planned.span orelse return error.CalendarTimeReviewRequired, current);
            },
            else => return error.CalendarActionUnavailable,
        };
        intent = try request.bindIntent(intent);
        var review: Review = .{ .calendar = planned.calendar, .source = source, .span = planned.span, .intent = intent, .request = request, .review_hash = undefined, .previous = prior_event };
        review.review_hash = try reviewHash(self.a, review);
        return review;
    }

    /// Strict read shared by online invitation inspection and RSVP preflight.
    /// Never infer the attendee's response from another date or the series.
    pub fn rsvpDocument(self: Service, planned: InvitationPlan, operation_id: []const u8) !p.EventDocument {
        if (!planned.lookup.complete or planned.decision != .existing) return error.CalendarActionUnavailable;
        const previous = planned.decision.existing;
        const current = try self.document(planned.calendar, previous.id);
        const event_value = current.event;
        try self.requireNoPending(planned.calendar.target, .{ .events = .{ event_value.id, "" }, .series = event_value.recurring_event_id, .whole_series = if (planned.source.seriesRequest()) event_value.id else "" }, operation_id);
        if (!sameEventIdentity(event_value, planned.source) or event_value.cancelled or event_value.locked or !std.mem.eql(u8, event_value.etag, previous.etag) or event_value.sequence != planned.source.version.sequence) return error.CalendarReviewStale;
        if (planned.source.isRecurring()) {
            if (planned.occurrence) |slot| {
                if (!slot.matches(event_value)) return error.CalendarReviewStale;
            } else if (!planned.source.seriesRequest()) return error.UnsupportedCalendarRecurrence;
            try checkRecurring(planned.calendar, planned.source, planned.span, previous, current);
        }
        return current;
    }

    /// A successful mail RSVP authorizes the corresponding Calendar attendee
    /// response. Organizer updates keep the existing source/version guards.
    pub fn prepareRsvpReview(self: Service, planned: InvitationPlan, operation_id: []const u8, response: p.RsvpResponse) !Review {
        try self.requireWrite(planned.calendar);
        if (planned.source.attendee.len == 0) return error.NotAnAttendee;
        if (planned.source.isRecurring() and (planned.decision != .existing or (!planned.source.seriesRequest() and planned.occurrence == null))) return error.UnsupportedCalendarRecurrence;
        if (!planned.lookup.complete) return error.CalendarLookupIncomplete;
        var review: Review = switch (planned.decision) {
            .import_missing, .review_update => try self.prepareReview(planned, operation_id),
            .existing => blk: {
                const current = try self.rsvpDocument(planned, operation_id);
                const key = if (planned.occurrence) |slot| try t.time.format(self.a, slot.original) else "";
                var intent: planner.Intent = .{ .operation_id = operation_id, .identity = .{ .target = planned.calendar.target, .uid = planned.source.uid, .recurrence_key = key }, .version = planned.source.version, .kind = .update_event, .source_hash = planned.source.source_hash, .payload_hash = @splat(0), .event_id = current.event.id, .expected_etag = current.event.etag };
                const request = try p.prepareRsvpPatch(self.a, planned.source, intent, current, response);
                intent = try request.bindIntent(intent);
                break :blk .{ .calendar = planned.calendar, .source = planned.source, .span = planned.span, .intent = intent, .request = request, .review_hash = undefined, .previous = current.event, .response_only = true };
            },
            else => return error.CalendarActionUnavailable,
        };
        if (!review.response_only) {
            const current = if (review.intent.kind == .update_event) try self.document(planned.calendar, review.intent.event_id) else null;
            if (current) |document_value| if (!std.mem.eql(u8, document_value.event.etag, review.intent.expected_etag)) return error.CalendarReviewStale;
            review.request = try p.withRsvpResponse(self.a, review.request, planned.source.attendee, response, current);
            review.intent = try review.request.bindIntent(review.intent);
        }
        review.rsvp_response = response;
        review.review_hash = try reviewHash(self.a, review);
        return review;
    }

    /// Only an exact confirmed review and a fresh durable unknown claim can
    /// reach sendFn. Repeated calls reconcile or return the existing receipt.
    /// Validate current provider state and persist the exact action without
    /// claiming or dispatching a mutation. Existing operations are returned
    /// for their caller to reconcile; this never repeats a provider write.
    pub fn preflight(self: Service, review: Review, confirmation: Confirmation) !?planner.Operation {
        return self.preflightMode(review, confirmation, true);
    }
    /// The same fresh checks as apply, without saving or claiming anything.
    /// A dry run reports what would be sent; no provider write follows it.
    pub fn check(self: Service, review: Review, confirmation: Confirmation) !?planner.Operation {
        return self.preflightMode(review, confirmation, false);
    }
    fn preflightMode(self: Service, review: Review, confirmation: Confirmation, persist: bool) !?planner.Operation {
        try self.validateReview(review, confirmation);
        try self.requireWrite(review.calendar);
        const store = self.persistence orelse return error.CalendarPersistenceRequired;
        const state = try store.load(self.a, review.intent.identity);
        if (state.operation) |operation| {
            if (std.mem.eql(u8, operation.intent.operation_id, review.intent.operation_id)) {
                if (!operation.intent.eql(review.intent)) return error.OperationConflict;
                return operation;
            }
            if (operation.state == .unknown) {
                if (self.blocked) |slot| slot.set(operation.intent.operation_id, review.journaledEvent());
                return error.CalendarOperationPending;
            }
        }
        // Every kind of Calendar write (edit, delete, answer, invitation
        // update) waits for an unconfirmed write to the same event, its
        // series or, for a series write, any of its occurrences.
        try self.requireNoPending(review.intent.identity.target, reach(review), review.intent.operation_id);
        if (!review.journaledEvent() and review.source.method != .cancel and review.source.attendee.len == 0) {
            if (!review.calendar.primary or review.intent.kind != .import_event or !std.ascii.eqlIgnoreCase(try p.importedOrganizer(self.a, review.request), self.grants.account)) return error.CalendarReviewStale;
        }
        if (!review.journaledEvent()) {
            if (state.tracked) |tracked| {
                if (review.intent.kind == .import_event or (if (review.response_only) review.intent.version.order(tracked.version) == .lt else review.intent.version.order(tracked.version) != .gt) or !std.mem.eql(u8, review.intent.event_id, tracked.event_id)) return error.CalendarReviewStale;
            } else if (review.intent.kind != .import_event and !review.response_only) return error.CalendarReviewStale;

            if (review.intent.kind == .import_event) {
                const found = try self.lookup(review.calendar, review.intent.identity.uid);
                if (!found.complete) return error.CalendarLookupIncomplete;
                if (found.events.len != 0) return error.CalendarReviewStale;
            } else {
                const doc = try self.document(review.calendar, review.intent.event_id);
                const current = doc.event;
                if (!sameEventIdentity(current, review.source) or current.cancelled or current.locked or !std.mem.eql(u8, current.etag, review.intent.expected_etag) or current.sequence > review.intent.version.sequence) return error.CalendarReviewStale;
                if (review.source.isRecurring()) try checkRecurring(review.calendar, review.source, review.span, review.previous.?, doc);
            }
        } else if (review.event_action) |prepared| {
            // The exact reviewed version must still be current and eligible.
            const current = try self.document(review.calendar, review.intent.event_id);
            if (!std.mem.eql(u8, current.event.etag, review.intent.expected_etag)) return error.CalendarReviewStale;
            _ = action.check(prepared.action, review.calendar, current, self.grants.account) catch return error.CalendarReviewStale;
        } else if (review.intent.kind == .insert_event) {
            // The stable client-generated ID is the exact recovery address.
            // A pre-existing record never authorizes inserting over it.
            if (self.event(review.calendar, review.intent.event_id)) |_| return error.CalendarReviewStale else |err| {
                if (err != error.CalendarNotFound) return err;
            }
        } else {
            const current = try self.document(review.calendar, review.intent.event_id);
            if (!ordinary.canEdit(review.calendar, current) or !std.mem.eql(u8, current.event.etag, review.intent.expected_etag)) return error.CalendarReviewStale;
        }
        if (persist) try store.preserveFn(store.context, review);
        return null;
    }

    pub fn apply(self: Service, review: Review, confirmation: Confirmation) !Applied {
        if (try self.preflight(review, confirmation)) |operation| return self.reconcileOperation(review, operation);
        const store = self.persistence orelse return error.CalendarPersistenceRequired;
        const claim = try store.journal.claim(review.intent);
        // From here a write may exist: every failure is an unknown outcome.
        if (!claim.fresh) return self.reconcileOperation(review, claim.operation) catch error.UnknownOutcome;
        return self.dispatchClaimed(review, claim.operation, false) catch error.UnknownOutcome;
    }

    /// A retry is an explicit fresh confirmation of the identical saved wire
    /// request. The fixed create ID / original If-Match / conference request ID
    /// remain unchanged; a monotonic durable attempt token fences double clicks.
    pub fn retry(self: Service, review: Review, confirmation: Confirmation, next_attempt: u32) !Applied {
        try self.validateReview(review, confirmation);
        try self.requireWrite(review.calendar);
        if (!review.journaledEvent()) return error.CalendarReviewMismatch;
        const store = self.persistence orelse return error.CalendarPersistenceRequired;
        const state = try store.load(self.a, review.intent.identity);
        const operation = state.operation orelse return error.CalendarOperationNotFound;
        if (!operation.intent.eql(review.intent)) return error.OperationConflict;
        if (operation.state != .unknown) return .{ .operation = operation };
        const checked = try self.reconcileOperation(review, operation);
        if (checked.operation.state != .unknown) return checked;
        if (!checked.retry_possible) return error.CalendarRetryUnavailable;
        const claim = try store.journal.retry(review.intent, next_attempt);
        if (!claim.fresh) return self.reconcileOperation(review, claim.operation) catch error.UnknownOutcome;
        return self.dispatchClaimed(review, claim.operation, true) catch error.UnknownOutcome;
    }

    /// Explicit local archiving releases the pending-operation guard. It never
    /// asserts the event was not saved and never issues a provider request.
    pub fn archive(self: Service, review: Review, confirmation: Confirmation) !Applied {
        try self.validateReview(review, confirmation);
        const store = self.persistence orelse return error.CalendarPersistenceRequired;
        const state = try store.load(self.a, review.intent.identity);
        var operation = state.operation orelse return error.CalendarOperationNotFound;
        if (!operation.intent.eql(review.intent)) return error.OperationConflict;
        if (operation.state != .unknown) return .{ .operation = operation };
        operation.state = .archived;
        operation.error_code = "UncertaintyArchived";
        try store.journal.record(operation);
        const outcome: []const u8 = if (review.event_action) |prepared| switch (prepared.action) {
            .delete => "The event may already be deleted in Calendar",
            .respond => "Your answer may already be saved in Calendar",
        } else if (review.journaledEvent()) "The event may still appear in Calendar" else "The invitation's Calendar update may already be in Calendar";
        return .{ .operation = operation, .recovery_reason = outcome };
    }

    fn dispatchClaimed(self: Service, review: Review, claimed: planner.Operation, retrying: bool) !Applied {
        const store = self.persistence orelse return error.CalendarPersistenceRequired;
        var operation = claimed;
        const response = self.send(review.request) catch |err| return .{ .operation = operation, .recovery_reason = @errorName(err) };
        if (response.status < 200 or response.status >= 300) {
            const detail = p.errorDetail(self.a, response.status, response.body) catch p.ErrorDetail{ .status = response.status };
            const failure = p.classifyFailure(review.request.kind, response.status, detail.reason);
            if (retrying and (failure == .duplicate or failure == .version_conflict)) return self.reconcileOperation(review, operation);
            if (failure == .unknown or retrying) return .{ .operation = operation, .failure = failure, .provider_error = detail, .recovery_reason = "ProviderOutcomeUnknown" };
            operation.state = .rejected;
            operation.error_code = @tagName(failure);
            try store.journal.record(operation);
            return .{ .operation = operation, .failure = failure, .provider_error = detail };
        }
        var result_event: ?t.Event = null;
        if (review.intent.kind == .cancel_event) {
            operation.provider_id = review.intent.event_id;
        } else {
            const document_value = p.decodeDocument(self.a, review.calendar.target, response.body) catch return .{ .operation = operation };
            const expected_organizer = if (review.intent.kind == .import_event and review.source.attendee.len == 0) try p.importedOrganizer(self.a, review.request) else review.source.organizer;
            if (!(if (review.event_action) |prepared| action.respondProof(document_value, review.intent, prepared) else if (review.ordinary_event != null) ordinary.receiptProof(document_value.event, review.intent) else provesDocument(document_value, review, expected_organizer))) return .{ .operation = operation };
            result_event = document_value.event;
            operation.provider_id = document_value.event.id;
        }
        operation.state = .applied;
        try store.journal.record(operation);
        return .{ .operation = operation, .event = result_event };
    }

    /// Reconciliation performs reads only. A Calendar 404 does not prove that
    /// cancellation succeeded: it can also mean lost calendar access.
    pub fn reconcile(self: Service, review: Review) !Applied {
        const store = self.persistence orelse return error.CalendarPersistenceRequired;
        const state = try store.load(self.a, review.intent.identity);
        return self.reconcileOperation(review, state.operation orelse return error.CalendarOperationNotFound);
    }

    fn reconcileOperation(self: Service, review: Review, pending: planner.Operation) !Applied {
        try self.validateReview(review, review.confirmation());
        if (!pending.intent.eql(review.intent)) return error.OperationConflict;
        if (pending.state != .unknown) return .{ .operation = pending };
        const store = self.persistence orelse return error.CalendarPersistenceRequired;
        var match: ?t.Event = null;
        if (review.event_action) |prepared| {
            // Reads only. A missing event is not proof of deletion (access can
            // be lost too); an unchanged version may receive the identical
            // conditional request again only after explicit confirmation.
            const document_value = self.document(review.calendar, pending.intent.event_id) catch |err| return .{ .operation = pending, .recovery_reason = if (err == error.CalendarNotFound) "EventNotVisible" else @errorName(err) };
            const current = document_value.event;
            const proven = switch (prepared.action) {
                .delete => action.deleteProof(current, pending.intent),
                .respond => action.respondProof(document_value, pending.intent, prepared),
            };
            if (!proven) {
                const eligible = if (action.check(prepared.action, review.calendar, document_value, self.grants.account)) |_| true else |_| false;
                const possible = !current.cancelled and eligible and std.mem.eql(u8, current.etag, pending.intent.expected_etag) and pending.attempt < 1000000;
                return .{ .operation = pending, .retry_possible = possible, .recovery_reason = if (possible) @as([]const u8, "SavedVersionStillCurrent") else if (current.cancelled) "EventDeletedWithoutReceipt" else "EventChangedWithoutReceipt" };
            }
            var resolved = pending;
            resolved.state = .applied;
            resolved.provider_id = current.id;
            try store.journal.record(resolved);
            return .{ .operation = resolved, .event = current, .reconciled = true };
        }
        if (review.ordinary_event != null) {
            const document_value = self.document(review.calendar, pending.intent.event_id) catch |err| return .{ .operation = pending, .retry_possible = pending.intent.kind == .insert_event and err == error.CalendarNotFound and pending.attempt < 1000000, .recovery_reason = @errorName(err) };
            const current = document_value.event;
            if (!ordinary.receiptProof(current, pending.intent)) {
                const possible = pending.intent.kind == .update_event and std.mem.eql(u8, current.etag, pending.intent.expected_etag) and ordinary.canEdit(review.calendar, document_value) and pending.attempt < 1000000;
                return .{ .operation = pending, .retry_possible = possible, .recovery_reason = if (possible) @as([]const u8, "SavedVersionStillCurrent") else if (current.cancelled) "EventDeletedWithoutReceipt" else "EventChangedWithoutReceipt" };
            }
            var resolved = pending;
            resolved.state = .applied;
            resolved.provider_id = current.id;
            try store.journal.record(resolved);
            return .{ .operation = resolved, .event = current, .reconciled = true };
        }
        if (pending.intent.kind == .cancel_event) {
            const current = self.event(review.calendar, pending.intent.event_id) catch return .{ .operation = pending };
            if (!current.cancelled or (current.uid.len != 0 and !std.mem.eql(u8, current.uid, pending.intent.identity.uid))) return .{ .operation = pending };
            match = current;
        } else if (review.source.isRecurring()) {
            // A UID listing may omit the occurrence or include other dates.
            const full = self.document(review.calendar, pending.intent.event_id) catch return .{ .operation = pending };
            if (!provesDocument(full, review, review.source.organizer)) return .{ .operation = pending };
            match = full.event;
        } else {
            const expected_organizer = if (review.intent.kind == .import_event and review.source.attendee.len == 0) try p.importedOrganizer(self.a, review.request) else review.source.organizer;
            const found = self.lookup(review.calendar, pending.intent.identity.uid) catch return .{ .operation = pending };
            if (!found.complete) return .{ .operation = pending };
            for (found.events) |current| {
                if (!provesWrite(current, review, expected_organizer)) continue;
                if (review.rsvp_response != null) {
                    const full = self.document(review.calendar, current.id) catch return .{ .operation = pending };
                    if (!provesDocument(full, review, expected_organizer)) continue;
                }
                if (match != null) return .{ .operation = pending };
                match = current;
            }
        }
        const current = match orelse return .{ .operation = pending };
        var resolved = pending;
        resolved.state = .applied;
        resolved.provider_id = current.id;
        try store.journal.record(resolved);
        return .{ .operation = resolved, .event = current, .reconciled = true };
    }

    pub fn freeBusy(self: Service, calendar: t.Calendar, window: t.Window) !FreeBusy {
        try self.requireAccount(calendar.target);
        if (!self.grants.free_busy or calendar.access == .none) return error.CalendarFreeBusyPermissionRequired;
        try window.validate();
        const body = try std.json.Stringify.valueAlloc(self.a, .{ .timeMin = try t.time.format(self.a, .{ .kind = .instant, .value = window.start_ms }), .timeMax = try t.time.format(self.a, .{ .kind = .instant, .value = window.end_ms }), .timeZone = window.time_zone, .calendarExpansionMax = 1, .items = [_]struct { id: []const u8 }{.{ .id = calendar.target.calendar_id }} }, .{});
        const response = try self.read(.{ .target = calendar.target, .kind = .free_busy, .method = .POST, .url = p.base_url ++ "/freeBusy", .body = body });
        return decodeFreeBusy(self.a, calendar.target, window, response.body);
    }

    fn requireAccount(self: Service, target: t.Target) !void {
        try target.validate();
        if (!self.grants.sameAccount(target)) return error.CalendarAccountMismatch;
    }
    fn requireRead(self: Service, calendar: t.Calendar) !void {
        try self.requireAccount(calendar.target);
        if (!self.grants.canRead(calendar)) return error.CalendarReadPermissionRequired;
    }
    fn requireWrite(self: Service, calendar: t.Calendar) !void {
        try self.requireAccount(calendar.target);
        if (!calendar.writable()) return error.CalendarReadOnly;
        if (!self.grants.canWrite(calendar)) return error.CalendarWritePermissionRequired;
    }
    fn send(self: Service, request: p.Request) !Response {
        try self.requireAccount(request.target);
        const response = try self.transport.sendFn(self.transport.context, self.a, request);
        if (!std.ascii.eqlIgnoreCase(response.account, self.grants.account)) return error.CalendarAccountMismatch;
        if (response.body.len > t.Limits.response_bytes) return error.CalendarResponseTooLarge;
        return response;
    }
    fn read(self: Service, request: p.Request) !Response {
        if (request.kind.mutating()) return error.InvalidCalendarMutation;
        const response = try self.send(request);
        if (response.status >= 200 and response.status < 300) return response;
        return failureError(p.classifyFailure(request.kind, response.status, reason(self.a, response.body)));
    }
    fn validateReview(self: Service, review: Review, confirmation: Confirmation) !void {
        if (review.response_only and (review.rsvp_response == null or review.intent.kind != .update_event)) return error.CalendarReviewMismatch;
        if (review.source.isRecurring() or review.intent.identity.recurrence_key.len != 0) {
            const prior = review.previous orelse return error.CalendarReviewMismatch;
            if (!review.response_only or !sameRecurringTarget(review.source, review.span, prior, prior)) return error.CalendarReviewMismatch;
            const key = if (prior.original_start) |original| try t.time.format(self.a, original) else "";
            if (!std.mem.eql(u8, key, review.intent.identity.recurrence_key)) return error.CalendarReviewMismatch;
        }
        try review.intent.validate();
        try self.requireAccount(review.intent.identity.target);
        if (!review.calendar.target.eql(review.intent.identity.target) or !confirmation.target.eql(review.intent.identity.target) or !std.mem.eql(u8, confirmation.operation_id, review.intent.operation_id) or !std.mem.eql(u8, &confirmation.review_hash, &review.review_hash)) return error.CalendarReviewMismatch;
        var actual_source: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(review.source.source, &actual_source, .{});
        if (!std.mem.eql(u8, &actual_source, &review.intent.source_hash) or !std.mem.eql(u8, &review.source.source_hash, &actual_source) or review.source.version.order(review.intent.version) != .eq or !std.mem.eql(u8, review.source.uid, review.intent.identity.uid) or !std.ascii.eqlIgnoreCase(review.source.account, review.intent.identity.target.account)) return error.CalendarReviewMismatch;
        if (review.event_action) |prepared| {
            const serialized = try std.json.Stringify.valueAlloc(self.a, prepared, .{});
            const kind_matches = switch (prepared.action) {
                .delete => review.intent.kind == .cancel_event,
                .respond => review.intent.kind == .update_event and prepared.response != null,
            };
            if (!std.mem.eql(u8, serialized, review.source.source) or !kind_matches or review.ordinary_event != null or review.response_only or review.rsvp_response != null or !std.mem.eql(u8, prepared.target_event_id, review.intent.event_id)) return error.CalendarReviewMismatch;
        } else if (review.ordinary_event) |prepared| {
            const serialized = try std.json.Stringify.valueAlloc(self.a, prepared, .{});
            if (!std.mem.eql(u8, serialized, review.source.source) or (review.intent.kind != .insert_event and review.intent.kind != .update_event)) return error.CalendarReviewMismatch;
        } else if (review.intent.kind == .insert_event) return error.CalendarReviewMismatch;
        if (!(try review.request.bindIntent(review.intent)).eql(review.intent)) return error.CalendarReviewMismatch;
        const actual_review = try reviewHash(self.a, review);
        if (!std.mem.eql(u8, &actual_review, &review.review_hash)) {
            // v0.2.9 persisted the then-current Event shape in invitation
            // hashes. Added presentation fields must not strand a durable
            // unknown operation after an upgrade. Only the exact old shape,
            // with no newly populated metadata, can use its frozen projection.
            if (!legacyInvitationReview(review)) return error.CalendarReviewMismatch;
            const legacy_hash = try legacyReviewHash(self.a, review);
            if (!std.mem.eql(u8, &legacy_hash, &review.review_hash)) return error.CalendarReviewMismatch;
        }
    }
};

fn reviewHash(a: std.mem.Allocator, review: Review) ![32]u8 {
    const bytes = if (review.event_action != null) try std.json.Stringify.valueAlloc(a, .{ .intent = review.intent, .event_action = review.event_action, .previous = review.previous }, .{}) else if (review.ordinary_event != null) try std.json.Stringify.valueAlloc(a, .{ .intent = review.intent, .ordinary_event = review.ordinary_event, .previous = review.previous }, .{}) else if (review.rsvp_response != null) try std.json.Stringify.valueAlloc(a, .{ .intent = review.intent, .organizer = review.source.organizer, .attendee = review.source.attendee, .summary = review.source.summary, .span = review.span, .previous = review.previous, .rsvp_response = review.rsvp_response, .response_only = review.response_only }, .{}) else try std.json.Stringify.valueAlloc(a, .{ .intent = review.intent, .organizer = review.source.organizer, .attendee = review.source.attendee, .summary = review.source.summary, .span = review.span, .previous = review.previous }, .{});
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return hash;
}
fn legacyInvitationReview(review: Review) bool {
    if (review.journaledEvent()) return false;
    const previous = review.previous orelse return false;
    return previous.event_type.len == 0 and previous.attendees.len == 0 and !previous.attendees_omitted and previous.attendee_count == 0 and previous.conference_status.len == 0 and !previous.conference_present;
}
fn legacyReviewHash(a: std.mem.Allocator, review: Review) ![32]u8 {
    const previous = review.previous orelse return error.CalendarReviewMismatch;
    // Keep this explicit order frozen to the released v0.2.9 Event contract.
    const fields = [_][]const u8{ "target", "id", "uid", "etag", "organizer", "summary", "description", "location", "join_url", "html_url", "start", "end", "original_start", "recurring_event_id", "sequence", "cancelled", "transparent", "locked", "private_copy", "response", "operation_marker", "source_marker" };
    const current = try std.json.parseFromSliceLeaky(j.Value, a, try std.json.Stringify.valueAlloc(a, previous, .{}), .{});
    var old = j.object(a);
    for (fields) |field| try old.object.put(a, field, j.get(current, field) orelse return error.CalendarReviewMismatch);
    const bytes = if (review.rsvp_response != null) try std.json.Stringify.valueAlloc(a, .{ .intent = review.intent, .organizer = review.source.organizer, .attendee = review.source.attendee, .summary = review.source.summary, .span = review.span, .previous = old, .rsvp_response = review.rsvp_response, .response_only = review.response_only }, .{}) else try std.json.Stringify.valueAlloc(a, .{ .intent = review.intent, .organizer = review.source.organizer, .attendee = review.source.attendee, .summary = review.source.summary, .span = review.span, .previous = old }, .{});
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return hash;
}

fn sameEventIdentity(event: t.Event, source: t.Invitation) bool {
    return std.mem.eql(u8, event.uid, source.uid) and std.ascii.eqlIgnoreCase(event.organizer, source.organizer);
}
fn sameRecurringTarget(source: t.Invitation, resolved: ?invitation.Span, prior: t.Event, event: t.Event) bool {
    const span = resolved orelse return false;
    if (source.version.sequence != event.sequence or !std.mem.eql(u8, prior.id, event.id) or !std.mem.eql(u8, prior.recurring_event_id, event.recurring_event_id)) return false;
    if (source.singleOccurrence()) {
        const slot: planner.Occurrence = .{ .original = prior.original_start orelse return false, .start = span.start, .end = span.end };
        return slot.matches(event);
    }
    return source.seriesRequest() and event.recurring_event_id.len == 0 and prior.original_start == null and event.original_start == null and
        span.start.eql(event.start orelse return false) and span.end.eql(event.end orelse return false);
}
fn checkRecurring(calendar: t.Calendar, source: t.Invitation, span: ?invitation.Span, prior: t.Event, document: p.EventDocument) !void {
    if (!sameRecurringTarget(source, span, prior, document.event)) return error.CalendarReviewStale;
    if (source.singleOccurrence()) {
        if (j.get(document.value, "recurrence") != null) return error.CalendarReviewStale;
    } else if (!p.sameSeries(source, document)) return error.CalendarReviewStale;
    const facts = try action.check(.respond, calendar, document, calendar.target.account);
    if (!std.ascii.eqlIgnoreCase(facts.attendee, source.attendee) or action.responseOf(document, source.attendee) == null) return error.CalendarAttendeeMismatch;
}
fn provesDocument(document: p.EventDocument, review: Review, expected_organizer: []const u8) bool {
    if (!provesWrite(document.event, review, expected_organizer)) return false;
    if (review.source.isRecurring()) checkRecurring(review.calendar, review.source, review.span, review.previous orelse return false, document) catch return false;
    if (review.rsvp_response) |response| return p.responseMatches(document, review.source.attendee, response);
    return true;
}
fn provesWrite(event: t.Event, review: Review, expected_organizer: []const u8) bool {
    const organizer_matches = std.ascii.eqlIgnoreCase(event.organizer, expected_organizer);
    const hash = std.fmt.bytesToHex(review.intent.source_hash, .lower);
    return event.target.eql(review.intent.identity.target) and std.mem.eql(u8, event.uid, review.intent.identity.uid) and organizer_matches and !event.cancelled and
        (review.intent.kind == .import_event or std.mem.eql(u8, event.id, review.intent.event_id)) and
        event.sequence == review.intent.version.sequence and std.mem.eql(u8, event.operation_marker, review.intent.operation_id) and std.mem.eql(u8, event.source_marker, &hash);
}
fn sameWindow(left: t.Window, right: t.Window) bool {
    return left.start_ms == right.start_ms and left.end_ms == right.end_ms and std.mem.eql(u8, left.time_zone, right.time_zone);
}

/// Civil-day boundaries are resolved independently, preserving 23/25-hour DST
/// days. A week is seven local days starting at the supplied date.
pub fn windowForDays(a: std.mem.Allocator, date: []const u8, days: enum { day, week }, binding: t.time.Binding) !t.Window {
    try t.time.validateZoneName(binding.id);
    const first = try timezone.parseDate(date);
    const last_day = try timezone.dateDay(date) + @as(i64, if (days == .day) 1 else 7);
    const last = try timezone.parseDate(try t.time.format(a, .{ .kind = .date, .value = last_day }));
    const result: t.Window = .{ .start_ms = try firstInstantOfDay(binding.zone, first), .end_ms = try firstInstantOfDay(binding.zone, last), .time_zone = binding.id };
    try result.validate();
    return result;
}

/// Day-window boundaries represent the first actual instant of a civil date.
/// Midnight transitions can skip 00:00 or repeat it; neither is a compose-time
/// ambiguity. All event/editor wall times keep their strict gap/fold policy.
pub fn firstInstantOfDay(zone: *const timezone.Zone, date: timezone.CivilTime) !i64 {
    var midnight = date;
    midnight.hour = 0;
    midnight.minute = 0;
    midnight.second = 0;
    const at_midnight = try zone.localCandidates(midnight);
    if (at_midnight.count != 0) return at_midnight.values[0].milliseconds;
    // Search this bounded civil day for the end of its midnight gap. A minute
    // probe locates the transition; second-level refinement also handles old
    // IANA transitions whose offsets included seconds.
    var minute: u32 = 1;
    while (minute < 1440) : (minute += 1) {
        var candidate = midnight;
        candidate.hour = @intCast(minute / 60);
        candidate.minute = @intCast(minute % 60);
        const found = try zone.localCandidates(candidate);
        if (found.count == 0) continue;
        var second = (minute - 1) * 60 + 1;
        while (second <= minute * 60) : (second += 1) {
            candidate.hour = @intCast(second / 3600);
            candidate.minute = @intCast((second % 3600) / 60);
            candidate.second = @intCast(second % 60);
            const exact = try zone.localCandidates(candidate);
            if (exact.count != 0) return exact.values[0].milliseconds;
        }
        unreachable;
    }
    return error.CalendarCivilDateSkipped;
}

test "calendar ordinary: midnight DST agenda windows use the first valid civil instant and earliest repeated midnight" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // Chile-style clock jump from 00:00 to 01:00 on September's first Sunday.
    const santiago = try timezone.Zone.fromPosix("CLT4CLST,M9.1.0/0,M4.1.0/0");
    const first = try windowForDays(arena.allocator(), "2026-09-06", .day, .{ .id = "America/Santiago", .zone = &santiago });
    try std.testing.expectEqual(try t.time.rfc3339("2026-09-06T04:00:00Z"), first.start_ms);
    try std.testing.expectEqual(@as(i64, 23 * 3600000), first.end_ms - first.start_ms);
    // Cuba-style autumn shift at 01:00 repeats midnight; choose its first side.
    const havana = try timezone.Zone.fromPosix("CST5CDT,M3.2.0/0,M11.1.0/1");
    const repeated = try windowForDays(arena.allocator(), "2026-11-01", .day, .{ .id = "America/Havana", .zone = &havana });
    try std.testing.expectEqual(try t.time.rfc3339("2026-11-01T04:00:00Z"), repeated.start_ms);
    try std.testing.expectEqual(@as(i64, 25 * 3600000), repeated.end_ms - repeated.start_ms);
}

const Pages = struct {
    tokens: [t.Limits.pages][]const u8 = undefined,
    count: usize = 0,
    token: []const u8 = "",
    complete: bool = false,
    fn next(self: *Pages) !?[]const u8 {
        if (self.complete or self.count == self.tokens.len) return null;
        for (self.tokens[0..self.count]) |previous| if (std.mem.eql(u8, self.token, previous)) return error.CalendarPageMismatch;
        self.tokens[self.count] = self.token;
        self.count += 1;
        return self.token;
    }
    fn advance(self: *Pages, token: []const u8) !void {
        try t.text(token, 4096, true);
        self.token = token;
        self.complete = token.len == 0;
    }
};

pub fn failureError(failure: p.Failure) anyerror {
    return switch (failure) {
        .unauthorized => error.CalendarUnauthorized,
        .forbidden => error.CalendarForbidden,
        .not_found => error.CalendarNotFound,
        .duplicate => error.CalendarDuplicate,
        .version_conflict => error.CalendarVersionConflict,
        .full_refresh_required => error.CalendarFullRefreshRequired,
        .rate_limited => error.CalendarRateLimited,
        .rejected => error.CalendarRequestRejected,
        .transient => error.CalendarUnavailable,
        .unknown => error.UnknownOutcome,
    };
}
fn reason(a: std.mem.Allocator, body: []const u8) []const u8 {
    @import("../bounded.zig").preflight(body) catch return "";
    const value = std.json.parseFromSliceLeaky(j.Value, a, body, .{ .duplicate_field_behavior = .@"error" }) catch return "";
    const error_value = j.get(value, "error") orelse return "";
    const errors = j.get(error_value, "errors") orelse return "";
    if (errors != .array or errors.array.items.len == 0) return "";
    return j.text(errors.array.items[0], "reason");
}

pub fn decodeFreeBusy(a: std.mem.Allocator, target: t.Target, window: t.Window, bytes: []const u8) !FreeBusy {
    try target.validate();
    try window.validate();
    if (bytes.len == 0 or bytes.len > t.Limits.response_bytes) return error.CalendarResponseTooLarge;
    try @import("../bounded.zig").preflight(bytes);
    const value = try std.json.parseFromSliceLeaky(j.Value, a, bytes, .{ .allocate = .alloc_always, .duplicate_field_behavior = .@"error" });
    if (try t.time.rfc3339(try j.required(value, "timeMin")) != window.start_ms or try t.time.rfc3339(try j.required(value, "timeMax")) != window.end_ms) return error.CalendarWindowMismatch;
    const calendars = j.get(value, "calendars") orelse return error.InvalidCalendarResponse;
    const calendar = j.get(calendars, target.calendar_id) orelse return .{ .target = target, .window = window, .ranges = &.{}, .complete = false, .reason = "missingCalendar" };
    if (j.get(calendar, "errors")) |errors| {
        if (errors != .array) return error.InvalidCalendarResponse;
        if (errors.array.items.len != 0) return .{ .target = target, .window = window, .ranges = &.{}, .complete = false, .reason = try a.dupe(u8, j.text(errors.array.items[0], "reason")) };
    }
    const busy = j.get(calendar, "busy") orelse return error.InvalidCalendarResponse;
    if (busy != .array or busy.array.items.len > t.Limits.snapshot_events) return error.TooManyCalendarEvents;
    const ranges = try a.alloc(BusyRange, busy.array.items.len);
    for (busy.array.items, ranges) |item, *range| {
        range.* = .{ .start_ms = try t.time.rfc3339(try j.required(item, "start")), .end_ms = try t.time.rfc3339(try j.required(item, "end")) };
        if (range.start_ms < window.start_ms or range.end_ms > window.end_ms or range.end_ms <= range.start_ms) return error.InvalidCalendarResponse;
    }
    return .{ .target = target, .window = window, .ranges = ranges, .complete = true };
}
