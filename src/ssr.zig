const std = @import("std");
const zhtml = @import("zhtml.zig");

pub const StringRenderer = struct {
    allocator: std.mem.Allocator,
    buffer: std.array_list.Managed(u8),
    pending_classes: std.array_list.Managed(u8),
    open_start_tag: bool = false,

    pub fn init(allocator: std.mem.Allocator) StringRenderer {
        return .{
            .allocator = allocator,
            .buffer = std.array_list.Managed(u8).init(allocator),
            .pending_classes = std.array_list.Managed(u8).init(allocator),
        };
    }

    pub fn deinit(self: *StringRenderer) void {
        self.pending_classes.deinit();
        self.buffer.deinit();
    }

    pub fn html(self: StringRenderer) []const u8 {
        return self.buffer.items;
    }

    pub fn open(self: *StringRenderer, tag: []const u8) !void {
        try self.finishStartTag();
        try self.buffer.append('<');
        try self.buffer.appendSlice(tag);
        self.open_start_tag = true;
    }

    pub fn close(self: *StringRenderer, tag: []const u8) !void {
        try self.finishStartTag();
        try self.buffer.appendSlice("</");
        try self.buffer.appendSlice(tag);
        try self.buffer.append('>');
    }

    pub fn attr(self: *StringRenderer, name: []const u8, value: []const u8) !void {
        std.debug.assert(self.open_start_tag);
        if (std.mem.eql(u8, name, "class")) {
            try self.appendClass(value);
            return;
        }
        try self.buffer.append(' ');
        try self.buffer.appendSlice(name);
        try self.buffer.appendSlice("=\"");
        try writeEscapedAttr(&self.buffer, value);
        try self.buffer.append('"');
    }

    pub fn dynAttr(self: *StringRenderer, name: []const u8, value: []const u8) !void {
        try self.attr(name, value);
    }

    pub fn classToggle(self: *StringRenderer, name: []const u8, enabled: bool) !void {
        if (!enabled) return;
        try self.appendClass(name);
    }

    pub fn event(_: *StringRenderer, _: []const u8, _: anytype) !void {
        // Server rendering does not serialize event handlers.
    }

    pub fn text(self: *StringRenderer, value: []const u8) !void {
        try self.finishStartTag();
        try writeEscapedText(&self.buffer, value);
    }

    pub fn textSignal(self: *StringRenderer, value: anytype) !void {
        try self.finishStartTag();
        const Value = @TypeOf(value);
        switch (@typeInfo(Value)) {
            .pointer => |pointer| {
                if (pointer.child == u8) {
                    try writeEscapedText(&self.buffer, value);
                    return;
                }
                switch (@typeInfo(pointer.child)) {
                    .array => |array| {
                        if (array.child == u8) {
                            try writeEscapedText(&self.buffer, value[0..]);
                            return;
                        }
                    },
                    else => {},
                }
            },
            else => {},
        }

        const rendered = try std.fmt.allocPrint(self.allocator, "{any}", .{value});
        defer self.allocator.free(rendered);
        try writeEscapedText(&self.buffer, rendered);
    }

    fn finishStartTag(self: *StringRenderer) !void {
        if (!self.open_start_tag) return;
        if (self.pending_classes.items.len != 0) {
            try self.buffer.appendSlice(" class=\"");
            try writeEscapedAttr(&self.buffer, self.pending_classes.items);
            try self.buffer.append('"');
            self.pending_classes.clearRetainingCapacity();
        }
        try self.buffer.append('>');
        self.open_start_tag = false;
    }

    fn appendClass(self: *StringRenderer, value: []const u8) !void {
        std.debug.assert(self.open_start_tag);
        const trimmed = std.mem.trim(u8, value, " \n\r\t");
        if (trimmed.len == 0) return;
        if (self.pending_classes.items.len != 0) {
            try self.pending_classes.append(' ');
        }
        try self.pending_classes.appendSlice(trimmed);
    }
};

fn writeEscapedText(buffer: *std.array_list.Managed(u8), value: []const u8) !void {
    for (value) |byte| {
        switch (byte) {
            '&' => try buffer.appendSlice("&amp;"),
            '<' => try buffer.appendSlice("&lt;"),
            '>' => try buffer.appendSlice("&gt;"),
            else => try buffer.append(byte),
        }
    }
}

fn writeEscapedAttr(buffer: *std.array_list.Managed(u8), value: []const u8) !void {
    for (value) |byte| {
        switch (byte) {
            '&' => try buffer.appendSlice("&amp;"),
            '<' => try buffer.appendSlice("&lt;"),
            '>' => try buffer.appendSlice("&gt;"),
            '"' => try buffer.appendSlice("&quot;"),
            else => try buffer.append(byte),
        }
    }
}

test "string renderer produces escaped html" {
    const noop = struct {
        fn call() void {}
    }.call;

    var renderer = StringRenderer.init(std.testing.allocator);
    defer renderer.deinit();

    try renderer.open("div");
    try renderer.attr("data-name", "A&B");
    try renderer.event("click", noop);
    try renderer.open("span");
    try renderer.classToggle("hot", true);
    try renderer.textSignal("<10>");
    try renderer.close("span");
    try renderer.close("div");

    try std.testing.expectEqualStrings(
        "<div data-name=\"A&amp;B\"><span class=\"hot\">&lt;10&gt;</span></div>",
        renderer.html(),
    );
}

test "string renderer can execute generated-style render functions" {
    const Generated = struct {
        fn render(r: anytype, props: anytype) !void {
            try r.open("button");
            try r.attr("class", "primary");
            try r.event("click", props.increment);
            try r.textSignal(props.count);
            try r.close("button");
        }
    };

    const Props = struct {
        count: []const u8 = "7",
        increment: *const fn () void = struct {
            fn call() void {}
        }.call,
    };

    var renderer = StringRenderer.init(std.testing.allocator);
    defer renderer.deinit();

    try Generated.render(&renderer, Props{});
    try std.testing.expectEqualStrings("<button class=\"primary\">7</button>", renderer.html());
}

test "string renderer merges static and toggled classes" {
    var renderer = StringRenderer.init(std.testing.allocator);
    defer renderer.deinit();

    try renderer.open("span");
    try renderer.attr("class", "pt-4 text-normal font-bold bg-green");
    try renderer.classToggle("hot", true);
    try renderer.classToggle("hidden", false);
    try renderer.text("12");
    try renderer.close("span");

    try std.testing.expectEqualStrings(
        "<span class=\"pt-4 text-normal font-bold bg-green hot\">12</span>",
        renderer.html(),
    );
}

test {
    _ = zhtml;
}
