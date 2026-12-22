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

    const jbm_bold_bytes = @embedFile("JetBrainsMono/JetBrainsMono-Bold.ttf");
    const jbm_medium_bytes = @embedFile("JetBrainsMono/JetBrainsMono-Medium.ttf");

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

    try dumpBMP(init.io, bitmap, width, height, "title-splash.bmp");
}

fn textLine(gpa: Allocator, font: *const Font, surface: []u8, surface_width: u32, x: *f32, y: *f32, char_height: f32, text: [:0]const u8) !void {
    const scale = try font.scaleForPixelHeight(char_height);
    const vmetrics = try font.verticalMetrics(scale);

    var it = (try std.unicode.Utf8View.init(text)).iterator();

    while (it.nextCodepoint()) |codepoint| {
        const index = font.glyphIndex(codepoint);
        const metrics = try font.glyphMetrics(index, scale, scale);

        const px = x.* + metrics.xmin;
        const py = y.* + vmetrics.ascent + metrics.ymin;
        const bitmap = try font.glyphRasterize(gpa, &metrics, index, px, py);
        defer bitmap.deinit(gpa);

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

fn dumpBMP(io: std.Io, bitmap: []const u8, width: u32, height: u32, filename: []const u8) !void {
    const file = try std.Io.Dir.cwd().createFile(io, filename, .{});
    defer file.close(io);

    var buf: [4096]u8 = undefined;
    var fw = file.writer(io, &buf);
    const w = &fw.interface;

    const padding: u32 = (4 - width % 4) % 4;
    const image_size: u32 = (width + padding) * height;
    const data_offset: u32 = 14 + 40 + 256 * 4;

    try w.writeAll("BM");
    try w.writeInt(u32, data_offset + image_size, .little);
    try w.writeInt(u32, 0, .little);
    try w.writeInt(u32, data_offset, .little);

    try w.writeInt(u32, 40, .little);
    try w.writeInt(i32, @intCast(width), .little);
    try w.writeInt(i32, @intCast(height), .little);
    try w.writeInt(u16, 1, .little);
    try w.writeInt(u16, 8, .little);
    try w.writeInt(u32, 0, .little);
    try w.writeInt(u32, image_size, .little);
    try w.writeInt(i32, 2835, .little);
    try w.writeInt(i32, 2835, .little);
    try w.writeInt(u32, 256, .little);
    try w.writeInt(u32, 0, .little);

    for (0..256) |i| {
        const v: u8 = @intCast(i);
        try w.writeAll(&.{ v, v, v, 0 });
    }

    var y: usize = height;
    while (y > 0) {
        y -= 1;
        const start = y * width;
        try w.writeAll(bitmap[start..][0..width]);
        try w.splatByteAll(0, padding);
    }

    try w.flush();
}
