const shared = @import("shared.zig");
const types = @import("types.zig");
const memory = @import("memory.zig");
const asset = @import("asset.zig");
const asset_rendering = @import("asset_rendering.zig");
const renderer = @import("renderer.zig");
const math = @import("math.zig");
const config = @import("config.zig");
const sim = @import("sim.zig");
const sort = @import("sort.zig");
const handmade = @import("handmade.zig");
const file_formats = shared.file_formats;
const debug_interface = @import("debug_interface.zig");
const dev_ui = @import("dev_ui.zig");
const std = @import("std");

// Types.
const DevId = types.DevId;
const Assets = asset.Assets;
const TimedBlock = debug_interface.TimedBlock;
const DebugType = debug_interface.DebugType;
const DebugEvent = debug_interface.DebugEvent;
const DebugMemoryOp = debug_interface.DebugMemoryOp;
const DebugMemoryBlockOp = debug_interface.DebugMemoryBlockOp;
const DebugInterface = debug_interface.DebugInterface;
const DevUI = dev_ui.DevUI;
const TooltipBuffer = dev_ui.TooltipBuffer;
const DebugPlatformMemoryStats = shared.DebugPlatformMemoryStats;
const DevMode = shared.DevMode;
const Vector2 = math.Vector2;
const Vector2u = math.Vector2u;
const Vector3 = math.Vector3;
const Vector4 = math.Vector4;
const Color = math.Color;
const Color3 = math.Color3;
const Matrix4x4 = math.Matrix4x4;
const Rectangle2 = math.Rectangle2;
const Rectangle3 = math.Rectangle3;
const MemoryArena = memory.MemoryArena;
const MemoryIndex = memory.MemoryIndex;
const ArenaPushParams = memory.ArenaPushParams;
const PlatformMemoryBlock = shared.PlatformMemoryBlock;
const SortEntry = sort.SortEntry;
const RendererTexture = renderer.RendererTexture;
const RenderCommands = renderer.RenderCommands;
const RenderGroup = renderer.RenderGroup;
const RenderGroupFlags = renderer.RenderGroupFlags;
const TransientClipRect = renderer.TransientClipRect;

const debug_color_table = handmade.debug_color_table;

const DEV_MODE_COUNT = shared.DEV_MODE_COUNT;
const MAX_FRAME_COUNT = 256;
pub const MAX_VARIABLE_STACK_DEPTH = 64;

fn devIdFromLink(tree: *DebugTree, link: *DebugVariableLink) DevId {
    return DevId{
        .value = .{
            .{ .ptr = @ptrCast(tree) },
            .{ .ptr = @ptrCast(link) },
        },
    };
}

fn devIdFromGuid(tree: *DebugTree, guid: [*:0]const u8) DevId {
    return DevId{
        .value = .{
            .{ .ptr = @ptrCast(tree) },
            .{ .ptr = @ptrCast(@constCast(guid)) },
        },
    };
}

pub const DebugCounterSnapshot = struct {
    hit_count: u32 = 0,
    cycle_count: u64 = 0,
};

pub const DebugCounterState = struct {
    file_name: ?[*:0]const u8 = null,
    block_name: ?[*:0]const u8 = null,
    line_number: u32 = undefined,
};

const DebugFrame = struct {
    begin_clock: u64,
    end_clock: u64,
    wall_seconds_elapsed: f32,

    frame_bar_scale: f32,

    frame_index: u32,

    stored_event_count: u32,
    profile_block_count: u32,
    data_block_count: u32,

    root_profile_node: ?*DebugStoredEvent,
};

const OpenDebugBlock = struct {
    parent: ?*OpenDebugBlock,
    next_free: ?*OpenDebugBlock,

    staring_frame_index: u32,
    begin_clock: u64,
    element: ?*DebugElement,

    node: ?*DebugStoredEvent,

    group: ?*DebugVariableLink,
};

const DebugThread = struct {
    id: u32,
    lane_index: u32,
    first_open_code_block: ?*OpenDebugBlock,
    first_open_data_block: ?*OpenDebugBlock,
    next: ?*DebugThread,
};

pub const DebugStatistic = struct {
    min: f64,
    max: f64,
    sum: f64,
    average: f64,
    count: u32,

    pub fn begin() DebugStatistic {
        return DebugStatistic{
            .min = std.math.floatMax(f64),
            .max = -std.math.floatMax(f64),
            .sum = 0,
            .average = 0,
            .count = 0,
        };
    }

    pub fn accumulate(self: *DebugStatistic, value: f64) void {
        self.count += 1;

        if (self.min > value) {
            self.min = value;
        }

        if (self.max < value) {
            self.max = value;
        }

        self.sum += value;
    }

    pub fn end(self: *DebugStatistic) void {
        if (self.count != 0) {
            self.average = self.sum / @as(f32, @floatFromInt(self.count));
        } else {
            self.min = 0;
            self.max = 0;
            self.average = 0;
        }
    }
};

const ElementAddOp = enum(u32) {
    AddToGroup = 0x1,
    CreateHierarchy = 0x2,
};

const DebugArenaAllocation = struct {
    next: ?*DebugArenaAllocation,
    offset_from_block: usize,
    size_allocated: usize,
    call_site_index: u32,
};

const DebugArenaBlock = struct {
    next: ?*DebugArenaBlock,
    first_allocation: ?*DebugArenaAllocation,
    last_allocation: ?*DebugArenaAllocation,
    memory_address: usize,
    size_allocated: usize,
};

const DebugArena = struct {
    next: ?*DebugArena,
    name: [*:0]const u8,
    first_block: ?*DebugArenaBlock,
    suppress: bool,

    current_total_allocated: usize,
    peak_total_allocated: usize,
};

const DebugArenaCallSite = struct {
    arena: *DebugArena,
    guid: [*:0]const u8,
    peak_total_allocated: usize,
    index: u32,
};

const MemoryEntry = struct {
    arena: *DebugArena,
    allocated: DebugStatistic,
    used: DebugStatistic,
};

const MemoryCallSiteStats = struct {
    arena: *DebugArena,
    guid: [*:0]const u8,
    allocated: DebugStatistic,
};

pub const DebugState = struct {
    debug_arena: MemoryArena,

    element_hash: [1024]?*DebugElement = @splat(null),
    view_hash: [4096]*DebugView = @splat(undefined),
    root_group: *DebugVariableLink,
    function_group: *DebugVariableLink,
    profile_group: *DebugVariableLink,
    memory_group: *DebugVariableLink,

    dev_mode_links: [DEV_MODE_COUNT]?*DebugVariableLink = @splat(null),

    tree_sentinel: DebugTree,

    paused: bool,

    total_frame_count: u32,
    viewing_frame_ordinal: u32,
    most_recent_frame_ordinal: u32,
    collation_frame_ordinal: u32,
    oldest_frame_ordinal: u32,
    frames: [MAX_FRAME_COUNT]DebugFrame = @splat(undefined),
    collation_frame: DebugFrame,

    root_profile_element: ?*DebugElement,

    frame_bar_lane_count: u32,
    first_thread: ?*DebugThread,
    first_free_thread: ?*DebugThread,
    first_free_block: ?*OpenDebugBlock,

    // Per-frame storage management.
    first_free_stored_event: ?*DebugStoredEvent,

    first_arena: ?*DebugArena,
    first_free_arena: ?*DebugArena,
    first_free_arena_block: ?*DebugArenaBlock,
    first_free_arena_allocation: ?*DebugArenaAllocation,

    arena_call_site_count: u32,
    arena_call_sites: [256]DebugArenaCallSite,

    hud_tree: DebugTree,

    //
    //
    //

    dev_ui: DevUI,

    menu_position: Vector2,
    menu_active: bool,

    selected_id_count: u32,
    selected_id: [64]DevId = @splat(undefined),

    left_edge: f32 = 0,
    right_edge: f32 = 0,
    font_scale: f32 = 0,
    font_id: file_formats.FontId = undefined,

    pub fn get() ?*DebugState {
        var result: ?*DebugState = null;

        if (shared.debug_global_memory) |debug_memory| {
            result = @ptrCast(@alignCast(debug_memory.debug_state));
        }

        return result;
    }

    fn initFrame(self: *DebugState, begin_clock: u64, result: *DebugFrame) void {
        result.frame_index = self.total_frame_count;
        self.total_frame_count += 1;
        result.frame_bar_scale = 1;
        result.begin_clock = begin_clock;
    }

    fn freeFrame(self: *DebugState, frame_ordinal: u32) void {
        std.debug.assert(frame_ordinal < MAX_FRAME_COUNT);

        var freed_event_count: u32 = 0;

        var element_hash_index: u32 = 0;
        while (element_hash_index < self.element_hash.len) : (element_hash_index += 1) {
            var opt_element = self.element_hash[element_hash_index];
            while (opt_element) |element| : (opt_element = element.next_in_hash) {
                const element_frame: *DebugElementFrame = &element.frames[frame_ordinal];
                while (element_frame.oldest_event) |oldest_event| {
                    const free_event: *DebugStoredEvent = oldest_event;
                    element_frame.oldest_event = free_event.next;
                    free_event.next = self.first_free_stored_event;
                    self.first_free_stored_event = free_event;
                    freed_event_count += 1;
                }
                memory.zeroStruct(DebugElementFrame, element_frame);
            }
        }

        const frame: *DebugFrame = &self.frames[frame_ordinal];
        std.debug.assert(frame.stored_event_count == freed_event_count);

        memory.zeroStruct(DebugFrame, frame);
    }

    fn incrementFrameOrdinal(ordinal: *u32) void {
        ordinal.* = (ordinal.* + 1) % MAX_FRAME_COUNT;
    }

    fn freeOldestFrame(self: *DebugState) void {
        self.freeFrame(self.oldest_frame_ordinal);

        if (self.oldest_frame_ordinal == self.most_recent_frame_ordinal) {
            incrementFrameOrdinal(&self.most_recent_frame_ordinal);
        }
        incrementFrameOrdinal(&self.oldest_frame_ordinal);
    }

    fn getCollationFrame(self: *DebugState) *DebugFrame {
        return &self.frames[self.collation_frame_ordinal];
    }

    fn storeEvent(self: *DebugState, element: *DebugElement, event: *DebugEvent) *DebugStoredEvent {
        var result: ?*DebugStoredEvent = null;

        while (result == null) {
            result = self.first_free_stored_event;
            if (result != null) {
                self.first_free_stored_event = result.?.next;
            } else {
                result = self.debug_arena.pushStruct(
                    DebugStoredEvent,
                    ArenaPushParams.aligned(@alignOf(DebugStoredEvent), true),
                    @src(),
                );
            }
        }

        const collation_frame: *DebugFrame = self.getCollationFrame();

        result.?.next = null;
        result.?.data = .{ .event = event.* };

        collation_frame.stored_event_count += 1;

        var frame: *DebugElementFrame = &element.frames[self.collation_frame_ordinal];
        if (frame.most_recent_event != null) {
            frame.most_recent_event.?.next = result;
            frame.most_recent_event = result;
        } else {
            frame.oldest_event = result;
            frame.most_recent_event = result;
        }

        return result.?;
    }

    fn allocateOpenDebugBlock(
        self: *DebugState,
        element: ?*DebugElement,
        frame_index: u32,
        event: *DebugEvent,
        first_open_block: *?*OpenDebugBlock,
    ) *OpenDebugBlock {
        var result: ?*OpenDebugBlock = self.first_free_block;
        if (result) |block| {
            self.first_free_block = block.next_free;
        } else {
            result = self.debug_arena.pushStruct(
                OpenDebugBlock,
                ArenaPushParams.aligned(@alignOf(OpenDebugBlock), true),
                @src(),
            );
        }

        result.?.staring_frame_index = frame_index;
        result.?.element = element;
        result.?.begin_clock = event.clock;
        result.?.next_free = null;

        result.?.parent = first_open_block.*;
        first_open_block.* = result;

        return result.?;
    }

    fn deallocateOpenDebugBlock(self: *DebugState, first_open_block: *?*OpenDebugBlock) void {
        const free_block: ?*OpenDebugBlock = first_open_block.*;
        first_open_block.* = free_block.?.parent;

        free_block.?.next_free = self.first_free_block;
        self.first_free_block = free_block;
    }

    fn createNameElement(
        self: *DebugState,
        name_length: u32,
        name: [*:0]const u8,
        opt_debug_type: ?DebugType,
    ) *DebugElement {
        const debug_type = opt_debug_type orelse .Name;
        var result: *DebugElement = self.debug_arena.pushStruct(
            DebugElement,
            ArenaPushParams.aligned(@alignOf(DebugElement), true),
            @src(),
        );

        result.name = self.debug_arena.pushAndNullTerminateString(name_length, name, @src());
        result.type = debug_type;

        return result;
    }

    fn getOrCreateGroupWithName(
        self: *DebugState,
        parent: *DebugVariableLink,
        name_length: u32,
        name: [*:0]const u8,
    ) ?*DebugVariableLink {
        var result: ?*DebugVariableLink = null;
        var link: *DebugVariableLink = parent.first_child;
        while (link != parent.getSentinel()) : (link = link.next.?) {
            if (link.element) |link_element| {
                if (shared.stringsWithOneLengthAreEqual(name, name_length, link_element.name)) {
                    result = link;
                }
            }
        }

        if (result == null) {
            result = self.createVariableLink(self.createNameElement(name_length, name, null));
            _ = addLinkToGroup(parent, result.?);
        }

        return result;
    }

    fn getGroupForHierarchicalName(
        self: *DebugState,
        parent: *DebugVariableLink,
        name: [*:0]const u8,
        create_terminal: bool,
    ) ?*DebugVariableLink {
        var result: ?*DebugVariableLink = parent;
        var first_separator: ?[*]const u8 = null;
        var opt_scan: ?[*]const u8 = @ptrCast(name);
        while (opt_scan) |scan| : (opt_scan = scan + 1) {
            if (scan[0] == 0) {
                break;
            }

            if (scan[0] == '/') {
                first_separator = scan;
                break;
            }
        }

        if (first_separator != null or create_terminal) {
            var name_length: u32 = 0;
            if (first_separator != null) {
                name_length = @intCast(@intFromPtr(first_separator.?) - @intFromPtr(name));
            } else {
                name_length = @intCast(@intFromPtr(opt_scan.?) - @intFromPtr(name));
            }

            const sub_name_length: u32 = name_length;
            if (self.getOrCreateGroupWithName(parent, sub_name_length, name)) |sub_group| {
                result = sub_group;

                if (first_separator != null) {
                    const sub_name: [*:0]const u8 = @ptrCast(first_separator.? + 1);
                    result = self.getGroupForHierarchicalName(sub_group, sub_name, create_terminal);
                }
            }
        }

        return result;
    }

    fn freeVariableGroup(self: *DebugState, group: ?*DebugVariableLink) void {
        _ = self;
        _ = group;

        // Not defined.
        unreachable;
    }

    fn createVariableLink(
        self: *DebugState,
        element: ?*DebugElement,
    ) *DebugVariableLink {
        var link: *DebugVariableLink = self.debug_arena.pushStruct(
            DebugVariableLink,
            ArenaPushParams.aligned(@alignOf(DebugVariableLink), true),
            @src(),
        );
        shared.dlistInit(link.getSentinel());
        link.next = null;
        link.prev = null;
        link.element = element;

        return link;
    }

    pub fn addElementToGroup(
        self: *DebugState,
        opt_parent: ?*DebugVariableLink,
        element: ?*DebugElement,
    ) *DebugVariableLink {
        const link: *DebugVariableLink = self.createVariableLink(element);

        if (opt_parent) |parent| {
            shared.dlistInsertLast(parent.getSentinel(), link);
            link.first_child = link.getSentinel();
            link.last_child = link.getSentinel();
        }

        return link;
    }

    pub fn addLinkToGroup(
        parent: *DebugVariableLink,
        link: *DebugVariableLink,
    ) void {
        shared.dlistInsertLast(parent.getSentinel(), link);
    }

    fn cloneVariableLink(self: *DebugState, source: *DebugVariableLink) *DebugVariableLink {
        return self.cloneVariableLinkInto(null, source);
    }

    fn cloneVariableLinkInto(
        self: *DebugState,
        dest_group: ?*DebugVariableLink,
        source: *DebugVariableLink,
    ) *DebugVariableLink {
        const dest: *DebugVariableLink = self.addElementToGroup(dest_group, source.element);
        var child: *DebugVariableLink = source.first_child;
        while (child != source.getSentinel()) : (child = child.next.?) {
            _ = self.cloneVariableLinkInto(dest, child);
        }
        return dest;
    }

    fn parseName(guid: [*:0]const u8, proper_name: ?[*:0]const u8) DebugParsedName {
        var result = DebugParsedName{};
        var pipe_count: u32 = 0;
        var scan = guid;
        while (scan[0] != 0) : (scan += 1) {
            if (scan[0] == '|') {
                if (pipe_count == 0) {
                    result.file_name_count = @intCast(@intFromPtr(scan) - @intFromPtr(guid));
                    result.line_number = @intCast(shared.i32FromZ(scan + 1));
                } else if (pipe_count == 2) {
                    result.name_starts_at = @intCast(@intFromPtr(scan) - @intFromPtr(guid) + 1);
                }
                pipe_count += 1;
            }

            shared.updateStringHash(&result.hash_value, scan[0]);
        }
        if (false) {
            result.name_length = @intCast((@intFromPtr(scan) - @intFromPtr(guid)) - result.name_starts_at);
            result.name = guid + result.name_starts_at;
        } else {
            result.name_length = types.stringLength(proper_name);
            result.name = proper_name;
        }
        return result;
    }

    fn getElementFromGuid(self: *DebugState, opt_guid: ?[*:0]const u8) ?*DebugElement {
        var result: ?*DebugElement = null;
        if (opt_guid) |guid| {
            const parsed_name: DebugParsedName = parseName(guid, null);
            const index: u32 = @mod(parsed_name.hash_value, @as(u32, @intCast(self.element_hash.len)));
            result = self.getElementFromGuidHash(index, guid);
        }
        return result;
    }

    fn getElementFromGuidHash(self: *DebugState, index: u32, guid: [*:0]const u8) ?*DebugElement {
        var result: ?*DebugElement = null;
        var opt_chain: ?*DebugElement = self.element_hash[index];
        while (opt_chain) |chain| : (opt_chain = chain.next_in_hash) {
            if (shared.stringsAreEqual(chain.guid, guid)) {
                result = chain;
                break;
            }
        }
        return result;
    }

    fn getElementFromEvent(
        self: *DebugState,
        event: *DebugEvent,
        parent: ?*DebugVariableLink,
        op: u32,
    ) ?*DebugElement {
        var result: ?*DebugElement = null;
        const parsed_name: DebugParsedName = parseName(event.guid, event.name);
        const index: u32 = @mod(parsed_name.hash_value, @as(u32, @intCast(self.element_hash.len)));
        result = self.getElementFromGuidHash(index, event.guid);

        if (result == null) {
            result = self.debug_arena.pushStruct(
                DebugElement,
                ArenaPushParams.aligned(@alignOf(DebugElement), true),
                @src(),
            );

            result.?.guid = self.debug_arena.pushStringZ(event.guid, @src());
            result.?.file_name_count = parsed_name.file_name_count;
            result.?.line_number = parsed_name.line_number;
            result.?.next_in_hash = self.element_hash[index];
            result.?.name = self.debug_arena.pushStringZ(event.name, @src());
            result.?.type = event.event_type;
            self.element_hash[index] = result;

            var opt_parent_group = parent;
            if (op & @backingInt(ElementAddOp.CreateHierarchy) != 0) {
                var temp: [256:0]u8 = undefined;
                if (self.getGroupForHierarchicalName(
                    parent orelse self.root_group,
                    result.?.getName(self, temp.len, &temp),
                    false,
                )) |hierarchy_parent_group| {
                    opt_parent_group = hierarchy_parent_group;
                }
            }

            if (op & @backingInt(ElementAddOp.AddToGroup) != 0) {
                if (opt_parent_group) |parent_group| {
                    _ = self.addElementToGroup(parent_group, result.?);
                }
            }
        }

        return result;
    }

    pub fn getArenaCount(debug_state: *DebugState) u32 {
        var result: u32 = 0;
        var opt_arena: ?*DebugArena = debug_state.first_arena;
        while (opt_arena) |arena| : (opt_arena = arena.next) {
            result += 1;
        }
        return result;
    }

    fn getArenaByLookupBlock(
        self: *DebugState,
        arena_lookup_block: ?*PlatformMemoryBlock,
        opt_allow_creation: ?bool,
    ) *DebugArena {
        const allow_creation: bool = opt_allow_creation orelse false;
        var result: ?*DebugArena = null;
        const lookup_address: usize = @intFromPtr(arena_lookup_block);

        var opt_arena: ?*DebugArena = self.first_arena;
        while (opt_arena) |debug_arena| : (opt_arena = debug_arena.next) {
            std.debug.assert(debug_arena.first_block != null);
            if (debug_arena.first_block.?.memory_address == lookup_address) {
                result = debug_arena;
                break;
            }
        }

        if (result == null) {
            std.debug.assert(allow_creation);
            result = self.first_free_arena;
            if (result != null) {
                self.first_free_arena = result.?.next;
            } else {
                result = self.debug_arena.pushStruct(DebugArena, null, @src());
            }

            result.?.name = "(unnamed)";
            result.?.first_block = null;

            result.?.next = self.first_arena;
            self.first_arena = result;
        }

        return result.?;
    }

    fn arenaSetName(self: *DebugState, event: *DebugEvent) void {
        const op: *DebugMemoryOp = &event.data.DebugMemoryOp;
        if (op.block != null) {
            var arena: *DebugArena = self.getArenaByLookupBlock(op.block, false);
            arena.name = event.name;
            arena.suppress = op.allocated_size != 0;
        }
    }

    fn moveToFreeList(self: *DebugState, first: ?*DebugArenaAllocation, last: ?*DebugArenaAllocation) void {
        if (first) |first_alocation| {
            var opt_allocation: ?*DebugArenaAllocation = first_alocation;
            while (opt_allocation) |allocation| : (opt_allocation = allocation.next) {
                var site: *DebugArenaCallSite = self.getCallSiteFromIndex(allocation.call_site_index);
                site.peak_total_allocated -= allocation.size_allocated;

                if (allocation == last) {
                    break;
                }
            }

            std.debug.assert(last != null);
            last.?.next = self.first_free_arena_allocation;
            self.first_free_arena_allocation = first_alocation;
        } else {
            std.debug.assert(last == null);
        }
    }

    fn removeArena(self: *DebugState, arena: *DebugArena) void {
        if (self.first_arena == arena) {
            self.first_arena = arena.next;
        } else {
            var scan: ?*DebugArena = self.first_arena;
            while (scan != null) : (scan = scan.?.next) {
                if (scan.?.next == arena) {
                    scan.?.next = arena.next;
                    break;
                }
            }
        }

        arena.next = self.first_free_arena;
        self.first_free_arena = arena;
    }

    fn arenaBlockFree(self: *DebugState, event: *DebugEvent) void {
        const op: *DebugMemoryOp = &event.data.DebugMemoryOp;
        var arena: *DebugArena = self.getArenaByLookupBlock(op.block, false);
        const free_block: *DebugArenaBlock = arena.first_block.?;
        std.debug.assert(free_block.memory_address == @intFromPtr(op.block));

        // Move all the block's allocations to the free list.
        self.moveToFreeList(free_block.first_allocation, free_block.last_allocation);

        // Remove the free block from the arena.
        arena.first_block = free_block.next;

        // Add the old block to the free list.
        free_block.next = self.first_free_arena_block;
        self.first_free_arena_block = free_block;

        arena.current_total_allocated -= free_block.size_allocated;

        if (arena.first_block == null) {
            self.removeArena(arena);
        }
    }

    fn arenaBlockTruncate(self: *DebugState, event: *DebugEvent) void {
        const op: *DebugMemoryOp = &event.data.DebugMemoryOp;
        const arena: *DebugArena = self.getArenaByLookupBlock(op.block, false);
        if (!arena.suppress) {
            const block: *DebugArenaBlock = arena.first_block.?;
            std.debug.assert(block.memory_address == @intFromPtr(op.block));

            var last_free: ?*DebugArenaAllocation = null;
            var opt_first_valid: ?*DebugArenaAllocation = block.first_allocation;
            while (opt_first_valid) |first_valid| : (opt_first_valid = first_valid.next) {
                if (first_valid.offset_from_block < op.allocated_size) {
                    break;
                }
                last_free = first_valid;
            }

            if (block.first_allocation != opt_first_valid) {
                self.moveToFreeList(block.first_allocation, last_free);
                block.first_allocation = opt_first_valid;
                if (block.last_allocation == last_free) {
                    block.last_allocation = null;
                }
            }
        }
    }

    fn arenaBlockAllocate(self: *DebugState, event: *DebugEvent) void {
        const op: *DebugMemoryBlockOp = &event.data.DebugMemoryBlockOp;
        const arena: *DebugArena = self.getArenaByLookupBlock(op.arena_lookup_block, true);
        var block: ?*DebugArenaBlock = self.first_free_arena_block;

        if (block != null) {
            self.first_free_arena_block = block.?.next;
        } else {
            block = self.debug_arena.pushStruct(DebugArenaBlock, null, @src());
        }

        block.?.first_allocation = null;
        block.?.last_allocation = null;

        block.?.memory_address = @intFromPtr(op.block);
        block.?.size_allocated = op.allocated_size;

        block.?.next = arena.first_block;
        arena.first_block = block;

        arena.current_total_allocated += block.?.size_allocated;
        if (arena.peak_total_allocated < arena.current_total_allocated) {
            arena.peak_total_allocated = arena.current_total_allocated;
        }
    }

    pub fn getCallSiteFromIndex(self: *DebugState, index: u32) *DebugArenaCallSite {
        std.debug.assert(index < self.arena_call_site_count);
        return &self.arena_call_sites[index];
    }

    pub fn getCallSiteFromAllocation(
        self: *DebugState,
        allocation: *DebugArenaAllocation,
    ) *DebugArenaCallSite {
        return self.getCallSiteFromIndex(allocation.call_site_index);
    }

    pub fn getCalLSiteFromGuid(self: *DebugState, arena: *DebugArena, guid: [*:0]const u8) u32 {
        var result: ?*DebugArenaCallSite = null;

        // TODO: We probably do need a hash table, sadly.
        var site_index: u32 = 0;
        while (site_index < self.arena_call_site_count) : (site_index += 1) {
            const test_site: *DebugArenaCallSite = &self.arena_call_sites[site_index];
            if (test_site.arena == arena and shared.stringsAreEqual(test_site.guid, guid)) {
                result = test_site;
                break;
            }
        }

        if (result == null) {
            std.debug.assert(self.arena_call_site_count < self.arena_call_sites.len);
            const index: u32 = self.arena_call_site_count;
            self.arena_call_site_count += 1;

            result = &self.arena_call_sites[index];
            result.?.arena = arena;
            result.?.guid = guid;
            result.?.index = index;
        }

        return result.?.index;
    }

    fn arenaAllocate(self: *DebugState, event: *DebugEvent) void {
        const op: *DebugMemoryOp = &event.data.DebugMemoryOp;
        const arena: *DebugArena = self.getArenaByLookupBlock(op.block, false);
        if (!arena.suppress) {
            const block: *DebugArenaBlock = arena.first_block.?;
            std.debug.assert(block.memory_address == @intFromPtr(op.block));

            var allocation: ?*DebugArenaAllocation = self.first_free_arena_allocation;
            if (allocation != null) {
                self.first_free_arena_allocation = allocation.?.next;
            } else {
                allocation = self.debug_arena.pushStruct(DebugArenaAllocation, null, @src());
            }

            allocation.?.call_site_index = self.getCalLSiteFromGuid(arena, event.guid);
            allocation.?.offset_from_block = op.offset_in_block;
            allocation.?.size_allocated = op.allocated_size;

            allocation.?.next = block.first_allocation;
            block.first_allocation = allocation;
            if (block.last_allocation == null) {
                block.last_allocation = allocation;
            }

            var site: *DebugArenaCallSite = self.getCallSiteFromIndex(allocation.?.call_site_index);
            site.peak_total_allocated += allocation.?.size_allocated;
        }
    }

    pub fn collateDebugRecords(self: *DebugState, event_count: u32, event_array: [*]DebugEvent) void {
        var event_index: u32 = 0;
        while (event_index < event_count) : (event_index += 1) {
            const event: *DebugEvent = &event_array[event_index];
            if (event.event_type == .FrameMarker) {
                var collation_frame: *DebugFrame = self.getCollationFrame();

                collation_frame.end_clock = event.clock;
                collation_frame.wall_seconds_elapsed = event.data.f32;

                if (collation_frame.root_profile_node) |root_profile_node| {
                    root_profile_node.data.profile_node.duration =
                        collation_frame.end_clock -% collation_frame.begin_clock;
                }

                self.total_frame_count += 1;

                if (self.paused) {
                    self.freeFrame(self.collation_frame_ordinal);
                } else {
                    self.most_recent_frame_ordinal = self.collation_frame_ordinal;
                    incrementFrameOrdinal(&self.collation_frame_ordinal);
                    if (self.collation_frame_ordinal == self.oldest_frame_ordinal) {
                        self.freeOldestFrame();
                    }
                    collation_frame = self.getCollationFrame();
                }

                self.initFrame(event.clock, collation_frame);
            } else {
                var collation_frame: *DebugFrame = self.getCollationFrame();

                const frame_index: u32 = self.total_frame_count -% 1;
                const thread: *DebugThread = self.getDebugThread(event.thread_id);

                var default_parent_group: *DebugVariableLink = self.root_group;
                if (thread.first_open_data_block) |first_open_data_block| {
                    if (first_open_data_block.group) |group| {
                        default_parent_group = group;
                    }
                }

                switch (event.event_type) {
                    .BeginBlock => {
                        collation_frame.profile_block_count += 1;

                        if (self.getElementFromEvent(
                            event,
                            self.profile_group,
                            @backingInt(ElementAddOp.AddToGroup),
                        )) |element| {
                            var stored_event: *DebugStoredEvent = self.storeEvent(element, event);
                            stored_event.data = .{ .profile_node = .{} };
                            var node = &stored_event.data.profile_node;

                            var parent_event: ?*DebugStoredEvent = collation_frame.root_profile_node;
                            var clock_basis: u64 = collation_frame.begin_clock;
                            if (thread.first_open_code_block) |first_open_code_block| {
                                parent_event = first_open_code_block.node;
                                clock_basis = first_open_code_block.begin_clock;
                            } else if (parent_event == null) {
                                var null_event: DebugEvent = .{};
                                parent_event = self.storeEvent(self.root_profile_element.?, &null_event);
                                parent_event.?.data = .{
                                    .profile_node = .{
                                        .element = null,
                                        .first_child = null,
                                        .next_same_parent = null,
                                        .parent_relative_clock = 0,
                                        .duration = 0,
                                        .duration_of_children = 0,
                                        .thread_ordinal = 0,
                                        .core_index = 0,
                                    },
                                };
                                clock_basis = collation_frame.begin_clock;
                                collation_frame.root_profile_node = parent_event;
                            }

                            node.element = element;
                            node.first_child = null;
                            node.next_same_parent = null;
                            node.parent_relative_clock = event.clock -% clock_basis;
                            node.duration = 0;
                            node.duration_of_children = 0;
                            node.thread_ordinal = @intCast(thread.lane_index);
                            node.core_index = event.core_index;

                            node.next_same_parent = parent_event.?.data.profile_node.first_child;
                            parent_event.?.data.profile_node.first_child = stored_event;

                            var debug_block: *OpenDebugBlock = self.allocateOpenDebugBlock(
                                element,
                                frame_index,
                                event,
                                &thread.first_open_code_block,
                            );
                            debug_block.node = stored_event;
                        }
                    },
                    .EndBlock => {
                        if (thread.first_open_code_block) |matching_block| {
                            std.debug.assert(thread.id == event.thread_id);

                            var node: *DebugProfileNode = &matching_block.node.?.data.profile_node;
                            node.duration = event.clock -% matching_block.begin_clock;

                            self.deallocateOpenDebugBlock(&thread.first_open_code_block);

                            if (thread.first_open_code_block) |parent_block| {
                                if (parent_block.node) |parent_node| {
                                    parent_node.data.profile_node.duration_of_children += node.duration;
                                }
                            }
                        }
                    },
                    .OpenDataBlock => {
                        collation_frame.data_block_count += 1;

                        var debug_block: *OpenDebugBlock =
                            self.allocateOpenDebugBlock(null, frame_index, event, &thread.first_open_data_block);

                        const parsed_name: DebugParsedName = parseName(event.guid, event.name);
                        debug_block.group =
                            self.getGroupForHierarchicalName(default_parent_group, parsed_name.name orelse "", true);
                    },
                    .CloseDataBlock => {
                        std.debug.assert(thread.id == event.thread_id);

                        self.deallocateOpenDebugBlock(&thread.first_open_data_block);
                    },
                    .SetHUD => {
                        const dev_mode: u32 = event.data.u32;
                        if (dev_mode < self.dev_mode_links.len) {
                            self.dev_mode_links[dev_mode] = default_parent_group;
                            self.setExpand(devIdFromLink(&self.hud_tree, default_parent_group), true);
                        }
                    },
                    .ArenaSetName => {
                        self.arenaSetName(event);
                    },
                    .ArenaBlockAllocate => {
                        self.arenaBlockAllocate(event);
                    },
                    .ArenaBlockFree => {
                        self.arenaBlockFree(event);
                    },
                    .ArenaBlockTruncate => {
                        self.arenaBlockTruncate(event);
                    },
                    .ArenaAllocate => {
                        self.arenaAllocate(event);
                    },
                    else => {
                        if (self.getElementFromEvent(
                            event,
                            default_parent_group,
                            @backingInt(ElementAddOp.AddToGroup) | @backingInt(ElementAddOp.CreateHierarchy),
                        )) |element| {
                            element.original_guid = event.guid;
                            _ = self.storeEvent(element, event);
                        }
                    },
                }
            }
        }
    }

    fn getDebugThread(self: *DebugState, thread_id: u32) *DebugThread {
        var result: ?*DebugThread = null;
        var opt_thread: ?*DebugThread = self.first_thread;

        while (opt_thread) |thread| : (opt_thread = thread.next) {
            if (thread.id == thread_id) {
                result = thread;
                break;
            }
        }

        if (result == null) {
            result = self.first_free_thread;
            if (result != null) {
                self.first_free_thread = result.?.next;
            } else {
                result = self.debug_arena.pushStruct(
                    DebugThread,
                    ArenaPushParams.aligned(@alignOf(DebugThread), true),
                    @src(),
                );
            }

            result.?.id = thread_id;
            result.?.lane_index = self.frame_bar_lane_count;
            self.frame_bar_lane_count += 1;
            result.?.first_open_code_block = null;
            result.?.first_open_data_block = null;
            result.?.next = self.first_thread;
            self.first_thread = result.?;
        }

        return result.?;
    }

    fn addTree(self: *DebugState, group: ?*DebugVariableLink, position: Vector2) *DebugTree {
        var tree: *DebugTree = self.debug_arena.pushStruct(
            DebugTree,
            ArenaPushParams.aligned(@alignOf(DebugTree), true),
            @src(),
        );
        tree.group = group;
        tree.ui_position = position;

        shared.dlistInsert(&self.tree_sentinel, tree);

        return tree;
    }

    fn setExpand(self: *DebugState, dev_id: DevId, expanded: bool) void {
        const view: *DebugView = self.getOrCreateDebugView(dev_id);
        view.view_type = .Collapsible;
        if (view.data != .collapsible) {
            view.data = .{
                .collapsible = .{ .expanded_always = false, .expanded_alt_view = false },
            };
        }
        view.data.collapsible.expanded_always = expanded;
    }

    pub fn isSelected(self: *DebugState, id: DevId) bool {
        var result = false;

        var index: u32 = 0;
        while (index < self.selected_id_count) : (index += 1) {
            if (id.equals(self.selected_id[index])) {
                result = true;
                break;
            }
        }

        return result;
    }

    pub fn clearSelection(self: *DebugState) void {
        self.selected_id_count = 0;
    }

    pub fn addToSelection(self: *DebugState, id: DevId) void {
        if (self.selected_id_count < self.selected_id.len and !self.isSelected(id)) {
            self.selected_id[self.selected_id_count] = id;
            self.selected_id_count += 1;
        }
    }

    fn getOrCreateDebugView(self: *DebugState, id: DevId) *DebugView {
        const hash_index = @mod(((id.value[0].u32[0]) >> 2) + ((id.value[1].u32[0] >> 2)), self.view_hash.len);
        const hash_slot = &self.view_hash[hash_index];
        var result: ?*DebugView = null;

        var opt_search: ?*DebugView = hash_slot.*;
        while (opt_search) |search| : (opt_search = search.next_in_hash) {
            if (search.id.equals(id)) {
                result = search;
                break;
            }
        }

        if (result == null) {
            result = self.debug_arena.pushStruct(DebugView, ArenaPushParams.aligned(@alignOf(DebugView), true), @src());
            result.?.id = id;
            result.?.view_type = .Unknown;
            result.?.next_in_hash = hash_slot.*;
            hash_slot.* = result.?;
        }

        return result.?;
    }
};

const DebugVariableToTextFlag = enum(u32) {
    Declaration = 0x1,
    Name = 0x2,
    Type = 0x4,
    SemiColonEnd = 0x8,
    NullTerminator = 0x10,
    LineFeedEnd = 0x20,
    Colon = 0x40,
    ShowEntireGUID = 0x80,
    Value = 0x100,

    pub fn toInt(self: DebugVariableToTextFlag) u32 {
        return @backingInt(self);
    }

    pub fn declarationFlags() u32 {
        return DebugVariableToTextFlag.Declaration.toInt() |
            DebugVariableToTextFlag.Name.toInt() |
            DebugVariableToTextFlag.Value.toInt() |
            DebugVariableToTextFlag.Type.toInt() |
            DebugVariableToTextFlag.SemiColonEnd.toInt() |
            DebugVariableToTextFlag.LineFeedEnd.toInt();
    }

    pub fn displayFlags() u32 {
        return DebugVariableToTextFlag.Name.toInt() |
            DebugVariableToTextFlag.NullTerminator.toInt() |
            DebugVariableToTextFlag.Value.toInt() |
            DebugVariableToTextFlag.Colon.toInt();
    }

    pub fn blockTitleFlags() u32 {
        return DebugVariableToTextFlag.Name.toInt() |
            DebugVariableToTextFlag.NullTerminator.toInt() |
            DebugVariableToTextFlag.Colon.toInt();
    }
};

pub const DebugTree = struct {
    ui_position: Vector2,
    group: ?*DebugVariableLink,

    prev: ?*DebugTree,
    next: ?*DebugTree,

    pub const empty: DebugTree = .{
        .ui_position = .zero(),
        .group = null,
        .prev = null,
        .next = null,
    };
};

const DebugViewType = enum(u32) {
    Unknown,
    Basic,
    InlineBlock,
    Collapsible,
    ProfileGraph,
    ArenaGraph,
};

const DebugViewDataType = enum(u32) {
    inline_block,
    collapsible,
    profile_graph,
    arena_graph,
};

const DebugView = struct {
    id: DevId,
    next_in_hash: *DebugView = undefined,

    view_type: DebugViewType,
    data: union(DebugViewDataType) {
        inline_block: DebugViewInlineBlock,
        collapsible: DebugViewCollapsible,
        profile_graph: DebugViewProfileGraph,
        arena_graph: DebugViewArenaGraph,
    },
};

const DebugViewInlineBlock = struct {
    dimension: Vector2,
};

const DebugViewCollapsible = struct {
    expanded_always: bool,
    expanded_alt_view: bool,
};

const DebugViewProfileGraph = struct {
    block: DebugViewInlineBlock,
    guid: ?[*:0]const u8,
};

const DebugViewArenaGraph = struct {
    block: DebugViewInlineBlock,
    show_suppressed: bool = false,
    show_call_sites: bool = false,
};

const DebugProfileNode = extern struct {
    element: ?*DebugElement = null,
    first_child: ?*DebugStoredEvent = null,
    next_same_parent: ?*DebugStoredEvent = null,
    duration: u64 = 0,
    duration_of_children: u64 = 0,
    reserved: u32 = 0,
    parent_relative_clock: u64 = 0,
    thread_ordinal: u16 = 0,
    core_index: u16 = 0,
};

pub const DebugStoredEvent = struct {
    next: ?*DebugStoredEvent,
    data: union {
        event: DebugEvent,
        profile_node: DebugProfileNode,
    },
};

const DebugElementFrame = struct {
    oldest_event: ?*DebugStoredEvent,
    most_recent_event: ?*DebugStoredEvent,
};

pub const DebugElement = struct {
    original_guid: [*:0]const u8, // Can't be printed, it is only used for checking pointer equality.
    guid: [*:0]const u8,
    file_name_count: u32,
    line_number: u32,
    name: [*:0]const u8,

    type: DebugType,

    value_was_edited: bool,

    frames: [MAX_FRAME_COUNT]DebugElementFrame = @splat(undefined),

    next_in_hash: ?*DebugElement,

    pub fn getName(
        self: *DebugElement,
        debug_state: *DebugState,
        comptime buffer_size: usize,
        buffer: [*:0]u8,
    ) [*:0]const u8 {
        var result: [*:0]const u8 = self.name;

        switch (self.type) {
            .LastFrameInfo => {
                const mem_stats: DebugPlatformMemoryStats = shared.platform.debugGetMemoryStats();
                const most_recent_frame: *DebugFrame = &debug_state.frames[debug_state.viewing_frame_ordinal];
                _ = shared.formatString(
                    buffer_size,
                    buffer,
                    "%.02fms %de %dp %dd - Mem: %lu blocks, %lu used",
                    .{
                        most_recent_frame.wall_seconds_elapsed * 1000,
                        most_recent_frame.stored_event_count,
                        most_recent_frame.profile_block_count,
                        most_recent_frame.data_block_count,
                        mem_stats.block_count,
                        mem_stats.total_used,
                    },
                );
                result = buffer;
            },
            .FunctionSummary => {
                var hud_function: ?*DebugElement = null;
                var buf: [buffer_size]u8 = undefined;
                var function_name: [*:0]const u8 = undefined;
                function_name = std.fmt.bufPrintSentinel(&buf, "(unknown)", .{}, 0) catch "(uknown)";

                const opt_oldest_event: ?*DebugStoredEvent =
                    self.frames[debug_state.viewing_frame_ordinal].oldest_event;
                if (opt_oldest_event) |oldest_event| {
                    const event: *DebugEvent = &oldest_event.data.event;
                    function_name = event.data.string_pointer;
                    hud_function = debug_state.getElementFromGuid(function_name);
                }

                if (hud_function != null) {
                    var min_duration: u64 = std.math.maxInt(u64);
                    var max_duration: u64 = 0;
                    var cur_duration: u64 = 0;
                    var total_duration: u64 = 0;
                    var total_count: u32 = 0;

                    var frame_index: u32 = 0;
                    while (frame_index < MAX_FRAME_COUNT) : (frame_index += 1) {
                        const frame: *DebugElementFrame = &hud_function.?.frames[frame_index];
                        var duration: u64 = 0;

                        if (frame.oldest_event != null) {
                            var opt_event: ?*DebugStoredEvent = frame.oldest_event;
                            while (opt_event) |sub_event| : (opt_event = sub_event.next) {
                                const node: *DebugProfileNode = &sub_event.data.profile_node;
                                duration += node.duration;
                            }

                            if (min_duration > duration) {
                                min_duration = duration;
                            }
                            if (max_duration < duration) {
                                max_duration = duration;
                            }
                            if (frame_index == debug_state.viewing_frame_ordinal) {
                                cur_duration = duration;
                            }

                            total_duration += duration;
                            total_count += 1;
                        }
                    }

                    if (max_duration > 0) {
                        const cur_kilocycles: u32 = @intCast(cur_duration / 1000);
                        const min_kilocycles: u32 = @intCast(min_duration / 1000);
                        const max_kilocycles: u32 = @intCast(max_duration / 1000);
                        const avg_kilocycles: u32 =
                            @intFromFloat(math.safeRatio0(@floatFromInt(total_duration), @floatFromInt((1000 * total_count))));

                        _ = shared.formatString(
                            buffer_size,
                            buffer,
                            "%s: %dkcy cur | %dkcy min | %dkcy avg | %dkcy max",
                            .{ function_name, cur_kilocycles, min_kilocycles, avg_kilocycles, max_kilocycles },
                        );
                    }
                } else {
                    _ = shared.formatString(buffer_size, buffer, "(%s: function not found)", .{function_name});
                }

                result = buffer;
            },
            else => {},
        }

        return result;
    }
};

pub const DebugParsedName = struct {
    hash_value: u32 = 0,
    file_name_count: u32 = 0,
    name_starts_at: u32 = 0,
    line_number: u32 = 0,

    name_length: u32 = 0,
    name: ?[*:0]const u8 = null,
};

pub const DebugVariableLink = struct {
    next: ?*DebugVariableLink,
    prev: ?*DebugVariableLink,

    first_child: *DebugVariableLink,
    last_child: *DebugVariableLink,

    element: ?*DebugElement,

    pub fn getSentinel(self: *DebugVariableLink) *DebugVariableLink {
        const result: *DebugVariableLink = @ptrCast(&self.first_child);
        return result;
    }

    pub fn canHaveChildren(self: *DebugVariableLink) bool {
        return self.first_child != self.getSentinel();
    }
};

fn debugEventToText(buffer: [*]u8, end: [*]u8, element: *DebugElement, event: *DebugEvent, flags: u32) usize {
    _ = element;

    var at: [*]u8 = buffer;

    if (flags & DebugVariableToTextFlag.Declaration.toInt() != 0) {
        at += shared.formatString(end - at, at, "%s", .{event.prefixString()});
    }

    if (flags & DebugVariableToTextFlag.Name.toInt() != 0) {
        const name = if (flags & DebugVariableToTextFlag.ShowEntireGUID.toInt() != 0)
            event.guid
        else
            event.name;

        at += shared.formatString(end - at, at, "%s", .{name});
    }

    if (flags & DebugVariableToTextFlag.Colon.toInt() != 0) {
        at += shared.formatString(end - at, at, ": ", .{});
    }

    if (event.event_type != .OpenDataBlock and flags & DebugVariableToTextFlag.Type.toInt() != 0) {
        at += shared.formatString(end - at, at, ": %s = ", .{event.typeString()});
    }

    if (flags & DebugVariableToTextFlag.Declaration.toInt() != 0) {
        switch (event.event_type) {
            .Vector2, .Vector3, .Vector4 => {
                at += shared.formatString(end - at, at, "%s.new", .{event.typeString()});
            },
            else => {},
        }
    }

    if (flags & DebugVariableToTextFlag.Value.toInt() != 0) {
        switch (event.event_type) {
            .StringPointer => {
                at += shared.formatString(end - at, at, "%s", .{@as([*:0]const u8, @ptrCast(event.data.string_pointer))});
            },
            .bool => {
                at += shared.formatString(end - at, at, "%s", .{
                    @as([*:0]const u8, @ptrCast(if (event.data.bool) "true" else "false")),
                });
            },
            .u8 => {
                at += shared.formatString(end - at, at, "%u", .{event.data.u8});
            },
            .u16 => {
                at += shared.formatString(end - at, at, "%u", .{event.data.u16});
            },
            .u32 => {
                at += shared.formatString(end - at, at, "%u", .{event.data.u32});
            },
            .i32 => {
                at += shared.formatString(end - at, at, "%i", .{event.data.i32});
            },
            .usize => {
                at += shared.formatString(end - at, at, "%m", .{event.data.usize});
            },
            .f32 => {
                at += shared.formatString(end - at, at, "%f", .{event.data.f32});
            },
            .Vector2 => {
                at += shared.formatString(end - at, at, "(%f, %f)", .{ event.data.Vector2.x(), event.data.Vector2.y() });
            },
            .Vector3 => {
                at += shared.formatString(end - at, at, "(%f, %f, %f)", .{
                    event.data.Vector3.x(),
                    event.data.Vector3.y(),
                    event.data.Vector3.z(),
                });
            },
            .Vector4 => {
                at += shared.formatString(end - at, at, "(%f, %f, %f, %f)", .{
                    event.data.Vector4.x(),
                    event.data.Vector4.y(),
                    event.data.Vector4.z(),
                    event.data.Vector4.w(),
                });
            },
            .Rectangle2 => {
                at += shared.formatString(end - at, at, "(%f, %f, %f, %f)", .{
                    event.data.Rectangle2.min.x(),
                    event.data.Rectangle2.min.y(),
                    event.data.Rectangle2.max.x(),
                    event.data.Rectangle2.max.y(),
                });
            },
            .Rectangle3 => {
                at += shared.formatString(end - at, at, "(%f, %f, %f, %f, %f, %f)", .{
                    event.data.Rectangle3.min.x(),
                    event.data.Rectangle3.min.y(),
                    event.data.Rectangle3.min.z(),
                    event.data.Rectangle3.max.x(),
                    event.data.Rectangle3.max.y(),
                    event.data.Rectangle3.max.z(),
                });
            },
            .BitmapId => {},
            .Enum => {
                at += shared.formatString(end - at, at, "%u", .{event.data.Enum});
            },
            else => {
                at += shared.formatString(end - at, at, "UNHANDLED: %s", .{event.guid});
            },
        }
    }

    if (event.event_type != .OpenDataBlock and flags & DebugVariableToTextFlag.SemiColonEnd.toInt() != 0) {
        at += shared.formatString(end - at, at, ";", .{});
    }

    if (flags & DebugVariableToTextFlag.LineFeedEnd.toInt() != 0) {
        at += shared.formatString(end - at, at, "\n", .{});
    }

    if (flags & DebugVariableToTextFlag.NullTerminator.toInt() != 0) {
        at[0] = 0;
    }

    return at - buffer;
}

fn getTotalClocks(frame: *DebugElementFrame) u64 {
    var result: u64 = 0;
    var opt_event = frame.oldest_event;
    while (opt_event) |event| : (opt_event = event.next) {
        result += event.data.profile_node.duration;
    }
    return result;
}

fn drawFrameSlider(
    debug_state: *DebugState,
    slider_id: DevId,
    total_rect: Rectangle2,
    mouse_position: Vector2,
    root_element: *DebugElement,
) void {
    const ui: *DevUI = &debug_state.dev_ui;
    const render_group: *RenderGroup = &ui.render_group;
    const frame_count: u32 = root_element.frames.len;
    if (frame_count > 0) {
        render_group.pushRectangle2(
            total_rect,
            ui.backing_transform,
            Color.new(0, 0, 0, 0.25),
        );

        const bar_width: f32 = total_rect.getDimension().x() / @as(f32, @floatFromInt(frame_count));
        var at_x: f32 = total_rect.min.x();
        const this_min_y: f32 = total_rect.min.y();
        const this_max_y: f32 = total_rect.max.y();

        var frame_index: u32 = 0;
        while (frame_index < frame_count) : (frame_index += 1) {
            const color = Color.new(0.5, 0.5, 0.5, 1);
            var highlight_color = Color.new(1, 1, 1, 1);
            const region_rect = math.Rectangle2.new(at_x, this_min_y, at_x + bar_width, this_max_y);

            var highlight: bool = false;
            if (frame_index == debug_state.viewing_frame_ordinal) {
                highlight = true;
                highlight_color = Color.new(1, 1, 0, 1);
            }
            if (frame_index == debug_state.most_recent_frame_ordinal) {
                highlight = true;
                highlight_color = Color.new(0, 1, 0, 1);
            }
            if (frame_index == debug_state.collation_frame_ordinal) {
                highlight = true;
                highlight_color = Color.new(1, 0, 0, 1);
            }
            if (frame_index == debug_state.oldest_frame_ordinal) {
                highlight = true;
                highlight_color = Color.new(0, 0.5, 0, 1);
            }

            if (highlight) {
                render_group.pushRectangle2(region_rect, ui.ui_transform, highlight_color);
            }

            render_group.pushRectangle2Outline(region_rect, ui.ui_transform.plus(.new(0, 0, 1)), color, 2);

            if (mouse_position.isInRectangle(region_rect)) {
                const text_buffer: TooltipBuffer = dev_ui.addLine(&ui.tooltips);
                _ = shared.formatString(text_buffer.size, text_buffer.data, "%u", .{frame_index});

                ui.next_hot_interaction = dev_ui.Interaction.setUInt32(
                    slider_id,
                    &debug_state.viewing_frame_ordinal,
                    frame_index,
                );
            }

            at_x += bar_width;
        }
    }
}

fn drawProfileIn(
    debug_state: *DebugState,
    graph_id: DevId,
    profile_rect: Rectangle2,
    mouse_position: Vector2,
    root_element: *DebugElement,
) void {
    const lane_count: u32 = debug_state.frame_bar_lane_count;
    var lane_height: f32 = 0;
    if (lane_count > 0) {
        lane_height = profile_rect.getDimension().y() / @as(f32, @floatFromInt(lane_count));
    }

    const root_frame: *DebugElementFrame = &root_element.frames[debug_state.viewing_frame_ordinal];
    const total_clock: u64 = getTotalClocks(root_frame);
    var next_x: f32 = profile_rect.min.x();
    var relative_clock: u64 = 0;

    var opt_event: ?*DebugStoredEvent = root_frame.oldest_event;
    while (opt_event) |event| : (opt_event = event.next) {
        const node: *DebugProfileNode = &event.data.profile_node;

        var event_rect: Rectangle2 = profile_rect;
        relative_clock += node.duration;
        const t: f32 = @floatCast(@as(f64, @floatFromInt(relative_clock)) / @as(f64, @floatFromInt(total_clock)));

        _ = event_rect.min.setX(next_x);

        _ = event_rect.max.setX((1 - t) * profile_rect.min.x() + t * profile_rect.max.x());
        next_x = event_rect.max.x();

        drawProfileBars(
            debug_state,
            graph_id,
            event_rect,
            mouse_position,
            node,
            lane_height,
            lane_height,
            1,
        );
    }
}

fn drawProfileBars(
    debug_state: *DebugState,
    graph_id: DevId,
    profile_rect: Rectangle2,
    mouse_position: Vector2,
    root_node: *DebugProfileNode,
    lane_stride: f32,
    lane_height: f32,
    depth_remaining: u32,
) void {
    const ui: *DevUI = &debug_state.dev_ui;
    const render_group: *RenderGroup = &ui.render_group;
    const frame_span: f32 = @floatFromInt(root_node.duration);
    const pixel_span: f32 = profile_rect.getDimension().x();
    const base_z: f32 = 100 - 10 * @as(f32, @floatFromInt(depth_remaining));
    var scale: f32 = 0;
    if (frame_span > 0) {
        scale = pixel_span / frame_span;
    }

    var opt_stored_event: ?*DebugStoredEvent = root_node.first_child;
    while (opt_stored_event) |stored_event| : (opt_stored_event = stored_event.data.profile_node.next_same_parent) {
        const node: *DebugProfileNode = &stored_event.data.profile_node;
        std.debug.assert(node.element != null);
        const element: *DebugElement = node.element.?;

        const color = debug_color_table[@intFromPtr(element.guid) % debug_color_table.len];
        const this_min_x: f32 =
            profile_rect.min.x() + scale * @as(f32, @floatFromInt(node.parent_relative_clock));
        const this_max_x: f32 =
            this_min_x + scale * @as(f32, @floatFromInt(node.duration));

        const lane_index: u32 = node.thread_ordinal;
        const lane: f32 = @as(f32, @floatFromInt(lane_index));
        const lane_y: f32 = profile_rect.max.y() - lane_stride * lane;

        const region_rect = math.Rectangle2.new(this_min_x, lane_y - lane_height, this_max_x, lane_y);
        render_group.pushRectangle2(region_rect, ui.ui_transform.plus(.new(0, 0, base_z)), color.toColor(1));
        render_group.pushRectangle2Outline(region_rect, ui.ui_transform.plus(.new(0, 0, base_z + 1)), Color.black(), 2);

        if (mouse_position.isInRectangle(region_rect)) {
            const text_buffer: TooltipBuffer = dev_ui.addLine(&ui.tooltips);
            var temp: [256:0]u8 = undefined;
            _ = shared.formatString(text_buffer.size, text_buffer.data, "%s: %10ucy", .{
                element.getName(debug_state, temp.len, &temp),
                node.duration,
            });

            const view: *DebugView = debug_state.getOrCreateDebugView(graph_id);
            ui.next_hot_interaction = dev_ui.Interaction.setPointer(
                graph_id,
                @ptrCast(&view.data.profile_graph.guid),
                @ptrCast(element.guid),
            );
        }

        if (depth_remaining > 0) {
            drawProfileBars(
                debug_state,
                graph_id,
                region_rect,
                mouse_position,
                node,
                0,
                lane_height / 2,
                depth_remaining - 1,
            );
        }
    }
}

fn drawFrameBars(
    debug_state: *DebugState,
    graph_id: DevId,
    profile_rect: Rectangle2,
    mouse_position: Vector2,
    root_element: *DebugElement,
) void {
    const ui: *DevUI = &debug_state.dev_ui;
    const render_group: *RenderGroup = &ui.render_group;
    const frame_count: u32 = root_element.frames.len;
    const bar_width: f32 = profile_rect.getDimension().x() / @as(f32, @floatFromInt(frame_count));
    var at_x: f32 = profile_rect.min.x();

    var frame_index: u32 = 0;
    while (frame_index < frame_count) : (frame_index += 1) {
        if (root_element.frames[frame_index].most_recent_event) |root_event| {
            const root_node: *DebugProfileNode = &root_event.data.profile_node;
            const frame_span: f32 = @floatFromInt(root_node.duration);
            const pixel_span: f32 = profile_rect.getDimension().y();
            const highlight: bool = frame_index == debug_state.viewing_frame_ordinal;
            const highlight_dim: f32 = if (highlight) 1 else 0.5;
            var scale: f32 = 0;
            if (frame_span > 0) {
                scale = pixel_span / frame_span;
            }

            var opt_stored_event: ?*DebugStoredEvent = root_node.first_child;
            while (opt_stored_event) |stored_event| : (opt_stored_event = stored_event.data.profile_node.next_same_parent) {
                const node: *DebugProfileNode = &stored_event.data.profile_node;
                std.debug.assert(node.element != null);
                const element: *DebugElement = node.element.?;

                const color = debug_color_table[@intFromPtr(element.guid) % debug_color_table.len];
                const this_min_y: f32 =
                    profile_rect.min.y() + scale * @as(f32, @floatFromInt(node.parent_relative_clock));
                const this_max_y: f32 =
                    this_min_y + scale * @as(f32, @floatFromInt(node.duration));

                const region_rect = math.Rectangle2.new(at_x, this_min_y, at_x + bar_width, this_max_y);
                render_group.pushRectangle2(
                    region_rect,
                    ui.ui_transform,
                    color.toColor(1).scaledTo(highlight_dim),
                );
                render_group.pushRectangle2Outline(
                    region_rect,
                    ui.ui_transform,
                    Color.black(),
                    2,
                );

                if (mouse_position.isInRectangle(region_rect)) {
                    const text_buffer: TooltipBuffer = dev_ui.addLine(&ui.tooltips);
                    var temp: [256:0]u8 = undefined;
                    _ = shared.formatString(text_buffer.size, text_buffer.data, "%s: %10ucy", .{
                        element.getName(debug_state, temp.len, &temp),
                        node.duration,
                    });

                    const view: *DebugView = debug_state.getOrCreateDebugView(graph_id);
                    ui.next_hot_interaction = dev_ui.Interaction.setPointer(
                        graph_id,
                        @ptrCast(&view.data.profile_graph.guid),
                        @ptrCast(element.guid),
                    );
                }
            }
        }

        at_x += bar_width;
    }
}

const ClockEntry = struct {
    element: *DebugElement,
    stats: DebugStatistic,
};

fn drawTopClocksList(
    debug_state: *DebugState,
    graph_id: DevId,
    profile_rect: Rectangle2,
    mouse_position: Vector2,
    root_element: *DebugElement,
) void {
    _ = graph_id;
    _ = root_element;

    const ui: *DevUI = &debug_state.dev_ui;
    const temp_memory = debug_state.debug_arena.beginTemporaryMemory();
    defer debug_state.debug_arena.endTemporaryMemory(temp_memory);

    var link_count: u32 = 0;
    var total_time: f64 = 0;
    var link: ?*DebugVariableLink = debug_state.profile_group.getSentinel().next;
    while (link != debug_state.profile_group.getSentinel()) : (link = link.?.next) {
        link_count += 1;
    }

    const entries: [*]ClockEntry =
        debug_state.debug_arena.pushArray(link_count, ClockEntry, ArenaPushParams.noClear(), @src());
    const sort_a: [*]SortEntry =
        debug_state.debug_arena.pushArray(link_count, SortEntry, ArenaPushParams.noClear(), @src());
    const sort_b: [*]SortEntry =
        debug_state.debug_arena.pushArray(link_count, SortEntry, ArenaPushParams.noClear(), @src());

    link = debug_state.profile_group.getSentinel().next;
    var index: u32 = 0;
    while (link != debug_state.profile_group.getSentinel()) : (link = link.?.next) {
        defer index += 1;

        std.debug.assert(link.?.first_child == link.?.getSentinel());

        var entry: *ClockEntry = &entries[index];
        var sort_entry: *SortEntry = &sort_a[index];

        if (link.?.element) |element| {
            entry.element = element;
            entry.stats = DebugStatistic.begin();

            var opt_event: ?*DebugStoredEvent = element.frames[debug_state.viewing_frame_ordinal].oldest_event;
            while (opt_event) |event| : (opt_event = event.next) {
                const clocks_with_children: u64 = event.data.profile_node.duration;
                const clocks_without_children: u64 = clocks_with_children - event.data.profile_node.duration_of_children;
                entry.stats.accumulate(@floatFromInt(clocks_without_children));
            }

            entry.stats.end();
            total_time += entry.stats.sum;

            sort_entry.sort_key = @floatCast(-entry.stats.sum);
            sort_entry.index = index;
        }
    }

    sort.radixSort(link_count, sort_a, sort_b);

    var percent_coefficient: f64 = 0;
    if (total_time > 0) {
        percent_coefficient = 100 / total_time;
    }

    var running_sum: f64 = 0;

    var at: Vector2 = Vector2.new(profile_rect.min.x(), profile_rect.max.y() - ui.getBaseline());
    index = 0;
    while (index < link_count) : (index += 1) {
        const entry: *ClockEntry = &entries[sort_a[index].index];
        const stats: *DebugStatistic = &entry.stats;
        const element: *DebugElement = entry.element;

        running_sum += stats.sum;

        var buffer: [256]u8 = undefined;
        var temp: [256:0]u8 = undefined;
        _ = shared.formatString(buffer.len, &buffer, "%10ucy %05.02f%% %4d %s", .{
            @as(u32, @intFromFloat(stats.sum)),
            percent_coefficient * stats.sum,
            stats.count,
            element.getName(debug_state, temp.len, &temp),
        });
        dev_ui.textOutAt(
            ui,
            @ptrCast(&buffer),
            at,
            Color.white(),
            null,
        );

        const text_rect: Rectangle2 = dev_ui.getTextSizeAt(ui, @ptrCast(&buffer), at);
        if (mouse_position.isInRectangle(text_rect)) {
            const tooltip_buffer: TooltipBuffer = dev_ui.addLine(&ui.tooltips);
            _ = shared.formatString(
                tooltip_buffer.size,
                tooltip_buffer.data,
                "  %05.02fcy each; cumulative to this point: %05.02f%%",
                .{
                    math.safeRatio0f64(stats.sum, @as(f64, @floatFromInt(stats.count))),
                    percent_coefficient * running_sum,
                },
            );
        }

        if (at.y() < profile_rect.min.y()) {
            break;
        } else {
            _ = at.setY(at.y() - ui.getLineAdvance());
        }
    }
}

fn drawMemoryRange(
    debug_state: *DebugState,
    profile_rect: Rectangle2,
    starting_address: usize,
    one_past_last_address: usize,
    block_color: Color,
    mouse_position: Vector2,
) bool {
    var result: bool = false;

    if (starting_address != one_past_last_address) {
        const ui: *DevUI = &debug_state.dev_ui;
        const render_group: *RenderGroup = &ui.render_group;

        const bytes_per_row: usize = types.megabytes(8);
        const min_row_index: usize = starting_address / bytes_per_row;
        const max_row_index: usize = (one_past_last_address - 1) / bytes_per_row;
        const row_height: f32 = 15;

        var row_index: usize = min_row_index;
        while (row_index <= max_row_index) : (row_index += 1) {
            var rect: Rectangle2 = .{ .min = .zero(), .max = .zero() };

            const row_start_index_address: usize = row_index * bytes_per_row;

            _ = rect.max.setY(profile_rect.max.y() - @as(f32, @floatFromInt(row_index)) * row_height);
            _ = rect.min.setY(rect.max.y() - row_height);

            const t_min: f32 = if (row_index == min_row_index)
                (@as(f32, @floatFromInt(starting_address)) - @as(f32, @floatFromInt(row_start_index_address))) /
                    @as(f32, @floatFromInt(bytes_per_row))
            else
                0;
            _ = rect.min.setX(math.lerpf(profile_rect.min.x(), profile_rect.max.x(), t_min));

            const t_max: f32 = if (row_index == max_row_index)
                (@as(f32, @floatFromInt(one_past_last_address)) - @as(f32, @floatFromInt(row_start_index_address))) /
                    @as(f32, @floatFromInt(bytes_per_row))
            else
                1;
            _ = rect.max.setX(math.lerpf(profile_rect.min.x(), profile_rect.max.x(), t_max));

            render_group.pushRectangle2(rect, ui.ui_transform, block_color);
            render_group.pushRectangle2Outline(rect, ui.ui_transform, Color.black(), 2);

            if (mouse_position.isInRectangle(rect)) {
                result = true;
            }
        }
    }

    return result;
}

fn drawArenaInterval(
    debug_state: *DebugState,
    graph_id: DevId,
    profile_rect: Rectangle2,
    mouse_position: Vector2,
    graph: *DebugViewArenaGraph,
) void {
    _ = graph_id;

    const ui: *DevUI = &debug_state.dev_ui;

    var allocation_index: u32 = 0;

    var block_start_address: usize = 0;
    var opt_arena: ?*DebugArena = debug_state.first_arena;
    while (opt_arena) |arena| : (opt_arena = arena.next) {
        if (!arena.suppress or graph.show_suppressed) {
            var opt_block: ?*DebugArenaBlock = arena.first_block;
            while (opt_block) |block| : (opt_block = block.next) {
                const block_end_address: usize = block_start_address + block.size_allocated;
                const block_color: Color = if (arena.suppress) .new(0.15, 0.15, 0.15, 1) else .new(0.5, 0.5, 0.5, 1);

                _ = drawMemoryRange(
                    debug_state,
                    profile_rect,
                    block_start_address,
                    block_end_address,
                    block_color,
                    mouse_position,
                );

                if (!arena.suppress) {
                    var opt_allocation: ?*DebugArenaAllocation = block.first_allocation;
                    while (opt_allocation) |allocation| : (opt_allocation = allocation.next) {
                        // TODO: Maybe instead of coloring things differently based on allocation index, we could
                        // color them based on the line of code that caused the allocation?
                        const allocation_color = debug_color_table[allocation.call_site_index % debug_color_table.len];
                        const allocation_start_address: usize = block_start_address + allocation.offset_from_block;
                        const allocation_end_address: usize = allocation_start_address + allocation.size_allocated;

                        if (drawMemoryRange(
                            debug_state,
                            profile_rect,
                            allocation_start_address,
                            allocation_end_address,
                            allocation_color.toColor(1),
                            mouse_position,
                        )) {
                            const site: *DebugArenaCallSite = debug_state.getCallSiteFromAllocation(allocation);
                            const text_buffer: TooltipBuffer = dev_ui.addLine(&ui.tooltips);
                            _ = shared.formatString(text_buffer.size, text_buffer.data, "%s|%s: %ub", .{
                                arena.name,
                                site.guid,
                                allocation.size_allocated,
                            });
                        }

                        allocation_index += 1;
                    }
                }

                block_start_address = block_end_address;
            }
        }
    }
}

fn drawTopMemList(
    debug_state: *DebugState,
    graph_id: DevId,
    profile_rect: Rectangle2,
    mouse_position: Vector2,
    graph: *DebugViewArenaGraph,
) void {
    _ = graph_id;

    const ui: *DevUI = &debug_state.dev_ui;
    const temp_memory = debug_state.debug_arena.beginTemporaryMemory();
    defer debug_state.debug_arena.endTemporaryMemory(temp_memory);

    var arena_count: u32 = debug_state.getArenaCount();

    const call_site_stats: [*]DebugStatistic = debug_state.debug_arena.pushArray(
        debug_state.arena_call_site_count,
        DebugStatistic,
        null,
        @src(),
    );

    const entries: [*]MemoryEntry =
        debug_state.debug_arena.pushArray(arena_count, MemoryEntry, ArenaPushParams.noClear(), @src());
    const sort_a: [*]SortEntry =
        debug_state.debug_arena.pushArray(arena_count, SortEntry, ArenaPushParams.noClear(), @src());
    const sort_b: [*]SortEntry =
        debug_state.debug_arena.pushArray(arena_count, SortEntry, ArenaPushParams.noClear(), @src());

    var total_allocated: f64 = 0;
    var total_used: f64 = 0;
    var index: u32 = 0;
    var opt_arena: ?*DebugArena = debug_state.first_arena;
    while (opt_arena) |arena| : (opt_arena = arena.next) {
        if (!arena.suppress or graph.show_suppressed) {
            var entry: *MemoryEntry = &entries[index];
            var sort_entry: *SortEntry = &sort_a[index];

            entry.arena = arena;
            entry.allocated = DebugStatistic.begin();
            entry.used = DebugStatistic.begin();

            var opt_block: ?*DebugArenaBlock = arena.first_block;
            while (opt_block) |block| : (opt_block = block.next) {
                var opt_allocation: ?*DebugArenaAllocation = block.first_allocation;
                while (opt_allocation) |allocation| : (opt_allocation = allocation.next) {
                    call_site_stats[allocation.call_site_index].accumulate(@floatFromInt(allocation.size_allocated));
                    entry.used.accumulate(@floatFromInt(allocation.size_allocated));
                }
                entry.allocated.accumulate(@floatFromInt(block.size_allocated));
            }

            entry.allocated.end();
            entry.used.end();

            total_allocated += entry.allocated.sum;
            total_used += entry.used.sum;

            sort_entry.sort_key = @floatCast(-entry.allocated.sum);
            sort_entry.index = index;

            index += 1;
        }
    }
    arena_count = index;

    sort.radixSort(arena_count, sort_a, sort_b);

    var percent_coefficient: f64 = 0;
    if (total_allocated > 0) {
        percent_coefficient = 100 / total_allocated;
    }

    var running_sum: f64 = 0;

    var at: Vector2 = Vector2.new(profile_rect.min.x(), profile_rect.max.y() - ui.getBaseline());

    var buffer: [256]u8 = undefined;
    _ = shared.formatString(buffer.len, &buffer, "   cur   peak        blck     allc", .{});
    dev_ui.textOutAt(ui, @ptrCast(&buffer), at, Color.white(), null);
    _ = at.setY(at.y() - ui.getLineAdvance());

    index = 0;
    while (index < arena_count) : (index += 1) {
        const entry: *MemoryEntry = &entries[sort_a[index].index];
        const allocated: *DebugStatistic = &entry.allocated;
        const used: *DebugStatistic = &entry.used;
        const arena: *DebugArena = entry.arena;

        running_sum += allocated.sum;

        _ = shared.formatString(buffer.len, &buffer, "%6m %6m %05.02f%% %4d %8d %s", .{
            @as(usize, @intFromFloat(allocated.sum)),
            arena.peak_total_allocated,
            percent_coefficient * allocated.sum,
            allocated.count,
            used.count,
            arena.name,
        });
        dev_ui.textOutAt(ui, @ptrCast(&buffer), at, Color.white(), null);

        _ = mouse_position;
        // const text_rect: Rectangle2 = dev_ui.getTextSizeAt(ui, @ptrCast(&buffer), at);
        // if (mouse_position.isInRectangle(text_rect)) {
        //     const tooltip_buffer: TooltipBuffer = dev_ui.addLine(&ui.tooltips);
        //     _ = shared.formatString(
        //         tooltip_buffer.size,
        //         tooltip_buffer.data,
        //         "  %05.02fcy each; cumulative to this point: %05.02f%%",
        //         .{
        //             math.safeRatio0f64(stats.sum, @as(f64, @floatFromInt(stats.count))),
        //             percent_coefficient * running_sum,
        //         },
        //     );
        // }

        if (at.y() < profile_rect.min.y()) {
            break;
        } else {
            _ = at.setY(at.y() - ui.getLineAdvance());
        }

        if (graph.show_call_sites) {
            var slot_index: u32 = 0;
            while (slot_index < debug_state.arena_call_site_count) : (slot_index += 1) {
                const stats: *DebugStatistic = &call_site_stats[slot_index];
                const site: *DebugArenaCallSite = debug_state.getCallSiteFromIndex(slot_index);

                if (site.arena == arena) {
                    _ = shared.formatString(buffer.len, &buffer, "%6m %6m %05.02f%%      %8d    %s", .{
                        @as(usize, @intFromFloat(stats.sum)),
                        site.peak_total_allocated,
                        percent_coefficient * stats.sum,
                        stats.count,
                        site.guid,
                    });
                    dev_ui.textOutAt(ui, @ptrCast(&buffer), at, Color.white(), null);

                    if (at.y() < profile_rect.min.y()) {
                        break;
                    } else {
                        _ = at.setY(at.y() - ui.getLineAdvance());
                    }
                }
            }
        }
    }
}

pub fn hit(id: DevId, z_value: f32) void {
    _ = z_value;
    if (DebugState.get()) |debug_state| {
        debug_state.dev_ui.next_hot_interaction = dev_ui.Interaction.fromId(id, .Select);
    }
}

pub fn hitStub(id: DevId, z_value: f32) void {
    _ = id;
    _ = z_value;
}

pub fn highlighted(id: DevId, outline_color: *Color) bool {
    var result = false;

    if (DebugState.get()) |debug_state| {
        if (debug_state.isSelected(id)) {
            result = true;
            outline_color.* = Color.new(0, 1, 1, 1);
        }

        if (id.equals(debug_state.hot_interaction.id)) {
            result = true;
            outline_color.* = Color.new(1, 1, 0, 1);
        }
    }

    return result;
}

pub fn highlightedStub(id: DevId, outline_color: *Color) bool {
    _ = id;
    _ = outline_color;
    return false;
}

pub fn requested(id: DevId) bool {
    var result = false;

    if (DebugState.get()) |debug_state| {
        result = debug_state.isSelected(id) or id.equals(debug_state.dev_ui.hot_interaction.id);
    }

    return result;
}

pub fn requestedStub(id: DevId) bool {
    _ = id;
    return false;
}

fn drawDebugElement(
    debug_state: *DebugState,
    layout: *dev_ui.Layout,
    tree: *DebugTree,
    element: *DebugElement,
    debug_id: DevId,
    frame_ordinal: u32,
) void {
    _ = tree;

    const ui: *DevUI = &debug_state.dev_ui;
    var render_group: *RenderGroup = &ui.render_group;
    _ = frame_ordinal;
    // const opt_stored_event: ?*DebugStoredEvent = element.frames[frame_ordinal].most_recent_event;

    // const event = &stored_event.data.event;
    var item_interaction: dev_ui.Interaction =
        dev_ui.Interaction.elementInteraction(ui, debug_id, element, .AutoModifyVariable);
    const is_hot: bool = ui.interactionIsHot(&item_interaction);
    const item_color: Color = if (is_hot) Color.new(1, 1, 0, 1) else Color.white();
    const view: *DebugView = debug_state.getOrCreateDebugView(debug_id);

    var null_event: DebugEvent = .{
        .guid = element.guid,
        .event_type = element.type,
    };
    const opt_oldest_event: ?*DebugStoredEvent = element.frames[debug_state.viewing_frame_ordinal].oldest_event;

    switch (element.type) {
        .BitmapId => {
            var texture_handle: RendererTexture = .empty;
            const bitmap_scale = view.data.inline_block.dimension.y();

            const opt_event: ?*DebugEvent = if (opt_oldest_event) |oldest_event| &oldest_event.data.event else null;
            if (opt_event) |event| {
                texture_handle = render_group.assets.getBitmap(event.data.BitmapId);
                if (texture_handle.isValid()) {
                    var dim = asset_rendering.getBitmapDim(
                        texture_handle,
                        bitmap_scale,
                        Vector3.zero(),
                        .zero(),
                        null,
                        null,
                    );
                    _ = view.data.inline_block.dimension.setX(dim.size.x());
                }
            }

            var layout_element: dev_ui.LayoutElement = layout.beginElementRectangle(&view.data.inline_block.dimension);
            layout_element.makeSizable();
            layout_element.defaultInteraction(item_interaction);
            layout_element.end();

            render_group.pushRectangle2(
                layout_element.bounds,
                ui.backing_transform,
                Color.black(),
            );

            if (texture_handle.isValid()) {
                asset_rendering.pushBitmap(
                    render_group,
                    texture_handle,
                    bitmap_scale,
                    layout_element.bounds.min.toVector3(1).plus(ui.backing_transform),
                    Color.white(),
                    .zero(),
                    null,
                    null,
                );
            }
        },
        .ThreadIntervalGraph, .FrameBarGraph, .TopClocksList => {
            if (view.view_type != .ProfileGraph) {
                view.view_type = .ProfileGraph;
                const inline_block = view.data.inline_block;
                view.data = .{ .profile_graph = .{ .guid = null, .block = inline_block } };
            }

            const graph: *DebugViewProfileGraph = &view.data.profile_graph;
            if (graph.block.dimension.x() == 0 and graph.block.dimension.y() == 0) {
                graph.block.dimension = Vector2.new(1400, 280);
            }

            layout.beginRow();
            layout.actionButton(.fromSlice("Root"), dev_ui.Interaction.setPointer(debug_id, @ptrCast(&graph.guid), null));
            layout.booleanButton(
                .fromSlice("Threads"),
                element.type == .ThreadIntervalGraph,
                dev_ui.Interaction.setUInt32(debug_id, &element.type, @backingInt(DebugType.ThreadIntervalGraph)),
            );
            layout.booleanButton(
                .fromSlice("Frames"),
                element.type == .FrameBarGraph,
                dev_ui.Interaction.setUInt32(debug_id, &element.type, @backingInt(DebugType.FrameBarGraph)),
            );
            layout.booleanButton(
                .fromSlice("Clocks"),
                element.type == .TopClocksList,
                dev_ui.Interaction.setUInt32(debug_id, &element.type, @backingInt(DebugType.TopClocksList)),
            );
            layout.endRow();

            var layout_element: dev_ui.LayoutElement = layout.beginElementRectangle(&graph.block.dimension);
            layout_element.makeSizable();
            layout_element.end();

            render_group.pushRectangle2(
                layout_element.bounds,
                ui.backing_transform,
                Color.new(0, 0, 0, 0.75),
            );

            const transient_clip_rect: TransientClipRect = .initWith(
                render_group,
                render_group.getClipRectByRectangle(
                    layout_element.bounds,
                    ui.backing_transform.z(),
                ),
            );
            defer transient_clip_rect.restore();

            var opt_viewing_element: ?*DebugElement =
                debug_state.getElementFromGuid(view.data.profile_graph.guid);

            if (opt_viewing_element == null) {
                opt_viewing_element = debug_state.root_profile_element;
            }

            if (opt_viewing_element) |viewing_element| {
                switch (element.type) {
                    .ThreadIntervalGraph => {
                        drawProfileIn(
                            debug_state,
                            debug_id,
                            layout_element.bounds,
                            layout.mouse_position,
                            viewing_element,
                        );
                    },
                    .FrameBarGraph => {
                        drawFrameBars(
                            debug_state,
                            debug_id,
                            layout_element.bounds,
                            layout.mouse_position,
                            viewing_element,
                        );
                    },
                    .TopClocksList => {
                        drawTopClocksList(
                            debug_state,
                            debug_id,
                            layout_element.bounds,
                            layout.mouse_position,
                            viewing_element,
                        );
                    },
                    else => {},
                }
            }
        },
        .FrameSlider => {
            var dimension: *Vector2 = &view.data.inline_block.dimension;
            if (dimension.x() == 0 and dimension.y() == 0) {
                _ = dimension.setX(1400);
                _ = dimension.setY(32);
            }

            var layout_element: dev_ui.LayoutElement = layout.beginElementRectangle(dimension);
            layout_element.makeSizable();
            layout_element.end();

            layout.beginRow();
            layout.booleanButton(
                .fromSlice("Pause"),
                debug_state.paused,
                dev_ui.Interaction.setBool(debug_id, &debug_state.paused, !debug_state.paused),
            );
            layout.actionButton(
                .fromSlice("Oldest"),
                dev_ui.Interaction.setUInt32(
                    debug_id,
                    &debug_state.viewing_frame_ordinal,
                    debug_state.oldest_frame_ordinal,
                ),
            );
            layout.actionButton(
                .fromSlice("Most Recent"),
                dev_ui.Interaction.setUInt32(
                    debug_id,
                    &debug_state.viewing_frame_ordinal,
                    debug_state.most_recent_frame_ordinal,
                ),
            );
            layout.endRow();

            drawFrameSlider(
                debug_state,
                debug_id,
                layout_element.bounds,
                layout.mouse_position,
                element,
            );
        },
        .LastFrameInfo, .FunctionSummary => {
            var text: [256:0]u8 = undefined;
            _ = element.getName(debug_state, text.len, &text);
            _ = dev_ui.basicTextElement(.wrapZ(&text), layout, item_interaction, null, null, null, null);
        },
        .MemoryByArena, .MemoryByFrame, .MemoryBySize => {
            if (view.view_type != .ArenaGraph) {
                view.view_type = .ArenaGraph;
                const inline_block = view.data.inline_block;
                view.data = .{ .arena_graph = .{ .block = inline_block } };
            }

            const graph: *DebugViewArenaGraph = &view.data.arena_graph;
            if (graph.block.dimension.x() == 0 and graph.block.dimension.y() == 0) {
                graph.block.dimension = Vector2.new(1400, 280);
            }

            layout.beginRow();
            // layout.actionButton(.fromSlice("Root"), dev_ui.Interaction.setPointer(debug_id, @ptrCast(&graph.guid), null));
            layout.booleanButton(
                .fromSlice("Arenas"),
                element.type == .MemoryByArena,
                dev_ui.Interaction.setUInt32(debug_id, &element.type, @backingInt(DebugType.MemoryByArena)),
            );
            layout.booleanButton(
                .fromSlice("Frames"),
                element.type == .MemoryByFrame,
                dev_ui.Interaction.setUInt32(debug_id, &element.type, @backingInt(DebugType.MemoryByFrame)),
            );
            layout.booleanButton(
                .fromSlice("Sizes"),
                element.type == .MemoryBySize,
                dev_ui.Interaction.setUInt32(debug_id, &element.type, @backingInt(DebugType.MemoryBySize)),
            );
            layout.booleanButton(
                .fromSlice("Debug"),
                graph.show_suppressed,
                dev_ui.Interaction.setBool(debug_id, &graph.show_suppressed, !graph.show_suppressed),
            );
            layout.booleanButton(
                .fromSlice("Call sites"),
                graph.show_call_sites,
                dev_ui.Interaction.setBool(debug_id, &graph.show_call_sites, !graph.show_call_sites),
            );
            layout.endRow();

            var layout_element: dev_ui.LayoutElement = layout.beginElementRectangle(&graph.block.dimension);
            layout_element.makeSizable();
            layout_element.end();

            render_group.pushRectangle2(
                layout_element.bounds,
                ui.backing_transform,
                Color.new(0, 0, 0, 0.75),
            );

            const transient_clip_rect: TransientClipRect = .initWith(
                render_group,
                render_group.getClipRectByRectangle(
                    layout_element.bounds,
                    ui.backing_transform.z(),
                ),
            );
            defer transient_clip_rect.restore();

            switch (element.type) {
                .MemoryByArena => {
                    drawArenaInterval(debug_state, debug_id, layout_element.bounds, layout.mouse_position, graph);
                },
                .MemoryByFrame => {},
                .MemoryBySize => {
                    drawTopMemList(debug_state, debug_id, layout_element.bounds, layout.mouse_position, graph);
                },
                else => {},
            }
        },
        else => {
            const event: *DebugEvent = if (opt_oldest_event) |oldest_event| &oldest_event.data.event else &null_event;
            var text: [256:0]u8 = undefined;
            _ = debugEventToText(&text, @ptrFromInt(@intFromPtr(&text) + text.len), element, event, DebugVariableToTextFlag.displayFlags());
            _ = dev_ui.basicTextElement(.wrapZ(&text), layout, item_interaction, item_color, null, null, null);
        },
    }
}

fn drawTreeLink(debug_state: *DebugState, layout: *dev_ui.Layout, tree: *DebugTree, link: *DebugVariableLink) void {
    const ui: *DevUI = &debug_state.dev_ui;
    const frame_ordinal: u32 = debug_state.most_recent_frame_ordinal;

    if (link.canHaveChildren()) {
        const id: DevId = devIdFromLink(tree, link);
        const debug_id: DevId = devIdFromLink(tree, link);
        const view: *DebugView = debug_state.getOrCreateDebugView(debug_id);
        var item_interaction: dev_ui.Interaction = dev_ui.Interaction.fromId(id, .ToggleExpansion);

        if (ui.alt_ui) {
            item_interaction = dev_ui.Interaction.fromLink(link, .TearValue);
        }

        var temp_name: [256:0]u8 = undefined;
        const text: [:0]const u8 = std.mem.span(link.element.?.getName(debug_state, temp_name.len, &temp_name));
        const text_bounds = dev_ui.getTextSize(ui, text);
        var dim: Vector2 = Vector2.new(text_bounds.getDimension().x(), layout.line_advance);

        var element: dev_ui.LayoutElement = layout.beginElementRectangle(&dim);
        element.defaultInteraction(item_interaction);
        element.end();

        const is_hot: bool = ui.interactionIsHot(&item_interaction);
        const item_color: Color = if (is_hot) Color.new(1, 1, 0, 1) else Color.white();

        const text_position: Vector2 = Vector2.new(
            element.bounds.min.x(),
            element.bounds.max.y() - ui.getBaseline(),
        );
        dev_ui.textOutAt(ui, text, text_position, item_color, null);

        if (view.data == .collapsible and view.data.collapsible.expanded_always) {
            layout.depth += 1;

            var sublink: *DebugVariableLink = link.first_child;
            while (sublink != link.getSentinel()) : (sublink = sublink.next.?) {
                drawTreeLink(debug_state, layout, tree, sublink);
            }

            layout.depth -= 1;
        }
    } else {
        const debug_id = devIdFromLink(tree, link);
        drawDebugElement(debug_state, layout, tree, link.element.?, debug_id, frame_ordinal);
    }
}

fn drawTree(debug_state: *DebugState, tree: *DebugTree, position: Vector2, group: ?*DebugVariableLink) void {
    var layout: dev_ui.Layout = dev_ui.Layout.begin(&debug_state.dev_ui, position);

    if (group) |tree_group| {
        drawTreeLink(debug_state, &layout, tree, tree_group);
    }

    layout.end();
}

fn drawTrees(debug_state: *DebugState, mouse_position: Vector2) void {
    const ui: *DevUI = &debug_state.dev_ui;
    const render_group: *RenderGroup = &ui.render_group;
    var opt_tree: ?*DebugTree = debug_state.tree_sentinel.next;

    while (opt_tree) |tree| : (opt_tree = tree.next) {
        if (tree == &debug_state.tree_sentinel) {
            break;
        }

        const move_interaction: dev_ui.Interaction = dev_ui.Interaction{
            .interaction_type = .Move,
            .data = .{ .position = &tree.ui_position },
        };
        const move_box_color: Color =
            if (ui.interactionIsHot(&move_interaction)) Color.new(1, 1, 0, 1) else Color.white();
        const move_box: Rectangle2 = Rectangle2.fromCenterHalfDimension(
            tree.ui_position.minus(Vector2.new(4, 4)),
            Vector2.new(4, 4),
        );
        render_group.pushRectangle2(move_box, .zero(), move_box_color);

        if (mouse_position.isInRectangle(move_box)) {
            ui.next_hot_interaction = move_interaction;
        }

        drawTree(debug_state, tree, tree.ui_position, tree.group);
    }

    // var new_hot_menu_index: u32 = debug_variable_list.len;
    // var best_distance_sq: f32 = std.math.floatMax(f32);
    //
    // const menu_radius: f32 = 400;
    // const angle_step: f32 = math.TAU32 / @as(f32, @floatFromInt(debug_variable_list.len));
    // for (debug_variable_list, 0..) |variable, index| {
    //     const text = variable.name;
    //
    //     var item_color = if (variable.value) Color.white() else Color.new(0.5, 0.5, 0.5, 1);
    //     if (index == debug_state.hot_menu_index) {
    //         item_color = Color.new(1, 1, 0, 1);
    //     }
    //
    //     const angle: f32 = @as(f32, @floatFromInt(index)) * angle_step;
    //     const text_position: Vector2 = debug_state.menu_position.plus(Vector2.arm2(angle).scaledTo(menu_radius));
    //
    //     const this_distance_sq: f32 = text_position.minus(mouse_position).lengthSquared();
    //     if (best_distance_sq > this_distance_sq) {
    //         new_hot_menu_index = @intCast(index);
    //         best_distance_sq = this_distance_sq;
    //     }
    //
    //     const text_bounds: Rectangle2 = dev_ui.getTextSize(debug_state, text);
    //     dev_ui.textOutAt(text, text_position.minus(text_bounds.getDimension().scaledTo(0.5)), item_color);
    // }
    //
    // if (mouse_position.minus(debug_state.menu_position).lengthSquared() > math.square(menu_radius)) {
    //     debug_state.hot_menu_index = new_hot_menu_index;
    // } else {
    //     debug_state.hot_menu_index = debug_variable_list.len;
    // }
}

fn beginInteract(debug_state: *DebugState, input: *const shared.GameInput, mouse_position: Vector2) void {
    const ui: *DevUI = &debug_state.dev_ui;
    const frame_ordinal: u32 = debug_state.most_recent_frame_ordinal;
    if (ui.hot_interaction.interaction_type != .None) {
        if (ui.hot_interaction.interaction_type == .AutoModifyVariable) {
            switch (ui.hot_interaction.data.element.?.frames[frame_ordinal]
                .most_recent_event.?.data.event.event_type) {
                .bool, .Enum => {
                    ui.hot_interaction.interaction_type = .ToggleValue;
                },
                .f32 => {
                    ui.hot_interaction.interaction_type = .DragValue;
                },
                .OpenDataBlock => {
                    ui.hot_interaction.interaction_type = .ToggleValue;
                },
                else => {},
            }
        }

        switch (ui.hot_interaction.interaction_type) {
            .TearValue => {
                const root_group: *DebugVariableLink =
                    debug_state.cloneVariableLink(ui.hot_interaction.data.link.?);
                const tree: *DebugTree = debug_state.addTree(root_group, mouse_position);
                ui.hot_interaction.interaction_type = .Move;
                ui.hot_interaction.data = .{ .position = &tree.ui_position };
            },
            .Select => {
                if (!input.shift_down) {
                    debug_state.clearSelection();
                }

                debug_state.addToSelection(ui.hot_interaction.id);
            },
            else => {},
        }

        ui.interaction = ui.hot_interaction;
    } else {
        ui.interaction.interaction_type = .NoOp;
    }
}

fn interact(
    debug_state: *DebugState,
    input: *const shared.GameInput,
    mouse_position: Vector2,
    delta_mouse_position: Vector2,
) void {
    const ui: *DevUI = &debug_state.dev_ui;

    if (ui.interaction.interaction_type != .None) {
        // Mouse move interaction.
        const frame_ordinal: u32 = debug_state.most_recent_frame_ordinal;
        switch (ui.interaction.interaction_type) {
            .DragValue => {
                if (ui.interaction.data.element) |element| {
                    if (element.frames[frame_ordinal].most_recent_event) |stored_event| {
                        const event = &stored_event.data.event;
                        switch (event.event_type) {
                            .f32 => {
                                event.data.f32 += 0.1 * delta_mouse_position.y();
                            },
                            else => {},
                        }
                        markEditedEvent(debug_state, event);
                    }
                }
            },
            .Resize => {
                var position = ui.interaction.data.position;
                const flipped_delta: Vector2 = Vector2.new(delta_mouse_position.x(), -delta_mouse_position.y());
                position.* = position.plus(flipped_delta);
                _ = position.setX(@max(position.x(), 10));
                _ = position.setY(@max(position.y(), 10));
            },
            .Move => {
                var position = ui.interaction.data.position;
                position.* = position.plus(delta_mouse_position);
            },
            else => {},
        }

        // Click interaction.
        var transition_index: u32 = input.mouse_buttons[shared.GameInputMouseButton.Left.toInt()].half_transitions;
        while (transition_index > 1) : (transition_index -= 1) {
            endInteract(debug_state, input, mouse_position);
            beginInteract(debug_state, input, mouse_position);
        }

        if (!input.mouse_buttons[shared.GameInputMouseButton.Left.toInt()].ended_down) {
            endInteract(debug_state, input, mouse_position);
        }
    } else {
        ui.hot_interaction = ui.next_hot_interaction;

        var transition_index: u32 = input.mouse_buttons[shared.GameInputMouseButton.Left.toInt()].half_transitions;
        while (transition_index > 1) : (transition_index -= 1) {
            beginInteract(debug_state, input, mouse_position);
            endInteract(debug_state, input, mouse_position);
        }

        if (input.mouse_buttons[shared.GameInputMouseButton.Left.toInt()].ended_down) {
            beginInteract(debug_state, input, mouse_position);
        }
    }
}

fn markEditedEvent(debug_state: *DebugState, opt_event: ?*DebugEvent) void {
    if (opt_event) |event| {
        shared.global_debug_table.edit_event = event.*;
        if (debug_state.getElementFromEvent(
            event,
            null,
            @backingInt(ElementAddOp.AddToGroup) | @backingInt(ElementAddOp.CreateHierarchy),
        )) |element| {
            shared.global_debug_table.edit_event.guid = element.original_guid;
        }
    }
}

fn endInteract(debug_state: *DebugState, input: *const shared.GameInput, mouse_position: Vector2) void {
    _ = input;
    _ = mouse_position;

    const ui: *DevUI = &debug_state.dev_ui;
    const frame_ordinal: u32 = debug_state.most_recent_frame_ordinal;
    switch (ui.interaction.interaction_type) {
        .ToggleExpansion => {
            const view: *DebugView = debug_state.getOrCreateDebugView(ui.interaction.id);

            view.view_type = .Collapsible;
            if (view.data != .collapsible) {
                view.data = .{
                    .collapsible = .{ .expanded_always = false, .expanded_alt_view = false },
                };
            }

            view.data.collapsible.expanded_always = !view.data.collapsible.expanded_always;
        },
        .SetUInt32 => {
            if (ui.interaction.target) |target| {
                const u32_target = @as(*u32, @ptrCast(@alignCast(target)));
                u32_target.* = ui.interaction.data.uint32;
            }
        },
        .SetBool => {
            if (ui.interaction.target) |target| {
                const bool_target = @as(*bool, @ptrCast(@alignCast(target)));
                bool_target.* = ui.interaction.data.bool;
            }
        },
        .SetPointer => {
            if (ui.interaction.pointer_target) |target| {
                target.* = ui.interaction.data.pointer;
            }
        },
        .ToggleValue => {
            if (ui.interaction.data.element) |interaction_element| {
                if (interaction_element.frames[frame_ordinal].most_recent_event) |stored_event| {
                    const event = &stored_event.data.event;
                    switch (event.event_type) {
                        .bool => {
                            event.data.bool = !event.data.bool;
                        },
                        .Enum => {
                            event.data.Enum = event.data.Enum + 1;
                        },
                        else => {},
                    }
                    markEditedEvent(debug_state, event);
                }
            }
        },
        else => {},
    }

    ui.interaction.clear();
}

fn debugInit(assets: *Assets) *DebugState {
    var debug_state: *DebugState = memory.bootstrapPushStruct(
        DebugState,
        "debug_arena",
        null,
        ArenaPushParams.aligned(@alignOf(DebugState), true),
        @src(),
    );
    DebugInterface.arenaSuppress(@src(), &debug_state.debug_arena, "DEBUG");

    debug_state.collation_frame_ordinal = 1;

    debug_state.tree_sentinel.next = &debug_state.tree_sentinel;
    debug_state.tree_sentinel.prev = &debug_state.tree_sentinel;

    debug_state.root_group = debug_state.createVariableLink(debug_state.createNameElement(4, "Root", null));
    debug_state.function_group = debug_state.createVariableLink(debug_state.createNameElement(9, "Functions", null));

    debug_state.profile_group = debug_state.createVariableLink(debug_state.createNameElement(7, "Profile", null));
    debug_state.memory_group = debug_state.createVariableLink(debug_state.createNameElement(6, "Memory", null));

    var root_profile_event: DebugEvent = .{
        .guid = DebugEvent.debugName(@src(), .RootProfile, "RootProfile"),
        .name = "RootProfile",
    };
    debug_state.root_profile_element = debug_state.getElementFromEvent(&root_profile_event, null, 0);

    // TODO: Stop doing any of the placement here! It should be all done at draw time.
    const render_dim: Vector2u = .new(1920, 1080);
    _ = debug_state.addTree(
        debug_state.root_group,
        Vector2.new(
            -0.5 * @as(f32, @floatFromInt(render_dim.width())),
            0.5 * @as(f32, @floatFromInt(render_dim.height())),
        ),
    );
    _ = debug_state.addTree(
        debug_state.function_group,
        Vector2.new(
            0.0 * @as(f32, @floatFromInt(render_dim.width())),
            0.5 * @as(f32, @floatFromInt(render_dim.height())),
        ),
    );

    debug_state.dev_ui.init(assets);

    debug_state.dev_mode_links[@backingInt(DevMode.Profiling)] = debug_state.profile_group;
    debug_state.dev_mode_links[@backingInt(DevMode.Rendering)] = null;
    debug_state.dev_mode_links[@backingInt(DevMode.Lighting)] = null;
    debug_state.dev_mode_links[@backingInt(DevMode.Memory)] = debug_state.memory_group;
    debug_state.dev_mode_links[@backingInt(DevMode.Dump)] = debug_state.root_group;

    return debug_state;
}

fn debugStart(
    debug_state: *DebugState,
    commands: *renderer.RenderCommands,
    assets: *asset.Assets,
    input: *const shared.GameInput,
) void {
    TimedBlock.beginFunction(@src(), .DebugStart);
    defer TimedBlock.endFunction(@src(), .DebugStart);

    if (!debug_state.paused) {
        debug_state.viewing_frame_ordinal = debug_state.most_recent_frame_ordinal;
    }

    debug_state.dev_ui.beginFrame(assets, commands, input);
}

fn debugEnd(
    debug_state: *DebugState,
    input: *const shared.GameInput,
    game_memory: *shared.Memory,
) void {
    TimedBlock.beginFunction(@src(), .DebugEnd);
    defer TimedBlock.endFunction(@src(), .DebugEnd);

    const ui: *DevUI = &debug_state.dev_ui;

    // drawTrees(debug_state, ui.mouse_position);

    if (game_memory.game_state) |state| {
        const dev_mode_index: u32 = @backingInt(state.dev_mode);
        if (dev_mode_index < debug_state.dev_mode_links.len) {
            drawTree(
                debug_state,
                &debug_state.hud_tree,
                .new(ui.ui_space.min.x(), ui.ui_space.max.y()),
                debug_state.dev_mode_links[dev_mode_index],
            );
        }
    }

    interact(debug_state, input, ui.mouse_position, ui.delta_mouse_position);
    debug_state.dev_ui.endFrame();
}

fn getGameAssets(game_memory: *shared.Memory) ?*asset.Assets {
    var assets: ?*asset.Assets = null;

    if (game_memory.game_state) |state| {
        assets = state.assets;
    }

    return assets;
}

pub fn frameEnd(
    game_memory: *shared.Memory,
    input: *shared.GameInput,
    opt_render_commands: ?*renderer.RenderCommands,
) callconv(.c) void {
    memory.zeroStruct(DebugEvent, &shared.global_debug_table.edit_event);

    shared.global_debug_table.current_event_array_index = if (shared.global_debug_table.current_event_array_index == 0) 1 else 0;

    const next_event_array_index: u64 = @as(u64, @intCast(shared.global_debug_table.current_event_array_index)) << 32;
    const event_array_index_event_index: u64 =
        @atomicRmw(u64, &shared.global_debug_table.event_array_index_event_index, .Xchg, next_event_array_index, .seq_cst);
    const event_array_index: u32 = @intCast(event_array_index_event_index >> 32);

    std.debug.assert(event_array_index <= 1);

    const event_count: u32 = @intCast(event_array_index_event_index & 0xffffffff);

    if (game_memory.debug_state == null) {
        if (getGameAssets(game_memory)) |assets| {
            game_memory.debug_state = debugInit(assets);
        }
    }

    if (game_memory.debug_state) |debug_state| {
        if (getGameAssets(game_memory)) |assets| {
            if (opt_render_commands) |render_commands| {
                debugStart(
                    debug_state,
                    render_commands,
                    assets,
                    input,
                );
            }

            debug_state.collateDebugRecords(event_count, &shared.global_debug_table.events[event_array_index]);

            if (opt_render_commands != null) {
                debugEnd(debug_state, input, game_memory);
            }
        }
    }
}

pub fn dumpData(file_name: [*:0]const u8, dump_size: usize, dump_data: *anyopaque) void {
    var file_group = shared.platform.getAllFilesOfTypeBegin(.Dump);
    defer shared.platform.getAllFilesOfTypeEnd(&file_group);

    const dump_file: ?*shared.PlatformFileInfo = shared.platform.getFileByPath(
        &file_group,
        file_name,
        @backingInt(shared.OpenFileModeFlags.Write),
    );
    if (dump_file) |file_info| {
        var file_handle: shared.PlatformFileHandle = shared.platform.openFile(
            &file_group,
            file_info,
            @backingInt(shared.OpenFileModeFlags.Write),
        );
        shared.platform.writeDataToFile(&file_handle, 0, dump_size, dump_data);
        shared.platform.closeFile(&file_handle);
    }
}
