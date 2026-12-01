const Font = @import("../font.zig").Font;
const Tables = @import("../font.zig").Tables;
//TODO: delete this
const std = @import("std");

pub fn characterToGlyphIndex(f: *const Font, codepoint: u21) ?u31 {
    const bytes = f.tables[Tables.cmap.int()][f.index_map..];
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

            const seg_count: usize = readInt(u16, bytes[6..][0..2]) >> 1;
            if (seg_count == 0 or bytes.len < 14 + seg_count * 8 + 2) return null;

            // Binary search of the target segment
            const item: usize = blk: {
                var head: usize = 0;
                var tail: usize = seg_count - 1;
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
                if (tail != 0) {
                    // Checking also against the previous segement
                    if (codepoint <= readInt(u16, bytes[14 + (tail - 1) * 2 ..][0..2])) return null;
                }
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

            const pos: usize = @as(usize, offset) + @as(usize, codepoint - start) * 2 + 14 + seg_count * 6 + 2 + 2 * item;
            if (bytes.len < pos + 2) return null;

            const c: u16 = readInt(u16, bytes[pos..][0..2]);
            if (c == 0) return null;
            return delta +% c;
        },
        6 => {
            if (bytes.len < 10) return null;
            const first: usize = readInt(u16, bytes[6..][0..2]);
            const count: usize = readInt(u16, bytes[8..][0..2]);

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
                const start_char = readInt(u32, bytes[off..][0..4]);
                const end_char = readInt(u32, bytes[off + 4 ..][0..4]);
                if (codepoint < start_char) {
                    tail = mid;
                } else if (codepoint > end_char) {
                    head = mid + 1;
                } else {
                    const start_glyph: u64 = readInt(u32, bytes[off + 8 ..][0..4]);
                    return @truncate(start_glyph + if (format == 12) codepoint - start_char else 0);
                }
            }
            return null;
        },
        else => {
            return null;
        },
    }
}

const readInt = @import("../font.zig").readInt;
