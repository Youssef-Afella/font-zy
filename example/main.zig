const std = @import("std");

const Font = @import("font-zy").Font;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;

    const big = "FONT-ZYΔن";
    const small = "Blazing fast font renderer!";

    const width = 1200;
    const height = 280;
    const bitmap = try gpa.alloc(u8, width * height);
    defer gpa.free(bitmap);
    @memset(bitmap, 0);

    var x: i32 = 50;
    var y: i32 = 0;

    {
        const font_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, "fonts/JetBrainsMono/JetBrainsMono-Bold.ttf", gpa, .limited(10 * 1024 * 1024));
        //const font_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, "fonts/Roboto/Roboto-Regular.ttf", gpa, .limited(10 * 1024 * 1024));
        defer gpa.free(font_bytes);

        const font = try Font.load(font_bytes);

        const scale_big = try font.scaleForPixelHeight(200);
        const vmetrics_big = try font.verticalMetrics(scale_big);
        const areas, const flags, const safe_width = try font.allocateProcessingBuffers(gpa, scale_big, scale_big);
        defer gpa.free(areas);
        defer gpa.free(flags);

        var it_big = std.unicode.Utf8View.initComptime(big).iterator();
        while (it_big.nextCodepoint()) |codepoint| {
            const glyph = font.characterToGlyphIndex(codepoint);
            const char_bitmap, const metrics = try font.rasterize(gpa, areas, flags, safe_width, glyph, scale_big, scale_big);
            defer gpa.free(char_bitmap);

            const cy: i32 = vmetrics_big.ascent + @as(i16, @intCast(metrics.ymin));
            blit(char_bitmap, bitmap, @intCast(x), @intCast(cy + y), metrics.width, metrics.height, width);

            x += metrics.advance_width;
        }
    }

    //TODO: Remove this
    try dumpPGM(init.io, bitmap, width, height, "title-splash.pgm");
    if (true) return;

    y += 170;
    x = 50;

    {
        const font_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, "fonts/JetBrainsMono/JetBrainsMono-Medium.ttf", gpa, .limited(10 * 1024 * 1024));
        defer gpa.free(font_bytes);

        const font = try Font.load(font_bytes);

        const scale_small = font.scaleForPixelHeight(80);
        const vmetrics_small = font.verticalMetrics(scale_small);
        const areas, const flags, const safe_width = try font.allocateProcessingBuffers(gpa, scale_small, scale_small);
        defer gpa.free(areas);
        defer gpa.free(flags);

        var it_small = std.unicode.Utf8View.initComptime(small).iterator();
        while (it_small.nextCodepoint()) |codepoint| {
            const glyph = font.characterToGlyphIndex(codepoint);
            const char_bitmap, const metrics = try font.rasterize(gpa, areas, flags, safe_width, glyph, scale_small, scale_small);
            defer gpa.free(char_bitmap);

            const cy: i32 = vmetrics_small.ascent + @as(i16, @intCast(metrics.ymin));
            blit(char_bitmap, bitmap, @intCast(x), @intCast(cy + y), metrics.width, metrics.height, width);

            x += metrics.advance_width;
        }
    }

    try dumpPGM(init.io, bitmap, width, height, "title-splash.pgm");
}

fn blit(src: []u8, dst: []u8, x: u32, y: u32, w: u32, h: u32, width: u32) void {
    for (0..h) |j| {
        for (0..w) |i| {
            dst[x + i + (y + j) * width] = src[i + j * w];
        }
    }
}

// TODO: Write a minimal PNG exporter to not have to convert the output each time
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
