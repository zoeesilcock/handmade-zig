const std = @import("std");
const builtin = @import("builtin");
const Translator = @import("translate_c").Translator;

// Defaults.
const FORCE_RELEASE_MODE = false;
const PACKAGE_DEFAULT = .Game;
const INTERNAL_DEFAULT = true;
const SLOW_DEFAULT = true;
const EMIT_ASM = false;

const Package = enum(u32) {
    All,
    Game,
    Executable,
    Library,
    RendererLibrary,
    AssetBuilder,
    FontExtractor,
    HHAEdit,
    Preprocessor,
    Compressor,
    Raytracer,
    TestPNG,
    RendererTest,
    GenerateSamplingSpheres,
    LightingProfiler,
};

pub fn build(b: *std.Build) void {
    if (FORCE_RELEASE_MODE) {
        b.release_mode = .small;
    }

    // Retrieve build options.
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const package = b.option(Package, "package", "which part to build") orelse PACKAGE_DEFAULT;
    const internal = b.option(bool, "internal", "wether to include internal testing features") orelse INTERNAL_DEFAULT;
    const slow = b.option(bool, "slow", "wether to include slow testing features") orelse SLOW_DEFAULT;

    // Add build options.
    const build_options = b.addOptions();
    build_options.addOption(Package, "package", package);
    build_options.addOption(bool, "internal", internal);
    build_options.addOption(bool, "slow", slow);

    // Create the data directory that is needed to place packaged assets in.
    std.Io.Dir.cwd().createDirPath(b.graph.io, "data") catch |err| {
        std.log.err("Failed to create data directory. Error: {t}", .{err});
    };

    // Add the packages.
    if (package == .All or package == .Game or package == .Executable) {
        addExecutable(b, build_options, target, optimize, internal);
    }

    if (package == .All or package == .Game or package == .Library) {
        addLibrary(b, build_options, target, optimize);
    }

    if (package == .All or package == .Game or package == .RendererLibrary or package == .RendererTest) {
        addRendererLibrary(b, build_options, target, optimize);
    }

    if (package == .All or package == .AssetBuilder) {
        addAssetBuilder(b, build_options, target, optimize);
    }

    if (package == .All or package == .FontExtractor) {
        addFontExtractor(b, build_options, target, optimize);
    }

    if (package == .All or package == .HHAEdit) {
        addHHAEdit(b, build_options, target, optimize);
    }

    // This project no longer works due to changes in the tokenizer, so it is disabled.
    if (false and (package == .All or package == .Preprocessor)) {
        addSimplePreprocessor(b, build_options, target, optimize);
    }

    if (package == .All or package == .Compressor) {
        addSimpleCompressor(b, build_options, target, optimize);
    }

    if (package == .All or package == .Raytracer) {
        addRaytracer(b, build_options, target, optimize);
    }

    if (package == .All or package == .TestPNG) {
        addTestPNG(b, build_options, target, optimize);
    }

    if (package == .All or package == .RendererTest) {
        addRendererTest(b, build_options, target, optimize, internal);
    }

    if (package == .All or package == .GenerateSamplingSpheres) {
        addGenerateSamplingSpheres(b, build_options, target, optimize);
    }

    if (package == .All or package == .LightingProfiler) {
        addLightingProfiler(b, build_options, target, optimize);
    }
}

fn addExecutable(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    internal: bool,
) void {
    const exe = b.addExecutable(.{
        .name = "handmade-zig",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/win32_handmade.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = false,
        }),
    });
    exe.stack_size = 0x100000; // 1MB.
    exe.root_module.addOptions("build_options", build_options);

    if (!internal) {
        exe.subsystem = .windows;
    }

    // Add the win32 API wrapper.
    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    exe.root_module.addImport("win32", zigwin32);

    const translate_c = b.dependency("translate_c", .{});
    const t: Translator = .init(translate_c, .{
        .c_source_file = b.path("src/win32_opengl.h"),
        .target = target,
        .optimize = optimize,
        .default_init = true,
    });
    exe.root_module.addImport("gl_c", t.mod);

    if (EMIT_ASM) {
        // Emit generated assembly of the main executable.
        const assembly_file = b.addInstallFile(exe.getEmittedAsm(), "bin/handmade.asm");
        b.getInstallStep().dependOn(&assembly_file.step);
    }

    b.installArtifact(exe);

    // Allow running main executable from build command.
    const run_exe = b.addRunArtifact(exe);
    const run_step = b.step("run", "Run the application");
    run_exe.setCwd(b.path("."));
    run_step.dependOn(&run_exe.step);
}

fn addLibrary(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const lib_handmade = b.addLibrary(.{
        .name = "handmade",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/handmade.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = false,
        }),
        .version = .{ .major = 0, .minor = 1, .patch = 0 },
    });
    lib_handmade.stack_size = 0x100000; // 1MB.
    lib_handmade.root_module.addOptions("build_options", build_options);

    const lib_check = b.addLibrary(.{
        .name = "handmade",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/handmade.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = false,
        }),
        .version = .{ .major = 0, .minor = 1, .patch = 0 },
    });
    lib_check.stack_size = 0x100000; // 1MB.
    lib_check.root_module.addOptions("build_options", build_options);
    const check = b.step("check", "Check if lib compiles");
    check.dependOn(&lib_check.step);

    if (EMIT_ASM) {
        // Emit generated assembly of the library.
        const lib_assembly_file = b.addInstallFile(lib_handmade.getEmittedAsm(), "bin/handmade-dll.asm");
        b.getInstallStep().dependOn(&lib_assembly_file.step);
    }

    b.installArtifact(lib_handmade);
}

fn addRendererLibrary(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const lib_renderer = b.addLibrary(.{
        .name = "win32-handmade-opengl",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/win32_opengl.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = false,
        }),
        .version = .{ .major = 0, .minor = 1, .patch = 0 },
    });
    lib_renderer.stack_size = 0x100000; // 1MB.
    lib_renderer.root_module.addOptions("build_options", build_options);

    // Add the win32 API wrapper.
    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    lib_renderer.root_module.addImport("win32", zigwin32);

    if (EMIT_ASM) {
        // Emit generated assembly of the library.
        const lib_assembly_file = b.addInstallFile(lib_renderer.getEmittedAsm(), "bin/win32-handmade-opengl-dll.asm");
        b.getInstallStep().dependOn(&lib_assembly_file.step);
    }

    b.installArtifact(lib_renderer);
}

fn addAssetBuilder(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const shared_module = b.createModule(.{
        .root_source_file = b.path("src/shared.zig"),
        .target = target,
        .optimize = optimize,
    });

    const asset_builder_exe = b.addExecutable(.{
        .name = "test-asset-builder",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/test_asset_builder.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    asset_builder_exe.stack_size = 0x100000; // 1MB.
    asset_builder_exe.root_module.addOptions("build_options", build_options);
    asset_builder_exe.root_module.addImport("shared", shared_module);

    const stb_dep = b.lazyDependency("stb", .{});
    asset_builder_exe.root_module.addIncludePath(stb_dep.?.path(""));
    asset_builder_exe.root_module.addCSourceFiles(.{ .files = &[_][]const u8{"tools/stb_truetype.c"}, .flags = &[_][]const u8{"-g"} });

    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    asset_builder_exe.root_module.addImport("win32", zigwin32);

    const translate_c = b.dependency("translate_c", .{});
    const t: Translator = .init(translate_c, .{
        .c_source_file = b.path("tools/test_asset_builder.h"),
        .target = target,
        .optimize = optimize,
        .default_init = true,
    });
    t.addIncludePath(stb_dep.?.path(""));
    asset_builder_exe.root_module.addImport("c", t.mod);

    b.installArtifact(asset_builder_exe);

    // Allow running asset builder from build command.
    const run_asset_builder = b.addRunArtifact(asset_builder_exe);
    const asset_builder_run_step = b.step("build-assets", "Run the test asset builder");
    run_asset_builder.setCwd(b.path("data/"));
    asset_builder_run_step.dependOn(&run_asset_builder.step);
}

fn addFontExtractor(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const shared_module = b.createModule(.{
        .root_source_file = b.path("src/shared.zig"),
        .target = target,
        .optimize = optimize,
    });
    shared_module.addOptions("build_options", build_options);

    const font_extractor_exe = b.addExecutable(.{
        .name = "font-extractor",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/hh_font.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    font_extractor_exe.stack_size = 0x400000; // 4MB.
    font_extractor_exe.root_module.addOptions("build_options", build_options);
    font_extractor_exe.root_module.addImport("shared", shared_module);

    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    font_extractor_exe.root_module.addImport("win32", zigwin32);

    const translate_c = b.dependency("translate_c", .{});
    const t: Translator = .init(translate_c, .{
        .c_source_file = b.path("tools/hh_font.h"),
        .target = target,
        .optimize = optimize,
        .default_init = true,
    });
    font_extractor_exe.root_module.addImport("c", t.mod);

    b.installArtifact(font_extractor_exe);

    // Allow running asset builder from build command.
    const run_font_extractor = b.addRunArtifact(font_extractor_exe);
    run_font_extractor.addPassthruArgs();
    const font_extractor_run_step = b.step("extract-fonts", "Run the font extractor");
    run_font_extractor.setCwd(b.path("."));
    font_extractor_run_step.dependOn(&run_font_extractor.step);
}

fn addHHAEdit(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const shared_module = b.createModule(.{
        .root_source_file = b.path("src/shared.zig"),
        .target = target,
        .optimize = optimize,
    });
    const hha_edit_exe = b.addExecutable(.{
        .name = "hha-edit",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/hha_edit.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    hha_edit_exe.stack_size = 0x100000; // 1MB.
    hha_edit_exe.root_module.addOptions("build_options", build_options);
    hha_edit_exe.root_module.addImport("shared", shared_module);

    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    hha_edit_exe.root_module.addImport("win32", zigwin32);

    b.installArtifact(hha_edit_exe);

    // Allow running asset builder from build command.
    const run_hha_edit = b.addRunArtifact(hha_edit_exe);
    run_hha_edit.addPassthruArgs();
    const hha_edit_run_step = b.step("hha-edit", "Run the HHA edit tool");
    run_hha_edit.setCwd(b.path("data/"));
    hha_edit_run_step.dependOn(&run_hha_edit.step);
}

fn addSimplePreprocessor(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const shared_module = b.createModule(.{
        .root_source_file = b.path("src/shared.zig"),
        .target = target,
        .optimize = optimize,
    });
    const simple_preprocessor_exe = b.addExecutable(.{
        .name = "simple-preprocessor",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/simple_preprocessor.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = false,
        }),
    });
    simple_preprocessor_exe.stack_size = 0x100000; // 1MB.
    simple_preprocessor_exe.root_module.addOptions("build_options", build_options);
    shared_module.addOptions("build_options", build_options);
    simple_preprocessor_exe.root_module.addImport("shared", shared_module);

    b.installArtifact(simple_preprocessor_exe);

    // Allow running the preprocessor from build command.
    const run_simple_preprocessor = b.addRunArtifact(simple_preprocessor_exe);
    const simple_preprocessor_run_step = b.step("simple-preprocessor", "Run the preprocessor");
    run_simple_preprocessor.setCwd(b.path("."));
    simple_preprocessor_run_step.dependOn(&run_simple_preprocessor.step);

    // const output = run_simple_preprocessor.captureStdOut();
    // simple_preprocessor_run_step.dependOn(&b.addInstallFileWithDir(output, .prefix, "../src/generated.zig").step);
}

fn addRaytracer(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const math_module = b.createModule(.{
        .root_source_file = b.path("src/math.zig"),
        .target = target,
        .optimize = optimize,
    });
    const raytracer_exe = b.addExecutable(.{
        .name = "handmade-ray",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/ray.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    raytracer_exe.stack_size = 0x400000; // 4MB.
    raytracer_exe.root_module.addOptions("build_options", build_options);
    raytracer_exe.root_module.addImport("math", math_module);

    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    raytracer_exe.root_module.addImport("win32", zigwin32);

    const translate_c = b.dependency("translate_c", .{});
    const t: Translator = .init(translate_c, .{
        .c_source_file = b.path("tools/ray.h"),
        .target = target,
        .optimize = optimize,
        .default_init = true,
    });
    raytracer_exe.root_module.addImport("c", t.mod);

    b.installArtifact(raytracer_exe);

    // Allow running the raytracer from a build command.
    const run_raytracer = b.addRunArtifact(raytracer_exe);
    run_raytracer.addPassthruArgs();
    const raytracer_run_step = b.step("run-raytracer", "Run the raytracer");
    run_raytracer.setCwd(b.path("test/"));
    // raytracer_run_step.dependOn(&run_raytracer.step);

    const open_file = b.addSystemCommand(&.{
        "cmd", "/C", "start", "test.bmp",
    });
    open_file.setCwd(b.path("test/"));

    open_file.step.dependOn(&run_raytracer.step);
    raytracer_run_step.dependOn(&open_file.step);
}

fn addTestPNG(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const png_module = b.createModule(.{
        .root_source_file = b.path("src/png.zig"),
        .target = target,
        .optimize = optimize,
    });
    png_module.addOptions("build_options", build_options);
    const test_png_exe = b.addExecutable(.{
        .name = "test-png",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/test_png.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    test_png_exe.stack_size = 0x400000; // 4MB.
    test_png_exe.root_module.addOptions("build_options", build_options);
    test_png_exe.root_module.addImport("png", png_module);

    const translate_c = b.dependency("translate_c", .{});
    const t: Translator = .init(translate_c, .{
        .c_source_file = b.path("tools/test_png.h"),
        .target = target,
        .optimize = optimize,
        .default_init = true,
    });
    test_png_exe.root_module.addImport("c", t.mod);

    b.installArtifact(test_png_exe);

    // Allow running the png reader from a build command.
    const run_test_png = b.addRunArtifact(test_png_exe);
    run_test_png.addPassthruArgs();
    const test_png_run_step = b.step("run-test-png", "Run the png reader");
    run_test_png.setCwd(b.path("."));
    test_png_run_step.dependOn(&run_test_png.step);
}

fn addSimpleCompressor(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const simple_compressor_exe = b.addExecutable(.{
        .name = "simple-compressor",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/simple_compressor.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = false,
        }),
    });
    simple_compressor_exe.stack_size = 0x100000; // 1MB.
    simple_compressor_exe.root_module.addOptions("build_options", build_options);

    b.installArtifact(simple_compressor_exe);

    // Allow running the preprocessor from build command.
    const run_simple_compressor = b.addRunArtifact(simple_compressor_exe);
    run_simple_compressor.addPassthruArgs();
    const simple_preprocessor_run_step = b.step("simple-compressor", "Run the compressor");
    run_simple_compressor.setCwd(b.path("."));
    simple_preprocessor_run_step.dependOn(&run_simple_compressor.step);
}

fn addRendererTest(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    internal: bool,
) void {
    const exe = b.addExecutable(.{
        .name = "renderer-test",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/win32_renderer_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    exe.stack_size = 0x100000; // 1MB.
    exe.root_module.addOptions("build_options", build_options);

    if (!internal) {
        exe.subsystem = .windows;
    } else {
        exe.subsystem = .console;
    }

    // Add the win32 API wrapper.
    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    exe.root_module.addImport("win32", zigwin32);

    const translate_c = b.dependency("translate_c", .{});
    const t: Translator = .init(translate_c, .{
        .c_source_file = b.path("src/win32_renderer_test.h"),
        .target = target,
        .optimize = optimize,
        .default_init = true,
    });
    exe.root_module.addImport("c", t.mod);

    b.installArtifact(exe);

    // Allow running main executable from build command.
    const run_exe = b.addRunArtifact(exe);
    const run_step = b.step("run-renderer-test", "Run the renderer test");
    run_exe.setCwd(b.path("./data/renderer_test"));
    run_step.dependOn(&run_exe.step);
}

fn addGenerateSamplingSpheres(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const shared_module = b.createModule(.{
        .root_source_file = b.path("src/shared.zig"),
        .target = target,
        .optimize = optimize,
    });
    const generate_sampling_spheres_exe = b.addExecutable(.{
        .name = "generate-sampling-spheres",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/generate_sampling_spheres.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    generate_sampling_spheres_exe.stack_size = 0x100000; // 1MB.
    generate_sampling_spheres_exe.root_module.addOptions("build_options", build_options);
    generate_sampling_spheres_exe.root_module.addImport("shared", shared_module);

    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    generate_sampling_spheres_exe.root_module.addImport("win32", zigwin32);

    b.installArtifact(generate_sampling_spheres_exe);

    // Allow running asset builder from build command.
    const run_generate_sampling_spheres = b.addRunArtifact(generate_sampling_spheres_exe);
    run_generate_sampling_spheres.addPassthruArgs();
    const generate_sampling_spheres_run_step = b.step("generate-sampling-spheres", "Run the generate sampling spheres tool");
    generate_sampling_spheres_run_step.dependOn(&run_generate_sampling_spheres.step);
}

fn addLightingProfiler(
    b: *std.Build,
    build_options: *std.Build.Step.Options,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const shared_module = b.createModule(.{
        .root_source_file = b.path("src/shared.zig"),
        .target = target,
        .optimize = optimize,
    });
    const lighting_profiler_exe = b.addExecutable(.{
        .name = "lighting-profiler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/lighting_profiler.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    lighting_profiler_exe.stack_size = 0x800000; // 1MB.

    _ = build_options;
    const own_options = b.addOptions();
    own_options.addOption(Package, "package", .LightingProfiler);
    own_options.addOption(bool, "internal", false);
    own_options.addOption(bool, "slow", false);

    lighting_profiler_exe.root_module.addOptions("build_options", own_options);
    shared_module.addOptions("build_options", own_options);
    lighting_profiler_exe.root_module.addImport("shared", shared_module);

    const zigwin32 = b.dependency("zigwin32", .{}).module("win32");
    lighting_profiler_exe.root_module.addImport("win32", zigwin32);

    b.installArtifact(lighting_profiler_exe);

    // Allow running asset builder from build command.
    const run_lighting_profiler = b.addRunArtifact(lighting_profiler_exe);
    run_lighting_profiler.addPassthruArgs();
    const lighting_profiler_run_step = b.step("run-lighting-profiler", "Run the lighting profiler tool");
    lighting_profiler_run_step.dependOn(&run_lighting_profiler.step);
}
