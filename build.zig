const std = @import("std");

pub fn build(b: *std.Build) void {
    // Settings ----------------------------------------------------------------------
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Module ------------------------------------------------------------------------
    const mod = b.addModule("font-zy", .{
        .root_source_file = b.path("src/font.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Bench -------------------------------------------------------------------------
    const bench = b.addExecutable(.{
        .name = "font-zy-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/bench.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "font-zy", .module = mod },
            },
        }),
        .use_llvm = if (optimize == .debug) false else true,
    });
    b.installArtifact(bench);

    const bench_cmd = b.addRunArtifact(bench);
    bench_cmd.step.dependOn(b.getInstallStep());
    bench_cmd.addPassthruArgs();

    const bench_step = b.step("bench", "Run the benchmark");
    bench_step.dependOn(&bench_cmd.step);

    // Example ---------------------------------------------------------
    const example = b.addExecutable(.{
        .name = "font-zy-example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("example/example.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "font-zy", .module = mod },
            },
        }),
        .use_llvm = if (optimize == .debug) false else true,
    });
    b.installArtifact(example);

    const example_cmd = b.addRunArtifact(example);
    example_cmd.step.dependOn(b.getInstallStep());

    const example_step = b.step("example", "Run the example");
    example_step.dependOn(&example_cmd.step);

    // Tests ------------------------------------------------------------
    const tests = b.addExecutable(.{
        .name = "font-zy-test",
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "font-zy", .module = mod },
            },
        }),
        .use_llvm = if (optimize == .debug) false else true,
    });
    b.installArtifact(tests);

    const test_cmd = b.addRunArtifact(tests);
    test_cmd.step.dependOn(b.getInstallStep());

    const test_step = b.step("test", "Run the tests");
    test_step.dependOn(&test_cmd.step);
}
