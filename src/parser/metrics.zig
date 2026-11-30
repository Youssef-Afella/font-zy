const Font = @import("../font.zig").Font;
const Tables = @import("../font.zig").Tables;
const Box = @import("../font.zig").Box;
const VMetrics = @import("../font.zig").VMetrics;
const HMetrics = @import("../font.zig").HMetrics;

const LoadError = @import("../font.zig").LoadError;

pub fn unitsPerEm(f: *const Font) LoadError!u16 {
    // head table size is guaranteed to be 54b
    const bytes = f.tables[Tables.head.int()];
    const v = readInt(u16, bytes[18..][0..2]);
    if (v == 0) return error.CorruptedData;
    return v;
}

pub fn maxBox(f: *const Font) LoadError!Box {
    // head table size is guaranteed to be 54b
    const bytes = f.tables[Tables.head.int()];
    const box: Box = .{
        .x0 = readInt(i16, bytes[36..][0..2]),
        .y0 = readInt(i16, bytes[38..][0..2]),
        .x1 = readInt(i16, bytes[40..][0..2]),
        .y1 = readInt(i16, bytes[42..][0..2]),
    };

    if (box.x1 < box.x0 or box.y1 < box.y0) return error.CorruptedData;
    return box;
}

pub fn verticalMetrics(f: *const Font) LoadError!VMetrics {
    // hhea table size is guaranteed to be 36b
    const bytes = f.tables[Tables.hhea.int()];
    const vmetrics: VMetrics = .{
        .ascent = readInt(i16, bytes[4..][0..2]),
        .descent = readInt(i16, bytes[6..][0..2]),
        .line_gap = readInt(i16, bytes[8..][0..2]),
    };

    if (vmetrics.ascent < vmetrics.descent) return error.CorruptedData;
    return vmetrics;
}

pub fn glyphHorizontalMetrics(f: *const Font, glyph: u32) LoadError!HMetrics {
    // hhea table size is guaranteed to be 36b
    const hhea = f.tables[Tables.hhea.int()];
    const n: usize = readInt(u16, hhea[34..][0..2]);
    if (n == 0) return error.CorruptedData;

    const hmtx = f.tables[Tables.hmtx.int()];
    const g: usize = glyph;

    if (g < n) {
        const off = 4 * g;
        if (off + 4 > hmtx.len) return error.CorruptedData;
        return .{
            .advance_width = readInt(u16, hmtx[off..][0..2]),
            .left_side_bearing = readInt(i16, hmtx[off + 2 ..][0..2]),
        };
    }

    // Glyphs past the metrics count reuse the last advance width.
    const lsb_off = 4 * n + 2 * (g - n);
    if (lsb_off + 2 > hmtx.len) return error.CorruptedData;
    return .{
        .advance_width = readInt(u16, hmtx[4 * (n - 1) ..][0..2]),
        .left_side_bearing = readInt(i16, hmtx[lsb_off..][0..2]),
    };
}

const readInt = @import("../font.zig").readInt;
