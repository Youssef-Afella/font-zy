const std = @import("std");
const Allocator = std.mem.Allocator;

const font_zy = @import("font-zy");

const Font = font_zy.Font;
const Edge = font_zy.Edge;
const Raster = font_zy.Raster;
const GlyphMetrics = font_zy.GlyphMetrics;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;

    //const arg = (try init.minimal.args.toSlice(gpa))[1];
    //const val = std.fmt.parseFloat(f32, arg) catch |err| {
    //    std.debug.print("Failed to parse '{s}' as int: {}\n", .{ arg, err });
    //    return;
    //};

    const font_bytes = try std.Io.Dir.cwd().readFileAlloc(
        init.io,
        "fonts/Roboto/Roboto-Regular.ttf",
        gpa,
        .limited(10 * 1024 * 1024),
    );
    defer gpa.free(font_bytes);

    // Config -------------------------------------------------------------------
    const character = 'g';
    const size = 20;

    // Parsing ------------------------------------------------------------------
    const font = try Font.load(font_bytes);
    const scale = try font.scaleForEm(size);
    const glyph = font.codepointGlyphIndex(character);
    const metrics = try font.glyphMetrics(glyph, scale, scale);

    //Pre-tesselating the edges
    const m_lines, const v_lines = try font.flattenEdges(gpa, glyph, scale);
    defer gpa.free(m_lines);
    defer gpa.free(v_lines);
    std.debug.print("VLines: {}, MLines: {}\n", .{ v_lines.len, m_lines.len });

    //Allocations are excluded from the benchmark (zeroing is not)
    const areas, const flags, const safe_width = try font.allocateProcessingBuffers(gpa, scale, scale);
    const bitmap = try gpa.alignedAlloc(u8, .@"8", metrics.width * metrics.height);
    defer gpa.free(areas);
    defer gpa.free(flags);
    defer gpa.free(bitmap);

    const raster = Raster.init(bitmap, areas, flags, metrics.width, metrics.height, safe_width);

    // Benchmark ---------------------------------------------------------------------
    // Steps timed here are : Edges transform, Zeroing, Rasterizing, Accumulation
    const warmup_iters = 5000;
    const sample_count = 301;
    const batch_size = 1000;

    for (0..warmup_iters) |_| {
        @memset(raster.b, 0);
        raster.draw(m_lines, v_lines, metrics.scale_x, metrics.scale_y, metrics.offset_x, metrics.offset_y);
        raster.fill();

        std.mem.doNotOptimizeAway(raster.b);
    }

    var samples: [sample_count]f64 = undefined;
    for (&samples) |*s| {
        const t0: f64 = @floatFromInt(std.Io.Clock.now(.awake, init.io).toNanoseconds());
        for (0..batch_size) |_| {
            @memset(raster.b, 0);
            raster.draw(m_lines, v_lines, metrics.scale_x, metrics.scale_y, metrics.offset_x, metrics.offset_y);
            raster.fill();

            std.mem.doNotOptimizeAway(raster.b);
        }
        const t1: f64 = @floatFromInt(std.Io.Clock.now(.awake, init.io).toNanoseconds());
        s.* = (t1 - t0) / (batch_size * 1000.0);
    }

    std.mem.sort(f64, &samples, {}, std.sort.asc(f64));

    std.debug.print(
        "Size {} : min {} us | median {} us | p90 {d} us | max {} us\n",
        .{ size, samples[0], samples[sample_count / 2], samples[sample_count * 9 / 10], samples[sample_count - 1] },
    );

    //Rendering an extra one to pgm ---------------------------------------------------
    {
        try dumpPGM(init.io, bitmap, metrics.width, metrics.height, "bench-result.pgm");
        std.debug.print("bitmap: {}x{} px\n\n", .{ metrics.width, metrics.height });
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
