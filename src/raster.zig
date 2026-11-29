const std = @import("std");

const Edge = @import("font.zig").Edge;
const GlyphMetrics = @import("font.zig").GlyphMetrics;

pub const Raster = struct {
    bitmap: []u8,
    width: u32,
    height: u32,

    a: []f32,
    b: []u8,
    w: u32,

    pub fn init(bitmap: []u8, areas: []f32, flags: []u8, width: u32, height: u32, safe_width: u32) Raster {
        @memset(flags, 0);

        return .{
            .bitmap = bitmap,
            .width = width,
            .height = height,
            .a = areas,
            .b = flags,
            .w = safe_width,
        };
    }

    pub inline fn draw(r: *Raster, m_lines: []Edge, v_lines: []Edge, metrics: *const GlyphMetrics) void {
        for (v_lines) |line| {
            const x0 = line.x0 * metrics.scale_x + metrics.offset_x;
            const y0 = line.y0 * metrics.scale_y + metrics.offset_y;
            const y1 = line.y1 * metrics.scale_y + metrics.offset_y;
            r.drawVLine(x0, y0, y1);
        }

        for (m_lines) |line| {
            const x0 = line.x0 * metrics.scale_x + metrics.offset_x;
            const y0 = line.y0 * metrics.scale_y + metrics.offset_y;
            const x1 = line.x1 * metrics.scale_x + metrics.offset_x;
            const y1 = line.y1 * metrics.scale_y + metrics.offset_y;

            r.drawMLine(x0, y0, x1, y1);
        }
    }

    pub inline fn fill(r: *Raster) void {
        const stride = u64;
        const stride_len = @sizeOf(stride);
        const stride_mask = std.math.maxInt(stride) / 0xFF;
        const len = r.width & ~@as(usize, stride_len - 1);

        for (0..r.height) |y| {
            const a_row = y * r.w;
            const b_row = y * r.width;

            var acc: f32 = 0.0;
            var k: u32 = 0;

            while (k < len) : (k += stride_len) {
                const p: *align(1) stride = @ptrCast(r.b[a_row + k ..].ptr);
                const mask: stride = p.*;

                if (mask == 0) {
                    const v: u8 = @trunc(@max(0.0, @min(acc * 255.9, 255.0)));
                    const bitmap: *align(1) stride = @ptrCast(r.bitmap[b_row + k ..].ptr);
                    bitmap.* = @as(stride, v) * stride_mask;
                } else {
                    inline for (0..stride_len) |i| {
                        if (r.b[a_row + k + i] != 0) {
                            acc += r.a[a_row + k + i];
                        }
                        r.bitmap[b_row + k + i] = @trunc(@max(0.0, @min(acc * 255.9, 255.0)));
                    }
                }
            }

            while (k < r.width) : (k += 1) {
                if (r.b[a_row + k] != 0) {
                    acc += r.a[a_row + k];
                }
                r.bitmap[b_row + k] = @trunc(@max(0.0, @min(acc * 255.9, 255.0)));
            }
        }
    }

    inline fn add(r: *Raster, i: usize, v0: f32, v1: f32) void {
        const flag0 = r.b[i];
        const flag1 = r.b[i + 1];

        if (flag0 == 0) {
            r.a[i] = v0;
            r.b[i] = 255;
        } else {
            r.a[i] += v0;
        }

        if (flag1 == 0) {
            r.a[i + 1] = v1;
            r.b[i + 1] = 255;
        } else {
            r.a[i + 1] += v1;
        }
    }

    inline fn drawVLine(r: *Raster, x0: f32, y0: f32, y1: f32) void {
        const w: i32 = @intCast(r.w);
        const x0f: f32 = @trunc(x0);
        const y0f: f32 = @trunc(y0);

        const dy = y1 - y0;

        var sy: i32 = undefined;
        var sy_f: f32 = undefined;
        var plane_y: f32 = undefined;

        if (dy < 0.0) {
            sy = -w;
            sy_f = -1.0;
            plane_y = y0f - y0;
        } else {
            sy = w;
            sy_f = 1.0;
            plane_y = y0f - y0 + 1;
        }

        const x0i: i32 = @trunc(x0);
        const y0i: i32 = @trunc(y0);
        const y1i: i32 = @trunc(y1 - sy_f * 0.0001);
        var iter: u32 = @abs(y0i - y1i);

        const x: f32 = x0 - x0f;
        var y: f32 = 0;
        var i: i32 = x0i + y0i * w;

        while (iter > 0) : (iter -= 1) {
            const prev_i = i;
            const prev_y = y;

            y = plane_y;
            i += sy;
            plane_y += sy_f;

            const height = y - prev_y;
            const left = x * height;
            r.add(@intCast(prev_i), height - left, left);
        }

        const height = dy - y;
        const left = x * height;
        r.add(@intCast(i), height - left, left);
    }

    inline fn drawMLine(r: *Raster, x0: f32, y0: f32, x1: f32, y1: f32) void {
        const w: i32 = @intCast(r.w);
        const x0f: f32 = @trunc(x0);
        const y0f: f32 = @trunc(y0);

        const dx = (x1 - x0) * 0.5;
        const dy = y1 - y0;
        var px = x0f - x0;

        var sx: i32 = undefined;
        var sx_f: f32 = undefined;
        var sx_hf: f32 = undefined;
        var idx: f32 = undefined;
        var plane_x: f32 = undefined;
        var tx: f32 = undefined;

        if (dx < 0.0) {
            sx = -1;
            sx_f = -1.0;
            sx_hf = -0.5;
            plane_x = px;
            idx = -0.5 / dx;
            tx = -plane_x * idx;
        } else {
            sx = 1;
            sx_f = 1.0;
            sx_hf = 0.5;
            plane_x = px + 1;
            idx = 0.5 / dx;
            tx = plane_x * idx;
        }

        var sy: i32 = undefined;
        var sy_f: f32 = undefined;
        var idy: f32 = undefined;
        var plane_y: f32 = undefined;
        var ty: f32 = undefined;

        if (dy < 0.0) {
            sy = -w;
            sy_f = -1.0;
            idy = -1.0 / dy;
            plane_y = y0f - y0;
            ty = -plane_y * idy;
        } else {
            sy = w;
            sy_f = 1.0;
            idy = 1.0 / dy;
            plane_y = y0f - y0 + 1;
            ty = plane_y * idy;
        }

        const x0i: i32 = @trunc(x0);
        const y0i: i32 = @trunc(y0);
        const x1i: i32 = @trunc(x1 - sx_f * 0.0001);
        const y1i: i32 = @trunc(y1 - sy_f * 0.0001);
        var iter = @abs(x1i - x0i) + @abs(y1i - y0i);

        plane_x *= 0.5;
        var x: f32 = 0;
        var y: f32 = 0;
        var i: i32 = x0i + y0i * w;

        while (iter > 0) : (iter -= 1) {
            const prev_i = i;
            const prev_x = x;
            const prev_y = y;
            const prev_px = px;

            if (tx < ty) {
                x = plane_x;
                y = tx * dy;
                tx += idx;
                i += sx;
                px += sx_f;
                plane_x += sx_hf;
            } else {
                x = ty * dx;
                y = plane_y;
                ty += idy;
                i += sy;
                plane_y += sy_f;
            }

            const height = y - prev_y;
            const left = (x + prev_x - prev_px) * height;
            r.add(@intCast(prev_i), height - left, left);
        }

        const height = dy - y;
        const left = (dx + x - px) * height;
        r.add(@intCast(i), height - left, left);
    }
};
