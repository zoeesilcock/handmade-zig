const shared = @import("shared.zig");
const types = @import("types.zig");
const world = @import("world.zig");
const world_mode = @import("world_mode.zig");
const brains = @import("brains.zig");
const asset = @import("asset.zig");
const asset_rendering = @import("asset_rendering.zig");
const renderer_geometry = @import("renderer_geometry.zig");
const sim = @import("sim.zig");
const math = @import("math.zig");
const particles = @import("particles.zig");
const renderer = @import("renderer.zig");
const lighting = @import("lighting.zig");
const file_formats = shared.file_formats;
const handmade = @import("handmade.zig");
const random = @import("random.zig");
const debug_interface = @import("debug_interface.zig");
const in_game_editor = @import("in_game_editor.zig");
const std = @import("std");

// Types.
const Color = math.Color;
const Color3 = math.Color3;
const Vector2 = math.Vector2;
const Vector3 = math.Vector3;
const Rectangle2 = math.Rectangle2;
const Rectangle3 = math.Rectangle3;
const BrainId = brains.BrainId;
const BrainType = brains.BrainType;
const BrainSlot = brains.BrainSlot;
const Assets = asset.Assets;
const SpriteValues = renderer_geometry.SpriteValues;
const SimRegion = sim.SimRegion;
const WorldPosition = world.WorldPosition;
const EntityIterator = sim.EntityIterator;
const RendererTexture = renderer.RendererTexture;
const ManualSortKey = renderer.ManualSortKey;
const ParticleCache = particles.ParticleCache;
const RenderGroup = renderer.RenderGroup;
const TransientClipRect = renderer.TransientClipRect;
const RenderTransform = renderer.RenderTransform;
const IndexedVertexOutput = renderer.IndexedVertexOutput;
const AssetTagId = file_formats.AssetTagId;
const AssetBasicCategory = file_formats.AssetBasicCategory;
const BitmapId = file_formats.BitmapId;
const HHABitmap = file_formats.HHABitmap;
const HHAAlignPoint = file_formats.HHAAlignPoint;
const HHAAlignPointType = file_formats.HHAAlignPointType;
const DebugInterface = debug_interface.DebugInterface;
const TimedBlock = debug_interface.TimedBlock;
const LightingPoint = lighting.LightingPoint;
const EditableHitTest = in_game_editor.EditableHitTest;

const DEFAULT_CAMERA_UP = world_mode.DEFAULT_CAMERA_UP;
const LIGHT_POINTS_PER_CHUNK = renderer.LIGHT_POINTS_PER_CHUNK;
const ENTITY_MAX_PIECE_COUNT = 4;
const ENTITY_MAX_GROUND_COVER = 128;
const MAX_CONTROLLER_COUNT = shared.MAX_CONTROLLER_COUNT;
pub const INTERNAL = @import("build_options").internal;
var global_config = &@import("config.zig").global_config;

pub const EntityId = extern struct {
    value: u32 = 0,

    pub fn equals(self: EntityId, other: EntityId) bool {
        return self.value == other.value;
    }

    pub fn clear(self: *EntityId) void {
        self.value = 0;
    }
};

pub const EntityFlags = enum(u32) {
    Collides = (1 << 0),
    Deleted = (1 << 1),
    Active = (1 << 2),

    pub fn toInt(self: EntityFlags) u32 {
        return @backingInt(self);
    }
};

pub const EntityMovementMode = enum(u32) {
    Planted,
    Hopping,
    Floating,
    AngleOffset,
    AngleAttackSwipe,
};

pub const BitmapPiece = extern struct {
    // Parents must ALWAYS come before children.
    parent_piece: u8,
    parent_align_type: u8, // file_formats.HHAAlignPointType,
    child_align_type: u8, // file_formats.HHAAlignPointType,
    reserved: u8,
};

pub const EntityVisiblePieceFlag = enum(u32) {
    AxesDeform = 0x1,
    BobOffset = 0x2,
    Cube = 0x4,
    Light = 0x8,
};

pub const EntityVisiblePiece = extern struct {
    color: Color,
    offset: Vector3,
    dimension: Vector3,

    flags: u32,
    category: AssetBasicCategory,

    extra: extern union {
        bitmap: BitmapPiece,
        cube_uv_layout: renderer.CubeUVLayout,
    },

    pub fn isBitmap(self: *EntityVisiblePiece) bool {
        return (self.flags &
            (@backingInt(EntityVisiblePieceFlag.Cube) | @backingInt(EntityVisiblePieceFlag.Light))) == 0;
    }
};

pub const CameraBehavior = enum(u32) {
    Inspect = 0x1,
    Offset = 0x2,
    ViewPlayerX = 0x4,
    ViewPlayerY = 0x8,
    GeneralVelocityConstraint = 0x10,
    DirectionalVelocityConstraint = 0x20,
};

const GroundCover = extern struct {
    bitmap: BitmapId,

    color: u32,
    normal: Vector3,
    uv: Vector2,
    position: [4]Vector3,

    // position: Vector3,
    // color: Color3,
    // scale: f32,
};

const GroundCoverSpec = extern struct {
    cover_type: GroundCoverType = .None,
    density: u8 = 0,
    reserved_a: u8 = 0,
    reserved_b: u8 = 0,
};

const GroundCoverType = enum(u8) {
    None,
    Rocks,
    Flowers,
    ThickGrass,
    GrassSplotch,
};

pub const Entity = extern struct {
    id: EntityId = .{},

    brain_slot: BrainSlot = .{},
    brain_id: BrainId = .{},

    camera_behavior: u32,
    camera_min_velocity: f32,
    camera_max_velocity: f32,
    camera_min_time: f32,
    camera_offset: Vector3,
    camera_velocity_direction: Vector3,

    //
    // Everything below here is not worked out yet.
    //
    tag_count: u32 = 0,
    tags: [8]AssetTagId = @splat(.None),
    tag_values: [8]f32 = @splat(0),
    flags: u32 = 0,

    position: Vector3 = Vector3.zero(),
    velocity: Vector3 = Vector3.zero(),

    distance_limit: f32 = 0,

    collision_volume: Rectangle3,

    facing_direction: f32 = 0,
    bob_time: f32 = 0,
    bob_delta_time: f32 = 0,

    abs_tile_z_delta: i32 = 0,

    hit_point_max: u32,
    hit_points: [16]HitPoint,

    walkable_dimension: Vector2,
    walkable_height: f32 = 0,

    movement_mode: EntityMovementMode,
    movement_time: f32,
    occupying: TraversableReference,
    came_from: TraversableReference,

    angle_base: Vector3,
    angle_current: f32,
    angle_start: f32,
    angle_target: f32,
    angle_current_distance: f32,
    angle_base_distance: f32,
    angle_swipe_distance: f32,

    x_axis: Vector2,
    y_axis: Vector2,

    floor_displace: Vector2,

    traversable_count: u32,
    traversables: [16]EntityTraversablePoint,

    piece_count: u32,
    pieces: [ENTITY_MAX_PIECE_COUNT]EntityVisiblePiece,

    auto_boost_to: TraversableReference,

    ground_cover_specs: [4]GroundCoverSpec,

    //
    // Everything below this line isn't actually stored in long-term storage.
    //
    discard_everything_after: u64,

    bob_acceleration: f32 = 0,
    acceleration: Vector3 = Vector3.zero(),
    ground_position: Vector3 = Vector3.zero(),

    ground_cover_count: u32,
    ground_cover: [ENTITY_MAX_GROUND_COVER]GroundCover,

    light_probe_clear: bool,
    light_probe_index: u32,

    pub fn isDeleted(self: *const Entity) bool {
        return self.hasFlag(EntityFlags.Deleted.toInt());
    }

    pub fn hasFlag(self: *const Entity, flag: u32) bool {
        return (self.flags & flag) != 0;
    }

    pub fn addFlags(self: *Entity, flags: u32) void {
        self.flags = self.flags | flags;
    }

    pub fn clearFlags(self: *Entity, flags: u32) void {
        self.flags = self.flags & ~flags;
    }

    pub fn getStairGround(self: *const Entity, at_ground_point: Vector3) f32 {
        const region_rectangle = Rectangle2.fromCenterDimension(self.position.xy(), self.walkable_dimension);
        const barycentric = region_rectangle.getBarycentricPosition(at_ground_point.xy()).clamp01();
        return self.position.z() + barycentric.y() * self.walkable_height;
    }

    pub fn getTraversable(opt_self: ?*const Entity, index: u32) ?*EntityTraversablePoint {
        var result: ?*EntityTraversablePoint = null;
        if (opt_self) |self| {
            std.debug.assert(index < self.traversable_count);
            result = @ptrFromInt(@intFromPtr(&self.traversables) + index);
        }
        return result;
    }

    pub fn getSimSpaceTraversable(self: *const Entity, index: u32) EntityTraversablePoint {
        var result: EntityTraversablePoint = .{
            .position = self.position,
            .occupier = null,
        };

        if (self.getTraversable(index)) |point| {
            result.position = result.position.plus(point.position);
            result.occupier = point.occupier;
        }

        return result;
    }

    pub fn addTag(self: *Entity, tag_id: AssetTagId, value: f32) void {
        std.debug.assert(self.tag_count < self.tags.len);

        const tag_index: u32 = self.tag_count;
        self.tag_count += 1;

        self.tags[tag_index] = tag_id;
        self.tag_values[tag_index] = value;
    }
};

pub const TraversableReference = extern struct {
    entity: EntityId = .{},
    index: u32 = 0,

    pub const init: TraversableReference = .{
        .entity = .{},
        .index = 0,
    };

    pub fn getTraversable(self: TraversableReference, sim_region: *SimRegion) ?*EntityTraversablePoint {
        var result: ?*EntityTraversablePoint = null;
        if (sim.getEntityById(sim_region, self.entity)) |entity| {
            result = entity.getTraversable(self.index);
        }
        return result;
    }

    pub fn getSimSpaceTraversable(self: TraversableReference, sim_region: *SimRegion) EntityTraversablePoint {
        var result: EntityTraversablePoint = .{
            .position = .zero(),
            .occupier = null,
        };

        if (sim.getEntityById(sim_region, self.entity)) |entity| {
            result = entity.getSimSpaceTraversable(self.index);
        }

        return result;
    }

    pub fn equals(self: TraversableReference, other: TraversableReference) bool {
        return self.entity.equals(other.entity) and self.index == other.index;
    }

    pub fn isOccupied(self: TraversableReference, sim_region: *SimRegion) bool {
        var result: bool = true;

        if (self.getTraversable(sim_region)) |traversable| {
            result = traversable.occupier != null;
        }

        return result;
    }
};

pub const HitPoint = extern struct {
    flags: u8,
    filled_amount: u8,
};

pub const EntityTraversablePoint = extern struct {
    position: Vector3,
    occupier: ?*Entity,
};

pub fn updateAndRenderEntities(
    sim_region: *SimRegion,
    delta_time: f32,
    // Optional...
    opt_render_group: ?*RenderGroup,
    particle_cache: ?*ParticleCache,
    opt_assets: ?*Assets,
    hit_test: *EditableHitTest,
) void {
    TimedBlock.beginFunction(@src(), .UpdateAndRenderEntities);
    defer TimedBlock.endFunction(@src(), .UpdateAndRenderEntities);

    var picking_origin: Vector3 = .zero();
    var picking_ray: Vector3 = .zero();
    if (hit_test.shouldHitTest()) {
        if (opt_render_group) |render_group| {
            const transform: *RenderTransform = &render_group.debug_transform;
            const cursor_in_world: Vector3 = render_group.unproject(
                transform,
                hit_test.clip_space_mouse_position,
                1,
            );
            picking_origin = transform.position;
            picking_ray = cursor_in_world.minus(picking_origin).normalizeOrZero();
        }
    }

    var iterator: EntityIterator = .iterateAllEntities(sim_region);
    while (iterator.entity) |entity| : (iterator.advance()) {
        if (entity.hasFlag(EntityFlags.Active.toInt())) {
            if (entity.auto_boost_to.getTraversable(sim_region) != null) {
                var traversable_index: u32 = 0;
                while (traversable_index < entity.traversable_count) : (traversable_index += 1) {
                    const traversable = entity.traversables[traversable_index];
                    if (traversable.occupier) |occupier| {
                        if (occupier.movement_mode == .Planted) {
                            occupier.came_from = occupier.occupying;
                            if (sim.transactionalOccupy(
                                sim_region,
                                occupier,
                                &occupier.occupying,
                                entity.auto_boost_to,
                            )) {
                                occupier.movement_time = 0;
                                occupier.movement_mode = .Hopping;
                            }
                        }
                    }
                }
            }

            entity.ground_position = entity.position;
            const start_position: Vector3 = entity.position;
            switch (entity.movement_mode) {
                .Planted => {},
                .Hopping => {
                    const movement_to: Vector3 = entity.occupying.getSimSpaceTraversable(sim_region).position;
                    const movement_from: Vector3 = entity.came_from.getSimSpaceTraversable(sim_region).position;
                    const t_jump: f32 = 0.1;
                    const t_thrust: f32 = 0.2;
                    const t_land: f32 = 0.9;

                    if (entity.movement_time < t_thrust) {
                        entity.bob_acceleration = 30;
                    }

                    if (entity.movement_time < t_land) {
                        const t: f32 = math.clamp01MapToRange(t_jump, t_land, entity.movement_time);
                        const a: Vector3 = Vector3.new(0, 0, -2);
                        const b: Vector3 = movement_to.minus(movement_from).minus(a);
                        entity.position = a.scaledTo(t * t).plus(b.scaledTo(t)).plus(movement_from);
                        entity.ground_position = movement_from.lerp(movement_to, t);
                    }

                    if (entity.movement_time >= 1) {
                        entity.position = movement_to;
                        entity.came_from = entity.occupying;
                        entity.movement_mode = .Planted;
                        entity.bob_delta_time = -2;

                        if (opt_assets) |assets| {
                            stompOnEntity(assets, sim_region, particle_cache, entity, entity.occupying.entity);
                        }
                    }

                    entity.movement_time += 4 * delta_time;
                    if (entity.movement_time > 1) {
                        entity.movement_time = 1;
                    }
                },
                .AngleAttackSwipe => {
                    if (entity.movement_time < 1) {
                        entity.angle_current = math.lerpf(
                            entity.angle_start,
                            entity.angle_target,
                            entity.movement_time,
                        );

                        entity.angle_current_distance = math.lerpf(
                            entity.angle_base_distance,
                            entity.angle_swipe_distance,
                            math.triangle01(entity.movement_time),
                        );
                    } else {
                        entity.movement_mode = .AngleOffset;
                        entity.angle_current = entity.angle_target;
                        entity.angle_current_distance = entity.angle_base_distance;
                    }

                    entity.movement_time += 5 * delta_time;
                    if (entity.movement_time > 1) {
                        entity.movement_time = 1;
                    }
                },
                .AngleOffset => {},
                .Floating => {},
            }

            if (entity.movement_mode == .AngleAttackSwipe or entity.movement_mode == .AngleOffset) {
                const arm: Vector2 =
                    Vector2.arm2(entity.angle_current + entity.facing_direction)
                        .scaledTo(entity.angle_current_distance);
                entity.position = entity.angle_base.plus(.new(arm.x(), arm.y() + 0.5, 0));
            }

            const position_coefficient = 100;
            const velocity_coefficient = 10;
            entity.bob_acceleration +=
                position_coefficient * (0 - entity.bob_time) +
                velocity_coefficient * (0 - entity.bob_delta_time);
            entity.bob_time +=
                entity.bob_acceleration * delta_time * delta_time +
                entity.bob_delta_time * delta_time;
            entity.bob_delta_time += entity.bob_acceleration * delta_time;

            const end_position: Vector3 = entity.position;

            // Feed things into the collision detector here.
            _ = start_position;
            _ = end_position;

            if (false) {
                if (entity.velocity.lengthSquared() > 0 or entity.acceleration.lengthSquared() > 0) {
                    sim.moveEntity(sim_region, entity, delta_time, entity.acceleration);
                }
            }

            if (opt_render_group) |render_group| {
                const entity_ground_point: Vector3 = entity.position;

                var match_vector = asset.AssetVector{};
                match_vector.e[AssetTagId.FacingDirection.toInt()] = entity.facing_direction;
                match_vector.e[AssetTagId.Idle.toInt()] = 1;
                var weight_vector = asset.AssetVector{};
                weight_vector.e[AssetTagId.FacingDirection.toInt()] = 1;
                weight_vector.e[AssetTagId.Idle.toInt()] = 1;

                var match_index: u32 = 0;
                while (match_index < entity.tag_count) : (match_index += 1) {
                    const id: AssetTagId = entity.tags[match_index];
                    match_vector.e[id.toInt()] = entity.tag_values[match_index];
                    weight_vector.e[id.toInt()] = 1;
                }

                // TODO:
                // * This is where articulated figures will be happening, so we need to have this code look correct in
                // terms if how we want rendering submitted.
                // * It should begin by creating a sort key for the entire armature, and then it should be able to
                // guarantee that each piece will be renndered in the order it was submitted after being sorted into
                // the scene at large by the key.
                //
                // * This should eliminate the need for RenderGroup-side sort bias as well, since now the user is in
                // control of setting the sort value specifically.
                //
                // * This also means we should be able to call a sort key transform routine that does the entity
                // basis transform and then reports the sort key to us.
                //
                // * And probably, we will want the sort keys to be u32's now, so we'll convert from float at this
                // time and that way we can use the low bits for maintaining order? Or maybe we just use a stable sort?

                var bitmap_infos: [ENTITY_MAX_PIECE_COUNT]?*HHABitmap = @splat(null);
                var piece_sprites: [ENTITY_MAX_PIECE_COUNT]SpriteValues = undefined;

                var piece_index: u32 = 0;
                while (piece_index < entity.piece_count) : (piece_index += 1) {
                    const piece: *EntityVisiblePiece = &entity.pieces[piece_index];
                    var bitmap_id: ?BitmapId = null;
                    if (opt_assets) |assets| {
                        bitmap_id = assets.getBestMatchBitmap(piece.category, &match_vector, &weight_vector);
                    }

                    var world_radius: Vector3 = piece.dimension;

                    var x_axis: Vector2 = .new(1, 0);
                    var y_axis: Vector2 = .new(0, 1);
                    if (piece.flags & @backingInt(EntityVisiblePieceFlag.AxesDeform) != 0) {
                        x_axis = entity.x_axis;
                        y_axis = entity.y_axis;
                    }

                    var bob_time: f32 = 0;
                    var offset: Vector3 = .zero();
                    if (piece.flags & @backingInt(EntityVisiblePieceFlag.BobOffset) != 0) {
                        bob_time = entity.bob_time;
                        offset = entity.floor_displace.toVector3(0);
                        _ = offset.setY(offset.y() + bob_time);
                    }

                    var color: Color = piece.color;
                    _ = color.setA(color.a() * (1.0 - 0.5 * match_vector.e[@backingInt(AssetTagId.Ghost)]));

                    const dev_id: types.DevId = .fromU32s(entity.id.value, piece_index, @src());
                    const highlighted: bool = dev_id.equals(hit_test.highlight_id);

                    if (piece.flags & @backingInt(EntityVisiblePieceFlag.Light) != 0) {
                        // TODO: Probably can just use RBG for emission, and encode that when we creat the entity.
                        render_group.pushLight(
                            entity_ground_point.plus(piece.offset),
                            piece.dimension,
                            color.rgb().scaledTo(color.a()),
                        );
                    } else if (piece.flags & @backingInt(EntityVisiblePieceFlag.Cube) != 0) {
                        const cube_position = entity_ground_point.plus(piece.offset);
                        const cube_radius = piece.dimension;
                        asset_rendering.pushCubeBitmapId(
                            render_group,
                            bitmap_id,
                            cube_position,
                            cube_radius,
                            color,
                            piece.extra.cube_uv_layout,
                            null,
                        );
                        render_group.pushOccluder(cube_position, cube_radius, color);
                    } else {
                        if (opt_assets) |assets| {
                            if (bitmap_id) |id| {
                                const bitmap_piece: BitmapPiece = piece.extra.bitmap;
                                const bitmap_info: *HHABitmap = assets.getBitmapInfo(id);
                                const parent_bitmap_info: ?*HHABitmap = bitmap_infos[bitmap_piece.parent_piece];
                                var height_ratio: f32 =
                                    @as(f32, @floatFromInt(bitmap_info.orig_dim[1])) / 1024;

                                const child_align: HHAAlignPoint = bitmap_info.findAlign(
                                    bitmap_piece.child_align_type | @backingInt(HHAAlignPointType.ToParent),
                                );
                                height_ratio *= child_align.getSize();

                                var visible: bool = true;
                                var initial_position: Vector3 = entity_ground_point.plus(offset);
                                if (bitmap_piece.parent_align_type != 0) {
                                    std.debug.assert(piece_index > 0);

                                    if (parent_bitmap_info) |parent_info| {
                                        const parent_align: HHAAlignPoint = parent_info.findAlign(
                                            bitmap_piece.parent_align_type,
                                        );
                                        initial_position =
                                            piece_sprites[bitmap_piece.parent_piece].worldPositionFromAlignPosition(
                                                parent_align.getPositionPercent(),
                                            );
                                        height_ratio *= parent_align.getSize();
                                    }

                                    var parent_dev_id: types.DevId =
                                        .fromU32s(entity.id.value, bitmap_piece.parent_piece, @src());
                                    parent_dev_id.copyTypeFrom(dev_id);
                                    visible = hit_test.shouldDrawChildren(parent_dev_id);
                                }

                                bitmap_infos[piece_index] = bitmap_info;
                                const align_percentage: Vector2 = child_align.getPositionPercent();

                                const world_dim: Vector2 = renderer_geometry.worldDimFromWorldHeight(
                                    bitmap_info,
                                    piece.dimension.y() * height_ratio,
                                );
                                _ = world_radius.setX(world_dim.x());
                                _ = world_radius.setY(world_dim.y());
                                _ = world_radius.setZ(0.1);

                                var sprite: SpriteValues = .forUprightByRenderGroup(
                                    render_group,
                                    world_dim,
                                    align_percentage,
                                    x_axis,
                                    y_axis,
                                    null,
                                );
                                const camera_z: Vector3 = render_group.game_transform.z;
                                const h: f32 = sprite.z_displacement;
                                const cz: f32 = camera_z.z();

                                if (cz > 0.1) { // We don't support head-on cameras.
                                    const t: f32 = h / cz;
                                    sprite.min_position = sprite.min_position.plus(
                                        initial_position.plus(camera_z.scaledTo(t)),
                                    );
                                    // sprite.min_position = sprite.min_position.minus(
                                    //     Vector3.new(0, world_dim.y(), 0).scaledTo(align_percentage.y()),
                                    // );
                                    sprite.min_position = sprite.min_position.plus(piece.offset);
                                    piece_sprites[piece_index] = sprite;

                                    const texture_handle: RendererTexture = assets.getBitmap(id);
                                    if (texture_handle.isValid()) {
                                        if (visible) {
                                            render_group.pushSprite(
                                                texture_handle,
                                                sprite.min_position,
                                                sprite.scaled_x_axis,
                                                sprite.scaled_y_axis,
                                                color,
                                                null,
                                                null,
                                            );
                                        }

                                        if (highlighted) {
                                            var ap_index: u32 = 0;
                                            while (ap_index < bitmap_info.align_points.len) : (ap_index += 1) {
                                                const ap: HHAAlignPoint = bitmap_info.align_points[ap_index];

                                                if (hit_test.shouldDrawAlignPoint(ap_index) and ap.getType() != .None) {
                                                    render_group.pushCube(
                                                        render_group.white_texture,
                                                        sprite.worldPositionFromAlignPosition(
                                                            ap.getPositionPercent(),
                                                        ),
                                                        .splat(0.04),
                                                        handmade.getDebugColor4(ap_index, null),
                                                        null,
                                                        null,
                                                        3,
                                                    );
                                                }
                                            }
                                        }
                                    } else {
                                        assets.loadBitmap(id);
                                        render_group.missing_resource_count += 1;
                                    }
                                }
                            }
                        }
                    }

                    if (bitmap_id != null) {
                        if (hit_test.shouldHitTest()) {
                            const world_position: Vector3 = entity_ground_point.plus(piece.offset);

                            const t_hit = picking_origin.rayIntersectsBox(picking_ray, world_position, world_radius);
                            if (t_hit < std.math.floatMax(f32)) {
                                hit_test.addHit(dev_id, bitmap_id.?.value, t_hit);
                            }
                        }

                        if (highlighted) {
                            render_group.pushVolumeOutline(
                                .fromCenterHalfDimension(entity_ground_point.plus(piece.offset), world_radius),
                                hit_test.highlight_color,
                                0.001,
                            );

                            render_group.pushCube(
                                render_group.white_texture,
                                entity.position,
                                .splat(0.06),
                                .new(1, 1, 1, 1),
                                null,
                                null,
                                3,
                            );
                        }
                    }
                }

                drawGroundCover(entity, render_group);

                drawHitPoints(entity, render_group, entity_ground_point);

                {
                    if (global_config.Simulation_VisualizeCollisionVolumes) {
                        if (entity.collision_volume.hasArea()) {
                            var color: Color = .new(0, 0.5, 1, 1);

                            if (entity.hasFlag(EntityFlags.Collides.toInt())) {
                                color = .new(1, 0, 1, 1);
                            }

                            render_group.pushVolumeOutline(
                                entity.collision_volume.offsetBy(entity_ground_point),
                                color,
                                0.01,
                            );
                        }
                    }

                    if (false) {
                        var traversable_index: u32 = 0;
                        while (traversable_index < entity.traversable_count) : (traversable_index += 1) {
                            const traversable = entity.traversables[traversable_index];
                            var color: Color = .new(0.05, 0.25, 0.05, 1);
                            if (entity.auto_boost_to.getTraversable(sim_region) != null) {
                                color = .new(1, 0, 1, 1);
                            }
                            if (traversable.occupier != null) {
                                color = .new(1, 0.5, 0, 1);
                            }

                            render_group.pushCube(
                                render_group.white_texture,
                                entity_ground_point.plus(traversable.position),
                                .splat(0.04),
                                .new(1, 0, 1, 1),
                                null,
                                null,
                                3,
                            );
                        }
                    }

                    // TODO: We can probably remove light probes entirely now!
                    if (entity.light_probe_index != 0) {
                        std.debug.assert(sim.isLightProbe(entity));

                        if (false) {
                            // The light probe clear is necessary, rather than doing a positional delta, because we cannot
                            // guarantee that the local coordinate position (which is the on that is tracked by the
                            // lighting system) is actually going to be different when we move things around, it could
                            // just  happen to be in the same relative position to the sim region center on twop subsequent
                            // frames even though it has been assigned to a totally different entity on the second frame.
                            render_group.setLightProbePosition(
                                entity.light_probe_index,
                                entity.position,
                                entity.light_probe_clear,
                            );
                            entity.light_probe_clear = false;
                        } else {
                            render_group.pushLightProbe(entity.position);
                        }

                        if (global_config.Lighting_ShowProbes) {
                            const color: Color = .new(1, 1, 1, 1);
                            // color = handmade.getDebugColor4(entity.light_probe_index, null);
                            render_group.pushCube(
                                render_group.white_texture,
                                entity.position,
                                .splat(0.04),
                                color,
                                null,
                                null,
                                0,
                            );
                        }
                    }
                }
            }
        }
    }

    DebugInterface.debugBeginDataBlock(@src(), "Lighting");
    {
        DebugInterface.debugValue(@src(), &opt_render_group.?.commands.light_probe_count, "LightProbeCount");
    }
    DebugInterface.debugEndDataBlock(@src());
}

fn stompOnEntity(
    assets: *Assets,
    sim_region: *SimRegion,
    particle_cache: ?*ParticleCache,
    stomper: *Entity,
    stompee_id: EntityId,
) void {
    if (sim.getEntityById(sim_region, stompee_id)) |stompee| {
        if (false) {
            stompee.ground_cover_specs[1].cover_type = .Flowers;
            stompee.ground_cover_specs[1].density += 8;
            fillUnpackedEntity(stompee, sim_region, assets);
        }
    }

    particles.spawnFire(particle_cache, stomper.position);
}

fn drawGroundCover(entity: *Entity, render_group: *RenderGroup) void {
    const assets: *Assets = render_group.assets;

    var out: IndexedVertexOutput = render_group.outputQuads(entity.ground_cover_count);

    var cover_index: u32 = 0;
    while (cover_index < entity.ground_cover_count) : (cover_index += 1) {
        const cover: *GroundCover = &entity.ground_cover[cover_index];
        const texture_handle: RendererTexture = assets.getBitmap(cover.bitmap);

        if (texture_handle.isValid()) {
            const texture_index: u16 = @intCast(renderer.textureIndexFrom(texture_handle));
            const uv0: Vector2 = .new(0, 0);
            const uv1: Vector2 = .new(cover.uv.x(), 0);
            const uv2: Vector2 = .new(cover.uv.x(), cover.uv.y());
            const uv3: Vector2 = .new(0, cover.uv.y());
            out.vertexOut(0, cover.position[0].plus(entity.position), cover.normal, uv0, cover.color, texture_index);
            out.vertexOut(1, cover.position[1].plus(entity.position), cover.normal, uv1, cover.color, texture_index);
            out.vertexOut(2, cover.position[2].plus(entity.position), cover.normal, uv2, cover.color, texture_index);
            out.vertexOut(3, cover.position[3].plus(entity.position), cover.normal, uv3, cover.color, texture_index);
            out.quadIndexOut(0);
            out.advanceQuads(1);
        } else {
            assets.loadBitmap(cover.bitmap);
            render_group.missing_resource_count += 1;
        }
    }
}

fn drawHitPoints(entity: *Entity, render_group: *RenderGroup, ground_point: Vector3) void {
    if (entity.hit_point_max >= 1) {
        const hit_point_dimension = Vector2.new(0.2, 0.2);
        const hit_point_spacing_x = hit_point_dimension.x() * 2;

        var hit_position =
            Vector2.new(-0.5 * @as(f32, @floatFromInt(entity.hit_point_max - 1)) * hit_point_spacing_x, -0.25);
        const hit_position_delta = Vector2.new(hit_point_spacing_x, 0);
        for (0..@intCast(entity.hit_point_max)) |hit_point_index| {
            const hit_point = entity.hit_points[hit_point_index];
            var hit_point_color = Color.new(1, 0, 0, 1);

            if (hit_point.filled_amount == 0) {
                hit_point_color = Color.new(0.2, 0.2, 0.2, 1);
            }

            render_group.pushRectangle(
                ground_point.plus(hit_position.toVector3(0.1)),
                hit_point_dimension,
                hit_point_color,
            );
            hit_position = hit_position.plus(hit_position_delta);
        }
    }
}

pub fn fillUnpackedEntity(entity: *Entity, sim_region: *SimRegion, assets: *Assets) void {
    TimedBlock.beginFunction(@src(), .FillPackedEntity);
    defer TimedBlock.endFunction(@src(), .FillPackedEntity);

    _ = sim_region;

    var cover_series: random.Series = .seedOffset(entity.id.value);

    if (entity.light_probe_index != 0) {
        entity.light_probe_clear = true;
    }

    var cover_index: u32 = 0;
    var cover_spec_index: u32 = 0;
    while (cover_spec_index < entity.ground_cover_specs.len) : (cover_spec_index += 1) {
        const spec: *align(1) GroundCoverSpec = &entity.ground_cover_specs[cover_spec_index];

        if (spec.cover_type != .None) {
            var match_vector = asset.AssetVector{};
            var weight_vector = asset.AssetVector{};

            switch (spec.cover_type) {
                .Rocks => {
                    weight_vector.e[AssetTagId.Stone.toInt()] = 1;
                    weight_vector.e[AssetTagId.Cover.toInt()] = 1;
                    match_vector.e[AssetTagId.Stone.toInt()] = 1;
                    match_vector.e[AssetTagId.Cover.toInt()] = 1;
                },
                .Flowers => {
                    weight_vector.e[AssetTagId.Flowers.toInt()] = 1;
                    match_vector.e[AssetTagId.Flowers.toInt()] = 1;
                },
                .ThickGrass => {
                    weight_vector.e[AssetTagId.Cover.toInt()] = 1;
                    weight_vector.e[AssetTagId.Size.toInt()] = 1;
                    match_vector.e[AssetTagId.Cover.toInt()] = 1;
                    match_vector.e[AssetTagId.Size.toInt()] = 1;
                },
                .GrassSplotch => {
                    weight_vector.e[AssetTagId.Cover.toInt()] = 1;
                    weight_vector.e[AssetTagId.Size.toInt()] = 1;
                    match_vector.e[AssetTagId.Stone.toInt()] = 1;
                    match_vector.e[AssetTagId.Size.toInt()] = 0.5;
                },
                else => {},
            }
            weight_vector.e[AssetTagId.Variant.toInt()] = 1;

            var density_count: u32 = ENTITY_MAX_GROUND_COVER - cover_index;
            if (density_count > spec.density) {
                density_count = spec.density;
            }

            var density_index: u32 = 0;
            while (density_index < density_count) : (density_index += 1) {
                var cover: *GroundCover = &entity.ground_cover[cover_index];
                const random_uvw: Vector3 = .new(
                    cover_series.randomUnilateral(),
                    cover_series.randomUnilateral(),
                    1,
                );

                match_vector.e[AssetTagId.Variant.toInt()] = cover_series.randomUnilateral();

                const color: Color3 = .new(1, 1, 1);
                cover.bitmap = assets.getBestMatchBitmap(.Particle, &match_vector, &weight_vector);
                cover.color = renderer.finalizeColor3(color);
                cover.normal = .new(0, 0, 1); // TODO: Adjust this once lighting is working.

                const base_position: Vector3 = entity.collision_volume.pointFromUVW(random_uvw);
                const scale: f32 = 0.3;

                const bitmap_info: *HHABitmap = assets.getBitmapInfo(cover.bitmap);
                const world_dim: Vector2 = renderer_geometry.worldDimFromWorldHeight(bitmap_info, scale);

                const x_axis: Vector2 = .new(1, 0);
                const world_up: Vector3 = .new(0, 0, 1);
                const x_axis_hybrid: Vector3 = .new(1, 0, 0);
                const y_axis: Vector2 = .new(0, 1);
                const align_percentage: Vector2 = .new(0.5, 0);
                const camera_up: Vector3 = DEFAULT_CAMERA_UP;

                const sprite: SpriteValues = .forUpright(
                    world_up,
                    camera_up,
                    x_axis_hybrid,
                    world_dim,
                    align_percentage,
                    x_axis,
                    y_axis,
                    null,
                );

                const min_position: Vector3 = sprite.min_position.plus(base_position);
                cover.position[0] = min_position;
                cover.position[1] = min_position.plus(sprite.scaled_x_axis);
                cover.position[2] = min_position.plus(sprite.scaled_x_axis).plus(sprite.scaled_y_axis);
                cover.position[3] = min_position.plus(sprite.scaled_y_axis);
                cover.uv = renderer.getUVScaleForBitmap(assets, bitmap_info.dim[0], bitmap_info.dim[1]);

                cover_index += 1;
            }
        }
    }

    entity.ground_cover_count = cover_index;
}
