const std = @import("std");
const shared = @import("shared");
const math = shared.math;
const simd = shared.simd;
const random = shared.random;
const lighting = shared.lighting;
const light_atlas = shared.light_atlas;
const sampling_spheres = shared.sampling_spheres;

const LIGHT_LOOKUP_VOXEL_DIM_X = lighting.LIGHT_LOOKUP_VOXEL_DIM_X;
const LIGHT_LOOKUP_VOXEL_DIM_Y = lighting.LIGHT_LOOKUP_VOXEL_DIM_Y;
const LIGHT_LOOKUP_VOXEL_DIM_Z = lighting.LIGHT_LOOKUP_VOXEL_DIM_Z;

const LIGHT_SAMPLING_SPHERE_COUNT = sampling_spheres.LIGHT_SAMPLING_SPHERE_COUNT;
const LIGHT_SAMPLING_SPHERE_MASK = sampling_spheres.LIGHT_SAMPLING_SPHERE_MASK;
const LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE = sampling_spheres.LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE;
const LIGHT_SAMPLING_TOTAL_RAYS_PER_SPHERE = sampling_spheres.LIGHT_SAMPLING_TOTAL_RAYS_PER_SPHERE;

// Types.
const Vector3 = math.Vector3;
const Vector3u = math.Vector3u;
const Vector2u = math.Vector2u;
const V3_4x = simd.V3_4x;
const LightingSolution = lighting.LightingSolution;
const LightingWork = lighting.LightingWork;
const LightingBox = lighting.LightingBox;
const LightAtlas = light_atlas.LightAtlas;
const LightAtlasTexel = light_atlas.LightAtlasTexel;
const LightSamplingSphere = sampling_spheres.LightSamplingSphere;

fn testRaycast(solution: *LightingSolution, specular_atlas: *LightAtlas, diffuse_atlas: *LightAtlas) void {
    lighting.buildSpatialPartitionForLighting(solution);

    var work: LightingWork = .{
        .solution = solution,
        .commands = undefined,
        .voxel_x = 0,
        .sample_point_entropy = 0,
        .light_point_entropy = 0,
    };

    const specular_texel: LightAtlasTexel = specular_atlas.getTileClamped(0, 0, 0, 0, 0);
    const debugging: bool = false;

    var entropy_index: u32 = 0;
    while (entropy_index < (4 * 65536)) : (entropy_index += 1) {
        const direction_sample_index: u32 = entropy_index & LIGHT_SAMPLING_SPHERE_MASK;
        std.debug.assert(direction_sample_index < LIGHT_SAMPLING_SPHERE_COUNT);

        const sampling_sphere: *LightSamplingSphere = &solution.sampling_spheres[direction_sample_index];

        var ray_bundle_index: u32 = 0;
        while (ray_bundle_index < LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE) : (ray_bundle_index += 1) {
            const ray_direction: V3_4x = sampling_sphere.sample_direction[ray_bundle_index];
            const ray_origin: V3_4x = .splat(@splat(0));

            lighting.raycast(&work, ray_origin, ray_direction, diffuse_atlas, specular_atlas, specular_texel, debugging);
        }
    }
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    const fundamental_unit: f32 = 1.4;
    var solution: LightingSolution = .{
        .t_update_blend = 8.0 / 60.0,
        .series = .seed(1234, null, null, null),
        .sampling_spheres = &sampling_spheres.light_sampling_sphere_table,
        .voxel_cell_dimension = .splat(fundamental_unit),
        .root_box_index = 0,
        .root_light_box_index = 0,
        .debug_box_draw_depth = 0,
        .update_debug_lines = false,
        .debug_probe_index = 0,
        .debug_line_count = 0,
        .lighting_enabled = false,
        .voxel_camera_offset = .zero(),
        .voxel_min_corner_hot = .zero(),
        .inverse_voxel_cell_dimension = .zero(),
        .diffuse_weight_map = undefined,
        .debug_light_position = .zero(),
        .last_origin_position = .zero(),
    };
    solution.inverse_voxel_cell_dimension = solution.voxel_cell_dimension.divideFByMe(1);

    const LIGHT_COLOR_LOOKUP_SQUARE_DIM = 8 + 2;
    const light_atlas_voxel_dim: Vector3u = .new(
        LIGHT_LOOKUP_VOXEL_DIM_X,
        LIGHT_LOOKUP_VOXEL_DIM_Y,
        LIGHT_LOOKUP_VOXEL_DIM_Z,
    );
    const light_atlas_tile_dim: Vector2u = .new(LIGHT_COLOR_LOOKUP_SQUARE_DIM, LIGHT_COLOR_LOOKUP_SQUARE_DIM);

    var specular_atlas: LightAtlas = .new(light_atlas_voxel_dim, light_atlas_tile_dim);
    specular_atlas.setTexels(@ptrCast(try allocator.alloc(u8, specular_atlas.getAtlasSize())));

    var diffuse_atlas: LightAtlas = .new(light_atlas_voxel_dim, light_atlas_tile_dim);
    diffuse_atlas.setTexels(@ptrCast(try allocator.alloc(u8, diffuse_atlas.getAtlasSize())));

    if (args.len == 2) {
        const dump_name: []const u8 = args[1];

        if (std.Io.Dir.cwd().openFile(init.io, dump_name, .{})) |file| {
            defer file.close(init.io);

            var file_reader = file.reader(init.io, &.{});
            const contents = file_reader.interface.allocRemaining(allocator, .limited(std.math.maxInt(u32))) catch "";

            const box_count: u16 = @intCast(contents.len / @sizeOf(LightingBox));
            solution.box_reference_count = 0;
            solution.box_count = box_count;
            solution.boxes = @ptrCast(try allocator.alloc(LightingBox, 4 * box_count));
            @memcpy(solution.boxes, @as([*]LightingBox, @ptrCast(@alignCast(@constCast(contents))))[0..box_count]);

            testRaycast(&solution, &specular_atlas, &diffuse_atlas);
        } else |err| {
            std.log.err("Unable to open dump {s} for reading. {s}", .{ dump_name, @errorName(err) });
        }
    } else {
        std.log.err("Usage: {s} <light box .dump file>", .{args[0]});
    }
}
