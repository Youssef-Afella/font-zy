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

    pub fn rasterize(f: *const Font, gpa: Allocator, glyph: u16, scale_x: f32, scale_y: f32) !struct { []align(8) u8, u32, u32, GlyphMetrics } {
        const metrics = try f.glyphMetrics(glyph, scale_x, scale_y);
        const bitmap_metrics = BitmapMetrics.from(metrics);
        const bitmap: []align(8) u8 = try gpa.alignedAlloc(u8, .@"8", bitmap_metrics.width * bitmap_metrics.height);

        // TODO: Flip characters when the scale is negative
        if (scale_x <= 0 or scale_y <= 0) return .{ bitmap, bitmap_metrics.width, bitmap_metrics.height, metrics };

        const m_lines, const v_lines = try f.flattenEdges(gpa, glyph, @min(scale_x, scale_y));
        defer gpa.free(m_lines);
        defer gpa.free(v_lines);

        const raster = try Raster.init(gpa, bitmap, bitmap_metrics.width, bitmap_metrics.height);
        defer raster.deinit(gpa);
        raster.draw(m_lines, v_lines, scale_x, scale_y, bitmap_metrics.offset_x, bitmap_metrics.offset_y);
        raster.fill();

        return .{ bitmap, bitmap_metrics.width, bitmap_metrics.height, metrics };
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

    pub fn glyphMetrics(f: *const Font, glyph: u16, scale_x: f32, scale_y: f32) !GlyphMetrics {
        const box = f.parser.glyphBox(glyph) orelse Box.empty;
        const hmetrics = try f.parser.glyphHorizontalMetrics(glyph);

        const xmin: f32 = @as(f32, @floatFromInt(box.x0)) * scale_x;
        const ymin: f32 = @as(f32, @floatFromInt(box.y0)) * scale_y;
        const width: f32 = @as(f32, @floatFromInt(box.x1 - box.x0)) * scale_x;
        const height: f32 = @as(f32, @floatFromInt(box.y1 - box.y0)) * scale_y;

        const advance_width = @as(f32, @floatFromInt(hmetrics.advance_width)) * scale_x;
        const left_side_bearing = @as(f32, @floatFromInt(hmetrics.left_side_bearing)) * scale_x;

        return .{
            .xmin = xmin,
            .ymin = ymin,
            .width = width,
            .height = height,
            .advance_width = advance_width,
            .left_side_bearing = left_side_bearing,
        };
    }

    pub fn verticalMetrics(f: *const Font, scale_y: f32) !VMetrics {
        const m = try f.parser.verticalMetrics();
        return .{
            .ascent = @as(f32, @floatFromInt(m.ascent)) * scale_y,
            .descent = @as(f32, @floatFromInt(m.descent)) * scale_y,
            .line_gap = @as(f32, @floatFromInt(m.line_gap)) * scale_y,
        };
    }

    pub fn glyphCount(f: *const Font) !u16 {
        return try f.parser.glyphCount();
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

// ---
// Types
// ---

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

pub const GlyphMetrics = struct {
    xmin: f32,
    ymin: f32,
    width: f32,
    height: f32,
    advance_width: f32,
    left_side_bearing: f32,
};

pub const VMetrics = struct {
    ascent: f32,
    descent: f32,
    line_gap: f32,
};

pub const BitmapMetrics = struct {
    width: u32,
    height: u32,
    offset_x: f32,
    offset_y: f32,

    pub fn from(metrics: GlyphMetrics) BitmapMetrics {
        const xmin_f: f32 = @floor(metrics.xmin);
        const ymin_f: f32 = @floor(metrics.ymin);
        const offset_x = metrics.xmin - xmin_f;
        const offset_y = metrics.ymin - ymin_f;
        const width: u32 = @ceil(metrics.width + offset_x);
        const height: u32 = @ceil(metrics.height + offset_y);

        return .{
            .offset_x = offset_x,
            .offset_y = offset_y,
            .width = width,
            .height = height,
        };
    }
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
