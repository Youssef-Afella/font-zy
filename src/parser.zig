// TTF Parser
// Responsible for parsing data from the bytes and transforming it
// The only module that touches the raw bytes

const std = @import("std");
const Allocator = std.mem.Allocator;

const Box = @import("font.zig").Box;
const VMetrics = @import("font.zig").VMetrics;
const HMetrics = @import("font.zig").HMetrics;
const Vertex = @import("font.zig").Vertex;

pub const Parser = struct {
    tables: [Tables.count()][]const u8,
    index_map: u32,

    // ---
    // Tables
    // ---

    pub fn init(bytes: []const u8) ParseError!Parser {
        var table_offsets: [Tables.count()]u32 = @splat(0);
        var table_lengths: [Tables.count()]u32 = @splat(0);

        if (bytes.len < 6) return error.EndOfStream;
        const tables_len: u32 = readInt(u16, bytes[4..][0..2]);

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

            if (temp_tables[0] < tables_bytes_start) return error.CorruptedData;
            if (temp_tables[temp_tables.len - 1] >= bytes.len) return error.CorruptedData;

            for (1..temp_tables.len) |i| {
                if (temp_tables[i] == temp_tables[i - 1]) {
                    return error.CorruptedData;
                }
            }

            // We compare against the lengths provided in the file
            for (&tables, table_offsets, table_lengths) |*t, offset, length| {
                var end = bytes.len;
                for (0..temp_tables.len - 1) |i| {
                    if (offset == temp_tables[i]) {
                        end = temp_tables[i + 1];
                    }
                }
                if (end - offset < length) return error.CorruptedData;
                t.* = bytes[offset .. offset + length];
            }
        }

        // Fixed size tables check
        // TODO: Min required size check
        if (tables[Tables.head.int()].len != 54) return error.CorruptedData;
        if (tables[Tables.hhea.int()].len != 36) return error.CorruptedData;

        // Prefetch the index map
        const cmap = tables[Tables.cmap.int()];
        if (cmap.len < 4) return error.EndOfStream;
        const cmap_tables_len: u32 = readInt(u16, cmap[2..][0..2]);

        if (4 + 8 * cmap_tables_len > cmap.len) return error.EndOfStream;

        const PlatformId = enum(u16) { unicode = 0, mac = 1, iso = 2, microsoft = 3 };
        const index_map = im: {
            var i = cmap_tables_len;
            while (i > 0) {
                i -= 1;
                const encoding_record = 4 + 8 * i;
                const platform_id = readInt(u16, cmap[encoding_record..][0..2]);
                const platform_specific_id = readInt(u16, cmap[encoding_record + 2 ..][0..2]);
                const index_map_offset = readInt(u32, cmap[encoding_record + 4 ..][0..4]);

                switch (platform_id) {
                    @backingInt(PlatformId.microsoft) => switch (platform_specific_id) {
                        1, 10 => {
                            break :im index_map_offset;
                        },
                        else => continue,
                    },
                    @backingInt(PlatformId.unicode) => switch (platform_specific_id) {
                        0, 1, 3, 4 => {
                            break :im index_map_offset;
                        },
                        else => continue,
                    },
                    else => continue,
                }
            }
            return error.MissingIndexMap;
        };

        if (index_map >= cmap.len) return error.CorruptedData;

        return .{
            .tables = tables,
            .index_map = index_map,
        };
    }

    // ---
    // Metrics
    // ---

    pub fn unitsPerEm(p: *const Parser) ParseError!u16 {
        // head table size is guaranteed to be 54b
        const head = p.tables[Tables.head.int()];
        const v = readInt(u16, head[18..][0..2]);
        if (v == 0) return error.CorruptedData;
        return v;
    }

    pub fn maxGlyphBox(p: *const Parser) ParseError!Box {
        // head table size is guaranteed to be 54b
        const head = p.tables[Tables.head.int()];
        const box: Box = .{
            .x0 = readInt(i16, head[36..][0..2]),
            .y0 = readInt(i16, head[38..][0..2]),
            .x1 = readInt(i16, head[40..][0..2]),
            .y1 = readInt(i16, head[42..][0..2]),
        };
        return if (box.x1 < box.x0 or box.y1 < box.y0) error.CorruptedData else box;
    }

    pub fn verticalMetrics(p: *const Parser) ParseError!VMetrics {
        // hhea table size is guaranteed to be 36b
        const hhea = p.tables[Tables.hhea.int()];
        const vmetrics: VMetrics = .{
            .ascent = readInt(i16, hhea[4..][0..2]),
            .descent = readInt(i16, hhea[6..][0..2]),
            .line_gap = readInt(i16, hhea[8..][0..2]),
        };

        if (vmetrics.ascent < vmetrics.descent) return error.CorruptedData;
        return vmetrics;
    }

    // ---
    // Cmap
    // ---

    pub fn codepointGlyphIndex(p: *const Parser, codepoint: u21) ?u16 {
        const bytes = p.tables[Tables.cmap.int()][p.index_map..];
        if (bytes.len < 2) return null;

        const format = readInt(u16, bytes[0..2]);
        switch (format) {
            0 => {
                if (codepoint < 256 and bytes.len > 6 + codepoint)
                    return bytes[6 + codepoint];

                return null;
            },
            4 => {
                if (codepoint > 0xFFFF) return null;
                if (bytes.len < 14) return null;

                const seg_count: u32 = readInt(u16, bytes[6..][0..2]) >> 1;
                if (seg_count == 0 or bytes.len < 14 + seg_count * 8 + 2) return null;

                // Binary search of the target segment
                const item: u32 = blk: {
                    var head: u32 = 0;
                    var tail: u32 = seg_count - 1;
                    while (head < tail) {
                        const mid = head + ((tail - head) >> 1);
                        const mid_value = readInt(u16, bytes[14 + mid * 2 ..][0..2]);
                        if (codepoint > mid_value) {
                            head = mid + 1;
                        } else {
                            tail = mid;
                        }
                    }

                    // Testing the final value
                    if (codepoint > readInt(u16, bytes[14 + tail * 2 ..][0..2])) return null;
                    break :blk tail;
                };

                const start = readInt(u16, bytes[14 + seg_count * 2 + 2 + 2 * item ..][0..2]);
                if (codepoint < start) return null;

                const offset = readInt(u16, bytes[14 + seg_count * 6 + 2 + 2 * item ..][0..2]);
                const delta = readInt(u16, bytes[14 + seg_count * 4 + 2 + 2 * item ..][0..2]);
                if (offset == 0) {
                    const c: u16 = @intCast(codepoint);
                    return delta +% c;
                }

                const pos: u32 = @as(u32, offset) + @as(u32, codepoint - start) * 2 + 14 + seg_count * 6 + 2 + 2 * item;
                if (bytes.len < pos + 2) return null;

                const c: u16 = readInt(u16, bytes[pos..][0..2]);
                if (c == 0) return null;
                return delta +% c;
            },
            6 => {
                if (bytes.len < 10) return null;
                const first: u32 = readInt(u16, bytes[6..][0..2]);
                const count: u32 = readInt(u16, bytes[8..][0..2]);

                if (bytes.len < 10 + 2 * count) return null;

                if (codepoint >= first and codepoint < first + count)
                    return readInt(u16, bytes[10 + (codepoint - first) * 2 ..][0..2]);

                return null;
            },
            12, 13 => {
                if (bytes.len < 16) return null;
                const n: u64 = readInt(u32, bytes[12..][0..4]);

                if (bytes.len < 16 + n * 12) return null;

                // Binary search over the groups
                var head: u64 = 0;
                var tail: u64 = n;
                while (head < tail) {
                    const mid = head + ((tail - head) >> 1);
                    const off = 16 + mid * 12;
                    const start_char = readInt(u32, bytes[@truncate(off)..][0..4]);
                    const end_char = readInt(u32, bytes[@truncate(off + 4)..][0..4]);
                    if (codepoint < start_char) {
                        tail = mid;
                    } else if (codepoint > end_char) {
                        head = mid + 1;
                    } else {
                        const start_glyph: u64 = readInt(u32, bytes[@truncate(off + 8)..][0..4]);
                        return @truncate(start_glyph + if (format == 12) @as(u64, codepoint) - @as(u64, start_char) else 0);
                    }
                }
                return null;
            },
            else => {
                return null;
            },
        }
    }

    // ---
    // Glyph
    // ---

    pub fn glyphBox(p: *const Parser, glyph: u16) ?Box {
        const glyf = p.tables[Tables.glyf.int()];
        const offset: u64 = p.glyphOffset(glyph) orelse return null;
        if (glyf.len < offset + 10) return null;

        const box: Box = .{
            .x0 = readInt(i16, glyf[@truncate(offset + 2)..][0..2]),
            .y0 = -@as(i32, readInt(i16, glyf[@truncate(offset + 8)..][0..2])),
            .x1 = readInt(i16, glyf[@truncate(offset + 6)..][0..2]),
            .y1 = -@as(i32, readInt(i16, glyf[@truncate(offset + 4)..][0..2])),
        };
        return if (box.x1 < box.x0 or box.y1 < box.y0) null else box;
    }

    pub fn glyphHorizontalMetrics(p: *const Parser, glyph: u16) ParseError!HMetrics {
        // hhea table size is guaranteed to be 36b
        const hhea = p.tables[Tables.hhea.int()];
        const n: u32 = readInt(u16, hhea[34..][0..2]);
        if (n == 0) return error.CorruptedData;

        const hmtx = p.tables[Tables.hmtx.int()];
        const g: u32 = glyph;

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

    pub fn glyphShape(p: *const Parser, gpa: Allocator, glyph: u16) ParseError![]Vertex {
        var gen: u32 = 0;
        return try p.glyphShapeGen(gpa, glyph, &gen);
    }

    fn glyphShapeGen(p: *const Parser, gpa: Allocator, glyph: u16, gen: *u32) ParseError![]Vertex {
        const max_components = 32; // Hard limit on the number of total components
        if (gen.* > max_components) return error.RecursionOverflow;
        gen.* += 1;

        const glyf = p.tables[Tables.glyf.int()];
        const offset: u64 = p.glyphOffset(glyph) orelse return &.{}; // Glyph with no curves

        if (glyf.len < offset + 2) return error.EndOfStream;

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

                if (bytes.len < cursor + 4) return error.EndOfStream;
                const flags = readCursor(u16, bytes, &cursor);

                const gidx = readCursor(u16, bytes, &cursor);
                if (gidx == glyph) return error.MaliciousData; //Can't reference itself

                if ((flags & 2) != 0) { //ARGS_ARE_XY_VALUES
                    if ((flags & 1) != 0) { //ARG_1_AND_2_ARE_WORDS
                        if (bytes.len < cursor + 4) return error.EndOfStream;
                        mtx[4] = @floatFromInt(readCursor(i16, bytes, &cursor));
                        mtx[5] = @floatFromInt(readCursor(i16, bytes, &cursor));
                    } else {
                        if (bytes.len < cursor + 2) return error.EndOfStream;
                        mtx[4] = @floatFromInt(readCursor(i8, bytes, &cursor));
                        mtx[5] = @floatFromInt(readCursor(i8, bytes, &cursor));
                    }
                } else {
                    //TODO: Handling matching point
                    return error.UnsupportedFeature;
                }

                if ((flags & (1 << 3)) != 0) { //WE_HAVE_A_SCALE
                    if (bytes.len < cursor + 2) return error.EndOfStream;
                    mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                    mtx[1] = 0;
                    mtx[2] = 0;
                    mtx[3] = mtx[0];
                } else if ((flags & (1 << 6)) != 0) { //WE_HAVE_AN_X_AND_Y_SCALE
                    if (bytes.len < cursor + 4) return error.EndOfStream;
                    mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                    mtx[1] = 0;
                    mtx[2] = 0;
                    mtx[3] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                } else if ((flags & (1 << 7)) != 0) { //WE_HAVE_A_TWO_BY_TWO
                    if (bytes.len < cursor + 8) return error.EndOfStream;
                    mtx[0] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                    mtx[1] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                    mtx[2] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                    mtx[3] = @as(f32, @floatFromInt(readCursor(i16, bytes, &cursor))) / 16384.0;
                }

                const m: f32 = @sqrt(mtx[0] * mtx[0] + mtx[1] * mtx[1]);
                const n: f32 = @sqrt(mtx[2] * mtx[2] + mtx[3] * mtx[3]);

                const comp_verts = try p.glyphShapeGen(gpa, gidx, gen);
                defer gpa.free(comp_verts);

                if (comp_verts.len > 0) {
                    for (comp_verts) |*v| {
                        {
                            const x: f32 = @floatFromInt(v.x);
                            const y: f32 = @floatFromInt(v.y);

                            v.x = clampedTrunc(i16, @as(f32, m * (mtx[0] * x + mtx[2] * y + mtx[4])));
                            v.y = clampedTrunc(i16, n * (mtx[1] * x + mtx[3] * y + mtx[5]));
                        }
                        {
                            const x: f32 = @floatFromInt(v.cx);
                            const y: f32 = @floatFromInt(v.cy);
                            v.cx = clampedTrunc(i16, m * (mtx[0] * x + mtx[2] * y + mtx[4]));
                            v.cy = clampedTrunc(i16, n * (mtx[1] * x + mtx[3] * y + mtx[5]));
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

    fn glyphSimple(gpa: Allocator, bytes: []const u8, n_contours: u32) ParseError![]Vertex {
        if (bytes.len < 10 + n_contours * 2 + 2) return error.EndOfStream;

        // Checking if the contour end points are strictly monotonic before doing any work
        var prev: i32 = -1;
        for (0..n_contours) |i| {
            const end: i32 = readInt(u16, bytes[10 + i * 2 ..][0..2]);
            if (end <= prev) return error.CorruptedData;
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
        errdefer gpa.free(vertices);
        const raw_vertices = vertices[2 * n_contours ..]; // Array pushed to the right

        var pointer: u32 = 10 + n_contours * 2 + 2 + n_instructions;
        { // Flags gathering
            var i: u32 = 0;
            while (i < n_points) {
                if (pointer >= bytes.len) return error.EndOfStream;
                const flags = bytes[pointer];
                pointer += 1;

                var repeat: u32 = 1;
                if ((flags & 8) != 0) {
                    if (pointer >= bytes.len) return error.EndOfStream;
                    repeat += bytes[pointer];
                    pointer += 1;
                }
                if (repeat > n_points - i) return error.CorruptedData; // Safety check before repeating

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
                    if (bytes.len < coords + 1) return error.EndOfStream;
                    const dx: i16 = bytes[coords];
                    coords += 1;
                    x += if ((flags & 16) != 0) dx else -dx;
                } else {
                    if ((flags & 16) == 0) {
                        if (bytes.len < coords + 2) return error.EndOfStream;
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
                    if (bytes.len < coords + 1) return error.EndOfStream;
                    const dy: i16 = bytes[coords];
                    coords += 1;
                    y += if ((flags & 32) != 0) dy else -dy;
                } else {
                    if ((flags & 32) == 0) {
                        if (bytes.len < coords + 2) return error.EndOfStream;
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

    fn glyphOffset(p: *const Parser, glyph: u16) ?u32 {
        // head table size is guaranteed to be 54b
        const head = p.tables[Tables.head.int()];
        const index_to_loc_format = readInt(i16, head[50..][0..2]);
        if (index_to_loc_format != 0 and index_to_loc_format != 1) return null;

        const loca = p.tables[Tables.loca.int()];
        const g: u32 = glyph;

        // We compair the current offset with the next offset to know if the glyph data is empty
        const g1: u32, const g2: u32 = if (index_to_loc_format == 0) blk: {
            if (loca.len < g * 2 + 4) return null;
            break :blk .{
                @as(u32, readInt(u16, loca[g * 2 ..][0..2])) * 2,
                @as(u32, readInt(u16, loca[g * 2 + 2 ..][0..2])) * 2,
            };
        } else blk: {
            if (loca.len < g * 4 + 8) return null;
            break :blk .{
                readInt(u32, loca[g * 4 ..][0..4]),
                readInt(u32, loca[g * 4 + 4 ..][0..4]),
            };
        };

        if (g1 >= g2) return null;
        return g1;
    }
};

// ---
// Types
// ---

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

// ---
// Errors
// ---

pub const ParseError = error{
    EndOfStream,
    MissingRequiredTable,
    MissingIndexMap,
    RecursionOverflow,
    CorruptedData,
    MaliciousData,
    UnsupportedFeature,
} || Allocator.Error;

// ---
// Utility functions
// ---
fn clampedTrunc(comptime T: type, val: anytype) T {
    const F = @TypeOf(val);
    comptime {
        if (@typeInfo(T) != .int)
            @compileError("Expected an int target type, found " ++ @typeName(T));
        if (@typeInfo(F) != .float)
            @compileError("Expected a float value, found " ++ @typeName(F));
    }

    const min: F = @floatFromInt(std.math.minInt(T));
    const max: F = @floatFromInt(std.math.maxInt(T));
    return @trunc(@min(max, @max(val, min)));
}
inline fn readInt(comptime T: type, buffer: *const [@divExact(@typeInfo(T).int.bits, 8)]u8) T {
    const v: T = @bitCast(buffer.*);
    return @byteSwap(v);
}
inline fn readCursor(comptime T: type, bytes: []const u8, cursor: *u32) T {
    const result = readInt(T, bytes[cursor.*..][0..@sizeOf(T)]);
    cursor.* += @sizeOf(T);
    return result;
}
