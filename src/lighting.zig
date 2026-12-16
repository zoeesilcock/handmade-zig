const math = @import("math.zig");
const box_mod = @import("box.zig");
const renderer = @import("renderer.zig");
const light_atlas = @import("light_atlas.zig");
const simd = @import("simd.zig");
const shared = @import("shared.zig");
const memory = @import("memory.zig");
const asset = @import("asset.zig");
const world_mod = @import("world.zig");
const intrinsics = @import("intrinsics.zig");
const random = @import("random.zig");
const handmade = @import("handmade.zig");
const sampling_spheres = @import("sampling_spheres_generated.zig");
const debug = @import("debug.zig");
const debug_interface = @import("debug_interface.zig");
const std = @import("std");

var global_config = &@import("config.zig").global_config;
const light_box_dump_trigger: bool = false;

// Types.
const Vector2 = math.Vector2;
const Vector2u = math.Vector2u;
const Vector3 = math.Vector3;
const Vector4 = math.Vector4;
const Vector3i = math.Vector3i;
const Vector3u = math.Vector3u;
const Rectangle3 = math.Rectangle3;
const Color = math.Color;
const Color3 = math.Color3;
const V3_4x = simd.V3_4x;
const F32_4x = simd.F32_4x;
const U32_4x = simd.U32_4x;
const Bool_4x = simd.Bool_4x;
const RenderGroup = renderer.RenderGroup;
const RenderSetup = renderer.RenderSetup;
const RenderCommands = renderer.RenderCommands;
const RendererTexture = renderer.RendererTexture;
pub const LightingBox = renderer.LightingBox;
const LightingBoxFlag = renderer.LightingBoxFlag;
const MemoryArena = memory.MemoryArena;
const DebugInterface = debug_interface.DebugInterface;
const TimedBlock = debug_interface.TimedBlock;
const LightSamplingSphere = sampling_spheres.LightSamplingSphere;
const World = world_mod.World;
const WorldPosition = world_mod.WorldPosition;
const LightAtlas = light_atlas.LightAtlas;
const LightAtlasTexel = light_atlas.LightAtlasTexel;

const LIGHT_SAMPLING_SPHERE_COUNT = sampling_spheres.LIGHT_SAMPLING_SPHERE_COUNT;
const LIGHT_SAMPLING_SPHERE_MASK = sampling_spheres.LIGHT_SAMPLING_SPHERE_MASK;
const LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE = sampling_spheres.LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE;
const LIGHT_SAMPLING_TOTAL_RAYS_PER_SPHERE = sampling_spheres.LIGHT_SAMPLING_TOTAL_RAYS_PER_SPHERE;
const INTERNAL = shared.INTERNAL;

pub const MAX_LIGHT_BOX_COUNT = 2 * 8192;
pub const MAX_LIGHT_OCCLUDER_COUNT = 2 * 8192;

pub const LIGHT_LOOKUP_VOXEL_DIM_X = 24;
pub const LIGHT_LOOKUP_VOXEL_DIM_Y = 16;
pub const LIGHT_LOOKUP_VOXEL_DIM_Z = 16;
pub const MAX_LIGHT_LOOKUP_VOXEL_DIM = 64;

pub const LIGHT_FLOOR_VALUE: f32 = 0.2;
pub const MAX_LIGHT_INTENSITY: f32 = 10.0;

pub const LIGHT_TEST_ACCUMULATION_COUNT = 1024;
pub const MAX_LIGHT_EMISSION = 25.0;

const TEST_EDGE_COLORING = false;
const TEST_SPHERE = false;

const SLOW = shared.SLOW;

pub const LightingSolution = struct {
    // TODO: We probably want to convert this system to one that actually uses a permanent box array where entities
    // just write their box position directly into the cache in a known location, rather than generating the entire
    // array every frame?
    box_count: u16 = 0,
    boxes: [*]LightingBox = undefined,

    scratch_a: [MAX_LIGHT_BOX_COUNT]u16 = @splat(0),
    scratch_b: [MAX_LIGHT_BOX_COUNT]u16 = @splat(0),
    scratch_c: [MAX_LIGHT_BOX_COUNT]u16 = @splat(0),

    box_reference_count: u16 = 0,
    box_table: [MAX_LIGHT_BOX_COUNT]u16 = @splat(0),
    root_box_index: u16,
    root_light_box_index: u16,

    series: random.Series,

    debug_box_draw_depth: u32,

    works: [*]LightingWork = undefined,

    update_debug_lines: bool,
    debug_probe_index: u32,
    debug_line_count: u32,
    debug_lines: [65536]DebugLine = undefined,

    t_update_blend: f32,

    lighting_enabled: bool,
    accumulation_count: u32 = 0,
    accumulating: bool = false,
    frame_odd: u32 = 0,

    sampling_spheres: [*]LightSamplingSphere,

    voxel_camera_offset: Vector3i,
    voxel_min_corner_hot: Vector3,
    voxel_cell_dimension: Vector3,
    inverse_voxel_cell_dimension: Vector3,

    diffuse_weight_map: [16][16]DiffuseWeightMap,

    debug_light_position: Vector3,

    last_origin_position: WorldPosition,
};

pub const LightingWork = extern struct {
    solution: *LightingSolution,
    diffuse_light_atlas: *LightAtlas,
    specular_light_atlas: *LightAtlas,

    voxel_x: u32,
    sample_point_entropy: u32,
    light_point_entropy: u32,

    total_casts_initiated: u32 = 0, // Number of attempts to raycast from a point.
    total_partitions_tested: u32 = 0, // Number of partition boxes checked.
    total_partition_leaves_used: u32 = 0, // Number of partition boxes used as leaves.
    total_leaves_tested: u32 = 0, // Number of leaf boxes checked.
    big_pad: [20]u8 = undefined,
};

const LightNode = struct {
    position: Vector3,
    radius: Vector3,
    emission: Color3,
    child: [2]u32,
};

const DiffuseWeightMap = struct {
    weights: [16 - 2][16 - 2]F32_4x,
};

const DebugLine = extern struct {
    from_position: Vector3,
    to_position: Vector3,
    color: Color,
};

pub const LightingPoint = extern struct {
    position: Vector3,
    reflection_color: Color3,
    normal: Vector3,
    x_axis: Vector3,
    y_axis: Vector3,
    pack_index: u32,
};

fn testFunc(dir: Vector3) f32 {
    return 3.0 * dir.x() + 2.0 * dir.y() - 0.5 * dir.z() * dir.z();
}

fn getBox(solution: *LightingSolution, box_index: u32) *LightingBox {
    // TODO: Why is this considerably slower on my version, but not on Casey's version.
    const box = solution.boxes + solution.box_table[box_index];
    // const box = solution.boxes + box_index;
    return @ptrCast(box);
}

fn addBoxReference(solution: *LightingSolution, box_storage_index: u16) u16 {
    std.debug.assert(solution.box_reference_count < solution.box_table.len);

    const result = solution.box_reference_count;
    solution.box_reference_count += 1;
    solution.box_table[result] = box_storage_index;

    return result;
}

fn addBoxReferences(solution: *LightingSolution, count: u16, references: [*]u16) u16 {
    std.debug.assert(
        @as(u32, @intCast(solution.box_reference_count)) + @as(u32, @intCast(count)) <= solution.box_table.len,
    );

    const result: u16 = solution.box_reference_count;
    solution.box_reference_count += count;

    var index: u16 = 0;
    while (index < count) : (index += 1) {
        solution.box_table[result + index] = references[index];
    }

    return result;
}

fn addBoxStorage(solution: *LightingSolution) u16 {
    std.debug.assert(solution.box_count < MAX_LIGHT_BOX_COUNT);

    const result = solution.box_count;
    solution.box_count += 1;

    return @intCast(result);
}

pub fn raycast(
    work: *LightingWork,
    ray_origin: V3_4x,
    ray_direction: V3_4x,
    diffuse_atlas: *LightAtlas,
    specular_atlas: *LightAtlas,
    specular_texel: LightAtlasTexel,
    debugging: bool,
) void {
    _ = debugging;
    _ = specular_atlas;

    const solution: *LightingSolution = work.solution;
    const t_update_blend: f32 = solution.t_update_blend;

    // TOOD: Make this procedural in some way, since we don't want to add moonlight in areas that aren't outside.
    const moon_color: Color3 = Color3.new(0.1, 0.8, 1.0).scaledTo(0.1);
    const moon_direction: Vector3 = Vector3.new(0.25, -0.25, 1).normalizeOrZero();

    work.total_casts_initiated += 1;

    var depth: u32 = 0;
    var box_stack: [64]*LightingBox = undefined;
    box_stack[depth] = getBox(solution, solution.root_box_index);
    depth += 1;

    var t_ray: F32_4x = @splat(std.math.floatMax(f32));
    const zero: F32_4x = @splat(0);
    const one: F32_4x = @splat(1);
    const t_close_enough: F32_4x = @splat(15);

    const inverse_ray_direction: V3_4x = @as(V3_4x, .splat(one)).dividedBy(ray_direction);

    var hit_box_center: V3_4x = .splat(zero);
    var hit_box_radius: V3_4x = .splat(zero);
    var hit_reflection_color: V3_4x = .splat(zero);
    var hit_emission: F32_4x = @splat(0);

    // if (false) {
    //     if (debug_this) {
    //         const sample_direction: Vector3 = ray_direction.getComponent(sub_ray);
    //         pushDebugLine(
    //             solution,
    //             light_probe_position,
    //             if (hit)
    //                 ray.position.getComponent(sub_ray)
    //             else
    //                 light_probe_position.plus(sample_direction.scaledTo(0.25)),
    //             if (hit) .new(0, 1, 1, 1) else .new(1, 1, 0, 1),
    //         );
    //     }
    // }

    while (depth > 0) {
        depth -= 1;
        const root_box: *LightingBox = box_stack[depth];

        if (root_box.isLeafContainer()) {
            var source_index: u32 = root_box.first_child_index;
            while (source_index < (root_box.first_child_index + root_box.child_count)) : (source_index += 1) {
                const box: *LightingBox = getBox(solution, source_index);
                work.total_leaves_tested += 1;

                const box_position: V3_4x = .fromVector3(box.position);
                const box_radius: V3_4x = .fromVector3(box.radius);
                const box_min: V3_4x = box_position.minus(box_radius);
                const box_max: V3_4x = box_position.plus(box_radius);

                const t_box_min: V3_4x = box_min.minus(ray_origin).hadamardProduct(inverse_ray_direction);
                const t_box_max: V3_4x = box_max.minus(ray_origin).hadamardProduct(inverse_ray_direction);

                const t_min3: V3_4x = t_box_min.min(t_box_max);
                const t_max3: V3_4x = t_box_min.max(t_box_max);

                const t_min: F32_4x = @max(t_min3.x, @max(t_min3.y, t_min3.z));
                const t_max: F32_4x = @min(t_max3.x, @min(t_max3.y, t_max3.z));

                // const max_pass: Bool_4x = t_max >= @as(F32_4x, zero);

                // const t_inside: Bool_4x = max_pass & (t_min <= @as(F32_4x, zero));
                // TODO: Do we actually need `(t_min < t_max)` here?
                const t_valid: Bool_4x = (t_min > @as(F32_4x, zero)) & (t_min < t_max);
                const mask: Bool_4x = t_valid & (t_min < t_ray);
                // const close_enough: Bool_4x = mask & (t_min < t_close_enough);

                const is_emission: f32 = if (box.isLight()) 1 else 0;
                t_ray = @select(f32, mask, t_min, t_ray);
                hit_box_center = hit_box_center.select(mask, box_position);
                hit_box_radius = hit_box_radius.select(mask, box_radius);
                hit_reflection_color =
                    hit_reflection_color.select(mask, .fromVector3(box.reflection_color.toVector3()));
                hit_emission = @select(f32, mask, @as(F32_4x, @splat(is_emission)), hit_emission);
            }
        } else {
            var source_index: u32 = root_box.first_child_index;
            while (source_index < (root_box.first_child_index + root_box.child_count)) : (source_index += 1) {
                const box: *LightingBox = getBox(solution, source_index);
                work.total_partitions_tested += 1;

                const box_position: V3_4x = .fromVector3(box.position);
                const box_radius: V3_4x = .fromVector3(box.radius);
                const box_min: V3_4x = box_position.minus(box_radius);
                const box_max: V3_4x = box_position.plus(box_radius);

                const t_box_min: V3_4x = box_min.minus(ray_origin).hadamardProduct(inverse_ray_direction);
                const t_box_max: V3_4x = box_max.minus(ray_origin).hadamardProduct(inverse_ray_direction);

                const t_min3: V3_4x = t_box_min.min(t_box_max);
                const t_max3: V3_4x = t_box_min.max(t_box_max);

                const t_min: F32_4x = @max(t_min3.x, @max(t_min3.y, t_min3.z));
                const t_max: F32_4x = @min(t_max3.x, @min(t_max3.y, t_max3.z));

                const max_pass: Bool_4x = t_max >= @as(F32_4x, zero);

                const t_inside: Bool_4x = max_pass & (t_min <= @as(F32_4x, zero));
                // TODO: Do we actually need `(t_min < t_max)` here?
                const t_valid: Bool_4x = (t_min > @as(F32_4x, zero)) & (t_min < t_max);
                const mask: Bool_4x = t_valid & (t_min < t_ray);
                const close_enough: Bool_4x = mask & (t_min < t_close_enough);
                // const any_closer: bool = simd.anyTrue(mask);
                const any_inside: bool = simd.anyTrue(t_inside);
                const any_close_enough: bool = simd.anyTrue(close_enough);

                // const should_push: bool = any_inside or (any_closer and any_close_enough);
                const should_push: bool = any_inside or any_close_enough;
                std.debug.assert(depth < box_stack.len);

                box_stack[depth] = if (should_push) box else box_stack[depth];
                depth = if (should_push) depth + 1 else depth;
            }
        }
    }

    const hit_position: V3_4x = ray_origin.plus(ray_direction.scaledToV(t_ray));
    const hit_box_inv_radius: V3_4x = @as(V3_4x, .splat(one)).dividedBy(hit_box_radius);
    const unscaled_direction: V3_4x = hit_position.minus(hit_box_center);
    const scaled_direction: V3_4x = hit_box_inv_radius.hadamardProduct(unscaled_direction);

    // TODO: We can probably get rid of this normal computation entirely because we know we just need the attenuation
    // factor and the tx/ty, so we can just compute those directly and potentially save work.

    const x_mask: Bool_4x = (scaled_direction.x <= scaled_direction.y) & (scaled_direction.x <= scaled_direction.z);
    const y_mask: Bool_4x = (scaled_direction.y < scaled_direction.x) & (scaled_direction.y <= scaled_direction.z);
    const z_mask: Bool_4x = (scaled_direction.z < scaled_direction.x) & (scaled_direction.z < scaled_direction.y);

    const one_bits: U32_4x = @splat(0x3F800000);
    const sign_bits: U32_4x = @splat(0x80000000);

    const signed_x: F32_4x = @bitCast(one_bits | (@as(U32_4x, @bitCast(scaled_direction.x)) & sign_bits));
    const signed_y: F32_4x = @bitCast(one_bits | (@as(U32_4x, @bitCast(scaled_direction.y)) & sign_bits));
    const signed_z: F32_4x = @bitCast(one_bits | (@as(U32_4x, @bitCast(scaled_direction.z)) & sign_bits));

    const zero_f: F32_4x = @splat(0.0);

    const hit_normal: V3_4x = .fromAxes(
        @select(f32, x_mask, signed_x, zero_f),
        @select(f32, y_mask, signed_y, zero_f),
        @select(f32, z_mask, signed_z, zero_f),
    );

    var transfer_pps: [4]Color3 = @splat(.zero());

    var sub_ray: u32 = 0;
    while (sub_ray < 4) : (sub_ray += 1) {
        const t_hit: Bool_4x = @as(F32_4x, @splat(std.math.floatMax(f32))) != t_ray;
        const hit: bool = @as([4]bool, t_hit)[sub_ray];
        const emission_direction: Vector3 = ray_direction.getComponent(sub_ray).negated();

        if (hit) {
            const probe_sample_position: Vector3 = hit_position.getComponent(sub_ray);
            const probe_sample_normal: Vector3 = hit_normal.getComponent(sub_ray);
            const sample_reflection_color: Vector3 = hit_reflection_color.getComponent(sub_ray);
            const emission: f32 = @as([4]f32, hit_emission)[sub_ray];

            const reflection_falloff: f32 = (1.0 - emission) *
                math.clampf01(probe_sample_normal.dotProduct(emission_direction));

            const light_sample: Color3 = computeVoxelIrradianceAt(
                solution,
                diffuse_atlas,
                probe_sample_position,
                probe_sample_normal,
                emission_direction,
            );
            transfer_pps[sub_ray] = light_sample.hadamardProduct(sample_reflection_color.toColor3())
                .scaledTo(reflection_falloff).plus(
                sample_reflection_color.toColor3().scaledTo(emission),
            );
        } else {
            transfer_pps[sub_ray] = moon_color.scaledTo(math.clampf01(moon_direction.dotProduct(emission_direction.negated())));
        }
    }

    const texel_value: [*]align(1) F32_4x = @ptrCast(specular_texel.value);
    var s0: F32_4x = simd.loadF32_4x(texel_value + 0);
    var s1: F32_4x = simd.loadF32_4x(texel_value + 1);
    var s2: F32_4x = simd.loadF32_4x(texel_value + 2);

    const transfer_value: [*]align(1) F32_4x = @ptrCast(&transfer_pps);
    const t0: F32_4x = simd.loadF32_4x(transfer_value + 0);
    const t1: F32_4x = simd.loadF32_4x(transfer_value + 1);
    const t2: F32_4x = simd.loadF32_4x(transfer_value + 2);

    const blend: F32_4x = @splat(t_update_blend);
    const inverse_blend: F32_4x = @splat(1.0 - t_update_blend);

    s0 = inverse_blend * s0 + blend * t0;
    s1 = inverse_blend * s1 + blend * t1;
    s2 = inverse_blend * s2 + blend * t2;

    simd.storeF32_4x(s0, texel_value + 0);
    simd.storeF32_4x(s1, texel_value + 1);
    simd.storeF32_4x(s2, texel_value + 2);
}

fn pushDebugLine(solution: *LightingSolution, from_position: Vector3, to_position: Vector3, color: Color) void {
    if (solution.update_debug_lines) {
        std.debug.assert(solution.debug_line_count < solution.debug_lines.len);

        const line: *DebugLine = &solution.debug_lines[solution.debug_line_count];
        solution.debug_line_count += 1;

        line.from_position = from_position;
        line.to_position = to_position;
        line.color = color;
    }
}

fn pushDebugBox(solution: *LightingSolution, box_min: Vector3, box_max: Vector3, color: Color) void {
    if (true) {
        pushDebugLine(
            solution,
            .new(box_min.x(), box_min.y(), box_min.z()),
            .new(box_min.x(), box_max.y(), box_min.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_min.x(), box_max.y(), box_min.z()),
            .new(box_min.x(), box_max.y(), box_max.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_min.x(), box_max.y(), box_max.z()),
            .new(box_min.x(), box_min.y(), box_max.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_min.x(), box_min.y(), box_max.z()),
            .new(box_min.x(), box_min.y(), box_min.z()),
            color,
        );

        pushDebugLine(
            solution,
            .new(box_max.x(), box_min.y(), box_min.z()),
            .new(box_max.x(), box_max.y(), box_min.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_max.x(), box_max.y(), box_min.z()),
            .new(box_max.x(), box_max.y(), box_max.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_max.x(), box_max.y(), box_max.z()),
            .new(box_max.x(), box_min.y(), box_max.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_max.x(), box_min.y(), box_max.z()),
            .new(box_max.x(), box_min.y(), box_min.z()),
            color,
        );

        pushDebugLine(
            solution,
            .new(box_min.x(), box_min.y(), box_min.z()),
            .new(box_max.x(), box_min.y(), box_min.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_min.x(), box_max.y(), box_min.z()),
            .new(box_max.x(), box_max.y(), box_min.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_min.x(), box_max.y(), box_max.z()),
            .new(box_max.x(), box_max.y(), box_max.z()),
            color,
        );
        pushDebugLine(
            solution,
            .new(box_min.x(), box_min.y(), box_max.z()),
            .new(box_max.x(), box_min.y(), box_max.z()),
            color,
        );
    }
}

fn getLightLeafForPosition(solution: *LightingSolution, position: Vector3, is_test_case: bool) *LightingBox {
    // This does not actually guaranteee you the closest light source.
    var result: *LightingBox = getBox(solution, solution.root_light_box_index);
    while (result.child_count > 0) {
        const first_child_index: u32 = result.first_child_index;
        const one_past_last_index: u32 = first_child_index + result.child_count;

        var closest_distance_squared: f32 = std.math.floatMax(f32);
        var source_index: u32 = first_child_index;
        while (source_index < one_past_last_index) : (source_index += 1) {
            const box: *LightingBox = getBox(solution, source_index);
            const extents: Rectangle3 = .fromCenterHalfDimension(box.position, box.radius);
            const closest_point = math.getClosestPointInBox(extents, position);
            if (is_test_case) {
                pushDebugLine(solution, position, closest_point, .new(1, 1, 1, 0.5));
                pushDebugBox(solution, extents.min, extents.max, .new(1, 1, 1, 0.5));
            }
            const this_distance_squared: f32 = position.minus(closest_point).lengthSquared();
            if (closest_distance_squared > this_distance_squared) {
                closest_distance_squared = this_distance_squared;
                result = box;
            }
        }

        if (is_test_case) {
            const extents: Rectangle3 = .fromCenterHalfDimension(result.position, result.radius);
            pushDebugBox(solution, extents.min, extents.max, .new(1, 1, 0, 1));
        }
    }

    return result;
}

fn getVoxelIndex(solution: *LightingSolution, world_position: Vector3) Vector3i {
    var f_coord: Vector3 = solution.inverse_voxel_cell_dimension.hadamardProduct(
        world_position.minus(solution.voxel_min_corner_hot),
    );
    const result: Vector3i = f_coord.floorToI32();
    return result;
}

fn getVoxelCenterPosition(solution: *LightingSolution, index: Vector3i) Vector3 {
    const result: Vector3 = solution.voxel_min_corner_hot.plus(
        solution.voxel_cell_dimension.hadamardProduct(Vector3.fromV3i(index).plus(.new(0.5, 0.5, 0.5))),
    );

    return result;
}

fn triLerp(comptime T: type, comptime field: []const u8, index: u32, tiles: [2][2][2]*LightAtlasTexel, uvw: Vector3) T {
    const result: T = @field(tiles[0][0][0], field)[index].lerp(@field(tiles[0][0][1], field)[index], uvw.x()).lerp(
        @field(tiles[0][1][0], field)[index].lerp(@field(tiles[0][1][1], field)[index], uvw.x()),
        uvw.y(),
    ).lerp(@field(tiles[1][0][0], field)[index].lerp(@field(tiles[1][0][1], field)[index], uvw.x()).lerp(
        @field(tiles[1][1][0], field)[index].lerp(@field(tiles[1][1][1], field)[index], uvw.x()),
        uvw.y(),
    ), uvw.z());
    return result;
}

fn computeVoxelIrradianceAt(
    solution: *LightingSolution,
    diffuse_atlas: *LightAtlas,
    sample_position: Vector3,
    sample_normal: Vector3,
    outgoing: Vector3,
) Color3 {
    _ = outgoing;

    // TODO: Eventually this should probably be done wide.
    var f_coord: Vector3 = solution.inverse_voxel_cell_dimension.hadamardProduct(
        sample_position.minus(solution.voxel_min_corner_hot),
    ).minus(.new(0.5, 0.5, 0.5));
    const voxel_index: Vector3i = f_coord.floorToI32();
    const b_coord: Vector3 = .fromV3i(voxel_index);
    const uvw: Vector3 = f_coord.minus(b_coord);

    const direction: Vector3 = sample_normal;
    const t: Vector2u = math.getOctahedralOffset(diffuse_atlas.oct_dimension_coefficient, direction);
    const tx: u32 = t.x();
    const ty: u32 = t.y();

    const tiles: [2][2][2]LightAtlasTexel = .{
        .{
            .{
                diffuse_atlas.getTileClamped(voxel_index.x(), voxel_index.y(), voxel_index.z(), tx, ty),
                diffuse_atlas.getTileClamped(voxel_index.x() + 1, voxel_index.y(), voxel_index.z(), tx, ty),
            },
            .{
                diffuse_atlas.getTileClamped(voxel_index.x(), voxel_index.y() + 1, voxel_index.z(), tx, ty),
                diffuse_atlas.getTileClamped(voxel_index.x() + 1, voxel_index.y() + 1, voxel_index.z(), tx, ty),
            },
        },
        .{
            .{
                diffuse_atlas.getTileClamped(voxel_index.x(), voxel_index.y(), voxel_index.z() + 1, tx, ty),
                diffuse_atlas.getTileClamped(voxel_index.x() + 1, voxel_index.y(), voxel_index.z() + 1, tx, ty),
            },
            .{
                diffuse_atlas.getTileClamped(voxel_index.x(), voxel_index.y() + 1, voxel_index.z() + 1, tx, ty),
                diffuse_atlas.getTileClamped(voxel_index.x() + 1, voxel_index.y() + 1, voxel_index.z() + 1, tx, ty),
            },
        },
    };

    const result: Color3 = tiles[0][0][0].value[0].lerp(tiles[0][0][1].value[0], uvw.x()).lerp(
        tiles[0][1][0].value[0].lerp(tiles[0][1][1].value[0], uvw.x()),
        uvw.y(),
    ).lerp(tiles[1][0][0].value[0].lerp(tiles[1][0][1].value[0], uvw.x()).lerp(
        tiles[1][1][0].value[0].lerp(tiles[1][1][1].value[0], uvw.x()),
        uvw.y(),
    ), uvw.z());

    return result;
}

fn fullCast(
    work: *LightingWork,
    tile: LightAtlasTexel,
    voxel_center_position: Vector3,
    entropy_index: u32,
) void {
    // TimedBlock.beginFunction(@src(), .FullCast);
    // defer TimedBlock.endFunction(@src(), .FullCast);

    const solution: *LightingSolution = work.solution;
    const diffuse_atlas: *LightAtlas = work.diffuse_light_atlas;
    const specular_atlas: *LightAtlas = work.specular_light_atlas;

    // TODO: We should probably ask for places other than the pure center of the voxel.
    const light_probe_position: Vector3 = voxel_center_position;
    const ray_origin: V3_4x = .fromVector3(light_probe_position);

    var debug_this: bool = false;
    if (false) {
        debug_this = true;
        if (debug_this) {
            pushDebugLine(solution, light_probe_position, light_probe_position.plus(.new(1, 0, 0)), .new(1, 0, 0, 1));
            pushDebugLine(solution, light_probe_position, light_probe_position.plus(.new(0, 1, 0)), .new(0, 1, 0, 1));
            pushDebugLine(solution, light_probe_position, light_probe_position.plus(.new(0, 0, 1)), .new(0, 0, 1, 1));
        }
    }

    const direction_sample_index: u32 = entropy_index & LIGHT_SAMPLING_SPHERE_MASK;
    std.debug.assert(direction_sample_index < LIGHT_SAMPLING_SPHERE_COUNT);
    const sampling_sphere: *LightSamplingSphere = &solution.sampling_spheres[direction_sample_index];

    var ray_bundle_index: u32 = 0;
    var sy: u32 = 0;
    while (sy < (specular_atlas.tile_dimension.y() - 2)) : (sy += 1) {
        const specular_texel_a: LightAtlasTexel =
            specular_atlas.getOffsetFromTexel(tile, 1, sy + 1);
        const specular_texel_b: LightAtlasTexel =
            specular_atlas.getOffsetFromTexel(tile, 5, sy + 1);

        var sample_direction_a: V3_4x = sampling_sphere.sample_direction[ray_bundle_index];
        ray_bundle_index += 1;
        var sample_direction_b: V3_4x = sampling_sphere.sample_direction[ray_bundle_index];
        ray_bundle_index += 1;

        std.debug.assert(ray_bundle_index <= LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE);

        if (false) {
            sample_direction_a = .new(
                math.directionFromTxTy(specular_atlas.oxy_coefficient, 1, sy + 1),
                math.directionFromTxTy(specular_atlas.oxy_coefficient, 2, sy + 1),
                math.directionFromTxTy(specular_atlas.oxy_coefficient, 3, sy + 1),
                math.directionFromTxTy(specular_atlas.oxy_coefficient, 4, sy + 1),
            );

            sample_direction_b = .new(
                math.directionFromTxTy(specular_atlas.oxy_coefficient, 5, sy + 1),
                math.directionFromTxTy(specular_atlas.oxy_coefficient, 6, sy + 1),
                math.directionFromTxTy(specular_atlas.oxy_coefficient, 7, sy + 1),
                math.directionFromTxTy(specular_atlas.oxy_coefficient, 8, sy + 1),
            );
        }

        raycast(work, ray_origin, sample_direction_a, diffuse_atlas, specular_atlas, specular_texel_a, false);
        raycast(work, ray_origin, sample_direction_b, diffuse_atlas, specular_atlas, specular_texel_b, false);
    }
}

fn fillLightAtlasBorder(atlas: *LightAtlas, x: u32, y: u32, z: u32) void {
    var n: u32 = 0;
    const diffuse_texels: [*]align(1) Color3 = @ptrCast(atlas.getTexels());
    n = atlas.tile_dimension.x() - 1;
    const row0_start: u32 = atlas.getOffset(x, y, z, 0, 0);
    const row1_start: u32 = atlas.getOffset(x, y, z, 0, 1);
    const row_n0_start: u32 = atlas.getOffset(x, y, z, 0, n);
    const row_n1_start: u32 = atlas.getOffset(x, y, z, 0, n - 1);

    var tx: u32 = 1;
    while (tx < n) : (tx += 1) {
        var c0: Color3 = diffuse_texels[row1_start + n - tx];
        var c1: Color3 = diffuse_texels[row_n1_start + n - tx];

        if (TEST_EDGE_COLORING) {
            c0 = .new(1, 0, 0);
            c1 = .new(0, 1, 0);
        }

        diffuse_texels[row0_start + tx] = c0;
        diffuse_texels[row_n0_start + tx] = c1;
    }

    n = atlas.tile_dimension.y() - 1;
    var ty: u32 = 1;
    while (ty < n) : (ty += 1) {
        const col0_start: u32 = atlas.getOffset(x, y, z, 0, ty);
        const col1_start: u32 = atlas.getOffset(x, y, z, 1, n - ty);
        const col_n0_start: u32 = atlas.getOffset(x, y, z, n, ty);
        const col_n1_start: u32 = atlas.getOffset(x, y, z, n - 1, n - ty);
        var c0: Color3 = diffuse_texels[col1_start];
        var c1: Color3 = diffuse_texels[col_n1_start];

        if (TEST_EDGE_COLORING) {
            c0 = .new(1, 1, 0);
            c1 = .new(0, 1, 1);
        }

        diffuse_texels[col0_start] = c0;
        diffuse_texels[col_n0_start] = c1;
    }

    diffuse_texels[atlas.getOffset(x, y, z, 0, 0)] =
        diffuse_texels[atlas.getOffset(x, y, z, n - 1, n - 1)];

    diffuse_texels[atlas.getOffset(x, y, z, n, 0)] =
        diffuse_texels[atlas.getOffset(x, y, z, 1, n - 1)];

    diffuse_texels[atlas.getOffset(x, y, z, 0, n)] =
        diffuse_texels[atlas.getOffset(x, y, z, n - 1, 1)];

    diffuse_texels[atlas.getOffset(x, y, z, n, n)] =
        diffuse_texels[atlas.getOffset(x, y, z, 1, 1)];

    if (false) {
        diffuse_texels[atlas.getOffset(x, y, z, 3, 3)] = .new(1, 0, 0);
        diffuse_texels[atlas.getOffset(x, y, z, 4, 3)] = .new(0, 1, 0);
        diffuse_texels[atlas.getOffset(x, y, z, 5, 3)] = .new(0, 0, 1);
        diffuse_texels[atlas.getOffset(x, y, z, 3, 4)] = .new(1, 1, 0);
        diffuse_texels[atlas.getOffset(x, y, z, 4, 4)] = .new(0, 0, 0);
        diffuse_texels[atlas.getOffset(x, y, z, 5, 4)] = .new(1, 0, 1);
        diffuse_texels[atlas.getOffset(x, y, z, 3, 5)] = .new(0.5, 1, 0);
        diffuse_texels[atlas.getOffset(x, y, z, 4, 5)] = .new(1, 0.5, 1);
        diffuse_texels[atlas.getOffset(x, y, z, 5, 5)] = .new(0, 0.5, 1);
    }
}

pub fn computeLightPropagationWork(queue: shared.PlatformWorkQueuePtr, data: *anyopaque) callconv(.c) void {
    _ = queue;

    TimedBlock.beginFunction(@src(), .ComputeLightPropagation);
    defer TimedBlock.endFunction(@src(), .ComputeLightPropagation);

    const work: *LightingWork = @ptrCast(@alignCast(data));
    const solution: *LightingSolution = work.solution;
    const diffuse_atlas: *LightAtlas = work.diffuse_light_atlas;
    const specular_atlas: *LightAtlas = work.specular_light_atlas;

    // var series: random.Series = solution.series;
    const sample_point_entropy: u32 = work.sample_point_entropy;
    // const light_point_entropy: u32 = work.light_point_entropy;
    // solution.series = series;
    var entropy_index: u32 = sample_point_entropy;

    const x: u32 = work.voxel_x;
    const voxel_dimension: Vector3u = specular_atlas.voxel_dimension;
    const x_odd: u32 = (x & 1) ^ solution.frame_odd;

    var z: u32 = 0;
    while (z < voxel_dimension.z()) : (z += 1) {
        var y: u32 = 0;
        while (y < voxel_dimension.y()) : (y += 1) {
            _ = x_odd;
            const should_compute: bool = true;
            // const should_compute: bool = rue(x_odd ^ ((y & 1) ^ (z & 1))) != 0;
            if (should_compute) {
                const specular_tile: LightAtlasTexel =
                    specular_atlas.getTileClamped(@intCast(x), @intCast(y), @intCast(z), 0, 0);

                const voxel_center_position: Vector3 = Vector3.newU(x, y, z).plus(.splat(0.5));
                const box_center_position: Vector3 = solution.voxel_min_corner_hot.plus(
                    voxel_center_position.hadamardProduct(solution.voxel_cell_dimension),
                );

                // if (false) {
                //     if (isInDebugVoxDim(x, hot_dimension) and
                //         isInDebugVoxDim(y, hot_dimension) and
                //         isInDebugVoxDim(z, hot_dimension))
                //     {
                //         const box_radius: Vector3 = Vector3.new(1, 1, 1).scaledTo(0.1);
                //         pushDebugBox(
                //             solution,
                //             box_center_position.minus(box_radius),
                //             box_center_position.plus(box_radius),
                //             .new(1, 1, 1, 1),
                //         );
                //     }
                // }

                if (TEST_SPHERE) {
                    testSphere(solution, specular_atlas, specular_tile, box_center_position);
                } else {
                    fullCast(work, specular_tile, box_center_position, entropy_index);
                }

                const diffuse_tile: LightAtlasTexel =
                    diffuse_atlas.getTileClamped(@intCast(x), @intCast(y), @intCast(z), 0, 0);

                var ty: u32 = 1;
                while (ty < (diffuse_atlas.tile_dimension.y() - 1)) : (ty += 1) {
                    const diffuse_texel: LightAtlasTexel = diffuse_atlas.getOffsetFromTexel(diffuse_tile, 1, ty);
                    const dest_color: [*]align(1) V3_4x = @ptrCast(diffuse_texel.value);

                    var tx4: u32 = 0;
                    while (tx4 < ((diffuse_atlas.tile_dimension.x() - 2) / 4)) : (tx4 += 1) {
                        var light_color: V3_4x = .splat(@splat(0));
                        const weights: *DiffuseWeightMap = &solution.diffuse_weight_map[ty - 1][tx4];

                        var sy: u32 = 0;
                        while (sy < (specular_atlas.tile_dimension.y() - 2)) : (sy += 1) {
                            const specular_texel: LightAtlasTexel =
                                specular_atlas.getOffsetFromTexel(specular_tile, 1, sy + 1);

                            const texel_value: [*]align(1) F32_4x = @ptrCast(specular_texel.value);
                            const s0: F32_4x = simd.loadF32_4x(texel_value + 0);
                            const s1: F32_4x = simd.loadF32_4x(texel_value + 1);
                            const s2: F32_4x = simd.loadF32_4x(texel_value + 2);

                            const s3: F32_4x = simd.loadF32_4x(texel_value + 3);
                            const s4: F32_4x = simd.loadF32_4x(texel_value + 4);
                            const s5: F32_4x = simd.loadF32_4x(texel_value + 5);

                            light_color.x += weights.weights[sy][0] * simd.broadcast4x(s0, 0);
                            light_color.y += weights.weights[sy][0] * simd.broadcast4x(s0, 1);
                            light_color.z += weights.weights[sy][0] * simd.broadcast4x(s0, 2);

                            light_color.x += weights.weights[sy][1] * simd.broadcast4x(s0, 3);
                            light_color.y += weights.weights[sy][1] * simd.broadcast4x(s1, 0);
                            light_color.z += weights.weights[sy][1] * simd.broadcast4x(s1, 1);

                            light_color.x += weights.weights[sy][2] * simd.broadcast4x(s1, 2);
                            light_color.y += weights.weights[sy][2] * simd.broadcast4x(s1, 3);
                            light_color.z += weights.weights[sy][2] * simd.broadcast4x(s2, 0);

                            light_color.x += weights.weights[sy][3] * simd.broadcast4x(s2, 1);
                            light_color.y += weights.weights[sy][3] * simd.broadcast4x(s2, 2);
                            light_color.z += weights.weights[sy][3] * simd.broadcast4x(s2, 3);

                            light_color.x += weights.weights[sy][4] * simd.broadcast4x(s3, 0);
                            light_color.y += weights.weights[sy][4] * simd.broadcast4x(s3, 1);
                            light_color.z += weights.weights[sy][4] * simd.broadcast4x(s3, 2);

                            light_color.x += weights.weights[sy][5] * simd.broadcast4x(s3, 3);
                            light_color.y += weights.weights[sy][5] * simd.broadcast4x(s4, 0);
                            light_color.z += weights.weights[sy][5] * simd.broadcast4x(s4, 1);

                            light_color.x += weights.weights[sy][6] * simd.broadcast4x(s4, 2);
                            light_color.y += weights.weights[sy][6] * simd.broadcast4x(s4, 3);
                            light_color.z += weights.weights[sy][6] * simd.broadcast4x(s5, 0);

                            light_color.x += weights.weights[sy][7] * simd.broadcast4x(s5, 1);
                            light_color.y += weights.weights[sy][7] * simd.broadcast4x(s5, 2);
                            light_color.z += weights.weights[sy][7] * simd.broadcast4x(s5, 3);
                        }

                        light_color = light_color.transpose();

                        dest_color[tx4] = light_color;
                    }
                }

                fillLightAtlasBorder(diffuse_atlas, x, y, z);
                fillLightAtlasBorder(specular_atlas, x, y, z);

                // TODO: Check this as a source of entropy.
                entropy_index +%= 234987;
            }
        }
    }
}

fn splitBox(
    solution: *LightingSolution,
    parent_box: *LightingBox,
    source_count_in: u16,
    source: [*]u16,
    dest: [*]u16,
    dimension_index_in: u32,
) void {
    var source_count: u16 = source_count_in;
    var dimension_index: u32 = dimension_index_in;
    var actually_split: bool = false;

    if (source_count > 4) {
        var attempt: u32 = 0;
        while (attempt < 3) : (attempt += 1) {
            var next_dimension_index: u32 = 0;

            // One-plane case (k-d-tree-like).
            var class_direction: Vector3 = .zero();
            class_direction.setValueAt(dimension_index, 1.0);
            const class_distance: f32 = class_direction.dotProduct(parent_box.position);

            var count_a: u16 = 0;
            var count_b: u16 = 0;
            var bounds_a: Rectangle3 = Rectangle3.invertedInfinity();
            var bounds_b: Rectangle3 = Rectangle3.invertedInfinity();
            var reflection_color_a: Color3 = .zero();
            var reflection_color_b: Color3 = .zero();

            var source_index: u16 = 0;
            while (source_index < source_count) : (source_index += 1) {
                const box_reference: u16 = source[source_index];
                const box: *LightingBox = @ptrCast(solution.boxes + box_reference);

                var box_rect: Rectangle3 = Rectangle3.fromCenterHalfDimension(box.position, box.radius);
                if (class_direction.dotProduct(box.position) < class_distance) {
                    dest[count_a] = box_reference;
                    bounds_a = bounds_a.getUnionWith(&box_rect);
                    reflection_color_a = reflection_color_a.plus(box.reflection_color);
                    count_a += 1;
                } else {
                    dest[(source_count - 1) - count_b] = box_reference;
                    bounds_b = bounds_b.getUnionWith(&box_rect);
                    reflection_color_b = reflection_color_b.plus(box.reflection_color);
                    count_b += 1;
                }
            }

            next_dimension_index = @mod(dimension_index + 1, 3);

            if (count_a > 0 and count_b > 0) {
                const child_box_a_at: u16 = addBoxStorage(solution);
                var child_box_a: *LightingBox = @ptrCast(solution.boxes + child_box_a_at);
                child_box_a.position = bounds_a.getCenter();
                child_box_a.radius = bounds_a.getRadius();
                child_box_a.reflection_color = reflection_color_a.scaledTo(1 / @as(f32, @floatFromInt(count_a)));
                splitBox(solution, child_box_a, count_a, dest, source, next_dimension_index);

                const child_box_b_at: u16 = addBoxStorage(solution);
                var child_box_b: *LightingBox = @ptrCast(solution.boxes + child_box_b_at);
                child_box_b.position = bounds_b.getCenter();
                child_box_b.radius = bounds_b.getRadius();
                child_box_b.reflection_color = reflection_color_b.scaledTo(1 / @as(f32, @floatFromInt(count_b)));
                splitBox(solution, child_box_b, count_b, dest + count_a, source, next_dimension_index);

                source_count = 2;
                source[0] = child_box_a_at;
                source[1] = child_box_b_at;
                actually_split = true;
                break;
            }

            dimension_index = next_dimension_index;
        }
    }

    if (actually_split) {
        parent_box.is_light_is_leaf_container &= ~@backingInt(LightingBoxFlag.IsLeafContainer);
    } else {
        parent_box.is_light_is_leaf_container |= @backingInt(LightingBoxFlag.IsLeafContainer);
    }

    parent_box.child_count = @intCast(source_count);
    parent_box.first_child_index = addBoxReferences(solution, source_count, source);
}

fn calculateReflectionColor(solution: *LightingSolution, root_box: *LightingBox) void {
    var reflection_color: Color3 = .zero();

    if (root_box.child_count > 0) {
        var source_index: u32 = root_box.first_child_index;
        while (source_index < (root_box.first_child_index + root_box.child_count)) : (source_index += 1) {
            const box: *LightingBox = getBox(solution, source_index);

            reflection_color = reflection_color.plus(box.reflection_color);
        }

        reflection_color = reflection_color.scaledTo(1 / @as(f32, @floatFromInt(root_box.child_count)));
    }

    root_box.reflection_color = reflection_color;
}

pub fn buildSpatialPartitionForLighting(solution: *LightingSolution) void {
    TimedBlock.beginFunction(@src(), .BuildSpatialPartitionForLighting);
    defer TimedBlock.endFunction(@src(), .BuildSpatialPartitionForLighting);

    const actual_box_count: u16 = solution.box_count;
    const actual_light_count: u16 = 0;

    var occluder_bounds: Rectangle3 = Rectangle3.invertedInfinity();
    var light_bounds: Rectangle3 = Rectangle3.invertedInfinity();
    var box_index: u16 = 0;
    while (box_index < actual_box_count) : (box_index += 1) {
        const box: *LightingBox = @ptrCast(solution.boxes + box_index);
        solution.scratch_a[box_index] = box_index;
        var box_rect: Rectangle3 = Rectangle3.fromCenterHalfDimension(box.position, box.radius);
        occluder_bounds = occluder_bounds.getUnionWith(&box_rect);
    }

    solution.root_box_index = addBoxReference(solution, addBoxStorage(solution));
    const root_box: *LightingBox = getBox(solution, solution.root_box_index);
    root_box.position = occluder_bounds.getCenter();
    root_box.radius = occluder_bounds.getRadius();

    solution.root_light_box_index = addBoxReference(solution, addBoxStorage(solution));
    const root_light_box: *LightingBox = getBox(solution, solution.root_light_box_index);
    root_light_box.position = light_bounds.getCenter();
    root_light_box.radius = light_bounds.getRadius();

    splitBox(solution, root_box, actual_box_count, &solution.scratch_a, &solution.scratch_b, 0);
    splitBox(solution, root_light_box, actual_light_count, &solution.scratch_c, &solution.scratch_b, 0);

    calculateReflectionColor(solution, root_box);
    calculateReflectionColor(solution, root_light_box);
}

fn irradiancePack(light_intensity_in: Color3) u32 {
    var light_intensity: Color3 = light_intensity_in.plus(.splat(LIGHT_FLOOR_VALUE));
    if (light_intensity.r() < 0) _ = light_intensity.setR(0);
    if (light_intensity.g() < 0) _ = light_intensity.setG(0);
    if (light_intensity.b() < 0) _ = light_intensity.setB(0);

    var result: u32 = 0;
    const max_value: f32 = @max(light_intensity.r(), @max(light_intensity.g(), light_intensity.b()));

    if (max_value > 0) {
        const inverse_max_value: f32 = 1.0 / max_value;
        const alpha: f32 = math.clampf01(max_value / MAX_LIGHT_INTENSITY);

        result = Color.new(
            inverse_max_value * light_intensity.r(),
            inverse_max_value * light_intensity.g(),
            inverse_max_value * light_intensity.b(),
            alpha,
        ).scaledTo(65535).packColorBGRA();
    }

    return result;
}

fn binormalToNormal(normal: Vector3) Vector3 {
    const result: Vector3 = normal.scaledTo(0.5).plus(.splat(0.5));
    return result;
}

fn buildDiffuseLightMaps(
    solution: *LightingSolution,
    diffuse_atlas: *LightAtlas,
    specular_atlas: *LightAtlas,
) void {
    var ty: u32 = 1;
    while (ty < (diffuse_atlas.tile_dimension.y() - 1)) : (ty += 1) {
        var tx: u32 = 1;
        while (tx < (diffuse_atlas.tile_dimension.x() - 1)) : (tx += 1) {
            const outgoing: Vector3 = math.directionFromTxTy(diffuse_atlas.oxy_coefficient, tx, ty);

            var sy: u32 = 0;
            while (sy < (specular_atlas.tile_dimension.y() - 2)) : (sy += 1) {
                var sx: u32 = 0;
                while (sx < (specular_atlas.tile_dimension.x() - 2)) : (sx += 1) {
                    const incoming: Vector3 = math.directionFromTxTy(specular_atlas.oxy_coefficient, sx + 1, sy + 1);
                    var weight: f32 = math.clampf01(outgoing.dotProduct(incoming));

                    // TODO: Empirically, we need some removal of energy here, which seems like a bug.
                    // We need to find out if it is or not!
                    // weight *= 0.975;
                    weight *= 0.75;

                    const weights: *DiffuseWeightMap = &solution.diffuse_weight_map[ty - 1][(tx - 1) / 4];
                    var temp: [4]f32 = weights.weights[sy][sx];
                    temp[@mod(tx - 1, 4)] = weight;
                    weights.weights[sy][sx] = temp;
                }
            }
        }
    }
}

fn updateVoxel(
    atlas: *LightAtlas,
    tile: LightAtlasTexel,
    t_offset: Vector2u,
    t_update_blend: f32,
    light_color: Color3,
    light_depth: f32,
) void {
    _ = light_depth;

    const texel: LightAtlasTexel = atlas.getOffsetFromTexelV2(tile, t_offset);
    texel.value[0] = texel.value[0].lerp(light_color, t_update_blend);
}

fn testSphere(
    solution: *LightingSolution,
    specular_atlas: *LightAtlas,
    tile: LightAtlasTexel,
    box_center_position: Vector3,
) void {
    const light_position: Vector3 = solution.debug_light_position;
    const light_falloff_rate: f32 = 0.1;
    const light_intensity: f32 = 0.1 * MAX_LIGHT_INTENSITY;
    const light_color: Color3 = .new(1, 1, 1);

    var ty: u32 = 1;
    while (ty < (specular_atlas.tile_dimension.y() - 1)) : (ty += 1) {
        var tx: u32 = 1;
        while (tx < (specular_atlas.tile_dimension.x() - 1)) : (tx += 1) {
            var light_c: Color3 = .zero();
            const sample_direction: Vector3 = math.directionFromTxTy(specular_atlas.oxy_coefficient, tx, ty);

            if (true) {
                var light_normal: Vector3 = light_position.minus(box_center_position);
                const light_distance: f32 = light_normal.length();
                light_normal = light_normal.normalizeOrZero();

                var light_alpha: f32 = light_intensity - light_falloff_rate * light_distance;
                light_alpha = math.clampf01(light_alpha);

                light_c = light_color.scaledTo(
                    light_alpha * math.clampf01(light_normal.dotProduct(sample_direction)),
                );
            } else {
                light_c = .new(
                    if (sample_direction.x() > 0) 0.1 else 0.01,
                    if (sample_direction.y() > 0) 0.1 else 0.01,
                    if (sample_direction.z() > 0) 0.1 else 0.01,
                );
            }

            specular_atlas.getOffsetFromTexel(tile, .new(tx, ty)).value = light_c;
        }
    }
}

fn hasLight(cell: *LightAtlasTexel) bool {
    return cell.light_color[0].r() != 0 or
        cell.light_color[0].g() != 0 or
        cell.light_color[0].b() != 0;
}

fn isInDebugVoxDim(v: u32, hot_dimension: u32) bool {
    return v >= (hot_dimension / 2 - hot_dimension / 6) and v <= ((hot_dimension / 2) + hot_dimension / 6);
}

pub fn initLighting(solution: *LightingSolution, arena: *MemoryArena, fundamental_unit: f32) void {
    solution.series = .seed(1234, null, null, null);
    solution.sampling_spheres = &sampling_spheres.light_sampling_sphere_table;
    // TODO: We could probably just get rid of this if we want to, actually - the per-frame arena could just push
    // the LightingWork at that time.
    solution.works = arena.pushArray(MAX_LIGHT_LOOKUP_VOXEL_DIM, LightingWork, .aligned(64, false), @src());
    solution.voxel_cell_dimension = .splat(fundamental_unit);
    solution.inverse_voxel_cell_dimension = solution.voxel_cell_dimension.divideFByMe(1);

    solution.update_debug_lines = true;
}

pub fn beginLightingComputation(
    solution: *LightingSolution,
    group: *RenderGroup,
    world: *World,
    sim_origin_position: WorldPosition,
    origin_position_in: WorldPosition,
    enable_lighting: bool,
) void {
    var origin_position: WorldPosition = origin_position_in;

    solution.lighting_enabled = enable_lighting;
    if (solution.lighting_enabled) {
        var voxel_camera_offset: Vector3i =
            solution.inverse_voxel_cell_dimension.hadamardProduct(origin_position.offset).roundToI32();
        _ = voxel_camera_offset.setY(voxel_camera_offset.y() + 2);
        const camera_offset: Vector3 = solution.voxel_cell_dimension.hadamardProduct(.fromV3i(voxel_camera_offset));
        origin_position.offset = .new(0, 0, 0);

        var delta_voxel: Vector3i = voxel_camera_offset.minus(solution.voxel_camera_offset);
        solution.voxel_camera_offset = voxel_camera_offset;

        const center_moved: bool = !world_mod.areInSameChunk(world, &solution.last_origin_position, &origin_position);
        if (center_moved) {
            const voxel_cells_per_chunk: Vector3i = .new(
                intrinsics.roundReal32ToInt32(world.chunk_dimension_in_meters.x() / solution.voxel_cell_dimension.x()),
                intrinsics.roundReal32ToInt32(world.chunk_dimension_in_meters.y() / solution.voxel_cell_dimension.y()),
                intrinsics.roundReal32ToInt32(world.chunk_dimension_in_meters.z() / solution.voxel_cell_dimension.z()),
            );

            const delta_chunk: Vector3i = .new(
                origin_position.chunk_x - solution.last_origin_position.chunk_x,
                origin_position.chunk_y - solution.last_origin_position.chunk_y,
                origin_position.chunk_z - solution.last_origin_position.chunk_z,
            );
            delta_voxel = delta_voxel.plus(voxel_cells_per_chunk.hadamardProduct(delta_chunk));
        }
        solution.last_origin_position = origin_position;

        if (delta_voxel.x() != 0 or delta_voxel.y() != 0 or delta_voxel.y() != 0) {
            const commands: *RenderCommands = group.commands;
            commands.diffuse_light_atlas.blockCopy(delta_voxel);
            commands.specular_light_atlas.blockCopy(delta_voxel);
        }

        const hot_cell_count: Vector3u = group.commands.diffuse_light_atlas.voxel_dimension;

        const hot_dimension: Vector3 = Vector3.fromV3u(hot_cell_count).hadamardProduct(solution.voxel_cell_dimension);
        const inverse_hot_dimension: Vector3 = hot_dimension.divideFByMe(1);

        solution.voxel_min_corner_hot = world_mod.subtractPositions(world, &origin_position, &sim_origin_position)
            .plus(camera_offset)
            .minus(hot_dimension.scaledTo(0.5));
        const hot_voxel_rect: Rectangle3 = .fromMinDimension(solution.voxel_min_corner_hot, hot_dimension);

        if (false) {
            group.pushVolumeOutline(hot_voxel_rect, .new(0, 1, 1, 1), 0.1);
        }

        group.setLightBounds(hot_voxel_rect.min, inverse_hot_dimension);
        group.enableLighting(hot_voxel_rect);
    }
}

pub fn internalLightingCore(
    solution: *LightingSolution,
    specular_atlas: *LightAtlas,
    diffuse_atlas: *LightAtlas,
    opt_lighting_queue: ?*shared.PlatformWorkQueue,
) u32 {
    if (light_box_dump_trigger) {
        debug.dumpData("debug/source_lighting.dump", @sizeOf(LightingSolution), solution);
        debug.dumpData("debug/source_lightboxes.dump", solution.box_count * @sizeOf(LightingBox), solution.boxes);
        debug.dumpData("debug/source_specatlas.dump", specular_atlas.getAtlasSize(), specular_atlas.getTexels());
        debug.dumpData("debug/source_diffuseatlas.dump", diffuse_atlas.getAtlasSize(), diffuse_atlas.getTexels());
    }

    buildSpatialPartitionForLighting(solution);

    const work_count: u32 = specular_atlas.voxel_dimension.x();
    var work_index: u32 = 0;
    while (work_index < work_count) : (work_index += 1) {
        const work = &solution.works[work_index];
        // TODO: This assertion fails when running from inside the lighting profiler.
        // std.debug.assert((@intFromPtr(work) & 63) == 0);
        memory.zeroStruct(LightingWork, work);

        work.solution = solution;
        work.diffuse_light_atlas = diffuse_atlas;
        work.specular_light_atlas = diffuse_atlas;
        work.voxel_x = work_index;
        work.sample_point_entropy = solution.series.randomInt();
        work.light_point_entropy = solution.series.randomInt();

        if (opt_lighting_queue) |lighting_queue| {
            shared.platform.addQueueEntry(lighting_queue, &computeLightPropagationWork, work);
        } else {
            computeLightPropagationWork(undefined, work);
        }
    }
    if (opt_lighting_queue) |lighting_queue| {
        shared.platform.completeAllQueuedWork(lighting_queue);
    }

    if (light_box_dump_trigger) {
        debug.dumpData("debug/result_specatlas.dump", specular_atlas.getAtlasSize(), specular_atlas.getTexels());
        debug.dumpData("debug/result_diffuseatlas.dump", diffuse_atlas.getAtlasSize(), diffuse_atlas.getTexels());
    }

    return work_count;
}

pub fn endLightingComputation(
    solution: *LightingSolution,
    group: *RenderGroup,
    lighting_queue: *shared.PlatformWorkQueue,
) void {
    TimedBlock.beginFunction(@src(), .EndLightingComputation);
    defer TimedBlock.endFunction(@src(), .EndLightingComputation);

    if (solution.lighting_enabled) {
        const diffuse_atlas: *LightAtlas = &group.commands.diffuse_light_atlas;
        const specular_atlas: *LightAtlas = &group.commands.specular_light_atlas;

        // TODO: Figure out where to cache this.
        buildDiffuseLightMaps(solution, diffuse_atlas, specular_atlas);

        if (solution.update_debug_lines) {
            solution.debug_line_count = 0;
        }
        solution.box_reference_count = 0;
        solution.box_count = @intCast(group.commands.light_occluder_count);
        solution.boxes = group.commands.light_occluders;
        // solution.point_count = group.light_point_index;

        // From the linear blend coeeficient t_irradiance_preservation between the two successive frames of irradiance data,
        // we "derive" two coefficients, one for the multiplication at the end that renormalizes, and one for the new ray
        // contributions. This is to avoid pre-multiplying the existing probes in a first pass.
        solution.t_update_blend = 8.0 / 60.0;

        // When doing long-term accumulation for testing, we turn off the linear blend and instead just set the
        // coefficients for long-term averaging.
        if (solution.accumulating) {
            if (solution.accumulation_count < LIGHT_TEST_ACCUMULATION_COUNT) {
                solution.t_update_blend = 1.0 / @as(f32, @floatFromInt(LIGHT_TEST_ACCUMULATION_COUNT));
            } else {
                solution.t_update_blend = 0;
            }
        }

        const work_count: u32 = internalLightingCore(solution, specular_atlas, diffuse_atlas, lighting_queue);

        var total_casts_initiated: u32 = 0;
        var total_partitions_tested: u32 = 0;
        var total_partition_leaves_used: u32 = 0;
        var total_leaves_tested: u32 = 0;

        var work_index: u32 = 0;
        while (work_index < work_count) : (work_index += 1) {
            const work = &solution.works[work_index];
            total_casts_initiated += work.total_casts_initiated;
            total_partitions_tested += work.total_partitions_tested;
            total_partition_leaves_used += work.total_partition_leaves_used;
            total_leaves_tested += work.total_leaves_tested;
        }

        var partitions_per_cast: f32 =
            @floatCast(@as(f64, @floatFromInt(total_partitions_tested)) / @as(f64, @floatFromInt(total_casts_initiated)));
        var leaves_per_cast: f32 =
            @floatCast(@as(f64, @floatFromInt(total_leaves_tested)) / @as(f64, @floatFromInt(total_casts_initiated)));
        var partitions_per_leaf: f32 =
            @floatCast(@as(f64, @floatFromInt(total_partitions_tested)) / @as(f64, @floatFromInt(total_leaves_tested)));
        var rays_per_probe: u32 = 4 * solution.sampling_spheres[0].sample_direction.len;

        DebugInterface.debugBeginDataBlock(@src(), "Lighting");
        {
            DebugInterface.debugUIHUD(@src(), .Lighting);
            DebugInterface.debugValue(@src(), &global_config.Lighting_ShowProbes, "Lighting_ShowProbes");

            DebugInterface.debugValue(@src(), &solution.box_count, "BoxCount");

            DebugInterface.debugValue(@src(), &total_casts_initiated, "TotalCastsInitiated");
            DebugInterface.debugValue(@src(), &total_partitions_tested, "TotalPartitionsTested");
            DebugInterface.debugValue(@src(), &total_partition_leaves_used, "TotalPartitionLeavesUsed");
            DebugInterface.debugValue(@src(), &total_leaves_tested, "TotalLeavesTested");
            DebugInterface.debugValue(@src(), &partitions_per_cast, "PartitionsPerCast");
            DebugInterface.debugValue(@src(), &leaves_per_cast, "LeavesPerCast");
            DebugInterface.debugValue(@src(), &partitions_per_leaf, "PartitionsPerLeaf");
            DebugInterface.debugValue(@src(), &rays_per_probe, "RaysPerProbe");
        }
        DebugInterface.debugEndDataBlock(@src());

        const white_texture: RendererTexture = group.white_texture;

        if (false) {
            var sphere_index: u32 = 0;
            while (sphere_index < LIGHT_SAMPLING_SPHERE_COUNT) : (sphere_index += 1) {
                var bundle_index: u32 = 0;
                while (bundle_index < LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE) : (bundle_index += 1) {
                    var ray_index: u32 = 0;
                    while (ray_index < 4) : (ray_index += 1) {
                        const radius: Vector3 = .new(0.01, 0.01, 0.01);
                        var position: Vector3 =
                            solution.sampling_spheres[sphere_index].sample_direction[bundle_index].getComponent(ray_index);

                        _ = position.setZ(position.z() + 3);

                        group.pushCube(
                            white_texture,
                            position,
                            radius,
                            handmade.getDebugColor4(4 * bundle_index + ray_index, null),
                            null,
                            null,
                            null,
                        );
                    }
                }
            }
        }

        _ = group.getCurrentQuads(solution.debug_line_count, group.white_texture);
        var debug_line_index: u32 = 0;
        while (debug_line_index < solution.debug_line_count) : (debug_line_index += 1) {
            const line: *DebugLine = &solution.debug_lines[debug_line_index];

            group.pushLineSegment(white_texture, line.from_position, line.color, line.to_position, line.color, 0.01);
        }

        solution.frame_odd = solution.frame_odd ^ 1;
    }
}
