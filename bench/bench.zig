const std = @import("std");
const Allocator = std.mem.Allocator;

const font_zy = @import("font-zy");

const Font = font_zy.Font;
const Edge = font_zy.Edge;
const BitmapMetrics = font_zy.BitmapMetrics;
const Raster = font_zy.Raster;

pub fn tryParseArgs(init: std.process.Init, char: *u21, size: *f32) void {
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch return;
    if (args.len == 3) {
        size.* = std.fmt.parseFloat(f32, args[1]) catch return;

        const unicode = std.unicode.Utf8View.init(args[2]) catch return;
        var it = unicode.iterator();
        char.* = it.nextCodepoint() orelse return;
    }
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;

    // Config -------------------------------------------------------------------
    var character: u21 = 'g';
    var size: f32 = 40;
    tryParseArgs(init, &character, &size); // Tries to parse properties from args, if it fails, falls back to the defaults

    // Parsing ------------------------------------------------------------------
    const font_bytes = @embedFile("Roboto/Roboto-Regular.ttf");

    const font = try Font.load(font_bytes);
    const scale = try font.scaleForEm(size);
    const index = font.glyphIndex(character);
    const metrics = try font.glyphMetrics(index, scale, scale);

    //Pre-tesselating the edges
    const m_lines, const v_lines = try font.glyphEdges(gpa, index, scale);
    defer gpa.free(m_lines);
    defer gpa.free(v_lines);
    std.debug.print("VLines: {}, MLines: {}\n", .{ v_lines.len, m_lines.len });

    //Allocations are excluded from the benchmark (zeroing is not)
    const xmin_f: f32 = @floor(metrics.xmin);
    const ymin_f: f32 = @floor(metrics.ymin);
    const offset_x = metrics.xmin - xmin_f;
    const offset_y = metrics.ymin - ymin_f;
    const width: u32 = @ceil(metrics.width + offset_x);
    const height: u32 = @ceil(metrics.height + offset_y);

    const bitmap = try gpa.alignedAlloc(u8, .@"8", width * height);
    defer gpa.free(bitmap);

    const raster = try Raster.init(gpa, bitmap, width, height);
    defer raster.deinit(gpa);

    // Benchmark ---------------------------------------------------------------------
    // Steps timed here are : Edges transform, Zeroing, Rasterizing, Accumulation
    const warmup_iters = 5000;
    const sample_count = 133;
    const batch_size = 1000;

    for (0..warmup_iters) |_| {
        @memset(raster.b, 0);
        raster.draw(m_lines, v_lines, scale, scale, offset_x, offset_y);
        raster.fill();
    }

    var samples: [sample_count]f64 = undefined;
    for (&samples) |*s| {
        const t0: f64 = @floatFromInt(std.Io.Clock.now(.awake, init.io).toNanoseconds());
        for (0..batch_size) |_| {
            @memset(raster.b, 0);
            raster.draw(m_lines, v_lines, scale, scale, offset_x, offset_y);
            raster.fill();
        }
        const t1: f64 = @floatFromInt(std.Io.Clock.now(.awake, init.io).toNanoseconds());
        s.* = (t1 - t0) / (batch_size * 1000.0);
    }

    std.mem.sort(f64, &samples, {}, std.sort.asc(f64));

    std.debug.print(
        "Size {} Char {u} : min {} us | median {} us | p90 {d} us | max {} us\n",
        .{ size, character, samples[0], samples[sample_count / 2], samples[sample_count * 9 / 10], samples[sample_count - 1] },
    );

    //Rendering an extra one to pgm ---------------------------------------------------
    {
        try dumpPGM(init.io, bitmap, width, height, "bench-result.pgm");
        std.debug.print("Bitmap: {}x{} px\n\n", .{ width, height });
    }
}

fn dumpPGM(io: std.Io, bitmap: []const u8, width: u32, height: u32, filename: []const u8) !void {
    const file = try std.Io.Dir.cwd().createFile(io, filename, .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var fw = file.writer(io, &buf);
    const w = &fw.interface;

    try w.print("P5\n{d} {d}\n255\n", .{ width, height });
    try w.writeAll(bitmap);
    try w.flush();
}
