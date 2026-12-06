const std = @import("std");
const builtin = @import("builtin");

// Runtime safety checks are only enabled in debug builds.
// Enabling them in safe builds have some performance cost but if you are comfortable paying it set the bool below to always true.
const runtime_safety = builtin.mode == .debug;

const Allocator = std.mem.Allocator;
const Edge = @import("font.zig").Edge;

pub const Raster = struct {
    bitmap: []align(8) u8,
    a: []align(8) f32,
    b: []align(8) u8,
    w: u32,
    p: u32,

    pub fn init(gpa: Allocator, bitmap: []align(8) u8, width: u32, height: u32) !Raster {
        @setRuntimeSafety(runtime_safety);

        // When drawing lines, float precision can cause some problems that makes the raster go out of bound of the bitmap
        // Luckly though, we are not drawing to the bitmap directly we have separate buffers for processing
        // We can just over allocate since we already know the worst case scenario (-1 or width+1 for X, -1 or height+1 for Y)
        // Positive cases need no extra handling while negatives force us to always offset any write operations by our "padding"
        const padding: u32 = @as(u32, @ceil(@as(f32, @floatFromInt(width + 1)) / 8.0)) * 8;
        const areas: []align(8) f32 = try gpa.alignedAlloc(f32, .@"8", (width + 1) * (height + 1) + padding);
        const flags: []align(8) u8 = try gpa.alignedAlloc(u8, .@"8", (width + 1) * (height + 1) + padding);
        @memset(flags, 0);

        return .{
            .bitmap = bitmap,
            .w = width,
            .a = areas,
            .b = flags,
            .p = padding,
        };
    }

    pub fn deinit(noalias r: *const Raster, gpa: Allocator) void {
        gpa.free(r.a);
        gpa.free(r.b);
    }

    pub fn draw(noalias r: *const Raster, m_lines: []Edge, v_lines: []Edge, scale_x: f32, scale_y: f32, offset_x: f32, offset_y: f32) void {
        @setRuntimeSafety(runtime_safety);

        for (v_lines) |line| {
            const x0 = line.x0 * scale_x + offset_x;
            const y0 = line.y0 * scale_y + offset_y;
            const y1 = line.y1 * scale_y + offset_y;
            r.drawVLine(x0, y0, y1);
        }

        for (m_lines) |line| {
            const x0 = line.x0 * scale_x + offset_x;
            const y0 = line.y0 * scale_y + offset_y;
            const x1 = line.x1 * scale_x + offset_x;
            const y1 = line.y1 * scale_y + offset_y;
            r.drawMLine(x0, y0, x1, y1);
        }
    }

    pub inline fn fill(noalias r: *const Raster) void {
        @setRuntimeSafety(runtime_safety);

        const len = r.bitmap.len >> 3;
        const a: [*]align(8) f32 = @ptrCast(@alignCast(r.a.ptr + r.p));
        const b: [*]align(8) u8 = @ptrCast(@alignCast(r.b.ptr + r.p));

        var acc: f32 = 0.0;
        var i: u32 = 0;
        var j: u32 = 0;

        while (i < len) : ({
            i += 1;
            j += 8;
        }) {
            const p: [*]u64 = @ptrCast(b);

            if (p[i] == 0) {
                const v: u8 = @trunc(@min(@abs(acc * 255.9), 255));
                const bitmap: [*]u64 = @ptrCast(r.bitmap.ptr);
                bitmap[i] = @as(u64, v) * 0x0101010101010101;
            } else {
                inline for (0..8) |k| {
                    if (b[j + k] != 0) {
                        acc += a[j + k];
                    }
                    r.bitmap[j + k] = @trunc(@min(@abs(acc * 255.9), 255));
                }
            }
        }

        for (j..r.bitmap.len) |k| {
            if (b[k] != 0) {
                acc += a[k];
            }
            r.bitmap[k] = @trunc(@min(@abs(acc * 255.9), 255));
        }
    }

    inline fn add(noalias r: *const Raster, i: usize, v0: f32, v1: f32) void {
        @setRuntimeSafety(runtime_safety);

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

    inline fn drawVLine(noalias r: *const Raster, x0: f32, y0: f32, y1: f32) void {
        @setRuntimeSafety(runtime_safety);

        const w: i32 = @intCast(r.w);
        const p: i32 = @intCast(r.p);
        const x0i: i32 = @trunc(x0);
        const x0f: f32 = @trunc(x0);
        const y0i: i32 = @trunc(y0);
        const y0f: f32 = @trunc(y0);
        const y1i: i32 = @trunc(y1);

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

        const x: f32 = x0 - x0f;
        var y: f32 = 0;
        var i: i32 = y0i * w + x0i + p;
        var iter: u32 = @abs(y0i - y1i);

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

    inline fn drawMLine(noalias r: *const Raster, x0: f32, y0: f32, x1: f32, y1: f32) void {
        @setRuntimeSafety(runtime_safety);

        const w: i32 = @intCast(r.w);
        const p: i32 = @intCast(r.p);
        const x0i: i32 = @trunc(x0);
        const x0f: f32 = @trunc(x0);
        const y0i: i32 = @trunc(y0);
        const y0f: f32 = @trunc(y0);
        const x1i: i32 = @trunc(x1);
        const y1i: i32 = @trunc(y1);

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

        plane_x *= 0.5;
        var x: f32 = 0;
        var y: f32 = 0;
        var i: i32 = y0i * w + x0i + p;
        var iter = @abs(x1i - x0i) + @abs(y1i - y0i);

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
