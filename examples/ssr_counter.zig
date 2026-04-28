const std = @import("std");
const counter = @import("counter");
const ssr = @import("ssr");

fn noop() void {}

pub fn main(init: std.process.Init) !void {
    var renderer = ssr.StringRenderer.init(init.gpa);
    defer renderer.deinit();

    try counter.render(&renderer, .{
        .count = "12",
        .isHot = true,
        .increment = noop,
        .decrement = noop,
    });

    std.debug.print("{s}\n", .{renderer.html()});
}
