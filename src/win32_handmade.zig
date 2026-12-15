/// TODO: This is not a final platform layer!
///
/// Partial list of missing parts:
///
/// * Save game locations.
/// * Getting a handle to our own executable file.
/// * Raw Input (support for multiple keyboards).
/// * ClipCursor() (for multi-monitor support).
/// * QueryCancelAutoplay.
/// * WM_ACTIVATEAPP (for when we are not the active application).
/// * Get KeyboardLayout (for international keyboards).
pub const UNICODE = true;

const MIDDLE_C: u32 = 261;
const TREBLE_C: u32 = 523;

// const WIDTH = 1920 / 10;
// const HEIGHT = 1080 / 10;
// const WIDTH = 960;
// const HEIGHT = 540;
// const WIDTH = 960 / 2;
// const HEIGHT = 540 / 2;
// const WIDTH = 1280;
// const HEIGHT = 720;
// const WIDTH = 2560;
// const HEIGHT = 1440;
// const WIDTH = 1920 * 2;
// const HEIGHT = 1080 * 2;
const WIDTH = 1920;
const HEIGHT = 1080;
const WINDOW_DECORATION_WIDTH = 16;
const WINDOW_DECORATION_HEIGHT = 39;
const BYTES_PER_PIXEL = 4;

const DEBUG_WINDOW_POS_X = -7 + 210; // + 2560;
const DEBUG_WINDOW_POS_Y = 0 + 30;
const DEBUG_WINDOW_WIDTH = WIDTH + WINDOW_DECORATION_WIDTH;
const DEBUG_WINDOW_HEIGHT = HEIGHT + WINDOW_DECORATION_HEIGHT;
const DEBUG_WINDOW_ACTIVE_OPACITY = 255;
const DEBUG_WINDOW_INACTIVE_OPACITY = 255;
const DEBUG_TIME_MARKER_COUNT = 30;
const STATE_FILE_NAME_COUNT = win32.MAX_PATH;

export var NvOptimusEnablement: std.os.windows.DWORD = 0x01;
export var AmdPowerXpressRequestHighPerformance: std.os.windows.DWORD = 0x01;

// Build options.
const INTERNAL = shared.INTERNAL;
const DEBUG = shared.DEBUG;

const std = @import("std");
const math = @import("math.zig");
const intrinsics = @import("intrinsics.zig");
const win32 = @import("win32").everything;
const win32_renderer = @import("win32_renderer.zig");
const shared = @import("shared.zig");
const types = @import("types.zig");
const memory = @import("memory.zig");
const renderer = @import("renderer.zig");
const lighting = @import("lighting.zig");
const debug_interface = @import("debug_interface.zig");

// Types
const TimedBlock = debug_interface.TimedBlock;
const DebugInterface = debug_interface.DebugInterface;
const MemoryArena = memory.MemoryArena;
const MemoryIndex = memory.MemoryIndex;
const DebugPlatformMemoryStats = shared.DebugPlatformMemoryStats;
const PlatformRenderer = renderer.PlatformRenderer;
const TextureQueue = renderer.TextureQueue;
const TextureOp = renderer.TextureOp;
const RenderCommands = renderer.RenderCommands;
const Rectangle2i = math.Rectangle2i;
const Vector2u = math.Vector2u;
const String = types.String;
const TicketMutex = types.TicketMutex;
const PlatformMemoryBlock = shared.PlatformMemoryBlock;
const PlatformMemoryBlockFlags = shared.PlatformMemoryBlockFlags;
const LightingBox = renderer.LightingBox;
const RendererFunctionTable = win32_renderer.RendererFunctionTable;

// Globals.
pub var platform: shared.Platform = undefined;
pub var running: bool = false;
pub var paused: bool = false;
pub var software_rendering: bool = false;
var global_state: Win32State = .{};
var opt_secondary_buffer: ?*win32.IDirectSoundBuffer = undefined;
var perf_count_frequency: i64 = 0;
var show_debug_cursor = INTERNAL;
var window_placement: win32.WINDOWPLACEMENT = undefined;
var global_debug_table_: debug_interface.DebugTable = if (INTERNAL) debug_interface.DebugTable{} else undefined;
var global_debug_table = &global_debug_table_;
var global_enforced_aspect_ratio: Vector2u = .new(16, 9);

const SoundOutput = struct {
    samples_per_second: u32,
    bytes_per_sample: u32,
    secondary_buffer_size: u32,
    running_sample_index: u32,
    safety_bytes: u32,
};

const SoundOutputInfo = struct {
    byte_to_lock: u32 = 0,
    bytes_to_write: u32 = 0,
    is_valid: bool = false,
    output_buffer: shared.SoundOutputBuffer,
};

const DebugTimeMarker = struct {
    output_play_cursor: std.os.windows.DWORD = 0,
    output_write_cursor: std.os.windows.DWORD = 0,
    output_location: std.os.windows.DWORD = 0,
    output_byte_count: std.os.windows.DWORD = 0,

    expected_flip_play_coursor: std.os.windows.DWORD = 0,
    flip_play_cursor: std.os.windows.DWORD = 0,
    flip_write_cursor: std.os.windows.DWORD = 0,
};

const RecordedInput = struct {
    input_stream: [*:0]shared.GameInput,
};

const Win32State = extern struct {
    // To touch the memory ring, you must take the memory mutex.
    memory_mutex: TicketMutex = undefined,
    memory_sentinel: MemoryBlock = undefined,

    recording_handle: win32.HANDLE = undefined,
    input_recording_index: u32 = 0,

    playback_handle: win32.HANDLE = undefined,
    input_playing_index: u32 = 0,

    exe_file_name: [STATE_FILE_NAME_COUNT:0]u8 = undefined,
    one_past_last_exe_file_name_slash: usize = 0,

    default_window_handle: win32.HWND = undefined,
};

const MemoryBlockLoopingFlag = enum(u64) {
    AllocatedDuringLooping = 0x1,
    FreedDuringLooping = 0x2,
};

const MemoryBlock = extern struct {
    block: shared.PlatformMemoryBlock,
    prev: *MemoryBlock,
    next: *MemoryBlock,
    looping_flags: u64 = 0,
};

const SavedMemoryBlock = extern struct {
    base_pointer: u64 = 0,
    size: u64 = 0,
};

const ThreadStartup = struct {
    queue: *shared.PlatformWorkQueue = undefined,
};

fn loadedCodeEntryPoint(name: []const u8, module: win32.HINSTANCE, function_table: *anyopaque) bool {
    _ = name;
    _ = module;
    _ = function_table;
    //
}

const LoadedCode = struct {
    is_valid: bool = false,
    temp_dll_number: u32 = 0,

    transient_dll_name: []const u8,
    dll_full_path: [*:0]const u8,
    // lock_full_path: [*:0]const u8,

    dll: ?win32.HINSTANCE = undefined,
    last_write_time: win32.FILETIME = undefined,

    function_count: u32,
    function_names: [*]const [*:0]const u8,
    functions: [*]*const anyopaque,
};

const GameFunctionTable = struct {
    updateAndRender: ?*const @TypeOf(shared.updateAndRenderStub) = null,
    getSoundSamples: ?*const @TypeOf(shared.getSoundSamplesStub) = null,
    debugFrameEnd: ?*const @TypeOf(shared.debugFrameEndStub) = null,
};

const game_function_table_names: [3][*:0]const u8 = .{
    "updateAndRender",
    "getSoundSamples",
    "debugFrameEnd",
};

const Win32PlatformFileGroup = extern struct {
    arena: MemoryArena,
};

fn succeeded(hr: win32.zig.HRESULT) bool {
    return @backingInt(hr) >= 0;
}

fn utf8FromUTF16(arena: *MemoryArena, name_size: usize, name: [*:0]const u16) [*:0]u8 {
    const result_storage: usize = 4 * name_size + 1;
    var result: [*:0]u8 = @ptrCast(arena.pushSize(result_storage + 1, null, @src()));
    const result_size: usize = @intCast(win32.WideCharToMultiByte(
        win32.CP_UTF8,
        0,
        name,
        @intCast(name_size),
        @ptrCast(result),
        @intCast(result_storage),
        null,
        null,
    ));
    result[result_size] = 0;
    return result;
}

fn utf16FromUTF8(arena: *MemoryArena, name_size: usize, name: [*:0]const u8) [*:0]u16 {
    const result_storage: usize = 2 * name_size;
    var result: [*:0]u16 = @ptrCast(@alignCast(arena.pushSize(result_storage + 2, null, @src())));
    const result_size: usize = @intCast(win32.MultiByteToWideChar(
        win32.CP_UTF8,
        .{},
        name,
        @intCast(name_size),
        @ptrCast(@alignCast(result)),
        @intCast(result_storage),
    ));
    result[result_size] = 0;
    return result;
}

fn allocateFileInfo(
    file_group: *shared.PlatformFileGroup,
    data: *win32.WIN32_FILE_ATTRIBUTE_DATA,
) *shared.PlatformFileInfo {
    const win32_file_group: *Win32PlatformFileGroup = @ptrCast(@alignCast(file_group.platform));
    var info: *shared.PlatformFileInfo = win32_file_group.arena.pushStruct(
        shared.PlatformFileInfo,
        .aligned(@alignOf(shared.PlatformFileInfo), false),
        @src(),
    );

    info.next = file_group.first_file_info;
    info.file_date =
        (@as(u64, @intCast(data.ftLastWriteTime.dwHighDateTime)) << @as(u64, 32)) |
        @as(u64, @intCast(data.ftLastWriteTime.dwLowDateTime));
    info.file_size =
        (@as(u64, @intCast(data.nFileSizeHigh)) << @as(u64, 32)) | @as(u64, @intCast(data.nFileSizeLow));
    file_group.first_file_info = info;
    file_group.file_count += 1;

    return info;
}

fn getAllFilesOfTypeBegin(file_type: shared.PlatformFileTypes) callconv(.c) shared.PlatformFileGroup {
    var result: shared.PlatformFileGroup = .{};
    const win32_file_group: *Win32PlatformFileGroup = memory.bootstrapPushStruct(
        Win32PlatformFileGroup,
        "arena",
        null,
        null,
        @src(),
    );
    result.platform = win32_file_group;

    var stem: [*:0]const u16 = win32.L("");
    var wildcard: [:0]const u16 = win32.L("");
    switch (file_type) {
        shared.PlatformFileTypes.AssetFile => {
            stem = win32.L("data\\");
            wildcard = win32.L("data\\*.hha");
        },
        shared.PlatformFileTypes.SaveGameFile => {
            stem = win32.L("data\\");
            wildcard = win32.L("data\\*.hhs");
        },
        shared.PlatformFileTypes.HHT => {
            stem = win32.L("tags\\");
            wildcard = win32.L("tags\\*.hht");
        },
        shared.PlatformFileTypes.Dump => {
            stem = win32.L("debug\\");
            wildcard = win32.L("debug\\*.dump");
        },
    }

    var stem_size: usize = 0;
    var scan_stem: [*:0]const u16 = stem;
    while (scan_stem[0] != 0) : (scan_stem += 1) {
        stem_size += 1;
    }

    var find_data: win32.WIN32_FIND_DATAW = undefined;
    const find_handle = win32.FindFirstFileW(wildcard, &find_data);

    while (find_handle != -1) {
        const info: *shared.PlatformFileInfo = allocateFileInfo(&result, @ptrCast(&find_data));

        const base_name_begin: [*:0]const u16 = @ptrCast(&find_data.cFileName);
        var base_name_end: ?[*:0]const u16 = null;

        var scan: [*:0]const u16 = base_name_begin;
        while (scan[0] != 0) : (scan += 1) {
            if (scan[0] == '.') {
                base_name_end = scan;
            }
        }

        if (base_name_end == null) {
            base_name_end = scan;
        }

        const base_name_size: usize = base_name_end.? - base_name_begin;
        info.base_name = utf8FromUTF16(&win32_file_group.arena, base_name_size, base_name_begin);

        // This will not be technically correct if you use Unicode file names.
        var lower: [*:0]u8 = info.base_name;
        while (lower[0] != 0) : (lower += 1) {
            lower[0] = shared.toLowercase(lower[0]);
        }

        const c_file_name_size: usize = (scan - &find_data.cFileName) + 1;
        info.platform =
            win32_file_group.arena.pushArray(stem_size + c_file_name_size, u16, .aligned(@alignOf(u16), false), @src());
        _ = shared.copyArray(stem_size, u16, @ptrCast(@constCast(stem)), info.platform);
        _ = shared.copyArray(
            c_file_name_size,
            u16,
            &find_data.cFileName,
            @ptrFromInt(@intFromPtr(info.platform) + stem_size * @sizeOf(u16)),
        );

        if (win32.FindNextFileW(find_handle, &find_data) == 0) {
            break;
        }
    }

    _ = win32.FindClose(find_handle);

    return result;
}

fn getAllFilesOfTypeEnd(file_group: *shared.PlatformFileGroup) callconv(.c) void {
    const win32_file_group: *Win32PlatformFileGroup = @ptrCast(@alignCast(file_group.platform));
    win32_file_group.arena.clear();
}

fn getFileByPath(
    file_group: *shared.PlatformFileGroup,
    path: [*:0]const u8,
    mode_flags: u32,
) callconv(.c) ?*shared.PlatformFileInfo {
    const win32_file_group: *Win32PlatformFileGroup = @ptrCast(@alignCast(file_group.platform));
    var result: ?*shared.PlatformFileInfo = null;

    const path_16: [*:0]const u16 = utf16FromUTF8(&win32_file_group.arena, types.stringLength(path), path);

    var data: win32.WIN32_FILE_ATTRIBUTE_DATA = undefined;
    if (win32.GetFileAttributesExW(path_16, win32.GetFileExInfoStandard, &data) != 0 or
        (mode_flags & @backingInt(shared.OpenFileModeFlags.Write) != 0))
    {
        result = allocateFileInfo(file_group, &data);
        result.?.base_name = @constCast(path);
        result.?.platform = @ptrCast(@constCast(path_16));
    }

    return result;
}

fn openFile(
    file_group: *shared.PlatformFileGroup,
    file_info: *shared.PlatformFileInfo,
    mode_flags: u32,
) callconv(.c) shared.PlatformFileHandle {
    _ = file_group;

    var result = shared.PlatformFileHandle{};
    std.debug.assert(@sizeOf(win32.HANDLE) <= @sizeOf(*anyopaque));

    var handle_permissions: std.os.windows.DWORD = 0;
    var handle_creation: std.os.windows.DWORD = 0;
    if (mode_flags & @backingInt(shared.OpenFileModeFlags.Read) != 0) {
        handle_permissions |= @bitCast(win32.FILE_GENERIC_READ);
        handle_creation = @backingInt(win32.FILE_CREATION_DISPOSITION.OPEN_EXISTING);
    }

    if (mode_flags & @backingInt(shared.OpenFileModeFlags.Write) != 0) {
        handle_permissions |= @bitCast(win32.FILE_GENERIC_WRITE);
        handle_creation = @backingInt(win32.FILE_CREATION_DISPOSITION.OPEN_ALWAYS);
    }

    const file_name: [*:0]const u16 = @ptrCast(@alignCast(file_info.platform));
    const win32_handle: win32.HANDLE = win32.CreateFileW(
        file_name,
        @bitCast(handle_permissions),
        win32.FILE_SHARE_READ,
        null,
        @fromBackingInt(handle_creation),
        win32.FILE_FLAGS_AND_ATTRIBUTES{},
        null,
    );
    result.no_errors = (win32_handle != win32.INVALID_HANDLE_VALUE);
    result.platform = win32_handle;

    return result;
}

fn closeFile(file_handle: *shared.PlatformFileHandle) callconv(.c) void {
    const win32_handle: win32.HANDLE = @ptrCast(file_handle.platform);
    if (win32_handle != win32.INVALID_HANDLE_VALUE) {
        _ = win32.CloseHandle(win32_handle);
    }
}

fn readDataFromFile(handle: *shared.PlatformFileHandle, offset: u64, size: u64, dest: *anyopaque) callconv(.c) void {
    if (shared.defaultNoFileErrors(handle)) {
        const win32_handle: win32.HANDLE = @ptrCast(handle.platform);

        var overlapped = win32.OVERLAPPED{
            .Internal = 0,
            .InternalHigh = 0,
            .hEvent = null,
            .Anonymous = .{
                .Anonymous = .{
                    .Offset = @as(u32, @intCast((offset >> 0) & 0xFFFFFFFF)),
                    .OffsetHigh = @as(u32, @intCast((offset >> 32) & 0xFFFFFFFF)),
                },
            },
        };

        const file_size32 = types.safeTruncateI64(@intCast(size));

        var bytes_read: u32 = undefined;
        const read_result = win32.ReadFile(
            win32_handle,
            dest,
            file_size32,
            &bytes_read,
            &overlapped,
        );

        if (read_result != 0 and bytes_read == file_size32) {
            // File read successfully.
        } else {
            const error_number = win32.GetLastError();
            std.debug.print("Error loading file: {d}\n", .{@backingInt(error_number)});
            fileError(handle, "Read file failed.");
        }
    }
}

fn writeDataToFile(handle: *shared.PlatformFileHandle, offset: u64, size: u64, source: *anyopaque) callconv(.c) void {
    if (shared.defaultNoFileErrors(handle)) {
        const win32_handle: win32.HANDLE = @ptrCast(handle.platform);

        var overlapped = win32.OVERLAPPED{
            .Internal = 0,
            .InternalHigh = 0,
            .hEvent = null,
            .Anonymous = .{
                .Anonymous = .{
                    .Offset = @as(u32, @intCast((offset >> 0) & 0xFFFFFFFF)),
                    .OffsetHigh = @as(u32, @intCast((offset >> 32) & 0xFFFFFFFF)),
                },
            },
        };

        const file_size32 = types.safeTruncateI64(@intCast(size));

        var bytes_written: u32 = undefined;
        const write_result = win32.WriteFile(
            win32_handle,
            @ptrCast(source),
            file_size32,
            &bytes_written,
            &overlapped,
        );

        if (write_result != 0 and bytes_written == file_size32) {
            // File written successfully.
        } else {
            const error_number = win32.GetLastError();
            std.debug.print("Error writing to file: {d}\n", .{@backingInt(error_number)});
            fileError(handle, "Write to file failed.");
        }
    }
}

fn atomicReplaceFileContents(file_info: *shared.PlatformFileInfo, size: u64, source: *anyopaque) callconv(.c) bool {
    var result: bool = false;
    const existing_file_name: [*:0]u16 = @ptrCast(@alignCast(file_info.platform));
    var last_slash: [*:0]u16 = existing_file_name;
    var scan: [*:0]u16 = existing_file_name;
    while (scan[0] != 0) : (scan += 1) {
        if (scan[0] == '/' or scan[0] == '\\') {
            last_slash = scan;
        }
    }

    var temp_file_name: [STATE_FILE_NAME_COUNT:0]u16 = @splat(0);
    const restore_slash: u16 = last_slash[0];
    last_slash[0] = 0;
    const temp_ok: bool = win32.GetTempFileNameW(existing_file_name, win32.L("hh_"), 0, @ptrCast(&temp_file_name)) != 0;
    last_slash[0] = restore_slash;

    var security_attributes: win32.SECURITY_ATTRIBUTES = .{
        .nLength = 0,
        .lpSecurityDescriptor = null,
        .bInheritHandle = 0,
    };

    if (temp_ok) {
        const file: win32.HANDLE = win32.CreateFileW(
            &temp_file_name,
            win32.FILE_GENERIC_WRITE,
            .{},
            &security_attributes,
            win32.CREATE_ALWAYS,
            win32.FILE_ATTRIBUTE_NORMAL,
            null,
        );
        if (file != win32.INVALID_HANDLE_VALUE) {
            var bytes_written: u32 = undefined;
            var write_ok: bool = false;
            if (win32.WriteFile(file, @ptrCast(source), @intCast(size), &bytes_written, null) != 0) {
                write_ok = bytes_written == size;
            }
            _ = win32.CloseHandle(file);

            if (write_ok) {
                result = win32.MoveFileExW(
                    @ptrCast(&temp_file_name),
                    @ptrCast(existing_file_name),
                    win32.MOVEFILE_REPLACE_EXISTING,
                ) != 0;
            }
        }

        if (!result) {
            _ = win32.DeleteFileW(&temp_file_name);
        }
    }
    return result;
}

fn fileError(file_handle: *shared.PlatformFileHandle, message: [*:0]const u8) callconv(.c) void {
    if (INTERNAL) {
        win32.OutputDebugStringA("WIN32 FILE ERROR: ");
        win32.OutputDebugStringA(message);
        win32.OutputDebugStringA("\n");
    }

    file_handle.no_errors = false;
}

fn errorMessage(error_type: shared.PlatformErrorType, message: [*:0]const u8) callconv(.c) void {
    var caption: [:0]const u8 = "Handmade Hero Warning";
    var message_box_type = win32.MB_OK;
    if (error_type == .Fatal) {
        message_box_type.ICONHAND = 1;
        caption = "Handmade Hero Fatal Error";
    } else {
        message_box_type.ICONHAND = 1;
        message_box_type.ICONQUESTION = 1;
    }

    _ = win32.MessageBoxExA(global_state.default_window_handle, message, caption, message_box_type, 0);

    if (error_type == .Fatal) {
        win32.ExitProcess(1);
    }
}

fn isInLoop() bool {
    const result: bool = global_state.input_recording_index != 0 or global_state.input_playing_index != 0;
    return result;
}

fn allocateMemory(size: MemoryIndex, flags: u64) callconv(.c) ?*PlatformMemoryBlock {
    // We require memory block headers not to change the cache line alignment of an allocation.
    std.debug.assert(@sizeOf(MemoryBlock) == 64);

    const page_size: MemoryIndex = 4096;
    var total_size: MemoryIndex = size + @sizeOf(MemoryBlock);
    var base_offset: MemoryIndex = @sizeOf(MemoryBlock);
    var protected_offset: MemoryIndex = 0;
    if (flags & @backingInt(PlatformMemoryBlockFlags.UnderflowCheck) != 0) {
        total_size = size + 2 * page_size;
        base_offset = 2 * page_size;
        protected_offset = page_size;
    } else if (flags & @backingInt(PlatformMemoryBlockFlags.OverflowCheck) != 0) {
        const size_rounded_up: MemoryIndex = types.alignPow2(@intCast(size), page_size);
        total_size = size_rounded_up + 2 * page_size;
        base_offset = page_size + size_rounded_up - size;
        protected_offset = page_size + size_rounded_up;
    }

    var result: ?*PlatformMemoryBlock = null;
    const opt_block: ?*MemoryBlock = @ptrCast(@alignCast(win32.VirtualAlloc(
        null,
        total_size,
        win32.VIRTUAL_ALLOCATION_TYPE{ .RESERVE = 1, .COMMIT = 1 },
        win32.PAGE_READWRITE,
    )));

    if (opt_block) |b| {
        var block = b;
        block.block.base = @ptrFromInt(@intFromPtr(block) + base_offset);

        std.debug.assert(block.block.used == 0);
        std.debug.assert(block.block.arena_prev == null);

        if (flags &
            (@backingInt(PlatformMemoryBlockFlags.UnderflowCheck) |
                @backingInt(PlatformMemoryBlockFlags.OverflowCheck)) != 0)
        {
            var old_protect: win32.PAGE_PROTECTION_FLAGS = undefined;
            const protected = win32.VirtualProtect(
                @ptrFromInt(@intFromPtr(block) + protected_offset),
                page_size,
                win32.PAGE_NOACCESS,
                &old_protect,
            );
            std.debug.assert(protected != 0);
        }

        const sentinel: *MemoryBlock = &global_state.memory_sentinel;
        block.next = sentinel;
        block.block.size = size;
        block.block.flags = flags;
        block.looping_flags = 0;

        if (isInLoop() and (flags & @backingInt(PlatformMemoryBlockFlags.NotRestored)) == 0) {
            block.looping_flags = @backingInt(MemoryBlockLoopingFlag.AllocatedDuringLooping);
        }

        global_state.memory_mutex.begin();
        block.prev = sentinel.prev;
        block.prev.next = block;
        block.next.prev = block;
        global_state.memory_mutex.end();

        result = &block.block;
    } else {
        outputLastError("Failed to allocate memory");
        unreachable;
    }

    return result;
}

fn freeMemoryBlock(block: *MemoryBlock) void {
    global_state.memory_mutex.begin();
    block.prev.next = block.next;
    block.next.prev = block.prev;
    global_state.memory_mutex.end();

    const result = win32.VirtualFree(@ptrCast(block), 0, win32.MEM_RELEASE);
    std.debug.assert(result != 0);
}

fn deallocateMemory(opt_platform_block: ?*PlatformMemoryBlock) callconv(.c) void {
    if (opt_platform_block) |platform_block| {
        var block: *MemoryBlock = @ptrCast(platform_block);
        if (isInLoop() and (platform_block.flags & @backingInt(PlatformMemoryBlockFlags.NotRestored)) == 0) {
            block.looping_flags = @backingInt(MemoryBlockLoopingFlag.FreedDuringLooping);
        } else {
            freeMemoryBlock(block);
        }
    }
}

const DebugFunctions = if (INTERNAL) struct {
    pub fn debugExecuteSystemCommand(
        path: [*:0]const u8,
        command: [*:0]const u8,
        command_line: [*:0]const u8,
    ) callconv(.c) shared.DebugExecutingProcess {
        var result: shared.DebugExecutingProcess = .{};
        const h_process: *win32.HANDLE = @ptrCast(@alignCast(&result.os_handle));

        var startup_info: win32.STARTUPINFOA = .{
            .cb = @sizeOf(win32.STARTUPINFOA),
            .lpReserved = null,
            .lpDesktop = null,
            .lpTitle = null,
            .dwX = 0,
            .dwY = 0,
            .dwXSize = 0,
            .dwYSize = 0,
            .dwXCountChars = 0,
            .dwYCountChars = 0,
            .dwFillAttribute = 0,
            .dwFlags = win32.STARTUPINFOW_FLAGS{ .USESHOWWINDOW = 1 },
            .wShowWindow = 0,
            .cbReserved2 = 0,
            .lpReserved2 = null,
            .hStdInput = null,
            .hStdOutput = null,
            .hStdError = null,
        };

        var process_info: win32.PROCESS_INFORMATION = .{
            .hProcess = null,
            .hThread = null,
            .dwProcessId = 0,
            .dwThreadId = 0,
        };

        if (win32.CreateProcessA(
            command,
            @constCast(command_line),
            null,
            null,
            win32.FALSE,
            win32.PROCESS_CREATION_FLAGS{},
            null,
            path,
            &startup_info,
            &process_info,
        ) != 0) {
            if (process_info.hProcess) |process_handle| {
                std.debug.assert(@sizeOf(u64) >= @sizeOf(win32.HANDLE));
                h_process.* = process_handle;
            }
        } else {
            h_process.* = win32.INVALID_HANDLE_VALUE;
            std.debug.print("Error executing system command: {d}\n", .{@backingInt(win32.GetLastError())});
        }

        return result;
    }

    pub fn debugGetProcessState(process: shared.DebugExecutingProcess) callconv(.c) shared.DebugExecutingProcessState {
        var result: shared.DebugExecutingProcessState = .{};
        const h_process: *const win32.HANDLE = @ptrCast(&process.os_handle);

        if (h_process.* != win32.INVALID_HANDLE_VALUE) {
            result.started_successfully = true;

            if (win32.WaitForSingleObject(h_process.*, 0) == win32.WAIT_OBJECT_0) {
                var exit_code: u32 = undefined;
                _ = win32.GetExitCodeProcess(h_process.*, &exit_code);
                _ = win32.CloseHandle(h_process.*);
            } else {
                result.is_running = true;
            }
        }

        return result;
    }

    pub fn debugGetMemoryStats() callconv(.c) DebugPlatformMemoryStats {
        global_state.memory_mutex.begin();
        defer global_state.memory_mutex.end();

        var stats: DebugPlatformMemoryStats = .{};
        const sentinel: *MemoryBlock = &global_state.memory_sentinel;
        var source_block = sentinel.next;
        while (source_block != sentinel) : (source_block = source_block.next) {
            std.debug.assert(source_block.block.size <= std.math.maxInt(u32));

            stats.block_count += 1;
            stats.total_size += source_block.block.size;
            stats.total_used += source_block.block.used;
        }

        return stats;
    }
} else struct {
    pub fn debugFreeFileMemory(_: *anyopaque) callconv(.c) void {}
    pub fn debugReadEntireFile(_: [*:0]const u8) callconv(.c) shared.DebugReadFileResult {
        return undefined;
    }
    pub fn debugWriteEntireFile(_: [*:0]const u8, _: u32, _: *anyopaque) callconv(.c) bool {
        return false;
    }
    pub fn debugExecuteSystemCommand(
        _: [*:0]const u8,
        _: [*:0]const u8,
        _: [*:0]const u8,
    ) callconv(.c) shared.DebugExecutingProcess {
        return undefined;
    }
    pub fn debugGetProcessState(_: shared.DebugExecutingProcess) callconv(.c) shared.DebugExecutingProcessState {
        return undefined;
    }
    pub fn debugGetMemoryStats() callconv(.c) DebugPlatformMemoryStats {}
};

fn getLastWriteTime(file_name: [*:0]const u8) win32.FILETIME {
    var last_write_time = win32.FILETIME{
        .dwLowDateTime = 0,
        .dwHighDateTime = 0,
    };

    var find_data: win32.WIN32_FIND_DATAA = undefined;
    const find_handle = win32.FindFirstFileA(file_name, &find_data);
    if (find_handle != 0) {
        last_write_time = find_data.ftLastWriteTime;
        _ = win32.FindClose(find_handle);
    }

    return last_write_time;
}

fn timeIsValid(time: win32.FILETIME) bool {
    return time.dwLowDateTime != 0 or time.dwHighDateTime != 0;
}

fn loadCode(state: *Win32State, loaded: *LoadedCode) void {
    var temp_dll_name: [STATE_FILE_NAME_COUNT:0]u8 = @splat(0);
    const source_dll_name = loaded.dll_full_path;

    var attempt_index: u32 = 0;
    while (attempt_index < 128) : (attempt_index += 1) {
        buildExePathFileNameWithNumber(state, loaded.temp_dll_number, loaded.transient_dll_name, &temp_dll_name);

        loaded.temp_dll_number += 1;
        if (loaded.temp_dll_number >= 1024) {
            loaded.temp_dll_number = 0;
        }

        if (win32.CopyFileA(source_dll_name, @ptrCast(&temp_dll_name), win32.FALSE) != 0) {
            break;
        }
    }

    loaded.last_write_time = getLastWriteTime(source_dll_name);
    loaded.dll = win32.LoadLibraryA(@ptrCast(&temp_dll_name));

    if (loaded.dll) |library| {
        loaded.is_valid = true;
        var function_index: u32 = 0;
        while (function_index < loaded.function_count) : (function_index += 1) {
            if (win32.GetProcAddress(library, loaded.function_names[function_index])) |procedure| {
                loaded.functions[function_index] = @ptrCast(procedure);
            } else {
                loaded.is_valid = false;
            }
        }
    } else {
        outputLastError("LoadLibraryA error");
        @panic("Failed to load game library.");
    }

    if (!loaded.is_valid) {
        unloadCode(loaded);
    }
}

fn checkForCodeChange(loaded: *LoadedCode) bool {
    const last_dll_write_time = getLastWriteTime(loaded.dll_full_path);
    const result: bool = win32.CompareFileTime(&last_dll_write_time, &loaded.last_write_time) != 0;
    return result;
}

fn reloadCode(state: *Win32State, loaded: *LoadedCode) void {
    unloadCode(loaded);
    loadCode(state, loaded);
}

fn unloadCode(loaded: *LoadedCode) void {
    if (loaded.dll) |dll| {
        _ = dll;
        // TODO: Currently, we never unload libraries, because we may still be pointing to strings that are inside
        // them (despite our best efforts). Should we just make "never unload" be the policy?
        // _ = win32.FreeLibrary(dll);
        loaded.dll = null;
    }
    loaded.is_valid = false;
    memory.zeroArray(loaded.function_count, loaded.functions);
}

fn xInputGetStateStub(_: u32, _: ?*win32.XINPUT_STATE) callconv(.winapi) isize {
    return @backingInt(win32.ERROR_DEVICE_NOT_CONNECTED);
}
fn xInputSetStateStub(_: u32, _: ?*win32.XINPUT_VIBRATION) callconv(.winapi) isize {
    return @backingInt(win32.ERROR_DEVICE_NOT_CONNECTED);
}
var XInputGetState: *const fn (u32, ?*win32.XINPUT_STATE) callconv(.winapi) isize = xInputGetStateStub;
var XInputSetState: *const fn (u32, ?*win32.XINPUT_VIBRATION) callconv(.winapi) isize = xInputSetStateStub;

fn loadXInput() void {
    const x_input_library = win32.LoadLibraryA("xinput1_4.dll") orelse win32.LoadLibraryA("xinput1_3.dll") orelse
        win32.LoadLibraryA("xinput9_1_0.dll");

    if (x_input_library) |library| {
        if (win32.GetProcAddress(library, "XInputGetState")) |procedure| {
            XInputGetState = @as(@TypeOf(XInputGetState), @ptrCast(procedure));
        }
        if (win32.GetProcAddress(library, "XInputSetState")) |procedure| {
            XInputSetState = @as(@TypeOf(XInputSetState), @ptrCast(procedure));
        }
    }
}

fn processMouseInput(
    old_input: *shared.GameInput,
    new_input: *shared.GameInput,
    window: win32.HWND,
    draw_region: Rectangle2i,
    window_dimension: Vector2u,
) void {
    TimedBlock.beginBlock(@src(), .ProcessMouseInput);
    defer TimedBlock.endBlock(@src(), .ProcessMouseInput);

    var mouse_point: win32.POINT = undefined;
    if (win32.GetCursorPos(&mouse_point) == win32.TRUE) {
        _ = win32.ScreenToClient(window, &mouse_point);

        const mouse_x: f32 = @as(f32, @floatFromInt(mouse_point.x));
        const mouse_y: f32 =
            @as(f32, @floatFromInt((@as(i32, @intCast(window_dimension.height())) - 1) - mouse_point.y));
        new_input.clip_space_mouse_position = .new(
            math.clampBinormalMapToRange(
                @as(f32, @floatFromInt(draw_region.min.x())),
                @as(f32, @floatFromInt(draw_region.max.x())),
                mouse_x,
            ),
            math.clampBinormalMapToRange(
                @as(f32, @floatFromInt(draw_region.min.y())),
                @as(f32, @floatFromInt(draw_region.max.y())),
                mouse_y,
            ),
            0, // TODO: Add mouse wheel support.
        );

        new_input.shift_down = win32.GetKeyState(@backingInt(win32.VK_SHIFT)) & (1 << 7) != 0;
        new_input.alt_down = win32.GetKeyState(@backingInt(win32.VK_MENU)) & (1 << 7) != 0;
        new_input.control_down = win32.GetKeyState(@backingInt(win32.VK_CONTROL)) & (1 << 7) != 0;
    }

    const win_button_ids = [_]win32.VIRTUAL_KEY{
        win32.VK_LBUTTON,
        win32.VK_MBUTTON,
        win32.VK_RBUTTON,
        win32.VK_XBUTTON1,
        win32.VK_XBUTTON2,
    };

    var button_index: u32 = 0;
    while (button_index < old_input.mouse_buttons.len) : (button_index += 1) {
        new_input.mouse_buttons[button_index] = old_input.mouse_buttons[button_index];
        new_input.mouse_buttons[button_index].half_transitions = 0;

        processKeyboardInputMessage(
            &new_input.mouse_buttons[button_index],
            win32.GetKeyState(@backingInt(win_button_ids[button_index])) & (1 << 7) != 0,
        );
    }
}

fn processXInput(
    xbox_controller_present: *[win32.XUSER_MAX_COUNT]bool,
    old_input: *shared.GameInput,
    new_input: *shared.GameInput,
) void {
    TimedBlock.beginBlock(@src(), .ProcessXInput);
    defer TimedBlock.endBlock(@src(), .ProcessXInput);

    var dwResult: isize = 0;
    var controller_index: u8 = 0;

    var max_controller_count = win32.XUSER_MAX_COUNT;
    if (max_controller_count > (shared.MAX_CONTROLLER_COUNT - 1)) {
        max_controller_count = shared.MAX_CONTROLLER_COUNT;
    }

    while (controller_index < max_controller_count) : (controller_index += 1) {
        const our_controller_index = controller_index + 1;
        const old_controller = &old_input.controllers[our_controller_index];
        const new_controller = &new_input.controllers[our_controller_index];

        var controller_state: win32.XINPUT_STATE = undefined;

        if (xbox_controller_present[controller_index]) {
            dwResult = XInputGetState(controller_index, &controller_state);

            if (dwResult == @backingInt(win32.ERROR_SUCCESS)) {
                // Controller is connected
                const pad = &controller_state.Gamepad;
                new_controller.is_connected = true;
                new_controller.is_analog = old_controller.is_analog;

                var trigger_max: u8 = pad.bLeftTrigger;
                if (pad.bRightTrigger > trigger_max) {
                    trigger_max = pad.bRightTrigger;
                }
                new_controller.clutch_max = @as(f32, @floatFromInt(trigger_max)) / 255;

                // Left stick X.
                new_controller.stick_average_x = processXInputStick(
                    pad.sThumbLX,
                    @bitCast(win32.XINPUT_GAMEPAD_LEFT_THUMB_DEADZONE),
                );

                // Left stick Y.
                new_controller.stick_average_y = processXInputStick(
                    pad.sThumbLY,
                    @bitCast(win32.XINPUT_GAMEPAD_LEFT_THUMB_DEADZONE),
                );

                if (new_controller.stick_average_x != 0.0 or new_controller.stick_average_y != 0.0) {
                    new_controller.is_analog = true;
                }

                // D-pad overrides the stick value.
                if (pad.wButtons.DPAD_UP > 0) {
                    new_controller.stick_average_y = 1.0;
                    new_controller.is_analog = false;
                } else if (pad.wButtons.DPAD_DOWN > 0) {
                    new_controller.stick_average_y = -1.0;
                    new_controller.is_analog = false;
                }
                if ((pad.wButtons.DPAD_LEFT) > 0) {
                    new_controller.stick_average_x = -1.0;
                    new_controller.is_analog = false;
                } else if (pad.wButtons.DPAD_RIGHT > 0) {
                    new_controller.stick_average_x = 1.0;
                    new_controller.is_analog = false;
                }

                // Movement buttons based on left stick.
                const threshold = 0.5;
                processXInputDigitalButton(
                    if (new_controller.stick_average_y > threshold) 1 else 0,
                    1,
                    &old_controller.move_up,
                    &new_controller.move_up,
                );
                processXInputDigitalButton(
                    if (new_controller.stick_average_y < -threshold) 1 else 0,
                    1,
                    &old_controller.move_down,
                    &new_controller.move_down,
                );
                processXInputDigitalButton(
                    if (new_controller.stick_average_x < -threshold) 1 else 0,
                    1,
                    &old_controller.move_left,
                    &new_controller.move_left,
                );
                processXInputDigitalButton(
                    if (new_controller.stick_average_x > threshold) 1 else 0,
                    1,
                    &old_controller.move_right,
                    &new_controller.move_right,
                );

                // Main buttons.
                processXInputDigitalButton(
                    @bitCast(pad.wButtons),
                    @bitCast(win32.XINPUT_GAMEPAD_A),
                    &old_controller.action_down,
                    &new_controller.action_down,
                );
                processXInputDigitalButton(
                    @bitCast(pad.wButtons),
                    @bitCast(win32.XINPUT_GAMEPAD_B),
                    &old_controller.action_right,
                    &new_controller.action_right,
                );
                processXInputDigitalButton(
                    @bitCast(pad.wButtons),
                    @bitCast(win32.XINPUT_GAMEPAD_X),
                    &old_controller.action_left,
                    &new_controller.action_left,
                );
                processXInputDigitalButton(
                    @bitCast(pad.wButtons),
                    @bitCast(win32.XINPUT_GAMEPAD_Y),
                    &old_controller.action_up,
                    &new_controller.action_up,
                );

                // Shoulder buttons.
                processXInputDigitalButton(
                    @bitCast(pad.wButtons),
                    @bitCast(win32.XINPUT_GAMEPAD_LEFT_SHOULDER),
                    &old_controller.left_shoulder,
                    &new_controller.left_shoulder,
                );
                processXInputDigitalButton(
                    @bitCast(pad.wButtons),
                    @bitCast(win32.XINPUT_GAMEPAD_RIGHT_SHOULDER),
                    &old_controller.right_shoulder,
                    &new_controller.right_shoulder,
                );

                // Special buttons.
                processXInputDigitalButton(
                    @bitCast(pad.wButtons),
                    @bitCast(win32.XINPUT_GAMEPAD_START),
                    &old_controller.start_button,
                    &new_controller.start_button,
                );
                processXInputDigitalButton(
                    @bitCast(pad.wButtons),
                    @bitCast(win32.XINPUT_GAMEPAD_BACK),
                    &old_controller.back_button,
                    &new_controller.back_button,
                );
            } else {
                // Controller is not connected
                new_controller.is_connected = false;
                xbox_controller_present[controller_index] = false;
            }
        }
    }
}

fn processXInputDigitalButton(
    x_input_button_state: u16,
    button_bit: u16,
    old_state: *shared.ControllerButtonState,
    new_state: *shared.ControllerButtonState,
) void {
    new_state.ended_down = (x_input_button_state & button_bit) > 0;
    new_state.half_transitions = if (old_state.ended_down != new_state.ended_down) 1 else 0;
}

fn processXInputStick(value: i16, dead_zone: i16) f32 {
    var result: f32 = 0;
    const float_value: f32 = @floatFromInt(value);
    const float_dead_zone: f32 = @floatFromInt(dead_zone);

    if (value < -@as(i16, @intCast(dead_zone))) {
        result = (float_value + float_dead_zone) / (32768.0 - float_dead_zone);
    } else if (value > dead_zone) {
        result = (float_value - float_dead_zone) / (32767.0 - float_dead_zone);
    }

    return result;
}

fn processPendingMessages(
    state: *Win32State,
    window_handle: win32.HWND,
    keyboard_controller: *shared.ControllerInput,
    input: *shared.GameInput,
) void {
    var message: win32.MSG = undefined;
    _ = window_handle;
    while (true) {
        TimedBlock.beginBlock(@src(), .PeekMessage);

        const skip_messages = [_]u32{
            // win32.WM_PAINT,
            // Ignoring WM_MOUSEMOVE lead to performance issues.
            // win32.WM_MOUSEMOVE,
            // Guard against an unknown message which spammed the game on Casey's machine.
            0x738,
            0xffffffff,
        };

        var got_message: bool = false;
        var last_message: u32 = 0;
        for (skip_messages) |skip| {
            got_message = win32.PeekMessageW(
                &message,
                null,
                last_message,
                skip - 1,
                win32.PM_REMOVE,
            ) != 0;

            if (got_message) {
                break;
            }

            last_message = skip +% 1;
        }

        TimedBlock.endBlock(@src(), .PeekMessage);

        if (!got_message) {
            break;
        }

        switch (message.message) {
            win32.WM_QUIT => running = false,
            win32.WM_SYSKEYDOWN, win32.WM_SYSKEYUP, win32.WM_KEYDOWN, win32.WM_KEYUP => {
                processKeyboardInput(message, keyboard_controller, input, state);
            },
            else => {
                _ = win32.TranslateMessage(&message);
                _ = win32.DispatchMessageW(&message);
            },
        }
    }
}

fn processKeyboardInput(
    message: win32.MSG,
    keyboard_controller: *shared.ControllerInput,
    input: *shared.GameInput,
    state: *Win32State,
) void {
    const vk_code = message.wParam;
    const alt_was_down: bool = if ((message.lParam & (1 << 29) != 0)) true else false;
    // const shift_was_down: bool = win32.GetKeyState(@backingInt(win32.VK_SHIFT)) & (1 << 7) != 0;
    const was_down: bool = if ((message.lParam & (1 << 30) != 0)) true else false;
    const is_down: bool = if ((message.lParam & @as(isize, @intCast(1 << 31)) == 0)) true else false;

    if (is_down != was_down) {
        switch (vk_code) {
            'W' => {
                processKeyboardInputMessage(&keyboard_controller.move_up, is_down);
            },
            'A' => {
                processKeyboardInputMessage(&keyboard_controller.move_left, is_down);
            },
            'S' => {
                processKeyboardInputMessage(&keyboard_controller.move_down, is_down);
            },
            'D' => {
                processKeyboardInputMessage(&keyboard_controller.move_right, is_down);
            },
            'Q' => {
                processKeyboardInputMessage(&keyboard_controller.left_shoulder, is_down);
            },
            'E' => {
                processKeyboardInputMessage(&keyboard_controller.right_shoulder, is_down);
            },
            @backingInt(win32.VK_UP) => {
                processKeyboardInputMessage(&keyboard_controller.action_up, is_down);
            },
            @backingInt(win32.VK_DOWN) => {
                processKeyboardInputMessage(&keyboard_controller.action_down, is_down);
            },
            @backingInt(win32.VK_LEFT) => {
                processKeyboardInputMessage(&keyboard_controller.action_left, is_down);
            },
            @backingInt(win32.VK_RIGHT) => {
                processKeyboardInputMessage(&keyboard_controller.action_right, is_down);
            },
            @backingInt(win32.VK_ESCAPE) => {
                processKeyboardInputMessage(&keyboard_controller.back_button, is_down);
            },
            @backingInt(win32.VK_SPACE), @backingInt(win32.VK_SHIFT) => {
                const either_down: bool =
                    (win32.GetKeyState(@backingInt(win32.VK_SHIFT)) & (1 << 7) != 0) or
                    (win32.GetKeyState(@backingInt(win32.VK_SPACE)) & (1 << 7) != 0);
                keyboard_controller.clutch_max = if (either_down) 1 else 0;
            },
            @backingInt(win32.VK_RETURN) => {
                if (is_down and alt_was_down) {
                    if (message.hwnd) |window| {
                        toggleFullscreen(window);
                    }
                } else {
                    processKeyboardInputMessage(&keyboard_controller.start_button, is_down);
                }
            },
            'P' => {
                if (INTERNAL and is_down) {
                    paused = !paused;
                }
            },
            'L' => {
                if (INTERNAL and is_down) {
                    if (alt_was_down) {
                        beginInputPlayback(state, 1);
                    } else {
                        if (state.input_recording_index == 0 and state.input_playing_index == 0) {
                            beginRecordingInput(state, 1);
                        } else if (state.input_recording_index > 0) {
                            endRecordingInput(state);
                            beginInputPlayback(state, 1);
                        } else if (state.input_playing_index > 0) {
                            endInputPlayback(state);
                        }
                    }
                }
            },
            @backingInt(win32.VK_F1)...@backingInt(win32.VK_F12) => {
                if (is_down) {
                    if (alt_was_down and vk_code == @backingInt(win32.VK_F4)) {
                        running = false;
                    } else {
                        input.f_key_pressed[vk_code - @backingInt(win32.VK_F1) + 1] = true;
                    }
                }
            },
            else => {},
        }
    }
}

fn processKeyboardInputMessage(
    new_state: *shared.ControllerButtonState,
    is_down: bool,
) void {
    if (new_state.ended_down != is_down) {
        new_state.ended_down = is_down;
        new_state.half_transitions += 1;
    }
}

fn initDirectSound(window: win32.HWND, samples_per_second: u32, buffer_size: u32) void {
    // Load the library.
    if (win32.LoadLibraryA("dsound.dll")) |library| {
        if (win32.GetProcAddress(library, "DirectSoundCreate")) |procedure| {
            var DirectSoundCreate: *const fn (?*const win32.Guid, ?*?*win32.IDirectSound, ?*win32.IUnknown) callconv(.winapi) win32.HRESULT = undefined;
            DirectSoundCreate = @as(@TypeOf(DirectSoundCreate), @ptrCast(procedure));

            // Create the DirectSound object.
            var opt_direct_sound: ?*win32.IDirectSound = undefined;
            if (succeeded(DirectSoundCreate(null, &opt_direct_sound, null))) {
                if (opt_direct_sound) |direct_sound| {
                    var wave_format = win32.WAVEFORMATEX{
                        .wFormatTag = win32.WAVE_FORMAT_PCM,
                        .nChannels = 2,
                        .nSamplesPerSec = samples_per_second,
                        .nAvgBytesPerSec = 0,
                        .nBlockAlign = 0,
                        .wBitsPerSample = 16,
                        .cbSize = 0,
                    };

                    wave_format.nBlockAlign = (wave_format.nChannels * wave_format.wBitsPerSample) / 8;
                    wave_format.nAvgBytesPerSec = wave_format.nSamplesPerSec * wave_format.nBlockAlign;

                    if (succeeded(direct_sound.vtable.SetCooperativeLevel(direct_sound, window, win32.DSSCL_PRIORITY))) {
                        // Create the primary buffer.
                        var buffer_description = win32.DSBUFFERDESC{
                            .dwSize = @sizeOf(win32.DSBUFFERDESC),
                            .dwFlags = win32.DSBCAPS_PRIMARYBUFFER,
                            .dwBufferBytes = 0,
                            .dwReserved = 0,
                            .lpwfxFormat = null,
                            .guid3DAlgorithm = win32.Guid.initString("00000000-0000-0000-0000-000000000000"),
                        };
                        var opt_primary_buffer: ?*win32.IDirectSoundBuffer = undefined;

                        if (succeeded(direct_sound.vtable.CreateSoundBuffer(direct_sound, &buffer_description, &opt_primary_buffer, null))) {
                            if (opt_primary_buffer) |primary_buffer| {
                                if (succeeded(primary_buffer.vtable.SetFormat(primary_buffer, &wave_format))) {
                                    win32.OutputDebugStringA("Primary buffer created!\n");
                                }
                            }
                        }
                    }

                    // Create the secondary buffer.
                    var buffer_description = win32.DSBUFFERDESC{
                        .dwSize = @sizeOf(win32.DSBUFFERDESC),
                        .dwFlags = win32.DSBCAPS_GETCURRENTPOSITION2,
                        .dwBufferBytes = buffer_size,
                        .dwReserved = 0,
                        .lpwfxFormat = &wave_format,
                        .guid3DAlgorithm = win32.Guid.initString("00000000-0000-0000-0000-000000000000"),
                    };

                    if (INTERNAL) {
                        buffer_description.dwFlags |= win32.DSBCAPS_GLOBALFOCUS;
                    }

                    if (succeeded(direct_sound.vtable.CreateSoundBuffer(direct_sound, &buffer_description, &opt_secondary_buffer, null))) {
                        if (opt_secondary_buffer != null) {
                            win32.OutputDebugStringA("Secondary buffer created!\n");
                        }
                    }
                }
            }
        }
    }
}

fn clearSoundBuffer(sound_output: *SoundOutput, secondary_buffer: *win32.IDirectSoundBuffer) void {
    var region1: ?*anyopaque = undefined;
    var region1_size: std.os.windows.DWORD = 0;
    var region2: ?*anyopaque = undefined;
    var region2_size: std.os.windows.DWORD = 0;

    if (succeeded(secondary_buffer.vtable.Lock(
        secondary_buffer,
        0,
        sound_output.secondary_buffer_size,
        &region1,
        &region1_size,
        &region2,
        &region2_size,
        0,
    ))) {
        if (region1) |region| {
            var sample_out: [*]u8 = @ptrCast(@alignCast(region));
            var byte_index: u32 = 0;
            while (byte_index < region1_size) {
                sample_out[0] = 0;
                sample_out += 1;
                byte_index += 1;
            }
        }

        if (region2) |region| {
            var sample_out: [*]u8 = @ptrCast(@alignCast(region));
            var byte_index: u32 = 0;
            while (byte_index < region2_size) {
                sample_out[0] = 0;
                sample_out += 1;
                byte_index += 1;
            }
        }

        _ = secondary_buffer.vtable.Unlock(secondary_buffer, region1, region1_size, region2, region2_size);
    }
}

fn fillSoundBuffer(sound_output: *SoundOutput, secondary_buffer: *win32.IDirectSoundBuffer, info: *SoundOutputInfo) void {
    var region1: ?*anyopaque = undefined;
    var region1_size: std.os.windows.DWORD = 0;
    var region2: ?*anyopaque = undefined;
    var region2_size: std.os.windows.DWORD = 0;

    if (succeeded(secondary_buffer.vtable.Lock(
        secondary_buffer,
        info.byte_to_lock,
        info.bytes_to_write,
        &region1,
        &region1_size,
        &region2,
        &region2_size,
        0,
    ))) {
        var source_sample: [*]i16 = info.output_buffer.samples;

        if (region1) |region| {
            var sample_out: [*]i16 = @ptrCast(@alignCast(region));
            var sample_index: u32 = 0;
            const region1_sample_count = region1_size / sound_output.bytes_per_sample;
            while (sample_index < region1_sample_count) {
                sample_out[0] = source_sample[0];
                sample_out += 1;
                source_sample += 1;

                sample_out[0] = source_sample[0];
                sample_out += 1;
                source_sample += 1;

                sample_index += 1;
                sound_output.running_sample_index += 1;
            }
        }

        if (region2) |region| {
            var sample_out: [*]i16 = @ptrCast(@alignCast(region));
            var sample_index: u32 = 0;
            const region2_sample_count = region2_size / sound_output.bytes_per_sample;
            while (sample_index < region2_sample_count) {
                sample_out[0] = source_sample[0];
                sample_out += 1;
                source_sample += 1;

                sample_out[0] = source_sample[0];
                sample_out += 1;
                source_sample += 1;

                sample_index += 1;
                sound_output.running_sample_index += 1;
            }
        }

        _ = secondary_buffer.vtable.Unlock(secondary_buffer, region1, region1_size, region2, region2_size);
    }
}

fn getWindowDimension(window: win32.HWND) Vector2u {
    var client_rect: win32.RECT = undefined;
    _ = win32.GetClientRect(window, &client_rect);

    return Vector2u.new(
        @intCast(client_rect.right - client_rect.left),
        @intCast(client_rect.bottom - client_rect.top),
    );
}

fn windowProcedure(
    window: win32.HWND,
    message: u32,
    w_param: win32.WPARAM,
    l_param: win32.LPARAM,
) callconv(.winapi) win32.LRESULT {
    var result: win32.LRESULT = 0;

    switch (message) {
        win32.WM_QUIT, win32.WM_CLOSE, win32.WM_DESTROY => {
            running = false;
        },
        win32.WM_WINDOWPOSCHANGING => {
            if (win32.GetKeyState(@backingInt(win32.VK_SHIFT)) & (1 << 7) != 0) {
                var new_pos: *win32.WINDOWPOS = @ptrFromInt(@as(usize, @intCast(l_param)));
                var window_rect: win32.RECT = undefined;
                var client_rect: win32.RECT = undefined;
                if (win32.GetWindowRect(window, &window_rect) == 1) {
                    if (win32.GetClientRect(window, &client_rect) == 1) {
                        const client_width = (client_rect.right - client_rect.left);
                        const client_height = (client_rect.bottom - client_rect.top);
                        const width_add = (window_rect.right - window_rect.left) - client_width;
                        const height_add = (window_rect.bottom - window_rect.top) - client_height;
                        const render_width: i32 = @intCast(global_enforced_aspect_ratio.width());
                        const render_height: i32 = @intCast(global_enforced_aspect_ratio.height());

                        if (render_width > 0 and render_height > 0) {
                            const new_cx = @divFloor((render_width * (new_pos.cy - height_add)), render_height);
                            const new_cy = @divFloor((render_height * (new_pos.cx - width_add)), render_width);

                            if (@abs(new_pos.cx - new_cx) > @abs(new_pos.cy - new_cy)) {
                                new_pos.cx = new_cx + width_add;
                            } else {
                                new_pos.cy = new_cy + height_add;
                            }
                        }
                    }
                }
            }

            result = win32.DefWindowProcW(window, message, w_param, l_param);
        },
        win32.WM_WINDOWPOSCHANGED => {
            const new_pos: *win32.WINDOWPOS = @ptrFromInt(@as(usize, @intCast(l_param)));

            var becomingFullscreen: bool = false;
            var monitor_info: win32.MONITORINFO = undefined;
            monitor_info.cbSize = @sizeOf(win32.MONITORINFO);
            if (win32.GetMonitorInfoW(
                win32.MonitorFromWindow(window, win32.MONITOR_DEFAULTTOPRIMARY),
                &monitor_info,
            ) != 0) {
                const monitor_width: i32 = monitor_info.rcMonitor.right - monitor_info.rcMonitor.left;
                const monitor_height: i32 = monitor_info.rcMonitor.bottom - monitor_info.rcMonitor.top;

                becomingFullscreen = (monitor_info.rcMonitor.left == new_pos.x and
                    monitor_info.rcMonitor.top == new_pos.y and
                    monitor_width == new_pos.cx and
                    monitor_height == new_pos.cy);
            }

            const old_style = win32.GetWindowLongW(window, win32.GWL_STYLE);
            const fullscreen_style: i32 = old_style & ~@as(i32, @bitCast(win32.WS_OVERLAPPEDWINDOW));
            const windowed_style: i32 = old_style | @as(i32, @bitCast(win32.WS_OVERLAPPEDWINDOW));
            const new_style = if (becomingFullscreen) fullscreen_style else windowed_style;
            if (old_style != new_style) {
                _ = win32.SetWindowLongW(window, win32.GWL_STYLE, new_style);
            }
            result = win32.DefWindowProcW(window, message, w_param, l_param);
        },
        win32.WM_SETCURSOR => {
            if (show_debug_cursor) {
                // _ = win32.SetCursor(win32.LoadCursorW(null, win32.IDC_ARROW));
                result = win32.DefWindowProcW(window, message, w_param, l_param);
            } else {
                _ = win32.SetCursor(null);
            }
        },
        win32.WM_SIZE => {},
        win32.WM_ACTIVATEAPP => {
            if (INTERNAL) {
                const active = (w_param != 0);
                _ = win32.SetLayeredWindowAttributes(
                    window,
                    .black,
                    if (active) DEBUG_WINDOW_ACTIVE_OPACITY else DEBUG_WINDOW_INACTIVE_OPACITY,
                    win32.LWA_ALPHA,
                );
            }
            win32.OutputDebugStringA("WM_ACTIVATEAPP\n");
            result = 1;
        },
        win32.WM_PAINT => {
            var paint: win32.PAINTSTRUCT = undefined;
            const opt_device_context: ?win32.HDC = win32.BeginPaint(window, &paint);
            _ = opt_device_context;
            // if (opt_device_context) |device_context| {
            //     const window_dimension = getWindowDimension(window);
            //     displayBufferInWindow(&back_buffer, device_context, window, window_dimension.width, window_dimension.height);
            // }
            _ = win32.EndPaint(window, &paint);
        },
        win32.WM_SYSKEYDOWN, win32.WM_SYSKEYUP, win32.WM_KEYDOWN, win32.WM_KEYUP => {
            // No keyboard input should come from anywhere other than the main loop.
            std.debug.assert(false);
        },
        else => {
            result = win32.DefWindowProcW(window, message, w_param, l_param);
        },
    }

    return result;
}

fn toggleFullscreen(window: win32.HWND) void {
    const style = win32.GetWindowLongW(window, win32.GWL_STYLE);

    if ((style & @as(i32, @bitCast(win32.WS_OVERLAPPEDWINDOW))) != 0) {
        var monitor_info: win32.MONITORINFO = undefined;
        monitor_info.cbSize = @sizeOf(win32.MONITORINFO);

        if (win32.GetWindowPlacement(window, &window_placement) != 0 and
            win32.GetMonitorInfoW(win32.MonitorFromWindow(window, win32.MONITOR_DEFAULTTOPRIMARY), &monitor_info) != 0)
        {
            // Set fullscreen.
            _ = win32.SetWindowPos(
                window,
                if (INTERNAL or DEBUG) win32.HWND_NOTOPMOST else win32.HWND_TOPMOST,
                monitor_info.rcMonitor.left,
                monitor_info.rcMonitor.top,
                monitor_info.rcMonitor.right - monitor_info.rcMonitor.left,
                monitor_info.rcMonitor.bottom - monitor_info.rcMonitor.top,
                win32.SET_WINDOW_POS_FLAGS{ .NOOWNERZORDER = 1, .DRAWFRAME = 1 },
            );
        }
    } else {
        // Set windowed.
        _ = win32.SetWindowPlacement(window, &window_placement);
        _ = win32.SetWindowPos(
            window,
            null,
            0,
            0,
            0,
            0,
            win32.SET_WINDOW_POS_FLAGS{ .NOMOVE = 1, .NOSIZE = 1, .NOZORDER = 1, .NOOWNERZORDER = 1, .DRAWFRAME = 1 },
        );
    }
}

fn getWallClock() win32.LARGE_INTEGER {
    var result: win32.LARGE_INTEGER = undefined;
    _ = win32.QueryPerformanceCounter(&result);
    return result;
}

fn getSecondsElapsed(start: win32.LARGE_INTEGER, end: win32.LARGE_INTEGER) f32 {
    return @as(f32, @floatFromInt(end.QuadPart - start.QuadPart)) / @as(f32, @floatFromInt(perf_count_frequency));
}

fn getExeFileName(state: *Win32State) void {
    state.exe_file_name = @splat(0);

    _ = win32.GetModuleFileNameA(null, &state.exe_file_name, @sizeOf(u8) * STATE_FILE_NAME_COUNT);

    state.one_past_last_exe_file_name_slash = @intFromPtr(&state.exe_file_name);
    var scan: [*]const u8 = @ptrCast(&state.exe_file_name);
    while (scan[0] != 0) : (scan += 1) {
        if (scan[0] == '\\') {
            state.one_past_last_exe_file_name_slash = @intFromPtr(scan) + 1;
        }
    }
}

fn buildExePathFileNameWithNumber(state: *Win32State, unique: u32, file_name: []const u8, dest: [:0]u8) void {
    const a: String = .{
        .data = @ptrCast(&state.exe_file_name),
        .count = state.one_past_last_exe_file_name_slash - @intFromPtr(&state.exe_file_name),
    };
    const b: String = .fromSlice(file_name);

    if (unique == 0) {
        _ = shared.formatString(dest.len, @ptrCast(dest.ptr), "%S%S", .{ a, b });
    } else {
        _ = shared.formatString(dest.len, @ptrCast(dest.ptr), "%S%d_%S", .{ a, unique, b });
    }
}

fn buildExePathFileName(state: *Win32State, file_name: []const u8, dest: [:0]u8) void {
    buildExePathFileNameWithNumber(state, 0, file_name, dest);
}

fn getInputFileLocation(state: *Win32State, is_input: bool, slot_index: u32, dest: [:0]u8) void {
    var temp: [64]u8 = undefined;
    var arglist = .{ slot_index, if (is_input) "input" else "state" };
    _ = win32.wvsprintfA(@ptrCast(&temp), "loop_edit_%d_%s.hmi", @ptrCast(&arglist));
    buildExePathFileName(state, &temp, dest);
}

var integrity_fail_counter: u32 = 0;
fn verifyMemoryListIntegrity() void {
    global_state.memory_mutex.begin();
    defer global_state.memory_mutex.end();

    const sentinel: *MemoryBlock = &global_state.memory_sentinel;
    var source_block = sentinel.next;
    while (source_block != sentinel) : (source_block = source_block.next) {
        std.debug.assert(source_block.block.size <= std.math.maxInt(u32));
    }

    integrity_fail_counter += 1;
}

fn beginRecordingInput(state: *Win32State, input_recording_index: u32) void {
    var file_path: [STATE_FILE_NAME_COUNT:0]u8 = @splat(0);
    getInputFileLocation(state, true, @intCast(input_recording_index), &file_path);
    state.recording_handle = win32.CreateFileA(
        &file_path,
        win32.FILE_GENERIC_WRITE,
        win32.FILE_SHARE_NONE,
        null,
        win32.FILE_CREATION_DISPOSITION.CREATE_ALWAYS,
        win32.FILE_FLAGS_AND_ATTRIBUTES{},
        null,
    );

    if (state.playback_handle != win32.INVALID_HANDLE_VALUE) {
        state.input_recording_index = input_recording_index;

        var bytes_written: u32 = undefined;
        const sentinel: *MemoryBlock = &global_state.memory_sentinel;

        global_state.memory_mutex.begin();
        var source_block = sentinel.next;
        while (source_block != sentinel) : (source_block = source_block.next) {
            if ((source_block.block.flags & @backingInt(PlatformMemoryBlockFlags.NotRestored)) == 0) {
                const base_pointer = source_block.block.base;
                var dest_block: SavedMemoryBlock = .{
                    .base_pointer = @intFromPtr(base_pointer),
                    .size = source_block.block.size,
                };
                _ = win32.WriteFile(
                    state.recording_handle,
                    @ptrCast(&dest_block),
                    @sizeOf(SavedMemoryBlock),
                    &bytes_written,
                    null,
                );

                std.debug.assert(dest_block.size <= std.math.maxInt(u32));

                _ = win32.WriteFile(
                    state.recording_handle,
                    base_pointer,
                    @intCast(dest_block.size),
                    &bytes_written,
                    null,
                );
            }
        }
        global_state.memory_mutex.end();

        var dest_block: SavedMemoryBlock = .{};
        _ = win32.WriteFile(
            state.recording_handle,
            @ptrCast(&dest_block),
            @sizeOf(SavedMemoryBlock),
            &bytes_written,
            null,
        );
    }
}

fn recordInput(state: *Win32State, new_input: *shared.GameInput) void {
    var bytes_written: u32 = undefined;
    _ = win32.WriteFile(state.recording_handle, @ptrCast(new_input), @sizeOf(@TypeOf(new_input.*)), &bytes_written, null);
}

fn endRecordingInput(state: *Win32State) void {
    _ = win32.CloseHandle(state.recording_handle);
    state.input_recording_index = 0;
    state.recording_handle = undefined;
}

fn clearBlocksByMask(state: *Win32State, mask: u64) void {
    var block_iter: *MemoryBlock = state.memory_sentinel.next;
    while (block_iter != &state.memory_sentinel) {
        const block = block_iter;
        block_iter = block_iter.next;

        if ((block.looping_flags & mask) == mask) {
            freeMemoryBlock(block);
        } else {
            block.looping_flags = 0;
        }
    }
}

fn beginInputPlayback(state: *Win32State, input_playing_index: u32) void {
    clearBlocksByMask(state, @backingInt(MemoryBlockLoopingFlag.AllocatedDuringLooping));

    var file_path: [STATE_FILE_NAME_COUNT:0]u8 = @splat(0);
    getInputFileLocation(state, true, @intCast(input_playing_index), &file_path);
    state.playback_handle = win32.CreateFileA(
        &file_path,
        win32.FILE_GENERIC_READ,
        win32.FILE_SHARE_NONE,
        null,
        win32.FILE_CREATION_DISPOSITION.OPEN_EXISTING,
        win32.FILE_FLAGS_AND_ATTRIBUTES{},
        null,
    );

    if (state.playback_handle != win32.INVALID_HANDLE_VALUE) {
        state.input_playing_index = input_playing_index;

        while (true) {
            var block: SavedMemoryBlock = .{};
            var bytes_read: u32 = undefined;
            _ = win32.ReadFile(
                state.playback_handle,
                &block,
                @sizeOf(SavedMemoryBlock),
                &bytes_read,
                null,
            );

            if (block.base_pointer != 0) {
                std.debug.assert(block.size <= std.math.maxInt(u32));

                _ = win32.ReadFile(
                    state.playback_handle,
                    @ptrFromInt(block.base_pointer),
                    @intCast(block.size),
                    &bytes_read,
                    null,
                );
            } else {
                break;
            }
        }
    }
}

fn playbackInput(state: *Win32State, new_input: *shared.GameInput) void {
    var bytes_read: u32 = undefined;
    if (win32.ReadFile(state.playback_handle, new_input, @sizeOf(@TypeOf(new_input.*)), &bytes_read, null) == 0 or bytes_read == 0) {
        const playing_index = state.input_playing_index;
        endInputPlayback(state);
        beginInputPlayback(state, playing_index);

        _ = win32.ReadFile(state.playback_handle, new_input, @sizeOf(@TypeOf(new_input.*)), &bytes_read, null);
    }
}

fn endInputPlayback(state: *Win32State) void {
    clearBlocksByMask(state, @backingInt(MemoryBlockLoopingFlag.FreedDuringLooping));

    _ = win32.CloseHandle(state.playback_handle);
    state.input_playing_index = 0;
    state.playback_handle = undefined;
}

fn makeQueue(queue: *shared.PlatformWorkQueue, thread_count: i32, startups: [*]ThreadStartup) void {
    const initial_count = 0;
    const opt_semaphore_handle = win32.CreateSemaphoreExA(
        null,
        initial_count,
        thread_count,
        null,
        0,
        0x1F0003, // win32.SEMAPHORE_ALL_ACCESS,
    );

    if (opt_semaphore_handle) |semaphore_handle| {
        queue.semaphore_handle = semaphore_handle;

        var thread_index: u32 = 0;
        while (thread_index < thread_count) : (thread_index += 1) {
            var thread_id: std.os.windows.DWORD = undefined;
            var startup: [*]ThreadStartup = startups + thread_index;
            startup[0].queue = queue;

            const thread_handle = win32.CreateThread(
                null,
                types.megabytes(1),
                threadProc,
                @ptrCast(@constCast(startup)),
                win32.THREAD_CREATE_RUN_IMMEDIATELY,
                &thread_id,
            );

            _ = win32.CloseHandle(thread_handle);
        }
    }
}

pub fn addQueueEntry(
    queue: *shared.PlatformWorkQueue,
    callback: shared.PlatformWorkQueueCallback,
    data: *anyopaque,
) callconv(.c) void {
    const original_next_entry_to_write = @atomicLoad(u32, &queue.next_entry_to_write, .acquire);
    const original_next_entry_to_read = @atomicLoad(u32, &queue.next_entry_to_read, .acquire);
    const new_next_entry_to_write: u32 = @mod(original_next_entry_to_write + 1, @as(u32, @intCast(queue.entries.len)));
    std.debug.assert(new_next_entry_to_write != original_next_entry_to_read);

    var entry = &queue.entries[original_next_entry_to_write];
    entry.data = data;
    entry.callback = callback;
    _ = @atomicRmw(u32, &queue.completion_goal, .Add, 1, .monotonic);

    @atomicStore(u32, &queue.next_entry_to_write, new_next_entry_to_write, .release);
    _ = win32.ReleaseSemaphore(queue.semaphore_handle, 1, null);
}

pub fn completeAllQueuedWork(queue: *shared.PlatformWorkQueue) callconv(.c) void {
    while (@atomicLoad(u32, &queue.completion_goal, .acquire) != @atomicLoad(u32, &queue.completion_count, .acquire)) {
        _ = doNextWorkQueueEntry(queue);
    }

    @atomicStore(u32, &queue.completion_goal, 0, .release);
    @atomicStore(u32, &queue.completion_count, 0, .release);
}

pub fn doNextWorkQueueEntry(queue: *shared.PlatformWorkQueue) bool {
    var should_wait = false;

    const original_next_entry_to_read = @atomicLoad(u32, &queue.next_entry_to_read, .acquire);
    const new_next_entry_to_read: u32 = @mod(original_next_entry_to_read + 1, @as(u32, @intCast(queue.entries.len)));
    if (original_next_entry_to_read != @atomicLoad(u32, &queue.next_entry_to_write, .acquire)) {
        if (@cmpxchgStrong(
            u32,
            &queue.next_entry_to_read,
            original_next_entry_to_read,
            new_next_entry_to_read,
            .seq_cst,
            .seq_cst,
        ) == null) {
            const entry = &queue.entries[original_next_entry_to_read];
            entry.callback(queue, entry.data);
            _ = @atomicRmw(u32, &queue.completion_count, .Add, 1, .monotonic);
        }
    } else {
        should_wait = true;
    }

    return should_wait;
}

fn threadProc(lp_parameter: ?*anyopaque) callconv(.c) u32 {
    if (lp_parameter) |parameter| {
        const thread: *ThreadStartup = @ptrCast(@alignCast(parameter));
        const queue: *shared.PlatformWorkQueue = thread.queue;

        while (true) {
            if (doNextWorkQueueEntry(queue)) {
                _ = win32.WaitForSingleObjectEx(queue.semaphore_handle, std.math.maxInt(u32), 0);
            }
        }
    }

    return 0;
}

fn outputLastError(title: []const u8) void {
    const last_error = win32.GetLastError();

    if (INTERNAL) {
        std.debug.print("{s}: {d}\n", .{ title, @backingInt(last_error) });
    } else {
        var buffer: [128]u8 = undefined;
        const length = shared.formatString(buffer.len, &buffer, "%s: %d\n", .{
            title,
            @backingInt(last_error),
        });
        win32.OutputDebugStringA(@ptrCast(buffer[0..length]));
    }
}

fn fullRestart(source_exe: [*:0]const u8, dest_exe: [*:0]const u8, delete_exe: [*:0]const u8) void {
    _ = win32.DeleteFileA(delete_exe);

    if (win32.MoveFileA(dest_exe, delete_exe) != 0) {
        if (win32.MoveFileA(source_exe, dest_exe) != 0) {
            var startup_info: win32.STARTUPINFOA = .{
                .cb = @sizeOf(win32.STARTUPINFOA),
                .lpReserved = null,
                .lpDesktop = null,
                .lpTitle = null,
                .dwX = 0,
                .dwY = 0,
                .dwXSize = 0,
                .dwYSize = 0,
                .dwXCountChars = 0,
                .dwYCountChars = 0,
                .dwFillAttribute = 0,
                .dwFlags = win32.STARTUPINFOW_FLAGS{ .USESHOWWINDOW = 1 },
                .wShowWindow = 0,
                .cbReserved2 = 0,
                .lpReserved2 = null,
                .hStdInput = null,
                .hStdOutput = null,
                .hStdError = null,
            };

            var process_info: win32.PROCESS_INFORMATION = .{
                .hProcess = null,
                .hThread = null,
                .dwProcessId = 0,
                .dwThreadId = 0,
            };

            if (win32.CreateProcessA(
                dest_exe,
                win32.GetCommandLineA(),
                null,
                null,
                win32.FALSE,
                win32.PROCESS_CREATION_FLAGS{},
                null,
                "C:\\", // TODO: Specify the full path to the data directory here.
                &startup_info,
                &process_info,
            ) != 0) {
                if (process_info.hProcess) |process_handle| {
                    _ = win32.CloseHandle(process_handle);
                }
            } else {
                std.log.err("Error performing full restart: {d}", .{@backingInt(win32.GetLastError())});
            }

            win32.ExitProcess(0);
        }
    }
}

/// This is needed for it to work when lib_c is linked.
pub export fn wWinMain(
    instance: win32.HINSTANCE,
    prev_instance: ?win32.HINSTANCE,
    cmd_line: ?[*:0]u16,
    cmd_show: c_int,
) callconv(.winapi) c_int {
    return WinMain(instance, prev_instance, cmd_line, cmd_show);
}

// pub export fn wWinMainCRTStartup() callconv(.c) c_int {
//     const instance: ?win32.HINSTANCE = win32.GetModuleHandleW(null);
pub export fn WinMain(
    instance: ?win32.HINSTANCE,
    prev_instance: ?win32.HINSTANCE,
    cmd_line: ?[*:0]u16,
    cmd_show: c_int,
) c_int {
    _ = prev_instance;
    _ = cmd_line;
    _ = cmd_show;

    global_debug_table.setEventRecording(true);
    var state: *Win32State = &global_state;
    state.memory_sentinel.prev = &state.memory_sentinel;
    state.memory_sentinel.next = &state.memory_sentinel;

    getExeFileName(state);

    if (INTERNAL) {
        shared.global_debug_table = global_debug_table;
    }

    var exe_full_path: [STATE_FILE_NAME_COUNT:0]u8 = @splat(0);
    buildExePathFileName(state, "handmade-zig.exe", &exe_full_path);
    var temp_exe_full_path: [STATE_FILE_NAME_COUNT:0]u8 = @splat(0);
    buildExePathFileName(state, "handmade-zig-temp.exe", &temp_exe_full_path);
    var delete_exe_path: [STATE_FILE_NAME_COUNT:0]u8 = @splat(0);
    buildExePathFileName(state, "handmade-zig-old.exe", &delete_exe_path);

    var source_dll_path: [STATE_FILE_NAME_COUNT:0]u8 = @splat(0);
    buildExePathFileName(state, "handmade.dll", &source_dll_path);

    var renderer_dll_path: [STATE_FILE_NAME_COUNT:0]u8 = @splat(0);
    buildExePathFileName(state, "win32-handmade-opengl.dll", &renderer_dll_path);

    var performance_frequency: win32.LARGE_INTEGER = undefined;
    _ = win32.QueryPerformanceFrequency(&performance_frequency);
    perf_count_frequency = performance_frequency.QuadPart;

    // Set the Windows schedular granularity so that our Sleep() call can be more grannular.
    const desired_scheduler_ms = 1;
    const sleep_is_grannular = win32.timeBeginPeriod(desired_scheduler_ms) == win32.TIMERR_NOERROR;

    loadXInput();

    platform = shared.Platform{
        .addQueueEntry = addQueueEntry,
        .completeAllQueuedWork = completeAllQueuedWork,

        .getAllFilesOfTypeBegin = getAllFilesOfTypeBegin,
        .getAllFilesOfTypeEnd = getAllFilesOfTypeEnd,
        .getFileByPath = getFileByPath,
        .openFile = openFile,
        .closeFile = closeFile,
        .readDataFromFile = readDataFromFile,
        .writeDataToFile = writeDataToFile,
        .atomicReplaceFileContents = atomicReplaceFileContents,
        .fileError = fileError,
        .errorMessage = errorMessage,

        .allocateMemory = allocateMemory,
        .deallocateMemory = deallocateMemory,
    };
    shared.platform = platform;

    if (INTERNAL) {
        platform.debugExecuteSystemCommand = DebugFunctions.debugExecuteSystemCommand;
        platform.debugGetProcessState = DebugFunctions.debugGetProcessState;
        platform.debugGetMemoryStats = DebugFunctions.debugGetMemoryStats;
    }

    const window_class: win32.WNDCLASSW = .{
        .style = .{ .HREDRAW = 1, .VREDRAW = 1, .OWNDC = 1 },
        .lpfnWndProc = windowProcedure,
        .cbClsExtra = 0,
        .cbWndExtra = 0,
        .hInstance = instance,
        .hIcon = null,
        .hCursor = win32.LoadCursorW(null, win32.IDC_ARROW),
        .hbrBackground = win32.GetStockObject(win32.BLACK_BRUSH),
        .lpszMenuName = null,
        .lpszClassName = win32.L("HandmadeZigWindowClass"),
    };

    if (win32.RegisterClassW(&window_class) != 0) {
        const opt_window_handle: ?win32.HWND = win32.CreateWindowExW(
            .{
                // .TOPMOST = if (INTERNAL) 1 else 0,
                // .LAYERED = if (INTERNAL) 1 else 0,
            },
            window_class.lpszClassName,
            win32.L("Handmade Zig"),
            win32.WINDOW_STYLE{
                .VISIBLE = 0,
                .TABSTOP = 1,
                .GROUP = 1,
                .THICKFRAME = 1,
                .SYSMENU = 1,
                .DLGFRAME = 1,
                .BORDER = 1,
            },
            if (INTERNAL) DEBUG_WINDOW_POS_X else win32.CW_USEDEFAULT,
            if (INTERNAL) DEBUG_WINDOW_POS_Y else win32.CW_USEDEFAULT,
            if (INTERNAL) DEBUG_WINDOW_WIDTH else WIDTH + WINDOW_DECORATION_WIDTH,
            if (INTERNAL) DEBUG_WINDOW_HEIGHT else HEIGHT + WINDOW_DECORATION_HEIGHT,
            null,
            null,
            instance,
            null,
        );

        if (opt_window_handle) |window_handle| {
            global_state.default_window_handle = window_handle;

            if (!INTERNAL) {
                toggleFullscreen(window_handle);
            }
            const renderer_dc = win32.GetDC(window_handle);

            const max_quad_count_per_frame: u32 = 1 << 20;
            var limits: renderer.PlatformRendererLimits = .{
                .max_quad_count_per_frame = max_quad_count_per_frame,
                .max_texture_count = shared.NORMAL_TEXTURE_COUNT,
                .max_special_texture_count = shared.SPECIAL_TEXTURE_COUNT,
                .texture_transfer_buffer_size = shared.TEXTURE_TRANSFER_BUFFER_SIZE,
            };
            var renderer_functions: RendererFunctionTable = .{};
            var renderer_code: LoadedCode = .{
                .transient_dll_name = "handmade_renderer_temp.dll",
                .dll_full_path = &renderer_dll_path,
                .function_count = win32_renderer.renderer_function_table_names.len,
                .function_names = @ptrCast(&win32_renderer.renderer_function_table_names),
                .functions = @ptrCast(&renderer_functions),
            };
            loadCode(state, &renderer_code);

            if (!renderer_code.is_valid) {
                errorMessage(.Fatal, "Unable to load renderer.");
            }
            const platform_renderer: *PlatformRenderer = renderer_functions.win32LoadRenderer.?(renderer_dc, &limits).?;

            var high_priority_startups: [6]ThreadStartup = @splat(.{});
            var high_priority_queue = shared.PlatformWorkQueue{};
            makeQueue(&high_priority_queue, high_priority_startups.len, @ptrCast(&high_priority_startups));

            var low_priority_startups: [2]ThreadStartup = @splat(.{});
            var low_priority_queue = shared.PlatformWorkQueue{};
            makeQueue(&low_priority_queue, low_priority_startups.len, @ptrCast(&low_priority_startups));

            if (INTERNAL) {
                _ = win32.SetLayeredWindowAttributes(
                    window_handle,
                    .black,
                    DEBUG_WINDOW_ACTIVE_OPACITY,
                    win32.LWA_ALPHA,
                );
            }

            var monitor_refresh_hz: i32 = 60;
            const device_refresh_rate = win32.GetDeviceCaps(renderer_dc, win32.VREFRESH);
            if (device_refresh_rate > 0) {
                monitor_refresh_hz = device_refresh_rate;
            }

            const game_update_hz: f32 = @floatFromInt(monitor_refresh_hz);

            var sound_output = SoundOutput{
                .samples_per_second = 48000,
                .bytes_per_sample = @sizeOf(i16) * 2,
                .secondary_buffer_size = 0,
                .running_sample_index = 0,
                .safety_bytes = 0,
            };

            sound_output.secondary_buffer_size =
                sound_output.samples_per_second *
                sound_output.bytes_per_sample;

            const expected_sound_bytes_per_frame: u32 =
                (sound_output.samples_per_second *
                    sound_output.bytes_per_sample) /
                @as(u32, @intFromFloat(game_update_hz));

            const original_safety_bytes: u32 = @intFromFloat(
                @as(f32, @floatFromInt(sound_output.secondary_buffer_size)) /
                    game_update_hz /
                    3.0,
            );

            // Keep at least 40 ms of audio queued ahead of DirectSound. In debug builds this is increased to 150ms
            // since the current version of the game runs pretty slow in debug builds due to lighting.
            const minimum_audio_latency_seconds: f32 = if (DEBUG) 0.15 else 0.040;
            const minimum_audio_latency_bytes: u32 = @intFromFloat(
                @as(f32, @floatFromInt(sound_output.secondary_buffer_size)) *
                    minimum_audio_latency_seconds,
            );

            sound_output.safety_bytes = @max(
                original_safety_bytes,
                minimum_audio_latency_bytes -| expected_sound_bytes_per_frame,
            );

            var sound_output_info = SoundOutputInfo{ .output_buffer = undefined };

            const max_possible_overrun = 2 * 8 * @sizeOf(u16);
            const samples: ?[*]i16 = @ptrCast(@alignCast(win32.VirtualAlloc(
                null,
                sound_output.secondary_buffer_size + max_possible_overrun,
                win32.VIRTUAL_ALLOCATION_TYPE{ .RESERVE = 1, .COMMIT = 1 },
                win32.PAGE_READWRITE,
            )));

            const debug_time_marker_index: u32 = 0;
            var debug_time_markers: [DEBUG_TIME_MARKER_COUNT]DebugTimeMarker = @splat(.{});

            initDirectSound(window_handle, sound_output.samples_per_second, sound_output.secondary_buffer_size);
            if (opt_secondary_buffer) |secondary_buffer| {
                clearSoundBuffer(&sound_output, secondary_buffer);
                _ = secondary_buffer.vtable.Play(secondary_buffer, 0, 0, win32.DSBPLAY_LOOPING);
            }

            var game_memory: shared.Memory = shared.Memory{
                .debug_table = if (INTERNAL) global_debug_table else undefined,
                .high_priority_queue = &high_priority_queue,
                .low_priority_queue = &low_priority_queue,
                .debug_state = null,
                .texture_queue = &platform_renderer.texture_queue,
            };

            if (samples != null) {
                // TODO: This currently doesn't support connecting controllers after the game has started.
                var xbox_controller_present: [win32.XUSER_MAX_COUNT]bool = @splat(true);
                var game_input: [2]shared.GameInput = @splat(.{});
                var new_input = &game_input[0];
                var old_input = &game_input[1];

                // Initialize timing.
                var last_counter: win32.LARGE_INTEGER = getWallClock();
                var flip_wall_clock: win32.LARGE_INTEGER = getWallClock();

                // Load the game code.
                var game: GameFunctionTable = .{};
                var game_code: LoadedCode = .{
                    .transient_dll_name = "handmade_game_temp.dll",
                    .dll_full_path = &source_dll_path,
                    .function_count = game_function_table_names.len,
                    .function_names = @ptrCast(&game_function_table_names),
                    .functions = @ptrCast(&game),
                };
                loadCode(state, &game_code);
                global_debug_table.setEventRecording(game_code.is_valid);

                running = true;

                _ = win32.ShowWindow(window_handle, win32.SW_SHOW);

                var renderer_was_reloaded: bool = false;
                var expected_frames_per_update: u32 = 1;
                var target_seconds_per_frame: f32 =
                    @as(f32, @floatFromInt(expected_frames_per_update)) / game_update_hz;
                while (running) {
                    DebugInterface.debugBeginDataBlock(@src(), "Platform");
                    {
                        DebugInterface.debugValue(@src(), &expected_frames_per_update, "expected_frames_per_update");
                    }
                    DebugInterface.debugEndDataBlock(@src());

                    DebugInterface.debugBeginDataBlock(@src(), "Platform/Controls");
                    {
                        DebugInterface.debugValue(@src(), &paused, "paused");
                        DebugInterface.debugValue(@src(), &software_rendering, "software_rendering");
                    }
                    DebugInterface.debugEndDataBlock(@src());

                    //
                    //
                    //

                    new_input.frame_delta_time = target_seconds_per_frame;

                    //
                    //
                    //

                    // TimedBlock.beginBlock(@src(), .InputProcessing);

                    const render_dimensions: Vector2u = .new(WIDTH, HEIGHT);
                    const window_dimension = getWindowDimension(window_handle);
                    const draw_region = math.aspectRatioFit(
                        render_dimensions.width(),
                        render_dimensions.height(),
                        window_dimension.width(),
                        window_dimension.height(),
                    );
                    var frame: ?*RenderCommands = null;

                    if (renderer_code.is_valid) {
                        frame = renderer_functions.win32BeginFrame.?(
                            platform_renderer,
                            window_dimension,
                            render_dimensions,
                            draw_region,
                        ).?;
                        frame.?.settings.render_dim = render_dimensions;
                    }

                    TimedBlock.beginBlock(@src(), .ControllerClearing);
                    const old_keyboard_controller = &old_input.controllers[0];
                    var new_keyboard_controller = &new_input.controllers[0];
                    new_keyboard_controller.is_connected = true;

                    // Transfer buttons state from previous frame to this one.
                    old_keyboard_controller.copyButtonStatesTo(new_keyboard_controller);
                    old_keyboard_controller.resetButtonTransitionCounts();
                    TimedBlock.endBlock(@src(), .ControllerClearing);

                    TimedBlock.beginBlock(@src(), .MessageProcessing);
                    new_input.f_key_pressed = @splat(false);
                    processPendingMessages(state, window_handle, new_keyboard_controller, new_input);
                    TimedBlock.endBlock(@src(), .MessageProcessing);

                    if (!paused) {
                        // Prepare input to game.
                        processMouseInput(
                            old_input,
                            new_input,
                            window_handle,
                            draw_region,
                            window_dimension,
                        );
                        processXInput(&xbox_controller_present, old_input, new_input);
                    }

                    // TimedBlock.endBlock(@src(), .InputProcessing);

                    //
                    //
                    //

                    TimedBlock.beginBlock(@src(), .GameUpdate);

                    if (frame != null and !paused) {
                        if (state.input_recording_index > 0) {
                            recordInput(state, new_input);
                        } else if (state.input_playing_index > 0) {
                            const temp: shared.GameInput = new_input.*;

                            playbackInput(state, new_input);

                            new_input.mouse_buttons = temp.mouse_buttons;
                            new_input.clip_space_mouse_position = temp.clip_space_mouse_position;
                            new_input.shift_down = temp.shift_down;
                            new_input.alt_down = temp.alt_down;
                            new_input.control_down = temp.control_down;
                        }

                        // Send all input to game.
                        game.updateAndRender.?(platform, &game_memory, new_input, frame.?);

                        if (new_input.quit_requested) {
                            running = false;
                        }
                    }

                    TimedBlock.endBlock(@src(), .GameUpdate);

                    //
                    //
                    //

                    TimedBlock.beginBlock(@src(), .AudioUpdate);

                    // Output sound.
                    if (!paused) {
                        if (opt_secondary_buffer) |secondary_buffer| {
                            var play_cursor: std.os.windows.DWORD = undefined;
                            var write_cursor: std.os.windows.DWORD = undefined;
                            const audio_wall_clock = getWallClock();
                            const from_begin_to_audio_seconds = getSecondsElapsed(flip_wall_clock, audio_wall_clock);

                            if (succeeded(secondary_buffer.vtable.GetCurrentPosition(
                                secondary_buffer,
                                &play_cursor,
                                &write_cursor,
                            ))) {
                                // We define a safety margin that is the number of samples that our game loop can vary by.
                                // Check where play cursor is and forecast ahead where we think the play cursor will be on the
                                // next frame boundary.
                                //
                                // Low latency: Check if the write cursor is before that by at least the safety margin. If so the
                                // target fill position is the frame boundary plus one frame.
                                //
                                // High latency: If the write cursor is after that safety valye, we assume we can never
                                // sync perfectly. So we write one frame's worth of audio plus the safety value number of samples.
                                if (!sound_output_info.is_valid) {
                                    sound_output.running_sample_index = write_cursor / sound_output.bytes_per_sample;
                                    sound_output_info.is_valid = true;
                                }

                                sound_output_info.byte_to_lock = (sound_output.running_sample_index * sound_output.bytes_per_sample) % sound_output.secondary_buffer_size;

                                const seconds_left_until_flip = target_seconds_per_frame - from_begin_to_audio_seconds;
                                var expected_bytes_until_flip: std.os.windows.DWORD = expected_sound_bytes_per_frame;

                                if (seconds_left_until_flip > 0) {
                                    expected_bytes_until_flip =
                                        @intFromFloat((seconds_left_until_flip / target_seconds_per_frame) *
                                            @as(f32, @floatFromInt(expected_sound_bytes_per_frame)));
                                }

                                const expected_frame_boundary_byte: std.os.windows.DWORD = play_cursor + expected_bytes_until_flip;

                                var safety_write_cursor: std.os.windows.DWORD = write_cursor;
                                if (safety_write_cursor < play_cursor) {
                                    safety_write_cursor += sound_output.secondary_buffer_size;
                                }
                                safety_write_cursor += sound_output.safety_bytes;
                                const audio_card_is_low_latency = (safety_write_cursor < expected_frame_boundary_byte);

                                var target_cursor: u32 = 0;
                                if (audio_card_is_low_latency) {
                                    target_cursor = (expected_frame_boundary_byte + expected_sound_bytes_per_frame);
                                } else {
                                    target_cursor =
                                        (write_cursor + expected_sound_bytes_per_frame + sound_output.safety_bytes);
                                }
                                target_cursor = (target_cursor % sound_output.secondary_buffer_size);

                                if (sound_output_info.byte_to_lock > target_cursor) {
                                    sound_output_info.bytes_to_write = sound_output.secondary_buffer_size - sound_output_info.byte_to_lock;
                                    sound_output_info.bytes_to_write += target_cursor;
                                } else {
                                    sound_output_info.bytes_to_write = target_cursor - sound_output_info.byte_to_lock;
                                }

                                sound_output_info.output_buffer = shared.SoundOutputBuffer{
                                    .samples = samples.?,
                                    .sample_count = types.align8(@divFloor(sound_output_info.bytes_to_write, sound_output.bytes_per_sample)),
                                    .samples_per_second = sound_output.samples_per_second,
                                };
                                sound_output_info.bytes_to_write = sound_output_info.output_buffer.sample_count * sound_output.bytes_per_sample;

                                game.getSoundSamples.?(&game_memory, &sound_output_info.output_buffer);

                                if (INTERNAL) {
                                    var marker = &debug_time_markers[debug_time_marker_index];
                                    marker.output_play_cursor = play_cursor;
                                    marker.output_write_cursor = write_cursor;
                                    marker.expected_flip_play_coursor = expected_frame_boundary_byte;
                                    marker.output_location = sound_output_info.byte_to_lock;
                                    marker.output_byte_count = sound_output_info.bytes_to_write;

                                    var unwrapped_write_cursor = write_cursor;
                                    if (unwrapped_write_cursor < play_cursor) {
                                        unwrapped_write_cursor += sound_output.secondary_buffer_size;
                                    }
                                }

                                fillSoundBuffer(&sound_output, secondary_buffer, &sound_output_info);
                            } else {
                                sound_output_info.is_valid = false;
                            }
                        }
                    }

                    TimedBlock.endBlock(@src(), .AudioUpdate);

                    //
                    //
                    //

                    DebugInterface.debugBeginDataBlock(@src(), "Renderer");
                    DebugInterface.debugValue(@src(), &platform_renderer.total_framebuffer_memory, "TotalFramebufferMemory");
                    DebugInterface.debugValue(@src(), &platform_renderer.total_texture_memory, "TotalTextureMemory");
                    DebugInterface.debugValue(@src(), &platform_renderer.used_multisample_count, "UsedMultisampleCount");
                    DebugInterface.debugEndDataBlock(@src());

                    if (INTERNAL) {
                        TimedBlock.beginBlock(@src(), .DebugCollation);
                        defer TimedBlock.endBlock(@src(), .DebugCollation);

                        const executable_needs_reloading: bool = checkForCodeChange(&game_code);

                        if (false) {
                            const new_exe_time = getLastWriteTime(&exe_full_path);
                            const old_exe_time = getLastWriteTime(&temp_exe_full_path);
                            if (timeIsValid(new_exe_time)) {
                                const needs_full_reload: bool = win32.CompareFileTime(&new_exe_time, &old_exe_time) != 0;

                                if (needs_full_reload) {
                                    fullRestart(&temp_exe_full_path, &exe_full_path, &delete_exe_path);
                                }
                            }
                        }

                        game_memory.executable_reloaded = false;
                        if (executable_needs_reloading) {
                            completeAllQueuedWork(&high_priority_queue);
                            completeAllQueuedWork(&low_priority_queue);
                            global_debug_table.setEventRecording(false);
                        }

                        if (game.debugFrameEnd) |frameEndFn| {
                            frameEndFn(&game_memory, new_input, frame);
                        }

                        if (executable_needs_reloading) {
                            reloadCode(state, &game_code);

                            global_debug_table.setEventRecording(game_code.is_valid);
                            game_memory.executable_reloaded = true;
                        }
                    }

                    //
                    //
                    //

                    if (false) {
                        TimedBlock.beginBlock(@src(), .FrameRateWait);
                        defer TimedBlock.endBlock(@src(), .FrameRateWait);

                        if (!paused) {
                            // Capture timing.
                            const work_counter = getWallClock();
                            const work_seconds_elapsed = getSecondsElapsed(last_counter, work_counter);

                            // Wait until we reach frame rate target.
                            var seconds_elapsed_for_frame = work_seconds_elapsed;
                            if (seconds_elapsed_for_frame < target_seconds_per_frame) {
                                if (sleep_is_grannular) {
                                    const sleep_ms: u32 = @intFromFloat(1000.0 * (target_seconds_per_frame - seconds_elapsed_for_frame));
                                    if (sleep_ms > 0) {
                                        win32.Sleep(sleep_ms);
                                    }
                                }

                                while (seconds_elapsed_for_frame < target_seconds_per_frame) {
                                    seconds_elapsed_for_frame = getSecondsElapsed(last_counter, getWallClock());
                                }
                            } else {
                                // Target frame rate missed.
                            }
                        }
                    }

                    //
                    //
                    //

                    TimedBlock.beginBlock(@src(), .FrameDisplay);

                    // Output game to screen.
                    if (renderer_code.is_valid) {
                        if (renderer_was_reloaded) {
                            frame.?.settings.version += 1;
                            renderer_was_reloaded = false;
                        }
                        renderer_functions.win32EndFrame.?(platform_renderer, frame.?);
                    }

                    if (checkForCodeChange(&renderer_code)) {
                        reloadCode(state, &renderer_code);
                        renderer_was_reloaded = true;
                    }

                    flip_wall_clock = getWallClock();

                    // Flip the controller inputs for next frame.
                    const temp: *shared.GameInput = new_input;
                    new_input = old_input;
                    old_input = temp;

                    //
                    //
                    //

                    TimedBlock.endBlock(@src(), .FrameDisplay);

                    const end_counter = getWallClock();

                    const measured_seconds_per_frame: f32 = getSecondsElapsed(last_counter, end_counter);
                    const exact_target_frames_per_update: f32 = measured_seconds_per_frame * @as(f32, @floatFromInt(monitor_refresh_hz));
                    const new_expected_frames_per_update: u32 = intrinsics.roundReal32ToUInt32(exact_target_frames_per_update);
                    expected_frames_per_update = new_expected_frames_per_update;

                    target_seconds_per_frame = measured_seconds_per_frame;

                    TimedBlock.frameMarker(
                        @src(),
                        .TotalPlatformLoop,
                        measured_seconds_per_frame,
                    );
                    TimedBlock.endBlock(@src(), .TotalPlatformLoop);
                    last_counter = end_counter;
                }
            } else {
                errorMessage(.Fatal, "Unable to allocate memory for sound samples.");
            }
        } else {
            errorMessage(.Fatal, "Unable to open game window.");
        }
    } else {
        errorMessage(.Fatal, "Unable to register game window handle.");
    }

    win32.ExitProcess(0);

    return 0;
}
