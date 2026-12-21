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

    pub fn glyphMetrics(f: *const Font, glyph_index: u16, scale_x: f32, scale_y: f32) !GlyphMetrics {
        const hmetrics = try f.parser.glyphHorizontalMetrics(glyph_index);
        const box = f.parser.glyphBox(glyph_index) orelse Box.empty;

        return .{
            .scale_x = scale_x,
            .scale_y = scale_y,
            .xmin = @as(f32, @floatFromInt(box.x0)) * scale_x,
            .ymin = @as(f32, @floatFromInt(box.y0)) * scale_y,
            .width = @as(f32, @floatFromInt(box.x1 - box.x0)) * scale_x,
            .height = @as(f32, @floatFromInt(box.y1 - box.y0)) * scale_y,
            .advance_width = @as(f32, @floatFromInt(hmetrics.advance_width)) * scale_x,
            .left_side_bearing = @as(f32, @floatFromInt(hmetrics.left_side_bearing)) * scale_x,
        };
    }

    pub fn glyphRasterize(f: *const Font, gpa: Allocator, metrics: *const GlyphMetrics, glyph_index: u16, px: f32, py: f32) !GlyphBitmap {
        // TODO: Flip characters when the scale is negative
        if (metrics.scale_x <= 0 or metrics.scale_y <= 0)
            return .{ .pixels = &.{}, .width = 0, .height = 0 };

        const xmin_f: f32 = @floor(metrics.xmin + px);
        const ymin_f: f32 = @floor(metrics.ymin + py);
        const offset_x = metrics.xmin + px - xmin_f;
        const offset_y = metrics.ymin + py - ymin_f;
        const width: u32 = @ceil(metrics.width + offset_x);
        const height: u32 = @ceil(metrics.height + offset_y);

        const m_lines, const v_lines = try f.glyphEdges(gpa, glyph_index, @min(metrics.scale_x, metrics.scale_y));
        defer gpa.free(m_lines);
        defer gpa.free(v_lines);

        const bitmap: []align(8) u8 = try gpa.alignedAlloc(u8, .@"8", width * height);
        const raster = try Raster.init(gpa, bitmap, width, height);
        defer raster.deinit(gpa);

        raster.draw(m_lines, v_lines, metrics.scale_x, metrics.scale_y, offset_x, offset_y);
        raster.fill();

        return .{
            .pixels = bitmap,
            .width = width,
            .height = height,
        };
    }

    pub fn glyphEdges(f: *const Font, gpa: Allocator, glyph_index: u16, scale: f32) !struct { []Edge, []Edge } {
        const vertices = try f.parser.glyphShape(gpa, glyph_index);
        defer gpa.free(vertices);

        if (vertices.len == 0) {
            return .{ &.{}, &.{} };
        }

        const box = f.parser.glyphBox(glyph_index) orelse Box.empty;
        return try Geom.toEdgeList(gpa, vertices, box, scale);
    }

    pub fn codepointGlyphIndex(f: *const Font, codepoint: u21) u16 {
        const index = f.parser.codepointGlyphIndex(codepoint);
        return if (index) |i| i else 0;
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
    x: f32,
    y: f32,
    cx: f32,
    cy: f32,

    pub const Type = enum(u8) { vmove = 1, vline = 2, vquad = 3, _ };
};

pub const GlyphMetrics = struct {
    scale_x: f32,
    scale_y: f32,
    xmin: f32,
    ymin: f32,
    width: f32,
    height: f32,
    advance_width: f32,
    left_side_bearing: f32,
};

pub const GlyphBitmap = struct {
    pixels: []align(8) u8,
    width: u32,
    height: u32,
};

pub const VMetrics = struct {
    ascent: f32,
    descent: f32,
    line_gap: f32,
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
