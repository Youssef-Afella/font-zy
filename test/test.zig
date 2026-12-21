const std = @import("std");
const Font = @import("font-zy").Font;

// Simple test looping over many scales rasterizing all glyphs in the font
// Trying to catch any runtime error
pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;

    //const bytes = try std.Io.Dir.cwd().readFileAlloc(io, "fonts/JetBrainsMono/JetBrainsMono-Medium.ttf", gpa, .limited(10 * 1024 * 1024));
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, "fonts/Roboto/Roboto-Regular.ttf", gpa, .limited(10 * 1024 * 1024));
    defer gpa.free(bytes);

    const font = try Font.load(bytes);
    const glyphCount = try font.glyphCount();

    for (0..100) |s| {
        const scale = @as(f32, @floatFromInt(s)) * 0.01;
        for (0..glyphCount) |i| {
            const metrics = try font.glyphMetrics(@truncate(i), scale, scale);
            const bitmap = try font.glyphRasterize(gpa, &metrics, @truncate(i), 0, 0);
            defer gpa.free(bitmap.pixels);

            std.debug.print("Scale {d:.3}:   Glyph {d:>5} Passed! (Bitmap: {}x{})\n", .{ scale, i, bitmap.width, bitmap.height });
        }
    }
}
