const std = @import("std");
const shared = @import("shared");
const math = shared.math;
const simd = shared.simd;
const random = shared.random;
const light_atlas = shared.light_atlas;

// Types.
const Vector3 = math.Vector3;
const V3_4x = simd.V3_4x;
const LightAtlas = light_atlas.LightAtlas;

const SphereStore = struct {
    sample_direction: []V3_4x = undefined,
};

fn generatePoissonSamples(series: *random.Series, dest_count: u32, dest: [*]Vector3) void {
    // TODO: We could put a much more efficient poisson noise generate in here, and probably should at some point.

    // TODO: Right now we just hard code min_dist_sq, but that wouldn't work if you wanted to adjust the dest_count to
    // something else, so we probably need something that determines what the correct "packing ratio" is.

    const min_dist_sq: f32 = math.square(0.17);
    var point_count: u32 = 0;
    while (point_count < dest_count) {
        var p: Vector3 = Vector3.new(
            series.randomBilateral(),
            series.randomBilateral(),
            series.randomBilateral(),
        );
        const p_sq: f32 = p.lengthSquared();
        if (p_sq > 0.01) {
            p = p.scaledTo(1.0 / @sqrt(p_sq));

            // const max_cos: f32 = @cos((0.120 * math.PI32) - (0.07 * math.PI32 * p.z()));

            var test_index: u32 = 0;
            var valid: bool = true;
            while (test_index < point_count) : (test_index += 1) {
                if (dest[test_index].minus(p).lengthSquared() < min_dist_sq) {
                    valid = false;
                    break;
                }
            }

            if (valid) {
                dest[point_count] = p;
                point_count += 1;
            }
        }
    }
}

fn interleaveDirections(
    light_sampling_sphere_count: u32,
    ray_bundles_per_sphere: u32,
    directions: []Vector3,
    spheres: []SphereStore,
) void {
    var direction_from: []Vector3 = directions;
    var sphere_index: u32 = 0;
    while (sphere_index < light_sampling_sphere_count) : (sphere_index += 1) {
        const sphere: *SphereStore = &spheres[sphere_index];
        var bundle_index: u32 = 0;
        while (bundle_index < ray_bundles_per_sphere) : (bundle_index += 1) {
            sphere.sample_direction[bundle_index] = .new(
                direction_from[0],
                direction_from[1],
                direction_from[2],
                direction_from[3],
            );
            direction_from.ptr += 4;
        }
    }
}

pub fn generatePoissonDistribution(total_direction_count: u32, allocator: std.mem.Allocator) ![]Vector3 {
    var series: random.Series = .seed(1234, null, null, null);

    var directions: []Vector3 = try allocator.alloc(Vector3, total_direction_count);
    var displacements: []Vector3 = try allocator.alloc(Vector3, total_direction_count);
    // const used: []bool = try allocator.alloc(bool, total_direction_count);

    // Place points onto the sphere poorly (white noise cube projected to sphere surface).
    var dir_index: u32 = 0;
    while (dir_index < total_direction_count) {
        var direction: Vector3 = .new(
            series.randomBilateral(),
            series.randomBilateral(),
            series.randomBilateral(),
        );

        direction = direction.normalizeOrZero();

        if (direction.lengthSquared() > 0.1) {
            directions[dir_index] = direction;
            dir_index += 1;
        }
    }

    var last_min_max_separation: f32 = std.math.floatMax(f32);
    while (true) {
        var min_closest_point_distance: f32 = std.math.floatMax(f32);
        var max_closest_point_distance: f32 = std.math.floatMin(f32);

        dir_index = 0;
        while (dir_index < total_direction_count) : (dir_index += 1) {
            var displacement: Vector3 = .zero();
            const direction: *Vector3 = &directions[dir_index];
            var closest_point_distance: f32 = std.math.floatMax(f32);

            var repulsor_index: u32 = 0;
            while (repulsor_index < total_direction_count) : (repulsor_index += 1) {
                if (dir_index != repulsor_index) {
                    const repulsor: *Vector3 = &directions[repulsor_index];

                    const falloff: f32 = direction.dotProduct(repulsor.*);
                    if (falloff > 0) {
                        var force_line: Vector3 = direction.minus(repulsor.*);
                        const force_line_length: f32 = force_line.length();

                        force_line = force_line.crossProduct(direction.*);
                        force_line = direction.crossProduct(force_line);

                        force_line = force_line.normalizeOrZero();
                        displacement = displacement.plus(force_line.scaledTo(falloff));

                        if (closest_point_distance > force_line_length) {
                            closest_point_distance = force_line_length;
                        }
                    }
                }
            }

            displacements[dir_index] = displacement;
            min_closest_point_distance = @min(min_closest_point_distance, closest_point_distance);
            max_closest_point_distance = @max(max_closest_point_distance, closest_point_distance);
        }

        const min_max_separation: f32 = max_closest_point_distance - min_closest_point_distance;
        if (min_max_separation < 0.025) {
            break;
        }

        std.log.info(
            "\nGenerating directions... ({d} - {d} = {d} +{d}",
            .{
                max_closest_point_distance,
                min_closest_point_distance,
                min_max_separation,
                last_min_max_separation - min_max_separation,
            },
        );

        last_min_max_separation = min_max_separation;

        const max_displacement_per_step: f32 = 0.01 * max_closest_point_distance;
        dir_index = 0;
        while (dir_index < total_direction_count) : (dir_index += 1) {
            const displacement: Vector3 = displacements[dir_index];
            const direction: *Vector3 = &directions[dir_index];

            const disp: Vector3 = displacement;
            var dir: Vector3 = direction.*;

            dir = dir.plus(disp.scaledTo(max_displacement_per_step));
            dir = dir.normalizeOrZero();

            direction.* = dir;
        }
    }

    std.log.info("\n", .{});

    return directions;
}

pub fn generatePoissonLightingPattern(
    light_sampling_sphere_count: u32,
    ray_bundles_per_sphere: u32,
    spheres: []SphereStore,
    allocator: std.mem.Allocator,
) !void {
    const total_direction_count: u32 = light_sampling_sphere_count * ray_bundles_per_sphere * 4;
    const directions: []Vector3 = try generatePoissonDistribution(total_direction_count, allocator);
    interleaveDirections(light_sampling_sphere_count, ray_bundles_per_sphere, directions, spheres);
}

pub fn generateOctahedralLightingPattern(
    light_sampling_sphere_count: u32,
    ray_bundles_per_sphere: u32,
    spheres: []SphereStore,
    allocator: std.mem.Allocator,
) !void {
    const atlas: LightAtlas = .new(.new(1, 1, 1), .new(10, 10));
    const total_direction_count: u32 = light_sampling_sphere_count * ray_bundles_per_sphere * 4;
    const input_directions: []Vector3 = try generatePoissonDistribution(total_direction_count, allocator);
    const output_directions: []Vector3 = try allocator.alloc(Vector3, total_direction_count);

    const dx: u32 = 8;
    const dy: u32 = 8;

    var out_dir: [*]Vector3 = output_directions.ptr;
    var sphere_index: u32 = 0;
    while (sphere_index < light_sampling_sphere_count) : (sphere_index += 1) {
        // const sphere: *SphereStore = &spheres[sphere_index];

        var tx: u32 = 0;
        var ty: u32 = 0;

        var bundle_index: u32 = 0;
        while (bundle_index < (4 * ray_bundles_per_sphere)) : (bundle_index += 1) {
            const used: f32 = 10;
            const match_x: u32 = tx + 1;
            const match_y: u32 = ty + 1;

            // TODO: Perturb this.
            var pick: Vector3 = math.directionFromTxTy(atlas.oxy_coefficient, match_x, match_y);
            var direction_index: u32 = 0;
            while (direction_index < total_direction_count) : (direction_index += 1) {
                const check: *Vector3 = &input_directions[direction_index];
                if (check.x() != used) {
                    const oxy = math.getOctahedralOffset(atlas.oct_dimension_coefficient, check.*);
                    if (oxy.x() == match_x and oxy.y() == match_y) {
                        pick = check.*;
                        _ = check.setX(used);
                        break;
                    }
                }
            }

            out_dir[0] = pick;
            out_dir += 1;

            tx += 1;
            if (tx >= dx) {
                tx = 0;
                ty += 1;

                if (ty >= dy) {
                    ty = 0;
                }
            }
        }
    }

    interleaveDirections(light_sampling_sphere_count, ray_bundles_per_sphere, output_directions, spheres);
}

fn outputSpheres(
    light_sampling_sphere_count: u32,
    ray_bundles_per_sphere: u32,
    spheres: []SphereStore,
    writer: *std.Io.Writer,
) !void {
    try writer.print("const simd = @import(\"simd.zig\");\n\n", .{});

    try writer.print("// Types.\n", .{});
    try writer.print("const V3_4x = simd.V3_4x;\n\n", .{});

    try writer.print("pub const LIGHT_SAMPLING_SPHERE_COUNT = {d};\n", .{light_sampling_sphere_count});
    try writer.print("pub const LIGHT_SAMPLING_SPHERE_MASK = {d};\n", .{light_sampling_sphere_count - 1});
    try writer.print("pub const LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE = {d};\n", .{ray_bundles_per_sphere});
    try writer.print("pub const LIGHT_SAMPLING_TOTAL_RAYS_PER_SPHERE = 4 * LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE;\n", .{});
    try writer.print("pub const LightSamplingSphere = struct {{\n", .{});
    try writer.print("    sample_direction: [LIGHT_SAMPLING_RAY_BUNDLES_PER_SPHERE]V3_4x = @splat(.splat(@splat(0))),\n", .{});
    try writer.print("}};\n\n", .{});

    try writer.print("pub var light_sampling_sphere_table: [LIGHT_SAMPLING_SPHERE_COUNT]LightSamplingSphere = .{{\n", .{});

    var sphere_index: u32 = 0;
    while (sphere_index < light_sampling_sphere_count) : (sphere_index += 1) {
        const sphere: *SphereStore = &spheres[sphere_index];

        try writer.print("    .{{\n", .{});
        try writer.print("        .sample_direction = .{{\n", .{});
        var ray_budle_index: u32 = 0;
        while (ray_budle_index < ray_bundles_per_sphere) : (ray_budle_index += 1) {
            const bundle: V3_4x = sphere.sample_direction[ray_budle_index];

            try writer.print(
                "            .fromAxes(.{{ {d:0.8}, {d:0.8}, {d:0.8}, {d:0.8} }}, .{{ {d:0.8}, {d:0.8}, {d:0.8}, {d:0.8} }}, .{{ {d:0.8}, {d:0.8}, {d:0.8}, {d:0.8} }}),\n",
                .{
                    bundle.x[0],
                    bundle.x[1],
                    bundle.x[2],
                    bundle.x[3],

                    bundle.y[0],
                    bundle.y[1],
                    bundle.y[2],
                    bundle.y[3],

                    bundle.z[0],
                    bundle.z[1],
                    bundle.z[2],
                    bundle.z[3],
                },
            );
        }
        try writer.print("        }},\n", .{});
        try writer.print("    }},\n", .{});
    }

    try writer.print("}};\n", .{});
    try writer.flush();
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    if (args.len == 4) {
        const light_sampling_sphere_count: u32 = try std.fmt.parseInt(u32, args[1], 10);
        const ray_bundles_per_sphere: u32 = try std.fmt.parseInt(u32, args[2], 10);
        const dest_file_name: []const u8 = args[3];

        const spheres: []SphereStore = try allocator.alloc(SphereStore, light_sampling_sphere_count);
        var sphere_index: u32 = 0;
        while (sphere_index < light_sampling_sphere_count) : (sphere_index += 1) {
            var sphere: *SphereStore = &spheres[sphere_index];
            sphere.sample_direction = try allocator.alloc(V3_4x, ray_bundles_per_sphere);
        }

        try generateOctahedralLightingPattern(light_sampling_sphere_count, ray_bundles_per_sphere, spheres, allocator);

        if (std.Io.Dir.cwd().createFile(init.io, dest_file_name, .{})) |dest_file| {
            defer dest_file.close(init.io);

            var buf: [10 * 1024]u8 = undefined;
            var file_writer = dest_file.writer(init.io, &buf);
            const writer = &file_writer.interface;

            try outputSpheres(light_sampling_sphere_count, ray_bundles_per_sphere, spheres, writer);
        } else |err| {
            std.log.err("Unable to open file {s} for writing. {s}", .{ dest_file_name, @errorName(err) });
        }
    } else {
        std.log.err("Usage: {s} <sphere count> <ray bundle count> <destination .zig file>", .{args[0]});
    }
}
