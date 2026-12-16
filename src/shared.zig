// Constants.
pub const MIDDLE_C: u31 = 261;
pub const TREBLE_C: u32 = 523;
pub const MAX_CONTROLLER_COUNT: u8 = 5;
pub const HIT_POINT_SUB_COUNT = 4;
pub const BITMAP_BYTES_PER_PIXEL = 4;
pub const NORMAL_TEXTURE_COUNT = 256;
pub const SPECIAL_TEXTURE_COUNT = 16;
pub const TEXTURE_TRANSFER_BUFFER_SIZE = 128 * 1024 * 1024;

pub const math = @import("math.zig");
pub const png = @import("png.zig");
pub const types = @import("types.zig");
pub const stream = @import("stream.zig");
pub const intrinsics = @import("intrinsics.zig");
pub const tokenizer = @import("tokenizer.zig");
pub const memory = @import("memory.zig");
const world = @import("world.zig");
const world_mode = @import("world_mode.zig");
const brains = @import("brains.zig");
const renderer = @import("renderer.zig");
pub const file_formats = @import("file_formats.zig");
pub const file_formats_v0 = @import("file_formats_v0.zig");
pub const asset = @import("asset.zig");
pub const image = @import("image.zig");
pub const simd = @import("simd.zig");
pub const random = @import("random.zig");
pub const lighting = @import("lighting.zig");
pub const light_atlas = @import("light_atlas.zig");
pub const sampling_spheres = @import("sampling_spheres_generated.zig");
const audio = @import("audio.zig");
const cutscene = @import("cutscene.zig");
const debug = @import("debug.zig");
const debug_interface = @import("debug_interface.zig");
const dev_ui = @import("dev_ui.zig");
const in_game_editor = @import("in_game_editor.zig");
const std = @import("std");

// Types.
const Vector2 = math.Vector2;
const Color3 = math.Color3;
const Color = math.Color;
const Buffer = types.Buffer;
const String = types.String;
const Assets = asset.Assets;
const BitmapId = file_formats.BitmapId;
const RenderCommands = renderer.RenderCommands;
const PlayingSound = audio.PlayingSound;
const DebugTable = debug_interface.DebugTable;
const BrainId = brains.BrainId;
const MemoryArena = memory.MemoryArena;
const MemoryIndex = memory.MemoryIndex;
const TemporaryMemory = memory.TemporaryMemory;
const DevUI = dev_ui.DevUI;

// Build options.
pub const DEBUG = @import("builtin").mode == std.builtin.OptimizeMode.Debug;
pub const INTERNAL = @import("build_options").internal;
pub const SLOW = @import("build_options").slow;

pub fn dlistInit(sentinel: anytype) void {
    sentinel.next = sentinel;
    sentinel.prev = sentinel;
}

pub fn dlistInsert(sentinel: anytype, element: anytype) void {
    element.next = sentinel.next;
    element.prev = sentinel.prev;
    element.next.?.prev = element;
    element.prev.?.next = element;
}

pub fn dlistInsertLast(sentinel: anytype, element: anytype) void {
    element.next = sentinel;
    element.prev = sentinel.prev;
    element.next.?.prev = element;
    element.prev.?.next = element;
}

pub fn dlistRemove(element: anytype) void {
    if (element.next != null) {
        element.next.?.prev = element.prev;
        element.prev.?.next = element.next;
    }
    element.next = null;
    element.prev = null;
}

pub fn dlistIsEmpty(sentinel: anytype) bool {
    return sentinel.next == sentinel;
}

pub fn shortTypeName(comptime T: type) []const u8 {
    const full_type_name = @typeName(T);
    comptime var last_dot: usize = 0;
    comptime for (full_type_name, 0..) |c, i| {
        if (c == '.') {
            last_dot = i + 1;
        }
    };
    return full_type_name[last_dot..];
}

pub fn copy(size: MemoryIndex, source_init: *const anyopaque, dest_init: *anyopaque) *anyopaque {
    var source: [*]const u8 = @ptrCast(source_init);
    var dest: [*]u8 = @ptrCast(dest_init);

    var index: MemoryIndex = size;
    while (index > 0) : (index -= 1) {
        dest[0] = source[0];

        source += 1;
        dest += 1;
    }

    return dest_init;
}

pub fn copyArray(count: MemoryIndex, comptime T: type, source: *anyopaque, dest: *anyopaque) [*]T {
    return @ptrCast(@alignCast(copy(count * @sizeOf(T), source, dest)));
}

pub fn memoryIsEqual(count_init: usize, a_init: *anyopaque, b_init: *anyopaque) bool {
    var count: usize = count_init;
    var a: [*]u8 = @ptrCast(a_init);
    var b: [*]u8 = @ptrCast(b_init);

    while (count > 0) : (count -= 1) {
        if (a[0] != b[0]) {
            return false;
        }
        a += 1;
        b += 1;
    }

    return true;
}

pub fn buffersAreEqual(a: Buffer, b: Buffer) bool {
    return a.count == b.count and memoryIsEqual(a.count, a.data, b.data);
}

pub fn stringsAreEqual(a: [*:0]const u8, b: [*:0]const u8) bool {
    var result: bool = a == b;

    var a_scan = a;
    var b_scan = b;
    while (a_scan[0] != 0 and b_scan[0] != 0 and a_scan[0] == b_scan[0]) {
        a_scan += 1;
        b_scan += 1;
    }

    result = a_scan[0] == 0 and b_scan[0] == 0;

    return result;
}

test "stringsAreEqual" {
    try std.testing.expectEqual(true, stringsAreEqual("abc", "abc"));
    try std.testing.expectEqual(true, stringsAreEqual("", ""));

    try std.testing.expectEqual(false, stringsAreEqual("cba", "abc"));
    try std.testing.expectEqual(false, stringsAreEqual("abc", "abcd"));
    try std.testing.expectEqual(false, stringsAreEqual("abcd", "abc"));
}

pub fn stringsWithLengthAreEqual(a: [*]const u8, a_length: MemoryIndex, b: [*]const u8, b_length: MemoryIndex) bool {
    var result: bool = a_length == b_length;

    if (result) {
        for (0..a_length) |i| {
            if (a[i] != b[i]) {
                result = false;
                break;
            }
        }
    }

    return result;
}

pub fn stringsWithOneLengthAreEqual(a: [*]const u8, a_length: MemoryIndex, opt_b: ?[*:0]const u8) bool {
    var result: bool = false;

    if (opt_b) |b| {
        var at = b;

        for (0..a_length) |i| {
            if (a[i] == 0 or a[i] != at[0]) {
                return false;
            }
            at += 1;
        }

        result = at[0] == 0;
    } else {
        result = a_length == 0;
    }

    return result;
}

pub fn stringBufferEquals(a: String, b: [*:0]const u8) bool {
    return stringsWithOneLengthAreEqual(@ptrCast(a.data), a.count, b);
}

pub fn stringBuffersEqual(a: String, b: String) bool {
    return stringsWithLengthAreEqual(a.data, a.count, b.data, b.count);
}

pub fn stringsWithLengthAreEqualLowercase(a: [*]const u8, a_length: MemoryIndex, b: [*]const u8, b_length: MemoryIndex) bool {
    var result: bool = a_length == b_length;

    if (result) {
        for (0..a_length) |i| {
            if (toLowercase(a[i]) != toLowercase(b[i])) {
                result = false;
                break;
            }
        }
    }

    return result;
}

pub fn stringsWithOneLengthAreEqualLowercase(a: [*]const u8, a_length: MemoryIndex, opt_b: ?[*:0]const u8) bool {
    var result: bool = false;

    if (opt_b) |b| {
        var at = b;

        for (0..a_length) |i| {
            if (a[i] == 0 or toLowercase(a[i]) != toLowercase(at[0])) {
                return false;
            }
            at += 1;
        }

        result = at[0] == 0;
    } else {
        result = a_length == 0;
    }

    return result;
}

pub fn stringBufferEqualsLowercase(a: String, b: [*:0]const u8) bool {
    return stringsWithOneLengthAreEqualLowercase(@ptrCast(a.data), a.count, b);
}

pub fn stringBuffersEqualLowercase(a: String, b: String) bool {
    return stringsWithLengthAreEqualLowercase(a.data, a.count, b.data, b.count);
}

pub fn toLowercase(character: u8) u8 {
    var result: u8 = character;

    if (result >= 'A' and result <= 'Z') {
        result += 'a' - 'A';
    }

    return result;
}

pub fn updateStringHash(hash_value: *u32, value: u8) void {
    hash_value.* = 65599 *% hash_value.* +% value;
}

pub fn stringHashOfZ(z: [*:0]const u8) u32 {
    var hash_value: u32 = 0;
    var string: [*:0]const u8 = z;

    while (string[0] != 0) {
        updateStringHash(&hash_value, string[0]);
        string += 1;
    }

    return hash_value;
}

pub fn stringHashOf(string: String) u32 {
    var hash_value: u32 = 0;

    var index: usize = 0;
    while (index < string.count) : (index += 1) {
        updateStringHash(&hash_value, string.data[index]);
    }

    return hash_value;
}

pub const Adler32 = struct {
    s1: u32,
    s2: u32,

    pub fn begin() Adler32 {
        return .{
            .s1 = 1,
            .s2 = 0,
        };
    }

    pub fn append(self: *Adler32, size: usize, data: *anyopaque) void {
        var index: usize = 0;
        while (index < size) : (index += 1) {
            self.s1 = @mod((self.s1 + @as([*]u8, @ptrCast(data))[index]), 65521);
            self.s2 = @mod((self.s2 + self.s1), 65521);
        }
    }

    pub fn end(self: *Adler32) u32 {
        return self.s2 * 65536 + self.s1;
    }
};

/// This is based on the 128-bit MurmurHash from MurmurHash3.
fn murmurHashUpdate(h_in: u64, k_in: u64) u64 {
    const c1: u64 = 0x87c37b91114253d5;
    const c2: u64 = 0x4cf5ad432745937f;

    const r1: u64 = 31;
    const r2: u64 = 27;
    const m1: u64 = 5;
    const n1: u64 = 0x52dce729;

    var h: u64 = h_in;
    var k: u64 = k_in;

    k *%= c1;
    k = std.math.rotl(u64, k, r1);
    k *%= c2;

    h ^= k;
    h = std.math.rotl(u64, h, r2);
    h = h *% m1 +% n1;

    return h;
}

/// This is based on the 128-bit MurmurHash from MurmurHash3.
fn murmurHashFinalize(h_in: u64) u64 {
    var h: u64 = h_in;

    h ^= h >> 33;
    h *%= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    h *%= 0xc4ceb9fe1a85ec53;
    h ^= h >> 33;

    return h;
}

pub fn checksumOf(buffer: Buffer, opt_seed: ?u64) u64 {
    // TODO: This would require a different implementation on big-endian machines.
    var result: u64 = opt_seed orelse 1234;

    const count64: u64 = buffer.count / @sizeOf(u64);
    const count8: u64 = buffer.count - (count64 * @sizeOf(u64));

    // TODO: This may be unaligned, we may need to move to an aligned location first.
    var at: [*]align(1) u64 = @ptrCast(buffer.data);
    var index: u64 = 0;
    while (index < count64) : (index += 1) {
        result = murmurHashUpdate(result, at[0]);
        at += 1;
    }

    if (count8 > 0) {
        var residual: u64 = 0;
        _ = copy(count8, at, &residual);
        result = murmurHashUpdate(result, residual);
    }

    result = murmurHashFinalize(result);

    return result;
}

pub fn isEndOfLine(char: u32) bool {
    return char == '\n' or char == '\r';
}

pub fn isSpacing(char: u32) bool {
    return char == ' ' or char == '\t';
}

pub fn isWhitespace(char: u32) bool {
    return isSpacing(char) or isEndOfLine(char);
}

pub fn isAlpha(char: u32) bool {
    return (char >= 'a' and char <= 'z') or (char >= 'A' and char <= 'Z');
}

pub fn isNumber(char: u32) bool {
    return char >= '0' and char <= '9';
}

pub fn isHex(char: u8) bool {
    return (char >= '0' and char <= '9') or (char >= 'A' and char <= 'F') or (char >= 'a' and char <= 'f');
}

pub fn getHex(char: u8) u32 {
    var result: u32 = 0;

    if (char >= '0' and char <= '9') {
        result = char - '0';
    } else if (char >= 'A' and char <= 'F' or char >= 'a' and char <= 'f') {
        result = 0xA + (char - 'A');
    }

    return result;
}

pub fn i32FromZInternal(at_init: *[*]const u8) i32 {
    var result: i32 = 0;

    var at: [*]const u8 = at_init.*;
    while (at[0] >= '0' and at[0] <= '9') : (at += 1) {
        result *= 10;
        result += at[0] - '0';
    }

    at_init.* = at;

    return result;
}

pub fn i32FromZ(at_init: [*]const u8) i32 {
    var at: [*]const u8 = at_init;
    return i32FromZInternal(&at);
}

const dec_chars: []const u8 = "0123456789";
const lower_hex_chars: []const u8 = "0123456789abcdef";
const upper_hex_chars: []const u8 = "0123456789ABCDEF";

pub fn u64ToASCII(dest: *FormatDest, value_in: u64, base: u32, digits: []const u8) void {
    std.debug.assert(base != 0);

    var start: [*]u8 = dest.at;
    var value: u64 = value_in;
    var first: bool = true;
    while (first or value != 0) {
        first = false;

        const digit_index: usize = @mod(value, base);
        const digit = digits[digit_index];
        outChar(dest, digit);

        value = @divFloor(value, base);
    }
    var end: [*]u8 = dest.at;
    while (@intFromPtr(start) < @intFromPtr(end)) {
        end -= 1;
        const temp: u8 = end[0];
        end[0] = start[0];
        start[0] = temp;
        start += 1;
    }
}

pub fn f64ToASCII(dest: *FormatDest, value_in: f64, precision: i32) void {
    var value: f64 = value_in;
    if (value < 0) {
        value = -value;
        outChar(dest, '-');
    }

    const integer_part: u64 = @intFromFloat(value);
    value -= @as(f64, @floatFromInt(integer_part));
    u64ToASCII(dest, integer_part, 10, dec_chars);

    outChar(dest, '.');

    var precision_index: u32 = 0;
    while (precision_index < precision) : (precision_index += 1) {
        value *= 10;
        const integer: u32 = @intFromFloat(value);
        value -= @as(f64, @floatFromInt(integer));
        outChar(dest, dec_chars[integer]);
    }
}

const FormatDest = struct {
    size: usize,
    at: [*]u8,
};

fn outChar(dest: *FormatDest, value: u8) void {
    if (dest.size > 0) {
        dest.at[0] = value;
        dest.size -= 1;
        dest.at += 1;
    }
}

fn outChars(dest: *FormatDest, value_in: [*]const u8) void {
    var value: [*]const u8 = value_in;
    while (value[0] != 0) {
        if (dest.size > 0) {
            dest.at[0] = value[0];
            value += 1;
            dest.size -= 1;
            dest.at += 1;
        }
    }
}

fn readVarArgUnsignedInteger(args: anytype, index: *u32) u64 {
    const ArgsType = @TypeOf(args);
    const args_type_info = @typeInfo(ArgsType);
    const fields_names = args_type_info.@"struct".field_names;

    var result: u64 = 0;
    inline for (fields_names, 0..) |field_name, i| {
        if (i == index.*) {
            const field_type = args_type_info.@"struct".field_types[i];
            switch (field_type) {
                u8, u16, u32, u64, usize => {
                    index.* += 1;
                    result = @field(args, field_name);
                },
                i8, i16, i32 => {
                    index.* += 1;
                    const value = @field(args, field_name);
                    if (value >= 0) {
                        result = @intCast(value);
                    } else {
                        result = 0;
                    }
                },
                else => |t| {
                    @panic("Unexpected argument type, expected integer type. Got: " ++ @typeName(t));
                },
            }
            break;
        }
    }
    return result;
}

fn readVarArgSignedInteger(args: anytype, index: *u32) i64 {
    const temp = readVarArgUnsignedInteger(args, index);
    return @intCast(temp);
}

fn readVarArgFloat(args: anytype, index: *u32) f64 {
    const ArgsType = @TypeOf(args);
    const args_type_info = @typeInfo(ArgsType);
    const fields_name = args_type_info.@"struct".field_names;

    var result: f64 = 0;
    inline for (fields_name, 0..) |field_name, i| {
        if (i == index.*) {
            const field_type = args_type_info.@"struct".field_types[i];
            switch (field_type) {
                f32, f64 => {
                    index.* += 1;
                    result = @field(args, field_name);
                },
                else => |t| {
                    @panic("Unexpected argument type, expected float type. Got: " ++ @typeName(t));
                },
            }
            break;
        }
    }
    return result;
}

pub fn formatString(dest_size: usize, dest_init: [*]u8, comptime format: [*]const u8, args: anytype) usize {
    const ArgsType = @TypeOf(args);
    const args_type_info = @typeInfo(ArgsType);
    const field_names = args_type_info.@"struct".field_names;
    var arg_index: u32 = 0;

    var dest: FormatDest = .{ .at = dest_init, .size = dest_size };

    if (dest.size > 0) {
        var at: [*]const u8 = format;
        while (at[0] != 0) {
            if (at[0] == '%') {
                at += 1;

                var force_sign: bool = false;
                var pad_with_zeros: bool = false;
                var left_justify: bool = false;
                var positive_sign_is_blank: bool = false;
                var annotate_if_not_zero: bool = false;

                // Handle flags.
                var parsing: bool = true;
                while (parsing) {
                    switch (at[0]) {
                        '+' => force_sign = true,
                        '0' => pad_with_zeros = true,
                        '-' => left_justify = true,
                        ' ' => positive_sign_is_blank = true,
                        '#' => annotate_if_not_zero = true,
                        else => parsing = false,
                    }

                    if (parsing) {
                        at += 1;
                    }
                }

                // Handle width.
                var width_specified: bool = false;
                var width: i32 = 0;
                if (at[0] == '*') {
                    if (field_names.len > arg_index) {
                        inline for (field_names, 0..) |field_name, i| {
                            const field_type = args_type_info.@"struct".field_types[i];
                            if (i == arg_index and field_type == i32) {
                                width = @field(args, field_name);
                                width_specified = true;
                                arg_index += 1;
                            }
                        }
                    }
                    at += 1;
                } else if (at[0] >= '0' and at[0] <= '9') {
                    width = i32FromZInternal(&at);
                    width_specified = true;
                }

                // Handle precision.
                var precision_specified: bool = false;
                var precision: i32 = 0;
                if (at[0] == '.') {
                    at += 1;
                    if (at[0] == '*') {
                        if (field_names.len > arg_index) {
                            inline for (field_names, 0..) |field_name, i| {
                                const field_type = args_type_info.@"struct".field_types[i];
                                if (i == arg_index and field_type == i32) {
                                    precision = @field(args, field_name);
                                    precision_specified = true;
                                    arg_index += 1;
                                }
                            }
                        }
                        at += 1;
                    } else if (at[0] >= '0' and at[0] <= '9') {
                        precision = i32FromZInternal(&at);
                        precision_specified = true;
                    } else {
                        @panic("Malformed precision specifier");
                    }
                }

                // Righ now our routine doesn't allow non-specified precisons.
                if (!precision_specified) {
                    precision = 6;
                }

                // Handle length.
                if (at[0] == 'h' and at[1] == 'h') {
                    at += 2;
                } else if (at[0] == 'l' and at[1] == 'l') {
                    at += 2;
                } else if (at[0] == 'h') {
                    at += 1;
                } else if (at[0] == 'l') {
                    at += 1;
                } else if (at[0] == 'j') {
                    at += 1;
                } else if (at[0] == 'z') {
                    at += 1;
                } else if (at[0] == 't') {
                    at += 1;
                } else if (at[0] == 'L') {
                    at += 1;
                }

                var temp_buffer: [64]u8 = undefined;
                var temp: [*]u8 = &temp_buffer;
                var temp_dest: FormatDest = .{ .at = temp, .size = temp_buffer.len };
                var prefix: [*]const u8 = "";
                var is_float: bool = false;

                switch (at[0]) {
                    'd', 'i' => {
                        var value: i64 = readVarArgSignedInteger(args, &arg_index);
                        const was_negative: bool = value < 0;
                        if (was_negative) {
                            value = -value;
                        }

                        u64ToASCII(&temp_dest, @intCast(value), 10, dec_chars);
                        if (was_negative) {
                            prefix = "-";
                        } else if (force_sign) {
                            std.debug.assert(!positive_sign_is_blank);
                            prefix = "+";
                        } else if (positive_sign_is_blank) {
                            prefix = " ";
                        }
                    },
                    'u' => {
                        const value: u64 = readVarArgUnsignedInteger(args, &arg_index);
                        u64ToASCII(&temp_dest, @intCast(value), 10, dec_chars);
                    },
                    'm' => {
                        var value: u64 = readVarArgUnsignedInteger(args, &arg_index);
                        var suffix: [2]u8 = .{ 'b', ' ' };
                        if (value >= types.gigabytes(1)) {
                            suffix = .{ 'g', 'b' };
                            value = (value + types.gigabytes(1) - 1) / types.gigabytes(1);
                        } else if (value >= types.megabytes(1)) {
                            suffix = .{ 'm', 'b' };
                            value = (value + types.megabytes(1) - 1) / types.megabytes(1);
                        } else if (value >= types.kilobytes(1)) {
                            suffix = .{ 'k', 'b' };
                            value = (value + types.kilobytes(1) - 1) / types.kilobytes(1);
                        }
                        u64ToASCII(&temp_dest, @intCast(value), 10, dec_chars);
                        outChar(&temp_dest, suffix[0]);
                        outChar(&temp_dest, suffix[1]);
                    },
                    'o' => {
                        const value: u64 = readVarArgUnsignedInteger(args, &arg_index);
                        u64ToASCII(&temp_dest, @intCast(value), 8, dec_chars);

                        if (annotate_if_not_zero and value != 0) {
                            prefix = "0";
                        }
                    },
                    'x' => {
                        const value: u64 = readVarArgUnsignedInteger(args, &arg_index);
                        u64ToASCII(&temp_dest, @intCast(value), 16, lower_hex_chars);

                        if (annotate_if_not_zero and value != 0) {
                            prefix = "0x";
                        }
                    },
                    'X' => {
                        const value: u64 = readVarArgUnsignedInteger(args, &arg_index);
                        u64ToASCII(&temp_dest, @intCast(value), 16, upper_hex_chars);

                        if (annotate_if_not_zero and value != 0) {
                            prefix = "0X";
                        }
                    },
                    'f', 'F', 'e', 'E', 'g', 'G', 'a', 'A' => {
                        const value: f64 = readVarArgFloat(args, &arg_index);
                        f64ToASCII(&temp_dest, value, precision);
                        is_float = true;
                    },
                    'c' => {
                        if (field_names.len > arg_index) {
                            var value: u8 = 0;
                            inline for (field_names, 0..) |field_name, i| {
                                const field_type = args_type_info.@"struct".field_types[i];
                                if (i == arg_index and field_type == u8) {
                                    value = @field(args, field_name);
                                    outChar(&temp_dest, value);
                                }
                            }
                            arg_index += 1;
                        }
                    },
                    's' => {
                        if (field_names.len > arg_index) {
                            var value: [*]const u8 = "";
                            inline for (field_names, 0..) |field_name, i| {
                                const field_type = args_type_info.@"struct".field_types[i];
                                if (i == arg_index) {
                                    if (field_type == [*:0]const u8 or
                                        field_type == [*]const u8 or
                                        field_type == [*]u8)
                                    {
                                        value = @field(args, field_name);
                                    } else if (field_type == [:0]const u8 or
                                        field_type == []const u8 or
                                        field_type == []u8)
                                    {
                                        value = @field(args, field_name).ptr;
                                    }

                                    temp = @constCast(value);

                                    if (precision_specified) {
                                        temp_dest.size = 0;
                                        var scan: [*]const u8 = value;
                                        while (scan[0] != 0 and temp_dest.size < precision) : (scan += 1) {
                                            temp_dest.size += 1;
                                        }
                                    } else {
                                        temp_dest.size = types.stringLength(@ptrCast(value));
                                    }

                                    temp_dest.at = @constCast(value + temp_dest.size);
                                }
                            }
                            arg_index += 1;
                        }
                    },
                    'S' => {
                        if (field_names.len > arg_index) {
                            var value: String = .empty;
                            inline for (field_names, 0..) |field_name, i| {
                                const field_type = args_type_info.@"struct".field_types[i];
                                if (i == arg_index) {
                                    if (field_type == String) {
                                        value = @field(args, field_name);
                                    }

                                    temp = @constCast(value.data);
                                    temp_dest.size = value.count;

                                    if (precision_specified) {
                                        temp_dest.size = @intCast(precision);
                                    }

                                    temp_dest.at = @constCast(temp + temp_dest.size);
                                }
                            }
                            arg_index += 1;
                        }
                    },
                    'p' => {
                        if (field_names.len > arg_index) {
                            var value: usize = 0;
                            inline for (field_names, 0..) |field_name, i| {
                                const field_type = args_type_info.@"struct".field_types[i];
                                if (i == arg_index and field_type == @TypeOf(value)) {
                                    value = @field(args, field_name);
                                    u64ToASCII(&temp_dest, @intCast(value), 16, lower_hex_chars);
                                }
                            }
                            arg_index += 1;
                        }
                    },
                    'n' => {
                        if (field_names.len > arg_index) {
                            var value: *i32 = undefined;
                            inline for (field_names, 0..) |field_name, i| {
                                const field_type = args_type_info.@"struct".field_types[i];
                                if (i == arg_index and field_type == @TypeOf(value)) {
                                    value = @field(args, field_name);
                                    value.* = dest.at - &dest_init;
                                }
                            }
                            arg_index += 1;
                        }
                    },
                    '%' => {
                        outChar(&dest, '%');
                    },
                    else => {
                        @panic("Unrecognized format specifier");
                    },
                }

                if ((temp_dest.at - temp) > 0) {
                    const prefix_length: i32 = @as(i32, @intCast(types.stringLength(@ptrCast(prefix))));
                    var use_precision: i32 = precision;
                    if (is_float or !precision_specified) {
                        use_precision = @intCast(temp_dest.at - temp);
                    }

                    var use_width: i32 = width;
                    const computed_width: i32 = use_precision + prefix_length;
                    if (use_width < computed_width) {
                        use_width = computed_width;
                    }

                    if (!left_justify) {
                        while (use_width > (use_precision + prefix_length)) {
                            outChar(&dest, if (pad_with_zeros) '0' else ' ');
                            use_width -= 1;
                        }
                    }

                    var pre: [*]const u8 = prefix;
                    while (pre[0] != 0) : (pre += 1) {
                        outChar(&dest, pre[0]);
                        use_width -= 1;
                    }

                    if (use_precision > use_width) {
                        use_precision = use_width;
                    }

                    while (use_precision > (temp_dest.at - temp)) {
                        outChar(&dest, '0');
                        use_precision -= 1;
                        use_width -= 1;
                    }

                    while (use_precision > 0 and temp_dest.at != temp) {
                        outChar(&dest, temp[0]);
                        temp += 1;
                        use_precision -= 1;
                        use_width -= 1;
                    }

                    if (pad_with_zeros) {
                        std.debug.assert(!left_justify);
                        left_justify = false;
                    }

                    if (left_justify) {
                        while (use_width > 0) {
                            outChar(&dest, ' ');
                            use_width -= 1;
                        }
                    }
                }

                if (at[0] != 0) {
                    at += 1;
                }
            } else {
                outChar(&dest, at[0]);
                at += 1;
            }
        }

        if (dest.size > 0) {
            dest.at[0] = 0;
        } else {
            dest.at -= 1;
            dest.at[0] = 0;
            dest.at += 1;
        }
    }

    return dest.at - dest_init;
}

// Platform.
pub const DebugReadFileResult = extern struct {
    contents: *anyopaque = undefined,
    content_size: u32 = 0,
};

pub const PlatformWorkQueuePtr = *anyopaque;
pub const PlatformWorkQueueCallback = *const fn (queue: PlatformWorkQueuePtr, data: *anyopaque) callconv(.c) void;

pub const WorkQueueEntry = extern struct {
    callback: PlatformWorkQueueCallback = undefined,
    data: *anyopaque = undefined,
};

pub const PlatformWorkQueue = extern struct {
    completion_goal: u32 = 0,
    completion_count: u32 = 0,

    next_entry_to_write: u32 = 0,
    next_entry_to_read: u32 = 0,
    semaphore_handle: ?*anyopaque = null,

    entries: [256]WorkQueueEntry = @splat(.{}),
};

pub const PlatformFileHandle = extern struct {
    no_errors: bool = false,
    platform: *anyopaque = undefined,

    pub fn isValid(self: *PlatformFileHandle) bool {
        _ = self;
        return false;
    }
};

pub const PlatformFileInfo = extern struct {
    next: ?*PlatformFileInfo = null,
    file_date: u64,
    file_size: u64,
    base_name: [*:0]u8,
    platform: *anyopaque = undefined,
};

pub const PlatformFileGroup = extern struct {
    file_count: u32 = 0,
    first_file_info: ?*PlatformFileInfo = null,
    platform: *anyopaque = undefined,
};

pub const PlatformFileTypes = enum(u32) {
    AssetFile,
    SaveGameFile,
    HHT,
    Dump,
};

pub const PlatformMemoryBlockFlags = enum(u64) {
    NotRestored = 0x1,
    OverflowCheck = 0x2,
    UnderflowCheck = 0x4,
};

pub const PlatformMemoryBlock = extern struct {
    flags: u64 = 0,
    size: u64 = 0,
    base: [*]u8 = undefined,
    used: MemoryIndex = 0,
    arena_prev: ?*PlatformMemoryBlock = null,
};

pub const PlatformErrorType = enum(u32) {
    Fatal,
    NonFatal,
};

pub const DebugExecutingProcess = extern struct {
    os_handle: u64 = 0,
};

pub const DebugExecutingProcessState = extern struct {
    started_successfully: bool = false,
    is_running: bool = false,
    return_code: u32 = 0,
};

pub const DebugPlatformMemoryStats = extern struct {
    block_count: MemoryIndex = 0,
    total_size: MemoryIndex = 0, // This doesn't include the header.
    total_used: MemoryIndex = 0,
};

pub const OpenFileModeFlags = enum(u32) {
    Read = 0x1,
    Write = 0x2,
};

const addQueueEntryType: type = fn (queue: *PlatformWorkQueue, callback: PlatformWorkQueueCallback, data: *anyopaque) callconv(.c) void;
const completeAllQueuedWorkType: type = fn (queue: *PlatformWorkQueue) callconv(.c) void;

const getAllFilesOfTypeBeginType: type = fn (file_type: PlatformFileTypes) callconv(.c) PlatformFileGroup;
const getAllFilesOfTypeEndType: type = fn (file_group: *PlatformFileGroup) callconv(.c) void;
const getFileByPathType: type = fn (file_group: *PlatformFileGroup, path: [*:0]const u8, mode_flags: u32) callconv(.c) ?*PlatformFileInfo;
const openFileType: type = fn (file_group: *PlatformFileGroup, info: *PlatformFileInfo, mode_flags: u32) callconv(.c) PlatformFileHandle;
const closeFileType: type = fn (file_handle: *PlatformFileHandle) callconv(.c) void;
const readDataFromFileType: type = fn (handle: *PlatformFileHandle, offset: u64, size: u64, dest: *anyopaque) callconv(.c) void;
const writeDataToFileType: type = fn (handle: *PlatformFileHandle, offset: u64, size: u64, source: *anyopaque) callconv(.c) void;
const atomicReplaceFileContentsType: type = fn (info: *PlatformFileInfo, size: u64, source: *anyopaque) callconv(.c) bool;
const noFileErrorsType: type = fn (file_handle: *PlatformFileHandle) callconv(.c) bool;
const fileErrorType: type = fn (file_handle: *PlatformFileHandle, message: [*:0]const u8) callconv(.c) void;
const errorMessageType: type = fn (error_type: PlatformErrorType, message: [*:0]const u8) callconv(.c) void;

const allocateMemoryType: type = fn (size: MemoryIndex, flags: u64) callconv(.c) ?*PlatformMemoryBlock;
const deallocateMemoryType: type = fn (memory: ?*PlatformMemoryBlock) callconv(.c) void;

const debugExecuteSystemCommandType: type = fn (path: [*:0]const u8, command: [*:0]const u8, command_line: [*:0]const u8) callconv(.c) DebugExecutingProcess;
const debugGetProcessStateType: type = fn (process: DebugExecutingProcess) callconv(.c) DebugExecutingProcessState;
const debugGetMemoryStatsType = fn () callconv(.c) DebugPlatformMemoryStats;

pub fn defaultNoFileErrors(file_handle: *PlatformFileHandle) callconv(.c) bool {
    return file_handle.no_errors;
}

pub const Platform = if (INTERNAL) extern struct {
    addQueueEntry: *const addQueueEntryType = undefined,
    completeAllQueuedWork: *const completeAllQueuedWorkType = undefined,

    getAllFilesOfTypeBegin: *const getAllFilesOfTypeBeginType = undefined,
    getAllFilesOfTypeEnd: *const getAllFilesOfTypeEndType = undefined,
    getFileByPath: *const getFileByPathType = undefined,
    openFile: *const openFileType = undefined,
    closeFile: *const closeFileType = undefined,
    readDataFromFile: *const readDataFromFileType = undefined,
    writeDataToFile: *const writeDataToFileType = undefined,
    atomicReplaceFileContents: *const atomicReplaceFileContentsType = undefined,
    noFileErrors: *const noFileErrorsType = defaultNoFileErrors,
    fileError: *const fileErrorType = undefined,
    errorMessage: *const errorMessageType = undefined,

    allocateMemory: *const allocateMemoryType = undefined,
    deallocateMemory: *const deallocateMemoryType = undefined,

    debugExecuteSystemCommand: *const debugExecuteSystemCommandType = undefined,
    debugGetProcessState: *const debugGetProcessStateType = undefined,
    debugGetMemoryStats: *const debugGetMemoryStatsType = undefined,
} else extern struct {
    addQueueEntry: *const addQueueEntryType = undefined,
    completeAllQueuedWork: *const completeAllQueuedWorkType = undefined,

    getAllFilesOfTypeBegin: *const getAllFilesOfTypeBeginType = undefined,
    getAllFilesOfTypeEnd: *const getAllFilesOfTypeEndType = undefined,
    getFileByPath: *const getFileByPathType = undefined,
    openFile: *const openFileType = undefined,
    closeFile: *const closeFileType = undefined,
    readDataFromFile: *const readDataFromFileType = undefined,
    writeDataToFile: *const writeDataToFileType = undefined,
    atomicReplaceFileContents: *const atomicReplaceFileContentsType = undefined,
    noFileErrors: *const noFileErrorsType = defaultNoFileErrors,
    fileError: *const fileErrorType = undefined,
    errorMessage: *const errorMessageType = undefined,

    allocateMemory: *const allocateMemoryType = undefined,
    deallocateMemory: *const deallocateMemoryType = undefined,
};

pub var platform: Platform = undefined;

// Data from platform.
pub fn updateAndRenderStub(_: Platform, _: *Memory, _: *GameInput, _: *RenderCommands) callconv(.c) void {
    return;
}

pub fn getSoundSamplesStub(_: *Memory, _: *SoundOutputBuffer) callconv(.c) void {
    return;
}

pub fn debugFrameEndStub(_: *Memory, _: *GameInput, _: ?*RenderCommands) callconv(.c) void {
    return undefined;
}

pub var global_debug_table: *DebugTable = undefined;
pub var debug_global_memory: ?*Memory = null;
pub var debugFrameEnd: *const @TypeOf(debugFrameEndStub) = if (INTERNAL) @import("debug.zig").frameEnd else debugFrameEndStub;

pub const SoundOutputBuffer = extern struct {
    // IMPORTANT: Samples must be padded to a multiple of 4 samples.
    samples: [*]i16,
    samples_per_second: u32,
    sample_count: u32,
};

pub const MOUSE_BUTTON_COUNT = @typeInfo(GameInputMouseButton).@"enum".field_names.len;
pub const GameInputMouseButton = enum(u8) {
    Left,
    Middle,
    Right,
    Extended0,
    Extended1,

    pub fn toInt(self: GameInputMouseButton) u32 {
        return @backingInt(self);
    }
};

pub const GameInput = extern struct {
    frame_delta_time: f32 = 0,

    controllers: [MAX_CONTROLLER_COUNT]ControllerInput = @splat(.{}),

    quit_requested: bool = false,

    // For debugging only.
    mouse_buttons: [MOUSE_BUTTON_COUNT]ControllerButtonState = @splat(.{}),
    clip_space_mouse_position: math.Vector3 = .zero(),
    shift_down: bool = false,
    alt_down: bool = false,
    control_down: bool = false,
    f_key_pressed: [13]bool = @splat(false), // Index 1 is F1, etc. Index 0 is not used.

    pub fn getController(self: *GameInput, controller_index: u32) *ControllerInput {
        std.debug.assert(controller_index < self.controllers.len);
        return &self.controllers[controller_index];
    }
};

pub const ControllerInput = extern struct {
    is_analog: bool = false,
    is_connected: bool = false,

    stick_average_x: f32 = 0,
    stick_average_y: f32 = 0,
    clutch_max: f32 = 0, // This is the "dodge" clutch, eg. triggers or space bar?

    move_up: ControllerButtonState = ControllerButtonState{},
    move_down: ControllerButtonState = ControllerButtonState{},
    move_left: ControllerButtonState = ControllerButtonState{},
    move_right: ControllerButtonState = ControllerButtonState{},

    action_up: ControllerButtonState = ControllerButtonState{},
    action_down: ControllerButtonState = ControllerButtonState{},
    action_left: ControllerButtonState = ControllerButtonState{},
    action_right: ControllerButtonState = ControllerButtonState{},

    left_shoulder: ControllerButtonState = ControllerButtonState{},
    right_shoulder: ControllerButtonState = ControllerButtonState{},

    start_button: ControllerButtonState = ControllerButtonState{},
    back_button: ControllerButtonState = ControllerButtonState{},

    pub fn copyButtonStatesTo(self: *ControllerInput, target: *ControllerInput) void {
        target.move_up.ended_down = self.move_up.ended_down;
        target.move_down.ended_down = self.move_down.ended_down;
        target.move_left.ended_down = self.move_left.ended_down;
        target.move_right.ended_down = self.move_right.ended_down;

        target.action_up.ended_down = self.action_up.ended_down;
        target.action_down.ended_down = self.action_down.ended_down;
        target.action_left.ended_down = self.action_left.ended_down;
        target.action_right.ended_down = self.action_right.ended_down;

        target.left_shoulder.ended_down = self.left_shoulder.ended_down;
        target.right_shoulder.ended_down = self.right_shoulder.ended_down;

        target.start_button.ended_down = self.start_button.ended_down;
        target.back_button.ended_down = self.back_button.ended_down;

        target.clutch_max = self.clutch_max;
    }

    pub fn resetButtonTransitionCounts(self: *ControllerInput) void {
        self.move_up.half_transitions = 0;
        self.move_down.half_transitions = 0;
        self.move_left.half_transitions = 0;
        self.move_right.half_transitions = 0;

        self.action_up.half_transitions = 0;
        self.action_down.half_transitions = 0;
        self.action_left.half_transitions = 0;
        self.action_right.half_transitions = 0;

        self.left_shoulder.half_transitions = 0;
        self.right_shoulder.half_transitions = 0;

        self.start_button.half_transitions = 0;
        self.back_button.half_transitions = 0;
    }
};

pub const ControllerButtonState = extern struct {
    ended_down: bool = false,
    half_transitions: u8 = 0,

    pub fn wasPressed(self: ControllerButtonState) bool {
        return self.half_transitions > 1 or (self.half_transitions == 1 and self.ended_down);
    }

    pub fn isDown(self: ControllerButtonState) bool {
        return self.ended_down;
    }
};

// Game state.
pub const Memory = struct {
    game_state: ?*State = null,

    debug_table: *DebugTable,
    debug_state: ?*debug.DebugState = null,

    high_priority_queue: *PlatformWorkQueue,
    low_priority_queue: *PlatformWorkQueue,
    texture_queue: *renderer.TextureQueue = undefined,

    executable_reloaded: bool = false,
};

pub const DEV_MODE_COUNT = @typeInfo(DevMode).@"enum".field_names.len;
pub const DevMode = enum(u32) {
    None,

    FirstEditor,
    Camera,
    EditingAssets,
    EditingHHA,
    LastEditor,

    Profiling,
    Rendering,
    Lighting,
    Memory,
    Dump,
};

pub const State = struct {
    total_arena: MemoryArena = undefined,
    audio_arena: MemoryArena = undefined,
    mode_arena: MemoryArena = undefined,

    frame_arena_temp: TemporaryMemory = undefined,
    frame_arena: *MemoryArena = undefined, // Cleared once per frame.

    controlled_heroes: [MAX_CONTROLLER_COUNT]ControlledHero = @splat(undefined),

    is_initialized: bool = false,

    high_priority_queue: *PlatformWorkQueue,
    low_priority_queue: *PlatformWorkQueue,
    tasks: [4]TaskWithMemory = @splat(undefined),

    assets: *Assets,

    current_mode: GameMode = undefined,
    mode: union(GameModeUnion) {
        title_screen: *cutscene.GameModeTitleScreen,
        cutscene: *cutscene.GameModeCutscene,
        world: *world_mode.GameModeWorld,
    } = undefined,

    audio_state: audio.AudioState = undefined,
    music: ?*PlayingSound = null,

    dev_mode: DevMode,
    dev_ui: DevUI,
    editor: in_game_editor.InGameEditor,

    pub fn setGameMode(self: *State, game_mode: GameMode) void {
        var need_to_wait: bool = false;
        var task_index: u32 = 0;
        while (task_index < self.tasks.len) : (task_index += 1) {
            need_to_wait = need_to_wait or self.tasks[task_index].depends_on_game_mode;
        }

        if (need_to_wait) {
            platform.completeAllQueuedWork(self.low_priority_queue);
        }

        self.mode_arena.clear();
        self.current_mode = game_mode;
    }
};

pub const GameMode = enum(u32) {
    None,
    TitleScreen,
    Cutscene,
    World,
};

const GameModeUnion = enum(u32) {
    title_screen,
    cutscene,
    world,
};

pub const HeroBitmapIds = struct {
    head: ?BitmapId,
    torso: ?BitmapId,
    cape: ?BitmapId,
};

pub const TaskWithMemory = struct {
    being_used: bool,
    depends_on_game_mode: bool,
    arena: MemoryArena,

    memory_flush: TemporaryMemory,
};

pub const ControlledHero = struct {
    brain_id: BrainId = undefined,
    controller_direction: Vector2 = .zero(),
};

pub const LowEntityChunkReference = struct {
    tile_chunk: world.TileChunk,
    entity_index_in_chunk: u32,
};

pub const EntityResidence = enum(u8) {
    NonExistent,
    Low,
    High,
};
