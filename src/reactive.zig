const std = @import("std");

threadlocal var current_observer: ?*Observer = null;
threadlocal var batch_depth: usize = 0;
threadlocal var pending_effects: ?*std.array_list.Managed(*Observer) = null;

pub const Observer = struct {
    run_fn: *const fn (*Observer) void,
    cleanup_fn: ?*const fn (*Observer) void = null,
    queued: bool = false,
    disposed: bool = false,

    pub fn run(self: *Observer) void {
        if (self.disposed) return;
        if (self.cleanup_fn) |cleanup| cleanup(self);
        const previous = current_observer;
        current_observer = self;
        defer current_observer = previous;
        self.run_fn(self);
    }

    pub fn dispose(self: *Observer) void {
        if (self.disposed) return;
        self.disposed = true;
        if (self.cleanup_fn) |cleanup| cleanup(self);
    }
};

pub const Owner = struct {
    allocator: std.mem.Allocator,
    cleanups: std.array_list.Managed(*Observer),

    pub fn init(allocator: std.mem.Allocator) Owner {
        return .{
            .allocator = allocator,
            .cleanups = std.array_list.Managed(*Observer).init(allocator),
        };
    }

    pub fn add(self: *Owner, observer: *Observer) !void {
        try self.cleanups.append(observer);
    }

    pub fn deinit(self: *Owner) void {
        for (self.cleanups.items) |observer| {
            observer.dispose();
            self.allocator.destroy(observer);
        }
        self.cleanups.deinit();
    }
};

pub fn Signal(comptime T: type) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        value: T,
        observers: std.array_list.Managed(*Observer),

        pub fn init(allocator: std.mem.Allocator, value: T) Self {
            return .{
                .allocator = allocator,
                .value = value,
                .observers = std.array_list.Managed(*Observer).init(allocator),
            };
        }

        pub fn deinit(self: *Self) void {
            self.observers.deinit();
        }

        pub fn get(self: *Self) T {
            if (current_observer) |observer| self.track(observer);
            return self.value;
        }

        pub fn peek(self: *const Self) T {
            return self.value;
        }

        pub fn set(self: *Self, value: T) void {
            self.value = value;
            self.notify();
        }

        pub fn update(self: *Self, updater: anytype) void {
            self.value = updater(self.value);
            self.notify();
        }

        fn track(self: *Self, observer: *Observer) void {
            for (self.observers.items) |existing| {
                if (existing == observer) return;
            }
            self.observers.append(observer) catch @panic("failed to track signal observer");
        }

        fn notify(self: *Self) void {
            for (self.observers.items) |observer| queue(observer);
            flushIfReady();
        }
    };
}

pub fn Memo(comptime T: type) type {
    return struct {
        const Self = @This();

        signal: Signal(T),
        observer: Observer,
        compute_fn: *const fn () T,

        pub fn init(allocator: std.mem.Allocator, compute_fn: *const fn () T) Self {
            var self = Self{
                .signal = Signal(T).init(allocator, undefined),
                .observer = .{ .run_fn = rerun },
                .compute_fn = compute_fn,
            };
            self.observer.run();
            return self;
        }

        pub fn deinit(self: *Self) void {
            self.observer.dispose();
            self.signal.deinit();
        }

        pub fn get(self: *Self) T {
            return self.signal.get();
        }

        fn rerun(observer: *Observer) void {
            const self: *Self = @fieldParentPtr("observer", observer);
            self.signal.set(self.compute_fn());
        }
    };
}

pub fn effect(owner: ?*Owner, comptime run_fn: *const fn () void) !*Observer {
    const allocator = if (owner) |o| o.allocator else std.heap.page_allocator;
    const Wrap = struct {
        fn run(_: *Observer) void {
            run_fn();
        }
    };
    const observer = try allocator.create(Observer);
    observer.* = .{ .run_fn = Wrap.run };
    if (owner) |o| try o.add(observer);
    observer.run();
    return observer;
}

pub fn batch(comptime body: *const fn () void) void {
    batch_depth += 1;
    defer {
        batch_depth -= 1;
        flushIfReady();
    }
    body();
}

fn queue(observer: *Observer) void {
    if (observer.disposed or observer.queued) return;
    observer.queued = true;

    if (pending_effects == null) {
        pending_effects = std.heap.page_allocator.create(std.array_list.Managed(*Observer)) catch @panic("failed to allocate effect queue");
        pending_effects.?.* = std.array_list.Managed(*Observer).init(std.heap.page_allocator);
    }

    pending_effects.?.append(observer) catch @panic("failed to enqueue effect");
}

fn flushIfReady() void {
    if (batch_depth != 0) return;
    const queue_list = pending_effects orelse return;

    while (queue_list.items.len != 0) {
        const observer = queue_list.orderedRemove(0);
        observer.queued = false;
        observer.run();
    }
}

test "signal reruns dependent effects" {
    const allocator = std.testing.allocator;
    var count = Signal(u32).init(allocator, 0);
    defer count.deinit();

    const State = struct {
        var seen: u32 = 0;
        var count_ref: *Signal(u32) = undefined;

        fn run() void {
            seen = count_ref.get();
        }
    };
    State.count_ref = &count;

    var owner = Owner.init(allocator);
    defer owner.deinit();
    _ = try effect(&owner, State.run);

    try std.testing.expectEqual(@as(u32, 0), State.seen);
    count.set(5);
    try std.testing.expectEqual(@as(u32, 5), State.seen);
}

test "batch coalesces effect runs" {
    const allocator = std.testing.allocator;
    var count = Signal(u32).init(allocator, 0);
    defer count.deinit();

    const State = struct {
        var runs: u32 = 0;
        var count_ref: *Signal(u32) = undefined;

        fn run() void {
            _ = count_ref.get();
            runs += 1;
        }

        fn bumpTwice() void {
            count_ref.set(1);
            count_ref.set(2);
        }
    };
    State.count_ref = &count;

    var owner = Owner.init(allocator);
    defer owner.deinit();
    _ = try effect(&owner, State.run);

    batch(State.bumpTwice);
    try std.testing.expectEqual(@as(u32, 2), State.runs);
}
