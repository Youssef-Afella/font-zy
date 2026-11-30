const std = @import("std");
const Allocator = std.mem.Allocator;

const Cmap = @import("parser/cmap.zig");
const Glyph = @import("parser/glyph.zig");
const Metrics = @import("parser/metrics.zig");

const Geom = @import("geom.zig");
pub const Raster = @import("raster.zig").Raster;

pub const Font = struct {
    tables: [Tables.count()][]const u8,
    index_map: u32,

    pub fn load(bytes: []const u8) FontError!Font {
        var table_offsets: [Tables.count()]u32 = @splat(0);
        var table_lengths: [Tables.count()]u32 = @splat(0);

        if (bytes.len < 6) return error.EndOfStream;
        const tables_len = @as(usize, readInt(u16, bytes[4..][0..2]));

        // Table offsets
        if (12 + 16 * tables_len >= bytes.len) return error.EndOfStream;
        for (0..tables_len) |i| {
            const loc = 12 + 16 * i;
            const id: Tables = switch (readInt(u32, bytes[loc..][0..4])) {
                Tables.cmap.tag() => .cmap,
                Tables.loca.tag() => .loca,
                Tables.head.tag() => .head,
                Tables.glyf.tag() => .glyf,
                Tables.hhea.tag() => .hhea,
                Tables.hmtx.tag() => .hmtx,
                else => continue,
            };
            table_offsets[id.int()] = readInt(u32, bytes[loc + 8 ..][0..4]);
            table_lengths[id.int()] = readInt(u32, bytes[loc + 12 ..][0..4]);
        }

        if (table_offsets[Tables.cmap.int()] == 0) return error.MissingRequiredTable;
        if (table_offsets[Tables.loca.int()] == 0) return error.MissingRequiredTable;
        if (table_offsets[Tables.head.int()] == 0) return error.MissingRequiredTable;
        if (table_offsets[Tables.glyf.int()] == 0) return error.MissingRequiredTable;
        if (table_offsets[Tables.hhea.int()] == 0) return error.MissingRequiredTable;
        if (table_offsets[Tables.hmtx.int()] == 0) return error.MissingRequiredTable;

        var tables: [Tables.count()][]const u8 = undefined;
        { // Table data safety
            // Forces offsets to be distinct and in a plausible range
            // Then derives the maximum possible byte length of each table and compair it with the provided length in the font
            // Does not garantee correct data inside tables but at least draws strict boundaries between them
            const tables_bytes_start = 12 + 16 * tables_len;

            var temp_tables = table_offsets;
            std.mem.sort(u32, &temp_tables, {}, std.sort.asc(u32));

            if (temp_tables[0] < tables_bytes_start) return error.CorruptedFile;
            if (temp_tables[temp_tables.len - 1] >= bytes.len) return error.CorruptedFile;

            for (1..temp_tables.len) |i| {
                if (temp_tables[i] == temp_tables[i - 1]) {
                    return error.CorruptedFile;
                }
            }

            for (&tables, table_offsets, table_lengths) |*t, offset, length| {
                var end = bytes.len;
                for (0..temp_tables.len - 1) |i| {
                    if (offset == temp_tables[i]) {
                        end = temp_tables[i + 1];
                    }
                }
                if (end - offset < length) return error.CorruptedFile;
                t.* = bytes[offset .. offset + length];
            }
        }

        // Fixed size tables check
        // TODO: Min required size check
        if (tables[Tables.head.int()].len != 54) return error.CorruptedFile;
        if (tables[Tables.hhea.int()].len != 36) return error.CorruptedFile;

        // Prefetch the index map
        const cmap = tables[Tables.cmap.int()];
        if (cmap.len < 4) return error.EndOfStream;
        const cmap_tables_len = @as(usize, readInt(u16, cmap[2..][0..2]));

        if (4 + 8 * cmap_tables_len > cmap.len) return error.EndOfStream;

        const index_map = im: {
            var i = cmap_tables_len;
            while (i > 0) {
                i -= 1;
                const encoding_record = 4 + 8 * i;
                const platform_id = readInt(u16, cmap[encoding_record..][0..2]);
                switch (platform_id) {
                    @backingInt(PlatformId.microsoft) => switch (readInt(u16, cmap[encoding_record + 2 ..][0..2])) {
                        @backingInt(MicrosoftEncodingId.unicode_bmp),
                        @backingInt(MicrosoftEncodingId.unicode_full),
                        => {
                            break :im readInt(u32, cmap[encoding_record + 4 ..][0..4]);
                        },
                        else => continue,
                    },
                    @backingInt(PlatformId.unicode) => {
                        break :im readInt(u32, cmap[encoding_record + 4 ..][0..4]);
                    },
                    else => continue,
                }
            }
            return error.IndexMapMissing;
        };

        if (index_map >= cmap.len) return error.CorruptedFile;

        return .{
            .tables = tables,
            .index_map = index_map,
        };
    }

    pub fn rasterize(f: *const Font, gpa: Allocator, areas: []f32, flags: []u8, safe_width: u32, glyph: i32, scale_x: f32, scale_y: f32) FontError!struct { []u8, GlyphMetrics } {
        const metrics = f.glyphMetrics(glyph, scale_x, scale_y);

        const m_lines, const v_lines = try f.flattenEdges(gpa, glyph, @min(scale_x, scale_y));
        defer gpa.free(m_lines);
        defer gpa.free(v_lines);

        const bitmap = try gpa.alloc(u8, metrics.width * metrics.height);

        var raster = Raster.init(bitmap, areas, flags, metrics.width, metrics.height, safe_width);
        raster.draw(m_lines, v_lines, metrics.scale_x, metrics.scale_y, metrics.offset_x, metrics.offset_y);
        raster.fill();

        return .{ bitmap, metrics };
    }

    /// Simple to use but not recommended (allocates a lot).
    /// Please refer to the example provided in the lib repo.
    pub fn rasterizeSimple(f: *const Font, gpa: Allocator, codepoint: u21, scale_x: f32, scale_y: f32) FontError!struct { []u8, GlyphMetrics } {
        const glyph = f.characterToGlyphIndex(codepoint);
        const metrics = f.glyphMetrics(glyph, scale_x, scale_y);

        const m_lines, const v_lines = try f.flattenEdges(gpa, glyph, @min(scale_x, scale_y));
        defer gpa.free(m_lines);
        defer gpa.free(v_lines);

        const areas = try gpa.alloc(f32, (metrics.width + 3) * (metrics.height + 3));
        const flags = try gpa.alloc(u8, (metrics.width + 3) * (metrics.height + 3));
        const bitmap = try gpa.alloc(u8, metrics.width * metrics.height);
        defer gpa.free(areas);
        defer gpa.free(flags);

        var raster = Raster.init(bitmap, areas, flags, metrics.width, metrics.height, metrics.width + 3);
        raster.draw(m_lines, v_lines, metrics.scale_x, metrics.scale_y, metrics.offset_x, metrics.offset_y);
        raster.fill();

        return .{ bitmap, metrics };
    }

    pub fn flattenEdges(f: *const Font, gpa: Allocator, glyph: i32, scale: f32) FontError!struct { []Edge, []Edge } {
        const box = Glyph.glyphBox(f, glyph) orelse Box.empty;

        const vertices = try Glyph.glyphShape(f, gpa, glyph);
        defer gpa.free(vertices);

        if (vertices.len == 0) {
            return .{ &.{}, &.{} };
        }

        return try Geom.getEdgeList(gpa, vertices, scale, box);
    }

    pub fn characterToGlyphIndex(f: *const Font, codepoint: u21) i32 {
        const i = Cmap.characterToGlyphIndex(f, codepoint);
        return if (i < 0) 0 else i;
    }

    pub fn allocateProcessingBuffers(f: *const Font, gpa: Allocator, scale_x: f32, scale_y: f32) !struct { []f32, []u8, u32 } {
        const box = Metrics.maxBox(f);

        const xmin: f32 = @as(f32, @floatFromInt(box.x0)) * scale_x;
        const ymin: f32 = @as(f32, @floatFromInt(box.y0)) * scale_y;
        const xmin_f: f32 = @floor(xmin);
        const ymin_f: f32 = @floor(ymin);
        const offset_x = xmin - xmin_f;
        const offset_y = ymin - ymin_f;

        const width: u32 = @ceil(@as(f32, @floatFromInt(box.x1 - box.x0)) * scale_x + offset_x);
        const height: u32 = @ceil(@as(f32, @floatFromInt(box.y1 - box.y0)) * scale_y + offset_y);

        const areas = try gpa.alloc(f32, (width + 3) * (height + 3));
        const flags = try gpa.alloc(u8, (width + 3) * (height + 3));

        return .{ areas, flags, width + 3 };
    }

    pub fn glyphMetrics(f: *const Font, glyph: i32, scale_x: f32, scale_y: f32) GlyphMetrics {
        const box = Glyph.glyphBox(f, glyph) orelse Box.empty;

        const xmin: f32 = @as(f32, @floatFromInt(box.x0)) * scale_x;
        const ymin: f32 = @as(f32, @floatFromInt(box.y0)) * scale_y;
        const xmin_f: f32 = @floor(xmin);
        const ymin_f: f32 = @floor(ymin);
        const offset_x = xmin - xmin_f;
        const offset_y = ymin - ymin_f;

        const x0: i32 = @floor(xmin_f);
        const y0: i32 = @floor(ymin_f);
        const width: u32 = @ceil(@as(f32, @floatFromInt(box.x1 - box.x0)) * scale_x + offset_x);
        const height: u32 = @ceil(@as(f32, @floatFromInt(box.y1 - box.y0)) * scale_y + offset_y);

        const hmetrics = f.glyphHorizontalMetrics(glyph, scale_x);

        return .{
            .scale_x = scale_x,
            .scale_y = scale_y,
            .xmin = x0,
            .ymin = y0,
            .width = width,
            .height = height,
            .advance_width = @intCast(hmetrics.advance_width),
            .offset_x = offset_x,
            .offset_y = offset_y,
        };
    }

    pub fn glyphHorizontalMetrics(f: *const Font, glyph: i32, scale: f32) HMetrics {
        const m = Metrics.glyphHorizontalMetrics(f, glyph);
        return .{
            .advance_width = @round(@as(f32, @floatFromInt(m.advance_width)) * scale),
            .left_side_bearing = @round(@as(f32, @floatFromInt(m.left_side_bearing)) * scale),
        };
    }

    pub fn verticalMetrics(f: *const Font, scale: f32) VMetrics {
        const m = Metrics.verticalMetrics(f);
        return .{
            .ascent = @round(@as(f32, @floatFromInt(m.ascent)) * scale),
            .descent = @round(@as(f32, @floatFromInt(m.descent)) * scale),
            .line_gap = @round(@as(f32, @floatFromInt(m.line_gap)) * scale),
        };
    }

    pub fn scaleForEm(f: *const Font, pixels: f32) f32 {
        const unit_per_em: f32 = Metrics.unitPerEm(f);
        return pixels / unit_per_em;
    }

    pub fn scaleForPixelHeight(f: *const Font, height: f32) f32 {
        const vm = Metrics.verticalMetrics(f);
        const fheight: f32 = @floatFromInt(vm.ascent - vm.descent);
        return height / fheight;
    }
};

// Utility Functions
pub inline fn readCursor(comptime T: type, bytes: []const u8, cursor: *u32) T {
    const start = cursor.*;
    const result = readInt(T, bytes[start..][0..@sizeOf(T)]);
    cursor.* = start + @sizeOf(T);
    return result;
}
pub inline fn readInt(comptime T: type, buffer: *const [@divExact(@typeInfo(T).int.bits, 8)]u8) T {
    const v: T = @bitCast(buffer.*);
    return @byteSwap(v);
}

// Custom Types
pub const Point = struct {
    x: f32,
    y: f32,
};

pub const Edge = struct {
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
};

pub const Vertex = struct {
    x: i16,
    y: i16,
    cx: i16,
    cy: i16,
    cx1: i16,
    cy1: i16,
    type: Type,

    pub const Type = enum(u8) { vmove = 1, vline = 2, vquad = 3, vcubic = 4, _ };

    pub fn set(v: *Vertex, ty: Type, x: i32, y: i32, cx: i32, cy: i32) void {
        v.type = ty;
        v.x = @intCast(x);
        v.y = @intCast(y);
        v.cx = @intCast(cx);
        v.cy = @intCast(cy);
    }
};

pub const VMetrics = struct {
    ascent: i16,
    descent: i16,
    line_gap: i16,
};

pub const HMetrics = struct {
    advance_width: i16,
    left_side_bearing: i16,
};

pub const GlyphMetrics = struct {
    scale_x: f32,
    scale_y: f32,
    xmin: i32,
    ymin: i32,
    width: u32,
    height: u32,
    advance_width: i32,
    offset_x: f32,
    offset_y: f32,
};

pub const Box = struct {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,

    pub const empty: Box = .{
        .x0 = 0,
        .y0 = 0,
        .x1 = 0,
        .y1 = 0,
    };
};

pub const Tables = enum {
    cmap,
    loca,
    head,
    glyf,
    hhea,
    hmtx,

    pub fn count() usize {
        return @typeInfo(Tables).@"enum".field_names.len;
    }

    pub fn int(id: Tables) u8 {
        return @backingInt(id);
    }

    pub fn tag(id: Tables) u32 {
        const arr: [4]u8 = @tagName(id).*;
        const a: u32 = @bitCast(arr);
        return if (@import("builtin").cpu.arch.endian() == .little) @byteSwap(a) else a;
    }
};

const PlatformId = enum(u16) {
    unicode = 0,
    mac = 1,
    iso = 2,
    microsoft = 3,
};

const MicrosoftEncodingId = enum(u16) {
    symbol = 0,
    unicode_bmp = 1,
    shiftjis = 2,
    unicode_full = 10,
};

const FontError = error{
    EndOfStream,
    MissingRequiredTable,
    IndexMapMissing,
    CorruptedFile,
} || Allocator.Error;
