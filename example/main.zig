const std = @import("std");
const Allocator = std.mem.Allocator;

const Font = @import("font-zy").Font;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;

    const width = 1200;
    const height = 280;
    const bitmap = try gpa.alloc(u8, width * height);
    defer gpa.free(bitmap);
    @memset(bitmap, 0);

    const jbm_bold_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, "fonts/JetBrainsMono/JetBrainsMono-Bold.ttf", gpa, .limited(10 * 1024 * 1024));
    const jbm_medium_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, "fonts/JetBrainsMono/JetBrainsMono-Medium.ttf", gpa, .limited(10 * 1024 * 1024));
    defer gpa.free(jbm_bold_bytes);
    defer gpa.free(jbm_medium_bytes);

    const jbm_bold = try Font.load(jbm_bold_bytes);
    const jbm_medium = try Font.load(jbm_medium_bytes);

    var x: f32 = 50;
    var y: f32 = 0;

    {
        const big_text = "FONT-ZY";
        try textLine(gpa, &jbm_bold, bitmap, width, &x, &y, 200, big_text);

        y += 170;
        x = 50;

        const small_text = "Blazing fast font renderer!";
        try textLine(gpa, &jbm_medium, bitmap, width, &x, &y, 80, small_text);
    }

    try dumpPGM(init.io, bitmap, width, height, "title-splash.pgm");
}

fn textLine(gpa: Allocator, font: *const Font, surface: []u8, surface_width: u32, x: *f32, y: *f32, char_height: f32, text: [:0]const u8) !void {
    const scale = try font.scaleForPixelHeight(char_height);
    const vmetrics = try font.verticalMetrics(scale);

    var it = (try std.unicode.Utf8View.init(text)).iterator();

    while (it.nextCodepoint()) |codepoint| {
        const index = font.codepointGlyphIndex(codepoint);
        const metrics = try font.glyphMetrics(index, scale, scale);

        const px = x.* + metrics.left_side_bearing;
        const py = y.* + vmetrics.ascent + metrics.ymin;
        const bitmap = try font.glyphRasterize(gpa, &metrics, index, px, py);
        defer gpa.free(bitmap.pixels);

        blit(bitmap.pixels, surface, @trunc(px), @trunc(py), bitmap.width, bitmap.height, surface_width);
        x.* += metrics.advance_width;
    }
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
