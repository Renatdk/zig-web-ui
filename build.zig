const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "zhtmlc",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const run_step = b.step("run", "Run zhtmlc");
    run_step.dependOn(&run_cmd.step);

    const counter_gen_cmd = b.addRunArtifact(exe);
    counter_gen_cmd.addFileArg(b.path("examples/counter.zhtml"));
    const counter_gen = counter_gen_cmd.addOutputFileArg("counter.gen.zig");

    const ssr_module = b.createModule(.{
        .root_source_file = b.path("src/ssr.zig"),
        .target = target,
        .optimize = optimize,
    });

    const counter_module = b.createModule(.{
        .root_source_file = counter_gen,
        .target = target,
        .optimize = optimize,
    });

    const ssr_example_module = b.createModule(.{
        .root_source_file = b.path("examples/ssr_counter.zig"),
        .target = target,
        .optimize = optimize,
    });
    ssr_example_module.addImport("counter", counter_module);
    ssr_example_module.addImport("ssr", ssr_module);

    const ssr_example = b.addExecutable(.{
        .name = "ssr-counter",
        .root_module = ssr_example_module,
    });

    const run_ssr_example = b.addRunArtifact(ssr_example);
    const ssr_example_step = b.step("example:ssr", "Render examples/counter.zhtml with the string renderer");
    ssr_example_step.dependOn(&run_ssr_example.step);

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
}
