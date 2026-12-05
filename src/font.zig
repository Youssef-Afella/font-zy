const std = @import("std");
const Allocator = std.mem.Allocator;

const Parser = @import("parser.zig").Parser;
const Geom = @import("geom.zig");
pub const Raster = @import("raster.zig").Raster;

pub const Font = struct {
    parser: Parser,

    pub fn load(bytes: []const u8) !Font {
        return .{
            .parser = try Parser.init(bytes),
        };
    }

    pub fn rasterize(f: *const Font, gpa: Allocator, areas: []align(8) f32, flags: []align(8) u8, safe_width: u32, glyph: u16, scale_x: f32, scale_y: f32) !struct { []align(8) u8, GlyphMetrics } {
        const metrics = try f.glyphMetrics(glyph, scale_x, scale_y);

        const m_lines, const v_lines = try f.flattenEdges(gpa, glyph, @min(scale_x, scale_y));
        defer gpa.free(m_lines);
        defer gpa.free(v_lines);

        const bitmap: []align(8) u8 = try gpa.alignedAlloc(u8, .@"8", metrics.width * metrics.height);

        const raster = Raster.init(bitmap, areas, flags, metrics.width, metrics.height, safe_width);
        raster.draw(m_lines, v_lines, metrics.scale_x, metrics.scale_y, metrics.offset_x, metrics.offset_y);
        raster.fill();

        return .{ bitmap, metrics };
    }

    /// Simple to use but not recommended (allocates a lot).
    /// Please refer to the example provided in the lib repo.
    pub fn rasterizeSimple(f: *const Font, gpa: Allocator, codepoint: u21, scale_x: f32, scale_y: f32) !struct { []u8, GlyphMetrics } {
        const glyph = f.codepointGlyphIndex(codepoint);
        const metrics = try f.glyphMetrics(glyph, scale_x, scale_y);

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

    pub fn flattenEdges(f: *const Font, gpa: Allocator, glyph: u16, scale: f32) !struct { []Edge, []Edge } {
        const box = f.parser.glyphBox(glyph) orelse Box.empty;

        const vertices = try f.parser.glyphShape(gpa, glyph);
        defer gpa.free(vertices);

        if (vertices.len == 0) {
            return .{ &.{}, &.{} };
        }

        return try Geom.getEdgeList(gpa, vertices, scale, box);
    }

    pub fn codepointGlyphIndex(f: *const Font, codepoint: u21) u16 {
        const index = f.parser.codepointGlyphIndex(codepoint);
        return if (index) |i| i else 0;
    }

    pub fn allocateProcessingBuffers(f: *const Font, gpa: Allocator, scale_x: f32, scale_y: f32) !struct { []align(8) f32, []align(8) u8, u32 } {
        const box = try f.parser.maxGlyphBox();

        const xmin: f32 = @as(f32, @floatFromInt(box.x0)) * scale_x;
        const ymin: f32 = @as(f32, @floatFromInt(box.y0)) * scale_y;
        const xmin_f: f32 = @floor(xmin);
        const ymin_f: f32 = @floor(ymin);
        const offset_x = xmin - xmin_f;
        const offset_y = ymin - ymin_f;

        const width: u32 = @ceil(@as(f32, @floatFromInt(box.x1 - box.x0)) * scale_x + offset_x);
        const height: u32 = @ceil(@as(f32, @floatFromInt(box.y1 - box.y0)) * scale_y + offset_y);

        const areas: []align(8) f32 = try gpa.alignedAlloc(f32, .@"8", (width + 3) * (height + 3));
        const flags: []align(8) u8 = try gpa.alignedAlloc(u8, .@"8", (width + 3) * (height + 3));

        return .{ areas, flags, width + 3 };
    }

    pub fn glyphMetrics(f: *const Font, glyph: u16, scale_x: f32, scale_y: f32) !GlyphMetrics {
        const box = f.parser.glyphBox(glyph) orelse Box.empty;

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

        const hmetrics = try f.glyphHorizontalMetrics(glyph, scale_x);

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

    pub fn glyphHorizontalMetrics(f: *const Font, glyph: u16, scale: f32) !HMetrics {
        const m = try f.parser.glyphHorizontalMetrics(glyph);
        return .{
            .advance_width = @round(@as(f32, @floatFromInt(m.advance_width)) * scale),
            .left_side_bearing = @round(@as(f32, @floatFromInt(m.left_side_bearing)) * scale),
        };
    }

    pub fn verticalMetrics(f: *const Font, scale: f32) !VMetrics {
        const m = try f.parser.verticalMetrics();
        return .{
            .ascent = @round(@as(f32, @floatFromInt(m.ascent)) * scale),
            .descent = @round(@as(f32, @floatFromInt(m.descent)) * scale),
            .line_gap = @round(@as(f32, @floatFromInt(m.line_gap)) * scale),
        };
    }

    pub fn scaleForEm(f: *const Font, pixels: f32) !f32 {
        const unit: f32 = @floatFromInt(try f.parser.unitsPerEm());
        return pixels / unit;
    }

    pub fn scaleForPixelHeight(f: *const Font, height: f32) !f32 {
        const vm = try f.parser.verticalMetrics();
        const fheight: f32 = @floatFromInt(vm.ascent - vm.descent);
        return height / fheight;
    }
};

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
    t: Type,
    x: i16,
    y: i16,
    cx: i16,
    cy: i16,

    pub const Type = enum(u8) { vmove = 1, vline = 2, vquad = 3, _ };

    pub fn set(v: *Vertex, t: Type, x: i32, y: i32, cx: i32, cy: i32) void {
        v.t = t;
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
    advance_width: u16,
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
