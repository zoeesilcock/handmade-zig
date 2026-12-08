const shared = @import("shared.zig");
const memory = @import("memory.zig");
const math = @import("math.zig");
const world = @import("world.zig");
const world_gen = @import("world_gen.zig");
const room_gen = @import("room_gen.zig");
const entity_gen = @import("entity_gen.zig");
const sim = @import("sim.zig");
const entities = @import("entities.zig");
const brains = @import("brains.zig");
const asset = @import("asset.zig");
const asset_rendering = @import("asset_rendering.zig");
const audio = @import("audio.zig");
const renderer = @import("renderer.zig");
const cam = @import("camera.zig");
const lighting = @import("lighting.zig");
const particles = @import("particles.zig");
const random = @import("random.zig");
const intrinsics = @import("intrinsics.zig");
const file_formats = shared.file_formats;
const handmade = @import("handmade.zig");
const cutscene = @import("cutscene.zig");
const debug_interface = @import("debug_interface.zig");
const in_game_editor = @import("in_game_editor.zig");
const std = @import("std");

pub const DEFAULT_CAMERA_PITCH: f32 = 0.125 * math.PI32;
pub const DEFAULT_CAMERA_UP: Vector3 = .new(0, 0.923875, 0.38268346);

var global_config = &@import("config.zig").global_config;

// Types.
const Vector2 = math.Vector2;
const Vector3 = math.Vector3;
const Rectangle3 = math.Rectangle3;
const Rectangle2 = math.Rectangle2;
const Rectangle2i = math.Rectangle2i;
const Matrix4x4 = math.Matrix4x4;
const Color = math.Color;
const State = shared.State;
const ControlledHero = shared.ControlledHero;
const GameInputMouseButton = shared.GameInputMouseButton;
const WorldPosition = world.WorldPosition;
const WorldRoom = world.WorldRoom;
const PlayingSound = audio.PlayingSound;
const BitmapId = file_formats.BitmapId;
const RenderGroup = renderer.RenderGroup;
const RenderCommands = renderer.RenderCommands;
const RenderGroupFlags = renderer.RenderGroupFlags;
const TransientClipRect = renderer.TransientClipRect;
const LightingSolution = lighting.LightingSolution;
const Camera = cam.Camera;
const ParticleCache = particles.ParticleCache;
const DebugInterface = debug_interface.DebugInterface;
const EditableHitTest = in_game_editor.EditableHitTest;
const AssetTagId = file_formats.AssetTagId;
const TimedBlock = debug_interface.TimedBlock;
const MemoryArena = memory.MemoryArena;
const ArenaPushParams = memory.ArenaPushParams;
const TemporaryMemory = memory.TemporaryMemory;
const Entity = entities.Entity;
const EntityId = entities.EntityId;
const TraversableReference = entities.TraversableReference;
const EntityFlags = entities.EntityFlags;
const EntityTraversablePoint = entities.EntityTraversablePoint;
const EntityVisiblePiece = entities.EntityVisiblePiece;
const EntityVisiblePieceFlag = entities.EntityVisiblePieceFlag;
const CameraBehavior = entities.CameraBehavior;
const SimRegion = sim.SimRegion;
const TraversableSearchFlag = sim.TraversableSearchFlag;
const Assets = asset.Assets;
const Brain = brains.Brain;
const BrainId = brains.BrainId;
const BrainSlot = brains.BrainSlot;
const BrainHero = brains.BrainHero;
const ReservedBrainId = brains.ReservedBrainId;

pub const GameCamera = extern struct {
    following_entity_index: EntityId = .{},

    simulation_center: WorldPosition,

    position: WorldPosition,
    target_position: WorldPosition,

    dp: Vector3,
    movement_mask: Vector3 = .zero(),

    expected_focus_min_z: f32,
    target_expected_focus_min_z: f32,
    expected_focus_max_z: f32,
    target_expected_focus_max_z: f32,

    in_special: EntityId,
    time_in_special: f32,
};

pub const GameModeWorld = struct {
    world: *world.World = undefined,
    camera: GameCamera,

    standard_room_dimension: Vector3 = .zero(),
    fundamental_unit: f32,
    typical_floor_height: f32 = 0,

    effects_entropy: random.Series,

    next_particle: u32 = 0,
    particles: [256]Particle = @splat(.{}),
    particle_cels: [particles.PARTICLE_CEL_DIM][particles.PARTICLE_CEL_DIM]ParticleCel = undefined,
    particle_cache: *ParticleCache,

    last_mouse_position: Vector2,
    use_debug_camera: bool,
    debug_camera_pitch: f32,
    debug_camera_orbit: f32,
    debug_camera_dolly: f32,
    debug_camera_pan: Vector3,
    debug_light_position: Vector3,

    camera_pitch: f32,
    camera_orbit: f32,
    camera_dolly: f32,

    updating_lighting: bool,
    lighting_pattern: u32,
    test_lighting: LightingSolution,

    fog_min: f32,
    fog_span: f32,
    alpha_min: f32,
    alpha_span: f32,
};

const WorldSim = struct {
    sim_region: *SimRegion = undefined,
    sim_memory: TemporaryMemory = undefined,
};

const WorldSimWork = struct {
    sim_center_position: WorldPosition,
    sim_bounds: Rectangle3,
    world_mode: *GameModeWorld,
    delta_time: f32,
    game_state: *State,
};

pub const ParticleCel = extern struct {
    density: f32 = 0,
    velocity_times_density: Vector3 = Vector3.zero(),
};

pub const Particle = extern struct {
    position: Vector3 = Vector3.zero(),
    velocity: Vector3 = Vector3.zero(),
    acceleration: Vector3 = Vector3.zero(),
    color: Color = Color.white(),
    color_velocity: Color = Color.zero(),
    bitmap_id: BitmapId = undefined,
};

pub const PairwiseCollisionRuleFlag = enum(u8) {
    CanCollide = 0x1,
    Temporary = 0x2a,
};

pub const PairwiseCollisionRule = extern struct {
    can_collide: bool,
    id_a: u32,
    id_b: u32,

    next_in_hash: ?*PairwiseCollisionRule,
};

pub fn playWorld(state: *State, max_light_probe_count: u32) void {
    state.setGameMode(.World);

    var world_mode: *GameModeWorld = state.mode_arena.pushStruct(
        GameModeWorld,
        ArenaPushParams.aligned(@alignOf(GameModeWorld), true),
        @src(),
    );
    world_mode.updating_lighting = true;

    world_mode.fog_min = 6;
    world_mode.fog_span = 24;
    world_mode.alpha_min = 2.25;
    world_mode.alpha_span = 0.75;
    world_mode.debug_camera_dolly = 10;

    world_mode.particle_cache =
        state.mode_arena.pushStruct(ParticleCache, ArenaPushParams.aligned(@alignOf(ParticleCache), false), @src());
    particles.initParticleCache(world_mode.particle_cache, state.assets);

    world_mode.fundamental_unit = 1.4;
    world_mode.effects_entropy = .seed(1234, null, null, null);
    world_mode.typical_floor_height = 3 * world_mode.fundamental_unit;

    lighting.initLighting(&world_mode.test_lighting, &state.mode_arena, world_mode.fundamental_unit);

    // TODO: Replace this with a value received from the renderer.
    // const pixels_to_meters = 1.0 / 42.0;
    const chunk_dimension_in_meters = Vector3.new(
        17 * world_mode.fundamental_unit,
        9 * world_mode.fundamental_unit,
        world_mode.typical_floor_height,
    );

    world_mode.world = world.createWorld(chunk_dimension_in_meters, &state.mode_arena, max_light_probe_count);
    state.mode = .{ .world = world_mode };

    world_gen.createWorld(world_mode, state.assets);
}

fn checkForJoiningPlayers(
    world_mode: *GameModeWorld,
    opt_state: ?*shared.State,
    opt_input: ?*shared.GameInput,
    sim_region: *SimRegion,
) void {
    if (opt_input) |input| {
        if (opt_state) |state| {
            for (&input.controllers, 0..) |*controller, controller_index| {
                const controlled_hero = &state.controlled_heroes[controller_index];
                if (controlled_hero.brain_id.value == 0) {
                    if (controller.start_button.wasPressed()) {
                        controlled_hero.* = shared.ControlledHero{};

                        var traversable: TraversableReference = undefined;
                        if (sim.getClosestTraversable(
                            sim_region,
                            .zero(),
                            &traversable,
                            @backingInt(TraversableSearchFlag.Unoccupied),
                        )) {
                            controlled_hero.brain_id = .{ .value = @as(u32, @intCast(controller_index)) + @backingInt(ReservedBrainId.FirstHero) };
                            addPlayer(world_mode, sim_region, traversable, controlled_hero.brain_id);
                        }
                    }
                }
            }
        }
    }
}

fn addPlayer(
    world_mode: *GameModeWorld,
    sim_region: *SimRegion,
    standing_on: TraversableReference,
    brain_id: BrainId,
) void {
    const position: Vector3 = standing_on.getSimSpaceTraversable(sim_region).position;
    var body = entity_gen.addEntity(sim_region);
    const head = entity_gen.addEntity(sim_region);
    head.collision_volume = entity_gen.makeSimpleGroundedCollision(1, 0.5, 0.6, 0.7);
    head.addFlags(EntityFlags.Collides.toInt());

    const glove = entity_gen.addEntity(sim_region);
    glove.addFlags(EntityFlags.Collides.toInt());
    glove.movement_mode = .AngleOffset;
    glove.angle_current = -0.25 * math.TAU32;
    glove.angle_base_distance = 0.3;
    glove.angle_swipe_distance = 1;
    glove.angle_current_distance = 0.3;
    glove.collision_volume = .fromCenterDimension(
        Vector3.new(0, 0, 0),
        Vector3.new(0.5, 0.5, 0.5),
    );

    // initHitPoints(body, 3);

    head.brain_slot = BrainSlot.forField(BrainHero, "head");
    head.brain_id = brain_id;

    body.brain_slot = BrainSlot.forField(BrainHero, "body");
    body.brain_id = brain_id;
    body.occupying = standing_on;

    glove.brain_slot = BrainSlot.forField(BrainHero, "glove");
    glove.brain_id = brain_id;

    if (world_mode.camera.following_entity_index.value == 0) {
        world_mode.camera.following_entity_index = body.id;
    }

    const color: Color = .white();
    const hero_scale = 1.25;

    body.addTag(.Orphan, 1);
    body.addTag(.Hero, 1);

    glove.addTag(.Glove, 1);
    glove.addTag(.Fingers, 1);

    const body_piece: *EntityVisiblePiece = entity_gen.addPiece(
        body,
        .Body,
        hero_scale,
        .new(0, 0, 0),
        color,
        @backingInt(EntityVisiblePieceFlag.AxesDeform),
    );
    const head_piece: *EntityVisiblePiece = entity_gen.addPiece(body, .Head, hero_scale, .new(0, 0, 0.15), color, null);
    const hat_piece: *EntityVisiblePiece = entity_gen.addPiece(body, .Item, hero_scale, .new(0, 0, 0.2), color, null);
    const glove_piece: *EntityVisiblePiece = entity_gen.addPiece(glove, .Hand, hero_scale, .new(0, 0, 0), color, null);

    entity_gen.connectPieceToWorld(body, body_piece, .Default);
    entity_gen.connectPiece(body, body_piece, .BaseOfNeck, head_piece, .Default);
    entity_gen.connectPiece(body, head_piece, .TopOfHead, hat_piece, .Default);
    entity_gen.connectPieceToWorld(glove, glove_piece, .Default);

    glove.position = position;
    head.position = position;
    body.position = position;
}

fn beginSim(
    temp_arena: *MemoryArena,
    world_ptr: *world.World,
    assets: *Assets,
    sim_center_position: WorldPosition,
    sim_bounds: Rectangle3,
    delta_time: f32,
) WorldSim {
    var result: WorldSim = .{};
    const sim_memory: TemporaryMemory = temp_arena.beginTemporaryMemory();

    const sim_region = sim.beginWorldChange(
        temp_arena,
        world_ptr,
        assets,
        sim_center_position,
        sim_bounds,
        delta_time,
    );

    result.sim_region = sim_region;
    result.sim_memory = sim_memory;

    return result;
}

fn simulate(
    world_sim: *WorldSim,
    game_entropy: *random.Series,
    delta_time: f32,
    // Optional...
    assets: ?*asset.Assets,
    opt_state: ?*shared.State,
    opt_input: ?*shared.GameInput,
    opt_render_group: ?*RenderGroup,
    particle_cache: ?*ParticleCache,
    hit_test: *EditableHitTest,
) void {
    const sim_region: *SimRegion = world_sim.sim_region;

    // Run all brains.
    TimedBlock.beginBlock(@src(), .ExecuteBrains);
    var brain_index: u32 = 0;
    while (brain_index < sim_region.brain_count) : (brain_index += 1) {
        const brain: *Brain = &sim_region.brains[brain_index];
        brains.markBrainActive(brain);
    }

    brain_index = 0;
    while (brain_index < sim_region.brain_count) : (brain_index += 1) {
        const brain: *Brain = &sim_region.brains[brain_index];
        brains.executeBrain(opt_state, game_entropy, sim_region, opt_input, brain, delta_time);
    }
    TimedBlock.endBlock(@src(), .ExecuteBrains);

    entities.updateAndRenderEntities(
        sim_region,
        delta_time,
        opt_render_group,
        particle_cache,
        assets,
        hit_test,
    );
}

fn endSim(
    arena: *MemoryArena,
    world_sim: *WorldSim,
) void {
    sim.endWorldChange(world_sim.sim_region);
    arena.endTemporaryMemory(world_sim.sim_memory);
}

pub fn doWorldSim(queue: shared.PlatformWorkQueuePtr, data: *anyopaque) callconv(.c) void {
    _ = queue;

    TimedBlock.beginFunction(@src(), .DoWorldSim);
    defer TimedBlock.endFunction(@src(), .DoWorldSim);

    // TODO: It is inneficient to reallocate every time - this should be something that is passsed as a property
    // of the worker thread.
    var arena: MemoryArena = .{};

    const work: *WorldSimWork = @ptrCast(@alignCast(data));

    var world_sim: WorldSim = beginSim(
        &arena,
        work.world_mode.world,
        work.game_state.assets,
        work.sim_center_position,
        work.sim_bounds,
        work.delta_time,
    );
    var null_hit_test: EditableHitTest = .{};
    simulate(
        &world_sim,
        &work.world_mode.world.game_entropy,
        work.delta_time,
        null,
        null,
        null,
        null,
        null,
        &null_hit_test,
    );
    endSim(&arena, &world_sim);

    arena.clear();
}

fn debugLighting(
    world_mode: *GameModeWorld,
) void {
    DebugInterface.debugValue(@src(), &world_mode.show_lighting, "ShowLighting");
    DebugInterface.debugValue(@src(), &world_mode.test_lighting.update_debug_lines, "UpdateDebugLines");

    if (DebugInterface.debugValue(@src(), &world_mode.test_lighting.accumulating, "Accumulation")) {
        if (!world_mode.test_lighting.accumulating) {
            world_mode.test_lighting.accumulation_count = 0;
        }
    }

    DebugInterface.debugValue(@src(), &world_mode.test_lighting.debug_box_draw_depth, "DebugBoxDrawDepth");

    DebugInterface.debugValue(@src(), &world_mode.updating_lighting, "UpdatingLighting");

    if (DebugInterface.debugButton(@src(), &world_mode.updating_lighting, "Lighting Pattern")) {
        world_mode.lighting_pattern += 1;
        lighting.generateLightingPattern(&world_mode.test_lighting, world_mode.lighting_pattern);
    }
}

pub fn updateAndRenderWorld(
    state: *shared.State,
    world_mode: *GameModeWorld,
    input: *shared.GameInput,
    render_commands: *RenderCommands,
    hit_test: *EditableHitTest,
) bool {
    TimedBlock.beginBlock(@src(), .UpdateAndRenderWorld);
    defer TimedBlock.endBlock(@src(), .UpdateAndRenderWorld);

    const result = false;
    var reset_debug_cam: bool = false;

    const focal_length: f32 = 1.5;
    world_mode.camera_pitch = DEFAULT_CAMERA_PITCH;
    world_mode.camera_orbit = 0;

    const background_color: Color = .new(0.15, 0.15, 0.15, 0);
    var render_group = RenderGroup.begin(
        state.assets,
        render_commands,
        RenderGroupFlags.default,
        background_color,
    );

    var near_clip_plane: f32 = 3;
    var far_clip_plane: f32 = 100;

    if (world_mode.use_debug_camera) {
        near_clip_plane = 0.2;
        far_clip_plane = 1000 + 2.0 * world_mode.debug_camera_dolly;
    }

    var camera_o: Matrix4x4 =
        Matrix4x4.zRotation(world_mode.camera_orbit).times(.xRotation(world_mode.camera_pitch));
    const delta_from_sim: Vector3 = world.subtractPositions(
        world_mode.world,
        &world_mode.camera.position,
        &world_mode.camera.simulation_center,
    );
    var camera_ot: Vector3 = delta_from_sim;

    const focus_min_z: f32 = world_mode.camera.expected_focus_min_z;
    const focus_max_z: f32 = world_mode.camera.expected_focus_max_z;
    const camera_x: Vector3 = camera_o.getColumn(0);
    const camera_y: Vector3 = camera_o.getColumn(1);
    const camera_z: Vector3 = camera_o.getColumn(2);
    var fog: renderer.FogParams = .{
        .direction = .new(0, 0, -1),
        .start_distance = focus_max_z + world_mode.fog_min,
        .end_distance = focus_max_z + (world_mode.fog_min + world_mode.fog_span),
    };
    var alpha_clip: renderer.AlphaClipParams = .{
        .delta_start_distance = focus_min_z - (world_mode.alpha_min + world_mode.alpha_span),
        .delta_end_distance = focus_min_z - world_mode.alpha_min,
    };

    const mouse_position: Vector2 = input.clip_space_mouse_position.xy();
    const d_mouse_p: Vector2 = mouse_position.minus(world_mode.last_mouse_position);
    if (world_mode.use_debug_camera) {
        if (input.alt_down and input.mouse_buttons[GameInputMouseButton.Left.toInt()].isDown()) {
            const rotation_speed: f32 = 0.8 * math.PI32;
            world_mode.debug_camera_orbit -= rotation_speed * d_mouse_p.x();
            world_mode.debug_camera_pitch += rotation_speed * d_mouse_p.y();
        } else if (input.mouse_buttons[GameInputMouseButton.Middle.toInt()].isDown()) {
            if (input.alt_down) {
                const zoom_speed: f32 = 3 * world_mode.debug_camera_dolly;
                world_mode.debug_camera_dolly -= zoom_speed * d_mouse_p.y();
            }
        }
    }

    if (input.mouse_buttons[GameInputMouseButton.Right.toInt()].wasPressed()) {
        world_mode.use_debug_camera = !world_mode.use_debug_camera;
        reset_debug_cam = world_mode.use_debug_camera;
    }

    world_mode.last_mouse_position = mouse_position;
    DebugInterface.debugSetMousePosition(mouse_position);

    render_group.setCameraTransform(
        focal_length,
        camera_x,
        camera_y,
        camera_z,
        camera_ot,
        0,
        near_clip_plane,
        far_clip_plane,
        &fog,
        &alpha_clip,
        null,
        null,
    );

    if (world_mode.use_debug_camera) {
        if (reset_debug_cam) {
            world_mode.debug_camera_dolly = camera_ot.dotProduct(camera_z);
            const to_cam: Vector3 = camera_z.scaledTo(world_mode.debug_camera_dolly);
            world_mode.debug_camera_pan = camera_ot.minus(to_cam);
            const cam_arm: Vector3 = camera_z;
            const planar_arm: Vector2 = cam_arm.xy();

            world_mode.debug_camera_orbit = intrinsics.atan2(planar_arm.y(), planar_arm.x()) + (0.5 * math.PI32);
            world_mode.debug_camera_pitch = intrinsics.atan2(planar_arm.length(), camera_z.z());
        }
    }

    const debug_camera_o =
        Matrix4x4.zRotation(world_mode.debug_camera_orbit).times(.xRotation(world_mode.debug_camera_pitch));
    const to_cam: Vector3 = debug_camera_o.timesV(.new(0, 0, world_mode.debug_camera_dolly));

    if (world_mode.use_debug_camera) {
        if (!input.alt_down and input.mouse_buttons[GameInputMouseButton.Middle.toInt()].isDown()) {
            const debug_camera_x: Vector3 = debug_camera_o.getColumn(0);
            const debug_camera_y: Vector3 = debug_camera_o.getColumn(1);
            const pan_speed: f32 = 0.5 * world_mode.debug_camera_dolly;
            const d_pan: Vector3 = debug_camera_x.scaledTo(d_mouse_p.x()).plus(debug_camera_y.scaledTo(d_mouse_p.y()));
            world_mode.debug_camera_pan = world_mode.debug_camera_pan.minus(d_pan.scaledTo(pan_speed));
        }

        const debug_camera_ot = world_mode.debug_camera_pan.plus(to_cam);
        render_group.setCameraTransform(
            focal_length,
            debug_camera_o.getColumn(0),
            debug_camera_o.getColumn(1),
            debug_camera_o.getColumn(2),
            debug_camera_ot,
            @backingInt(renderer.CameraTransformFlag.IsDebug),
            near_clip_plane,
            far_clip_plane,
            null,
            null,
            null,
            null,
        );
    }

    const sim_bounds: Rectangle3 = .fromCenterDimension(
        world_mode.camera.simulation_center.offset,
        world_mode.standard_room_dimension.scaledTo(4),
    );

    const focus_z: f32 = 0.5 * (world_mode.camera.expected_focus_min_z + world_mode.camera.expected_focus_max_z);
    const world_camera_rect: Rectangle3 = render_group.getCameraRectangleAtTarget(focus_z);

    // const screen_bounds: Rectangle2 = .fromCenterDimension(.zero(), .new(
    //     world_camera_rect.max.x() - world_camera_rect.min.x(),
    //     world_camera_rect.max.y() - world_camera_rect.min.y(),
    // ));
    // var camera_bounds_in_meters = math.Rectangle3.fromMinMax(
    //     screen_bounds.min.toVector3(0),
    //     screen_bounds.max.toVector3(0),
    // );
    // _ = camera_bounds_in_meters.min.setZ(-3.0 * world_mode.typical_floor_height);
    // _ = camera_bounds_in_meters.max.setZ(1.0 * world_mode.typical_floor_height);
    //
    // // There are risks to allowing the simulation region to be determined by the camera, because of the way we use
    // // "brains" wherer logical entity collections can be split by a simulation boundary.
    // var sim_bounds: Rectangle3 = .fromCenterDimension(
    //     .zero(),
    //     world_mode.standard_room_dimension.scaledTo(3),
    // );
    // sim_bounds = world_camera_rect.addRadius(.new(5, 5, 0)).getUnionWith(&sim_bounds);

    // var light_bounds: Rectangle3 = world_camera_rect;
    // _ = light_bounds.min.setZ(sim_bounds.min.z());
    // _ = light_bounds.max.setZ(sim_bounds.max.z());
    // // light_bounds = light_bounds.addRadius(.new(4, 3, 0));
    // const adjustment_y: f32 = light_bounds.getDimension().x() - light_bounds.getDimension().y();
    // _ = light_bounds.min.setY(light_bounds.min.y() - 0.5 * adjustment_y);
    // _ = light_bounds.max.setY(light_bounds.max.y() + 0.5 * adjustment_y);

    if (false) {
        render_group.pushVolumeOutline(world_camera_rect, .new(1, 1, 0, 1), 0.1);
        render_group.pushVolumeOutline(sim_bounds, .new(1, 1, 0, 1), 0.1);
    }

    const lighting_center: WorldPosition = world.mapIntoChunkSpace(
        world_mode.world,
        world_mode.camera.simulation_center,
        world_camera_rect.getCenter(),
    );
    // const lighting_center: WorldPosition = world_mode.camera.simulation_center;

    lighting.beginLightingComputation(
        &world_mode.test_lighting,
        &render_group,
        world_mode.world,
        world_mode.camera.simulation_center,
        lighting_center,
        world_mode.updating_lighting,
    );

    if (false) {
        var sim_work: [16]WorldSimWork = undefined;
        var sim_index: u32 = 0;
        for (0..4) |sim_y| {
            for (0..4) |sim_x| {
                var work: *WorldSimWork = &sim_work[sim_index];
                sim_index += 1;

                var center_position: WorldPosition = world_mode.camera.position;
                center_position.chunk_x += @intCast(-70 * (sim_x + 1));
                center_position.chunk_y += @intCast(-70 * (sim_y + 1));

                work.sim_center_position = center_position;
                work.sim_bounds = sim_bounds;
                work.world_mode = world_mode;
                work.delta_time = input.frame_delta_time;
                work.game_state = state;

                if (true) {
                    shared.platform.addQueueEntry(state.high_priority_queue, &doWorldSim, work);
                } else {
                    doWorldSim(state.high_priority_queue, work);
                }
            }
        }

        shared.platform.completeAllQueuedWork(state.high_priority_queue);
    }

    var world_sim: WorldSim = beginSim(
        state.frame_arena,
        world_mode.world,
        state.assets,
        world_mode.camera.simulation_center,
        sim_bounds,
        input.frame_delta_time,
    );
    {
        checkForJoiningPlayers(world_mode, state, input, world_sim.sim_region);

        simulate(
            &world_sim,
            &world_mode.world.game_entropy,
            input.frame_delta_time,
            state.assets,
            state,
            input,
            &render_group,
            world_mode.particle_cache,
            hit_test,
        );

        // Can we merge the camera update down into the simulation so that we correctly update the camera for the current frame?

        const last_camera_position: WorldPosition = world_mode.camera.simulation_center;
        if (sim.getEntityById(
            world_sim.sim_region,
            world_mode.camera.following_entity_index,
        )) |camera_following_entity| {
            sim.updateCameraForEntityMovement(
                world_mode.world,
                world_sim.sim_region,
                &world_mode.camera,
                camera_following_entity,
                input.frame_delta_time,
                camera_z,
            );
            world_mode.debug_light_position = camera_following_entity.ground_position.plus(.new(0, 0, 0.75));
        }

        render_group.pushLight(world_mode.debug_light_position, .splat(0.5), .new(1, 1, 1));

        const frame_to_frame_camera_delta_position: Vector3 =
            world.subtractPositions(world_mode.world, &world_mode.camera.simulation_center, &last_camera_position);
        particles.updateAndRenderParticleSystem(
            world_mode.particle_cache,
            input.frame_delta_time,
            &render_group,
            frame_to_frame_camera_delta_position.negated(),
        );

        var min_chunk_position: WorldPosition = world_mode.camera.position;
        min_chunk_position.offset = .zero();
        var max_chunk_position: WorldPosition = min_chunk_position;
        max_chunk_position.chunk_x += 1;
        max_chunk_position.chunk_y += 1;
        max_chunk_position.chunk_z += 1;

        const chunk_boundary: Rectangle3 = .fromMinMax(
            sim.mapIntoSimSpace(world_sim.sim_region, min_chunk_position),
            sim.mapIntoSimSpace(world_sim.sim_region, max_chunk_position),
        );

        if (false) {
            // render_group.pushVolumeOutline(
            //     .fromMinMax(.new(-1, -1, -1), .new(1, 1, 1)),
            //     .new(1, 1, 0, 1),
            //     0.01,
            // );

            // render_group.pushVolumeOutline(
            //     world_camera_rect,
            //     .new(1, 1, 1, 1),
            //     0.1,
            // );
            render_group.pushVolumeOutline(
                chunk_boundary,
                .new(1, 0.5, 0, 1),
                0.1,
            );
            // render_group.pushRectangleOutline(
            //     screen_bounds.getDimension(),
            //     Vector3.new(0, 0, 0.005),
            //     Color.new(1, 1, 0, 1),
            //     0.1,
            // );
            // render_group.pushRectangleOutline(
            //     screen_bounds.getDimension(),
            //     Vector3.new(0, 0, 0.005),
            //     Color.new(1, 1, 0, 1),
            //     0.1,
            // );
            //
            // render_group.pushRectangleOutline(
            //     camera_bounds_in_meters.getDimension().xy(),
            //     Vector3.zero(),
            //     Color.new(1, 1, 1, 1),
            //     0.1,
            // );
            // render_group.pushRectangleOutline(
            //     light_bounds.getDimension().xy(),
            //     Vector3.new(0, 0, 0.005),
            //     Color.new(0, 1, 1, 1),
            //     0.1,
            // );
            render_group.pushRectangleOutline(
                world_sim.sim_region.bounds.getDimension().xy(),
                Vector3.new(0, 0, 0.005),
                Color.new(1, 0, 1, 1),
                0.1,
            );
        }

        if (false) {
            var room_index: u32 = 0;
            while (room_index < world_mode.world.room_count) : (room_index += 1) {
                const room: *WorldRoom = &world_mode.world.rooms[room_index];
                render_group.pushVolumeOutline(
                    .fromMinMax(
                        sim.mapIntoSimSpace(world_sim.sim_region, room.min_pos),
                        sim.mapIntoSimSpace(world_sim.sim_region, room.max_pos),
                    ),
                    .new(1, 1, 0, 1),
                    0.01,
                );
            }
        }
    }

    world_mode.test_lighting.debug_light_position = world_mode.debug_light_position;
    lighting.endLightingComputation(&world_mode.test_lighting, &render_group, state.high_priority_queue);

    render_group.end();

    endSim(state.frame_arena, &world_sim);

    var heroes_exist: bool = false;
    var controlled_hero_index: u32 = 0;
    while (controlled_hero_index < state.controlled_heroes.len) : (controlled_hero_index += 1) {
        if (state.controlled_heroes[controlled_hero_index].brain_id.value != 0) {
            heroes_exist = true;
            break;
        }
    }

    if (!heroes_exist) {
        cutscene.playTitleScreen(state);
    }

    return result;
}
