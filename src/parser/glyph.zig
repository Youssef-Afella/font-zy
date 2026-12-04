const std = @import("std");
const Allocator = std.mem.Allocator;

const Font = @import("../font.zig").Font;
const Tables = @import("../font.zig").Tables;
const Box = @import("../font.zig").Box;
const Vertex = @import("../font.zig").Vertex;

pub fn glyphBox(f: *const Font, glyph: u16) ?Box {
    const glyf = f.tables[Tables.glyf.int()];
    const offset: u64 = glyphOffset(f, glyph) orelse return null;
    if (glyf.len < offset + 10) return null;

    const box: Box = .{
        .x0 = readInt(i16, glyf[offset + 2 ..][0..2]),
        .y1 = -readInt(i16, glyf[offset + 4 ..][0..2]),
        .x1 = readInt(i16, glyf[offset + 6 ..][0..2]),
        .y0 = -readInt(i16, glyf[offset + 8 ..][0..2]),
    };
    return if (box.x1 < box.x0 or box.y1 < box.y0) null else box;
}

pub fn glyphShape(f: *const Font, gpa: Allocator, glyph: u16) ![]Vertex {
    var gen: u32 = 0;
    return try glyphShapeGen(f, gpa, glyph, &gen);
}

fn glyphShapeGen(f: *const Font, gpa: Allocator, glyph: u16, gen: *u32) ![]Vertex {
    const max_components = 32; // Hard limit on the number of total components
    if (gen.* > max_components) return &.{};
    gen.* += 1;

    const glyf = f.tables[Tables.glyf.int()];
    const offset: u64 = glyphOffset(f, glyph) orelse return &.{};
    if (glyf.len < offset + 2) return &.{};

    const bytes = glyf[@truncate(offset)..];
    const n_contours_signed = readInt(i16, bytes[0..2]);

    // Simple Glyph
    if (n_contours_signed > 0) {
        return try glyphSimple(gpa, bytes, @intCast(n_contours_signed));
    }
    // Compound Glyph
    else if (n_contours_signed < 0) {
        var vertices: std.ArrayList(Vertex) = .empty;
        defer vertices.deinit(gpa);

        var more = true;

        var cursor: u32 = 10;
        while (more and gen.* <= max_components) {
            var mtx: [6]f32 = .{ 1, 0, 0, 1, 0, 0 };

            if (bytes.len < cursor + 4) return &.{};
            const flags = readCursor(u16, bytes, &cursor);

            const gidx = readCursor(u16, bytes, &cursor);
            if (gidx == glyph) return &.{}; //Can't reference itself

            if ((flags & 2) != 0) { //ARGS_ARE_XY_VALUES
                if ((flags & 1) != 0) { //ARG_1_AND_2_ARE_WORDS
                    if (bytes.len < cursor + 4) return &.{};
                    mtx[4] = @floatFromInt(readCursor(i16, bytes, &cursor));
                    mtx[5] = @floatFromInt(readCursor(i16, bytes, &cursor));
                } else {
                    if (bytes.len < cursor + 2) return &.{};
                    mtx[4] = @floatFromInt(readCursor(i8, bytes, &cursor));
                    mtx[5] = @floatFromInt(readCursor(i8, bytes, &cursor));
                }
            } else {
                //TODO: Handling matching point
                // For now we just drop the whole glyph
                return &.{};
            }

            if ((flags & (1 << 3)) != 0) { //WE_HAVE_A_SCALE
                if (bytes.len < cursor + 2) return &.{};
                mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                mtx[1] = 0;
                mtx[2] = 0;
                mtx[3] = mtx[0];
            } else if ((flags & (1 << 6)) != 0) { //WE_HAVE_AN_X_AND_Y_SCALE
                if (bytes.len < cursor + 4) return &.{};
                mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                mtx[1] = 0;
                mtx[2] = 0;
                mtx[3] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
            } else if ((flags & (1 << 7)) != 0) { //WE_HAVE_A_TWO_BY_TWO
                if (bytes.len < cursor + 8) return &.{};
                mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                mtx[1] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                mtx[2] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                mtx[3] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
            }

            const m: f32 = @sqrt(mtx[0] * mtx[0] + mtx[1] * mtx[1]);
            const n: f32 = @sqrt(mtx[2] * mtx[2] + mtx[3] * mtx[3]);

            const comp_verts = try glyphShapeGen(f, gpa, gidx, gen);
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

        return vertices.toOwnedSlice(gpa);
    }
    return &.{};
}

fn glyphSimple(gpa: Allocator, bytes: []const u8, n_contours: u32) ![]Vertex {
    if (bytes.len < 10 + n_contours * 2 + 2) return &.{};

    // Checking if the contour end points are strictly monotonic before doing any work
    var prev: i32 = -1;
    for (0..n_contours) |i| {
        const end: i32 = readInt(u16, bytes[10 + i * 2 ..][0..2]);
        if (end <= prev) return &.{};
        prev = end;
    }

    const n_points: u32 = 1 + readInt(u16, bytes[10 + n_contours * 2 - 2 ..][0..2]);
    const n_instructions: u32 = readInt(u16, bytes[10 + n_contours * 2 ..][0..2]);

    // stb-inspired trick to use only one buffer :
    // We allocate one buffer with a loose bound of how many vertices we might need.
    // On our first pass, we add items to the right extent of the buffer (total count is n_point).
    // Then in the second pass (when we convert them to our format), we add them from the beginning of the array.
    // Yes this is effectively aliasing but since we already know the worst case scenario (we add at max two new points per contour)
    // it's safe and they never collide.
    const vertices = try gpa.alloc(Vertex, n_points + 2 * n_contours);
    const raw_vertices = vertices[2 * n_contours ..]; // Array pushed to the right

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
                raw_vertices[i].t = @fromBackingInt(flags);
                i += 1;
            }
        }
    }

    var coords = pointer; // Should point at the start of the x coords array

    { // X coords
        var x: i32 = 0;
        for (0..n_points) |i| {
            const flags = @backingInt(raw_vertices[i].t);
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
            raw_vertices[i].x = @truncate(x);
        }
    }

    { // Y coords
        var y: i32 = 0;
        for (0..n_points) |i| {
            const flags = @backingInt(raw_vertices[i].t);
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
            raw_vertices[i].y = @truncate(y);
        }
    }

    // Converting vertices to our format
    var n_vertices: u32 = 0;
    var contour_start: u32 = 0;
    for (0..n_contours) |i| {
        const contour_end: u32 = readInt(u16, bytes[10 + i * 2 ..][0..2]);
        if (contour_end < contour_start + 2) { // Checking if there is at least 3 points in the contour to make a surface
            contour_start = contour_end + 1;
            continue;
        }

        const start_flags = @backingInt(raw_vertices[contour_start].t);
        const start_x: i32 = raw_vertices[contour_start].x;
        const start_y: i32 = raw_vertices[contour_start].y;
        const start_is_off = (start_flags & 1) == 0;

        var first_on_curve_x: i32 = 0;
        var first_on_curve_y: i32 = 0;
        { // Handling the first point
            if (start_is_off) {
                if ((@backingInt(raw_vertices[contour_start + 1].t) & 1) == 0) {
                    first_on_curve_x = (start_x + raw_vertices[contour_start + 1].x) >> 1;
                    first_on_curve_y = (start_y + raw_vertices[contour_start + 1].y) >> 1;
                } else {
                    first_on_curve_x = raw_vertices[contour_start + 1].x;
                    first_on_curve_y = raw_vertices[contour_start + 1].y;
                }
            } else {
                first_on_curve_x = start_x;
                first_on_curve_y = start_y;
            }
            vertices[n_vertices].set(.vmove, first_on_curve_x, first_on_curve_y, 0, 0);
            n_vertices += 1;
        }

        // Processing other points
        var cx: i32 = 0;
        var cy: i32 = 0;
        var was_off: bool = false;
        for (contour_start + 1..contour_end + 1) |j| {
            const flags = @backingInt(raw_vertices[j].t);
            const x: i32 = raw_vertices[j].x;
            const y: i32 = raw_vertices[j].y;
            const is_off = (flags & 1) == 0;

            if (is_off) {
                if (was_off) {
                    vertices[n_vertices].set(.vquad, (cx + x) >> 1, (cy + y) >> 1, cx, cy);
                    n_vertices += 1;
                }
                cx = x;
                cy = y;
            } else {
                if (was_off)
                    vertices[n_vertices].set(.vquad, x, y, cx, cy)
                else
                    vertices[n_vertices].set(.vline, x, y, 0, 0);
                n_vertices += 1;
            }

            was_off = is_off;
        }

        { // Closing the contour
            if (start_is_off) {
                if (was_off) {
                    vertices[n_vertices].set(.vquad, (cx + start_x) >> 1, (cy + start_y) >> 1, cx, cy);
                    n_vertices += 1;
                }
                vertices[n_vertices].set(.vquad, first_on_curve_x, first_on_curve_y, start_x, start_y);
                n_vertices += 1;
            } else {
                if (was_off) {
                    vertices[n_vertices].set(.vquad, first_on_curve_x, first_on_curve_y, cx, cy);
                    n_vertices += 1;
                } else {
                    vertices[n_vertices].set(.vline, first_on_curve_x, first_on_curve_y, 0, 0);
                    n_vertices += 1;
                }
            }
        }

        contour_start = contour_end + 1;
    }

    return try gpa.realloc(vertices, n_vertices);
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
fn readCursor(comptime T: type, bytes: []const u8, cursor: *u32) T {
    const result = readInt(T, bytes[cursor.*..][0..@sizeOf(T)]);
    cursor.* += @sizeOf(T);
    return result;
}
