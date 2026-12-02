const math = @import("math.zig");

// Types.
const Vector2 = math.Vector2;
const Vector2u = math.Vector2u;
const Vector3 = math.Vector3;
const Vector3u = math.Vector3u;

const LIGHT_ATLAS_IN_FLOAT = true;

pub const LightAtlas = extern struct {
    voxel_dimension: Vector3u,
    tile_dimension: Vector2u,
    texels: [*]u8,

    oct_dimension_coefficient: Vector2,
    oxy_coefficient: Vector2,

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
        };

        result.oxy_coefficient = result.oct_dimension_coefficient.divideFByMe(1);

        return result;
    }

    pub fn isFloat(self: *LightAtlas) bool {
        _ = self;
        return LIGHT_ATLAS_IN_FLOAT;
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
            (z * self.voxel_dimension.x() * self.voxel_dimension.y() * self.tile_dimension.x() * self.tile_dimension.y()) +
            (y * self.voxel_dimension.x() * self.tile_dimension.x()) +
            (ty * self.voxel_dimension.x() * self.voxel_dimension.y() * self.tile_dimension.x()) +
            (x * self.tile_dimension.x()) + tx;
        return result;
    }
};
