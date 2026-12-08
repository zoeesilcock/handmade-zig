const math = @import("math.zig");
const std = @import("std");

// Types.
const Vector2 = math.Vector2;
const Vector2u = math.Vector2u;
const Vector3 = math.Vector3;
const Vector3u = math.Vector3u;
const Vector3i = math.Vector3i;
const Color3 = math.Color3;

const LIGHT_ATLAS_IN_FLOAT = true;

// const LIGHT_ATLAS_ASSERT = std.debug.assert;
fn noAssert(ok: bool) void {
    _ = ok;
}
const LIGHT_ATLAS_ASSERT = noAssert;

pub const LightAtlas = extern struct {
    voxel_dimension: Vector3u,
    tile_dimension: Vector2u,
    texels: [*]u8,

    oct_dimension_coefficient: Vector2,
    oxy_coefficient: Vector2,

    tile_row_stride: u32,

    pub fn new(
        voxel_dimension: Vector3u,
        tile_dimension: Vector2u,
    ) LightAtlas {
        var result: LightAtlas = .{
            .voxel_dimension = voxel_dimension,
            .tile_dimension = tile_dimension,
            .texels = undefined,
            .oct_dimension_coefficient = .new(
                @as(f32, @floatFromInt((tile_dimension.x() - 3))),
                @as(f32, @floatFromInt((tile_dimension.y() - 3))),
            ),
            .oxy_coefficient = undefined,
            .tile_row_stride = undefined,
        };

        result.oxy_coefficient = result.oct_dimension_coefficient.divideFByMe(1);
        result.tile_row_stride = result.voxel_dimension.x() * result.voxel_dimension.y() * result.tile_dimension.x();

        return result;
    }

    pub fn isFloat(self: *LightAtlas) bool {
        _ = self;
        return LIGHT_ATLAS_IN_FLOAT;
    }

    fn pointerIsInBounds(self: *LightAtlas, texel: LightAtlasTexel) bool {
        const check: usize = @intFromPtr(texel.value);
        const end: usize = @intFromPtr(self.texels) + self.getAtlasSize();
        return check >= @intFromPtr(self.texels) and check <= end;
    }

    pub fn getTexelSize(self: *LightAtlas) usize {
        var result: usize = 3;
        if (self.isFloat()) {
            result *= @sizeOf(f32);
        } else {
            result *= @sizeOf(u8);
        }

        return result;
    }

    pub fn getAtlasWidth(self: *LightAtlas) i32 {
        return @as(i32, @intCast(self.voxel_dimension.x())) *
            @as(i32, @intCast(self.voxel_dimension.y())) *
            @as(i32, @intCast(self.tile_dimension.x()));
    }

    pub fn getAtlasHeight(self: *LightAtlas) i32 {
        return @as(i32, @intCast(self.voxel_dimension.z())) * @as(i32, @intCast(self.tile_dimension.y()));
    }

    pub fn getTexelCount(self: *LightAtlas) usize {
        return @as(usize, @intCast(self.getAtlasWidth())) * @as(usize, @intCast(self.getAtlasHeight()));
    }

    pub fn getAtlasSize(self: *LightAtlas) usize {
        return self.getTexelCount() * self.getTexelSize();
    }

    pub fn setTexels(self: *LightAtlas, memory: *anyopaque) void {
        self.texels = @ptrCast(@alignCast(memory));
    }

    pub fn getTexels(self: *LightAtlas) *anyopaque {
        return self.texels;
    }

    pub fn getOffset(self: *LightAtlas, x: u32, y: u32, z: u32, tx: u32, ty: u32) u32 {
        const result =
            (z * self.tile_row_stride * self.tile_dimension.y()) +
            (y * self.voxel_dimension.x() * self.tile_dimension.x()) +
            (ty * self.tile_row_stride) +
            (x * self.tile_dimension.x()) + tx;
        return result;
    }

    pub fn getOffsetFromTexel(self: *LightAtlas, base: LightAtlasTexel, offset_x: u32, offset_y: u32) LightAtlasTexel {
        var result: LightAtlasTexel = base;
        result.value += self.tile_row_stride * offset_y + offset_x;

        LIGHT_ATLAS_ASSERT(self.pointerIsInBounds(result));

        return result;
    }

    pub fn getOffsetFromTexelV2(self: *LightAtlas, base: LightAtlasTexel, offset: Vector2u) LightAtlasTexel {
        return self.getOffsetFromTexel(base, offset.x(), offset.y());
    }

    // Only the voxel is clamped, not the tile.
    pub fn getTileUnclamped(
        self: *LightAtlas,
        x: i32,
        y: i32,
        z: i32,
        tx: u32,
        ty: u32,
    ) LightAtlasTexel {
        LIGHT_ATLAS_ASSERT(x >= 0);
        LIGHT_ATLAS_ASSERT(x < self.voxel_dimension.x());
        LIGHT_ATLAS_ASSERT(y >= 0);
        LIGHT_ATLAS_ASSERT(y < self.voxel_dimension.y());
        LIGHT_ATLAS_ASSERT(z >= 0);
        LIGHT_ATLAS_ASSERT(z < self.voxel_dimension.z());

        LIGHT_ATLAS_ASSERT(tx < self.voxel_dimension.x());
        LIGHT_ATLAS_ASSERT(ty < self.voxel_dimension.y());

        const texels: [*]align(1) Color3 = @ptrCast(self.getTexels());
        const result: LightAtlasTexel = .{
            .value = texels + self.getOffset(@intCast(x), @intCast(y), @intCast(z), @intCast(tx), @intCast(ty)),
        };

        LIGHT_ATLAS_ASSERT(self.pointerIsInBounds(result));

        return result;
    }

    pub fn getTileClamped(
        self: *LightAtlas,
        x_in: i32,
        y_in: i32,
        z_in: i32,
        tx: u32,
        ty: u32,
    ) LightAtlasTexel {
        const x: i32 = math.clampi32(0, x_in, @as(i32, @intCast(self.voxel_dimension.x())) - 1);
        const y: i32 = math.clampi32(0, y_in, @as(i32, @intCast(self.voxel_dimension.y())) - 1);
        const z: i32 = math.clampi32(0, z_in, @as(i32, @intCast(self.voxel_dimension.z())) - 1);

        const result: LightAtlasTexel = self.getTileUnclamped(x, y, z, tx, ty);
        return result;
    }

    pub fn advanceRow(self: *LightAtlas, texel: *LightAtlasTexel) void {
        texel.value += self.tile_row_stride;
    }

    pub fn copyTile(
        self: *LightAtlas,
        source_x: i32,
        source_y: i32,
        source_z: i32,
        dest_x: i32,
        dest_y: i32,
        dest_z: i32,
    ) void {
        var source_tile: LightAtlasTexel = self.getTileUnclamped(source_x, source_y, source_z, 0, 0);
        var dest_tile: LightAtlasTexel = self.getTileUnclamped(dest_x, dest_y, dest_z, 0, 0);

        LIGHT_ATLAS_ASSERT(self.pointerIsInBounds(source_tile));
        LIGHT_ATLAS_ASSERT(self.pointerIsInBounds(dest_tile));

        var ty: u32 = 0;
        while (ty < self.tile_dimension.y()) : (ty += 1) {
            var tx: u32 = 0;
            while (tx < self.tile_dimension.x()) : (tx += 1) {
                dest_tile.value[tx] = source_tile.value[tx];
            }

            self.advanceRow(&source_tile);
            self.advanceRow(&dest_tile);
        }
    }

    pub fn zeroTile(
        self: *LightAtlas,
        dest_x: i32,
        dest_y: i32,
        dest_z: i32,
    ) void {
        var dest_tile: LightAtlasTexel = self.getTileUnclamped(dest_x, dest_y, dest_z, 0, 0);

        LIGHT_ATLAS_ASSERT(self.pointerIsInBounds(dest_tile));

        var ty: u32 = 0;
        while (ty < self.tile_dimension.y()) : (ty += 1) {
            var tx: u32 = 0;
            while (tx < self.tile_dimension.x()) : (tx += 1) {
                dest_tile.value[tx] = .zero();
            }

            self.advanceRow(&dest_tile);
        }
    }

    /// Rewrites the attlas contents so that each cell |x, y, z} grabs its contents from
    /// |x + fetch_offset.x|y + fetch_offset.y|z + fetch_offset.z|.
    pub fn blockCopy(self: *LightAtlas, fetch_offset: Vector3i) void {
        const delta_voxel: Vector3i = fetch_offset;

        // TODO: If we wanted to speed this up, there are probably ways of doing this copy that work on entire
        // rows or columns at a time.

        var dy: i32 = 0;
        var stop_y: i32 = 0;
        var initial_y: i32 = 0;
        var final_y: i32 = 0;
        if (delta_voxel.y() < 0) {
            dy = -1;
            initial_y = @intCast(self.voxel_dimension.y() - 1);
            stop_y = @min(initial_y, -delta_voxel.y() + dy);
            final_y = 0 + dy;
        } else {
            dy = 1;
            initial_y = 0;
            stop_y = @max(initial_y, @as(i32, @intCast(self.voxel_dimension.y() - 1)) - delta_voxel.y());
            final_y = @intCast(self.voxel_dimension.y());
        }

        var dx: i32 = 0;
        var stop_x: i32 = 0;
        var initial_x: i32 = 0;
        var final_x: i32 = 0;
        if (delta_voxel.x() < 0) {
            dx = -1;
            initial_x = @intCast(self.voxel_dimension.x() - 1);
            stop_x = @min(initial_x, -delta_voxel.x() + dx);
            final_x = 0 + dx;
        } else {
            dx = 1;
            initial_x = 0;
            stop_x = @max(initial_x, @as(i32, @intCast(self.voxel_dimension.x() - 1)) - delta_voxel.x());
            final_x = @intCast(self.voxel_dimension.x());
        }

        var dz: i32 = 0;
        var stop_z: i32 = 0;
        var initial_z: i32 = 0;
        var final_z: i32 = 0;
        if (delta_voxel.z() < 0) {
            dz = -1;
            initial_z = @intCast(self.voxel_dimension.z() - 1);
            stop_z = @min(initial_z, -delta_voxel.z() + dz);
            final_z = 0 + dz;
        } else {
            dz = 1;
            initial_z = 0;
            stop_z = @max(initial_z, @as(i32, @intCast(self.voxel_dimension.z() - 1)) - delta_voxel.z());
            final_z = @intCast(self.voxel_dimension.z());
        }

        var z: i32 = initial_z;
        while (z != stop_z) : (z += dz) {
            var y: i32 = initial_y;
            while (y != stop_y) : (y += dy) {
                var x: i32 = initial_x;
                while (x != stop_x) : (x += dx) {
                    self.copyTile(
                        x + delta_voxel.x(),
                        y + delta_voxel.y(),
                        z + delta_voxel.z(),
                        x,
                        y,
                        z,
                    );
                }

                while (x != final_x) : (x += dx) {
                    self.zeroTile(x, y, z);
                }
            }

            while (y != final_y) : (y += dy) {
                var x: i32 = 0;
                while (x < self.voxel_dimension.x()) : (x += 1) {
                    self.zeroTile(x, y, z);
                }
            }
        }

        while (z != final_z) : (z += dz) {
            var y: i32 = 0;
            while (y < self.voxel_dimension.y()) : (y += 1) {
                var x: i32 = 0;
                while (x < self.voxel_dimension.x()) : (x += 1) {
                    self.zeroTile(x, y, z);
                }
            }
        }
    }
};

pub const LightAtlasTexel = extern struct {
    value: [*]align(1) Color3,
};
