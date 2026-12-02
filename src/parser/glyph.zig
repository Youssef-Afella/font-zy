const std = @import("std");
const Allocator = std.mem.Allocator;

const Font = @import("../font.zig").Font;
const Tables = @import("../font.zig").Tables;
const Box = @import("../font.zig").Box;
const Vertex = @import("../font.zig").Vertex;

pub fn glyphBox(f: *const Font, glyph: u16) ?Box {
    const glyf = f.tables[Tables.glyf.int()];
    const offset = glyphOffset(f, glyph) orelse return null;
    if (glyf.len < offset + 10) return null;

    return .{
        .x0 = readInt(i16, glyf[offset + 2 ..][0..2]),
        .y1 = -readInt(i16, glyf[offset + 4 ..][0..2]),
        .x1 = readInt(i16, glyf[offset + 6 ..][0..2]),
        .y0 = -readInt(i16, glyf[offset + 8 ..][0..2]),
    };
}

pub fn glyphShape(f: *const Font, gpa: Allocator, glyph: u16) ![]Vertex {
    const glyf = f.tables[Tables.glyf.int()];
    const offset: u64 = glyphOffset(f, glyph) orelse return &.{};
    if (glyf.len < offset + 2) return &.{};

    const bytes = glyf[@truncate(offset)..];
    const n_contours_signed = readInt(i16, bytes[0..2]);

    var vertices: std.ArrayList(Vertex) = .empty;
    defer vertices.deinit(gpa);

    if (n_contours_signed > 0) {
        const n_contours: u32 = @intCast(n_contours_signed);
        if (bytes.len < 10 + n_contours * 2 + 2) return &.{};

        { // Checking if the end points are strictly increasing
            var last = readInt(u16, bytes[10..][0..2]);
            for (1..n_contours) |i| {
                const current = readInt(u16, bytes[10 + i * 2 ..][0..2]);
                if (last >= current) return &.{};
                last = current;
            }
        }

        const n_points: u32 = 1 + readInt(u16, bytes[10 + n_contours * 2 - 2 ..][0..2]);
        const n_instructions: u32 = readInt(u16, bytes[10 + n_contours * 2 ..][0..2]);

        // A loose bound on how many vertices we might need
        try vertices.resize(gpa, n_points + 2 * n_contours);

        var pointer: u32 = 10 + n_contours * 2 + 2 + n_instructions;
        { // Flags gathering
            var i: u32 = 0;
            while (i < n_points) {
                if (pointer >= bytes.len) return &.{};
                const flags = bytes[pointer];
                pointer += 1;

                var repeat: u32 = 1;
                if ((flags & 8) != 0) {
                    if (pointer >= bytes.len) return &.{};
                    repeat += bytes[pointer];
                    pointer += 1;
                }
                if (repeat > n_points - i) return &.{}; // Safety check before repeating

                for (0..repeat) |_| {
                    vertices.items[i].t = @fromBackingInt(flags);
                    i += 1;
                }
            }
        }

        var coords = pointer; // Should point at the start of the x coords array

        { // X coords
            var x: i32 = 0;
            for (0..n_points) |i| {
                const flags = @backingInt(vertices.items[i].t);
                if ((flags & 2) != 0) {
                    if (bytes.len < coords + 1) return &.{};
                    const dx: i16 = bytes[coords];
                    coords += 1;
                    x += if ((flags & 16) != 0) dx else -dx;
                } else {
                    if ((flags & 16) == 0) {
                        if (bytes.len < coords + 2) return &.{};
                        x += readInt(i16, bytes[coords..][0..2]);
                        coords += 2;
                    }
                }
                vertices.items[i].x = @truncate(x);
            }
        }

        { // Y coords
            var y: i32 = 0;
            for (0..n_points) |i| {
                const flags = @backingInt(vertices.items[i].t);
                if ((flags & 4) != 0) {
                    if (bytes.len < coords + 1) return &.{};
                    const dy: i16 = bytes[coords];
                    coords += 1;
                    y += if ((flags & 32) != 0) dy else -dy;
                } else {
                    if ((flags & 32) == 0) {
                        if (bytes.len < coords + 2) return &.{};
                        y += readInt(i16, bytes[coords..][0..2]);
                        coords += 2;
                    }
                }
                vertices.items[i].y = @truncate(y);
            }
        }

        var next_move: i32 = 0;
        var num_vertices: u32 = 0;
        var sx: i32 = 0;
        var sy: i32 = 0;
        var cx: i32 = 0;
        var cy: i32 = 0;
        var scx: i32 = 0;
        var scy: i32 = 0;
        var i: u32 = 0;
        var j: u32 = 0;
        var start_off: bool = false;
        var was_off: bool = false;

        while (i < n_points) : (i += 1) {
            const flags = @backingInt(vertices.items[i].t);
            const x: i32 = @intCast(vertices.items[i].x);
            const y: i32 = @intCast(vertices.items[i].y);

            if (next_move == i) {
                if (i != 0)
                    num_vertices = closeShape(vertices.items, num_vertices, was_off, start_off, sx, sy, scx, scy, cx, cy);

                start_off = (flags & 1) == 0;
                if (start_off) {
                    scx = x;
                    scy = y;
                    if ((@backingInt(vertices.items[i + 1].t) & 1) == 0) {
                        sx = (x + vertices.items[i + 1].x) >> 1;
                        sy = (y + vertices.items[i + 1].y) >> 1;
                    } else {
                        sx = vertices.items[i + 1].x;
                        sy = vertices.items[i + 1].y;
                        i += 1;
                    }
                } else {
                    sx = x;
                    sy = y;
                }
                vertices.items[num_vertices].set(.vmove, sx, sy, 0, 0);
                num_vertices += 1;
                was_off = false;
                next_move = 1 + readInt(u16, bytes[10 + j * 2 ..][0..2]);
                j += 1;
            } else {
                if ((flags & 1) == 0) {
                    if (was_off) {
                        vertices.items[num_vertices].set(.vquad, (cx + x) >> 1, (cy + y) >> 1, cx, cy);
                        num_vertices += 1;
                    }
                    cx = x;
                    cy = y;
                    was_off = true;
                } else {
                    if (was_off)
                        vertices.items[num_vertices].set(.vquad, x, y, cx, cy)
                    else
                        vertices.items[num_vertices].set(.vline, x, y, 0, 0);
                    num_vertices += 1;
                    was_off = false;
                }
            }
        }
        num_vertices = closeShape(vertices.items, num_vertices, was_off, start_off, sx, sy, scx, scy, cx, cy);
        vertices.shrinkRetainingCapacity(num_vertices);
    } else if (n_contours_signed < 0) {
        var more = true;
        var comp: u32 = 10;
        while (more) {
            var mtx: [6]f32 = .{ 1, 0, 0, 1, 0, 0 };

            const flags = readCursor(u16, bytes, &comp);
            const gidx = readCursor(u16, bytes, &comp);

            if ((flags & 2) != 0) {
                if ((flags & 1) != 0) {
                    mtx[4] = @floatFromInt(readCursor(i16, bytes, &comp));
                    mtx[5] = @floatFromInt(readCursor(i16, bytes, &comp));
                } else {
                    mtx[4] = @floatFromInt(readCursor(i8, bytes, &comp));
                    mtx[5] = @floatFromInt(readCursor(i8, bytes, &comp));
                }
            }

            if ((flags & (1 << 3)) != 0) {
                mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &comp))) / 16384.0;
                mtx[1] = 0;
                mtx[2] = 0;
                mtx[3] = mtx[0];
            } else if ((flags & (1 << 6)) != 0) {
                mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &comp))) / 16384.0;
                mtx[1] = 0;
                mtx[2] = 0;
                mtx[3] = @as(f32, @floatFromInt(readCursor(i16, bytes, &comp))) / 16384.0;
            } else if ((flags & (1 << 7)) != 0) {
                mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &comp))) / 16384.0;
                mtx[1] = @as(f32, @floatFromInt(readCursor(i16, bytes, &comp))) / 16384.0;
                mtx[2] = @as(f32, @floatFromInt(readCursor(i16, bytes, &comp))) / 16384.0;
                mtx[3] = @as(f32, @floatFromInt(readCursor(i16, bytes, &comp))) / 16384.0;
            }

            const m: f32 = @sqrt(mtx[0] * mtx[0] + mtx[1] * mtx[1]);
            const n: f32 = @sqrt(mtx[2] * mtx[2] + mtx[3] * mtx[3]);

            const comp_verts = try glyphShape(f, gpa, gidx);
            defer gpa.free(comp_verts);
            if (comp_verts.len > 0) {
                for (comp_verts) |*v| {
                    {
                        const x: f32 = @floatFromInt(v.x);
                        const y: f32 = @floatFromInt(v.y);
                        v.x = @trunc(m * (mtx[0] * x + mtx[2] * y + mtx[4]));
                        v.y = @trunc(n * (mtx[1] * x + mtx[3] * y + mtx[5]));
                    }
                    {
                        const x: f32 = @floatFromInt(v.cx);
                        const y: f32 = @floatFromInt(v.cy);
                        v.cx = @trunc(m * (mtx[0] * x + mtx[2] * y + mtx[4]));
                        v.cy = @trunc(n * (mtx[1] * x + mtx[3] * y + mtx[5]));
                    }
                }
                try vertices.appendSlice(gpa, comp_verts);
            }
            more = (flags & (1 << 5)) != 0;
        }
    }
    return vertices.toOwnedSlice(gpa);
}

fn closeShape(vertices: []Vertex, vertices_len_start: u32, was_off: bool, start_off: bool, sx: i32, sy: i32, scx: i32, scy: i32, cx: i32, cy: i32) u32 {
    var vertices_len = vertices_len_start;
    if (start_off) {
        if (was_off) {
            vertices[vertices_len].set(.vquad, (cx + scx) >> 1, (cy + scy) >> 1, cx, cy);
            vertices_len += 1;
        }
        vertices[vertices_len].set(.vquad, sx, sy, scx, scy);
        vertices_len += 1;
    } else {
        if (was_off) {
            vertices[vertices_len].set(.vquad, sx, sy, cx, cy);
            vertices_len += 1;
        } else {
            vertices[vertices_len].set(.vline, sx, sy, 0, 0);
            vertices_len += 1;
        }
    }
    return vertices_len;
}

fn glyphOffset(f: *const Font, glyph: u16) ?u32 {
    // head table size is guaranteed to be 54b
    const head = f.tables[Tables.head.int()];
    const index_to_loc_format = readInt(i16, head[50..][0..2]);
    if (index_to_loc_format != 0 and index_to_loc_format != 1) return null;

    const loca = f.tables[Tables.loca.int()];
    var g1: u32, var g2: u32 = .{ undefined, undefined };

    // We compair the current offset with the next offset to know if the glyph data is empty
    const g: u32 = glyph;
    if (index_to_loc_format == 0) {
        if (loca.len < g * 2 + 4) return null;
        g1 = @as(u32, readInt(u16, loca[g * 2 ..][0..2])) * 2;
        g2 = @as(u32, readInt(u16, loca[g * 2 + 2 ..][0..2])) * 2;
    } else {
        if (loca.len < g * 4 + 8) return null;
        g1 = readInt(u32, loca[g * 4 ..][0..4]);
        g2 = readInt(u32, loca[g * 4 + 4 ..][0..4]);
    }

    if (g1 >= g2) return null;
    return g1;
}

const readInt = @import("../font.zig").readInt;
const readCursor = @import("../font.zig").readCursor;
