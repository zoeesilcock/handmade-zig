const std = @import("std");
const shared = @import("shared");
const math = shared.math;
const simd = shared.simd;
const memory = shared.memory;
const random = shared.random;
const lighting = shared.lighting;
const light_atlas = shared.light_atlas;
const sampling_spheres = shared.sampling_spheres;

const LIGHT_LOOKUP_VOXEL_DIM_X = lighting.LIGHT_LOOKUP_VOXEL_DIM_X;
const LIGHT_LOOKUP_VOXEL_DIM_Y = lighting.LIGHT_LOOKUP_VOXEL_DIM_Y;
const LIGHT_LOOKUP_VOXEL_DIM_Z = lighting.LIGHT_LOOKUP_VOXEL_DIM_Z;
const MAX_LIGHT_LOOKUP_VOXEL_DIM = lighting.MAX_LIGHT_LOOKUP_VOXEL_DIM;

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
const Buffer = shared.types.Buffer;

fn testRaycast(solution: *LightingSolution, specular_atlas: *LightAtlas, diffuse_atlas: *LightAtlas) void {
    lighting.buildSpatialPartitionForLighting(solution);

    // const specular_texel: LightAtlasTexel = specular_atlas.getTileClamped(0, 0, 0, 0, 0);

    const work_count: u32 = specular_atlas.voxel_dimension.x();
    var work_index: u32 = 0;
    while (work_index < work_count) : (work_index += 1) {
        const work = &solution.works[work_index];
        std.debug.assert((@intFromPtr(work) & 63) == 0);
        memory.zeroStruct(LightingWork, work);

        work.solution = solution;
        work.voxel_x = work_index;
        work.specular_light_atlas = specular_atlas;
        work.diffuse_light_atlas = diffuse_atlas;
        work.sample_point_entropy = solution.series.randomInt();
        work.light_point_entropy = solution.series.randomInt();

        lighting.computeLightPropagationWork(undefined, work);
    }
}

fn loadEntireFile(file_name: []const u8, extra_size: usize, io: std.Io, allocator: std.mem.Allocator, T: type) !Buffer {
    var result: Buffer = .{};

    if (std.Io.Dir.cwd().openFile(io, file_name, .{})) |file| {
        defer file.close(io);

        var file_reader = file.reader(io, &.{});
        const contents = file_reader.interface.allocRemaining(allocator, .limited(std.math.maxInt(u32))) catch "";
        result.count = contents.len;
        result.data = @ptrCast(try allocator.alignedAlloc(u8, .fromByteUnits(@alignOf(T)), contents.len + extra_size));
        @memcpy(result.data, contents);
    } else |err| {
        std.log.err("Unable to open dump {s} for reading. {s}", .{ file_name, @errorName(err) });
    }

    return result;
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    if (args.len == 1) {
        const source_lighting: Buffer = try loadEntireFile(
            "debug/source_lighting.dump",
            0,
            init.io,
            allocator,
            LightingSolution,
        );
        const source_lightboxes: Buffer = try loadEntireFile("debug/source_lightboxes.dump", 1 << 20, init.io, allocator, LightingBox);
        const source_specular_atlas: Buffer = try loadEntireFile("debug/source_specatlas.dump", 0, init.io, allocator, LightAtlas);
        const source_diffuse_atlas: Buffer = try loadEntireFile("debug/source_diffuseatlas.dump", 0, init.io, allocator, LightAtlas);
        const result_specular_atlas: Buffer = try loadEntireFile("debug/result_specatlas.dump", 0, init.io, allocator, f32);
        const result_diffuse_atlas: Buffer = try loadEntireFile("debug/result_diffuseatlas.dump", 0, init.io, allocator, f32);

        if (source_lighting.count > 0 and
            source_lightboxes.count > 0 and
            source_specular_atlas.count > 0 and
            source_diffuse_atlas.count > 0 and
            result_specular_atlas.count > 0 and
            result_diffuse_atlas.count > 0)
        {
            var solution: *LightingSolution = @ptrCast(@alignCast(source_lighting.data));
            solution.sampling_spheres = &sampling_spheres.light_sampling_sphere_table;

            solution.works = @ptrCast(try allocator.alignedAlloc(LightingWork, .fromByteUnits(64), MAX_LIGHT_LOOKUP_VOXEL_DIM));
            solution.boxes = @ptrCast(@alignCast(source_lightboxes.data));

            const LIGHT_COLOR_LOOKUP_SQUARE_DIM = 8 + 2;
            const light_atlas_voxel_dim: Vector3u = .new(
                LIGHT_LOOKUP_VOXEL_DIM_X,
                LIGHT_LOOKUP_VOXEL_DIM_Y,
                LIGHT_LOOKUP_VOXEL_DIM_Z,
            );
            const light_atlas_tile_dim: Vector2u = .new(LIGHT_COLOR_LOOKUP_SQUARE_DIM, LIGHT_COLOR_LOOKUP_SQUARE_DIM);
            var specular_atlas: LightAtlas = .new(light_atlas_voxel_dim, light_atlas_tile_dim);
            var diffuse_atlas: LightAtlas = .new(light_atlas_voxel_dim, light_atlas_tile_dim);

            specular_atlas.setTexels(source_specular_atlas.data);
            diffuse_atlas.setTexels(source_diffuse_atlas.data);

            _ = lighting.internalLightingCore(solution, &specular_atlas, &diffuse_atlas, null);
            // testRaycast(solution, &specular_atlas, &diffuse_atlas);

            var expected_texels: [*]f32 = @ptrCast(@alignCast(result_specular_atlas.data));
            var got_texels: [*]f32 = @ptrCast(@alignCast(specular_atlas.getTexels()));

            var total_error: f32 = 0;
            const texel_count: usize = specular_atlas.getTexelCount();
            var count = texel_count;
            while (count > 0) : (count -= 1) {
                const expected: f32 = expected_texels[0];
                expected_texels += 1;
                const got: f32 = got_texels[0];
                got_texels += 1;

                const got_error: f32 = @abs(expected - got);

                total_error += got_error;
            }

            std.log.err("Total texels: {d}.", .{texel_count});
            std.log.err("Total error: {d}.", .{total_error});
            std.log.err("Total error per texel: {d}.", .{total_error / @as(f32, @floatFromInt(texel_count))});
        } else {
            std.log.err("Unable to run raycast test due to missing data.", .{});
        }
    } else {
        std.log.err("Usage: {s}", .{args[0]});
    }
}
