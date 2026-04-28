const std = @import("std");
const zhtml = @import("zhtml.zig");

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, allocator);
    defer args.deinit();

    _ = args.skip();
    const input_path = args.next();
    const output_path = args.next();

    if (input_path == null or output_path == null or args.next() != null) {
        std.debug.print("usage: zhtmlc <input.zhtml> <output.zig>\n", .{});
        return error.InvalidArguments;
    }

    const cwd = std.Io.Dir.cwd();
    const source = try cwd.readFileAlloc(init.io, input_path.?, allocator, .limited(1024 * 1024));
    defer allocator.free(source);

    var root = try zhtml.parse(allocator, source);
    defer root.deinit();

    var output = std.array_list.Managed(u8).init(allocator);
    defer output.deinit();
    var writer = zhtml.BufferWriter{ .allocator = allocator, .buffer = &output };
    try zhtml.compile(allocator, root, &writer);

    try cwd.writeFile(init.io, .{ .sub_path = output_path.?, .data = output.items });
}
