find_package(OpenVDB CONFIG REQUIRED)

add_executable(Cahokia MACOSX_BUNDLE AppMain.mm Billowy.json
    # Volumes and geometry
    Image.cpp Shapes.cpp Mountain.cpp Fog.cpp HeroVolume.cpp
    Shade.cpp Compare.cpp Billowy.cpp DensityProfile.cpp Hero.cpp
    HeroTransport.cpp HeroFinish.cpp SeedNoise.cpp ShapeGeometry.cpp
    # Noise
    Simplex.cpp XNoise4.cpp Flow.cpp Warp.cpp BillowyNoise.cpp
    # Metal
    MetalCapture.mm MetalUtils.mm Renderer.mm NodeCompute.mm Sparse.mm
    # Windows
    Bitmap.mm Viewer.mm BasicWindow.mm HeroWindow.mm Network.mm
    NetworkCanvas.mm NetworkTest.mm SeedRun.mm SeedSettings.mm MovieRun.mm
    # Commands
    CommandLine.mm Tests.mm Verify.mm ShapeMain.cpp ShapeProbe.cpp
    MountainMain.cpp BillowyMain.cpp BillowyPreview.mm sites.cpp first_pass.cpp Octave.cpp
    WarpCompare.cpp FlowCompare.cpp FirstDifference.cpp HeroMeasure.cpp HeroTrace.mm
    HeroThermo.mm HeroMinute.mm Shoulder.mm Animate.mm Tower.mm Fit.cpp)
# Tower and HeroMinute run RF01's atmospheric solver. Animate uses its movie writer.
set(solver "${PROJECT_SOURCE_DIR}/scenes/rf01")
target_sources(Cahokia PRIVATE "${PROJECT_SOURCE_DIR}/src/Compute.mm"
    "${solver}/physics.mm" "${solver}/engine.mm" "${solver}/Movie.mm")
target_include_directories(Cahokia PRIVATE "${PROJECT_SOURCE_DIR}/src" "${solver}")
target_link_libraries(Cahokia PRIVATE OpenVDB::openvdb
    "-framework Cocoa" "-framework Metal" "-framework QuartzCore" "-framework AVFoundation"
    "-framework CoreVideo" "-framework CoreMedia" "-framework UniformTypeIdentifiers")
set_source_files_properties(Billowy.json PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
set_target_properties(Cahokia PROPERTIES
    MACOSX_BUNDLE_GUI_IDENTIFIER local.cauliflower.Cahokia
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER local.cauliflower.Cahokia
    # Prefer Homebrew headers over other OpenVDB versions on the SDK search path.
    NO_SYSTEM_FROM_IMPORTED ON)

# The solver uses fast math, as it does in RF01.
set_source_files_properties(Tower.metal PROPERTIES COMPILE_OPTIONS -ffast-math)
add_shaders(Cahokia
    SOURCES Lighting.metal Scatter.metal Motion.metal NodeCompute.metal Sparse.metal
        Tower.metal
    HEADERS LightingSettings.h NodeComputeTypes.hpp
        Volume.metal Diffusion.metal WideBounces.metal BillowNoise.metal Minute.metal
        ${solver}/solver.metal ${solver}/pressure.metal ${solver}/bomex.metal
        ${solver}/face.metal ${solver}/flow.metal
    INCLUDES "${solver}"
    OPTIONS -fno-fast-math)

add_test(NAME cahokia_core_checks COMMAND Cahokia test)
add_test(NAME cahokia_tower COMMAND Cahokia tower)

# Drive the real graph window offscreen. It needs a logged-in Mac session but
# no Houdini files. Every run starts from an empty study folder.
set(graph_ui_output "${CMAKE_CURRENT_BINARY_DIR}/graph-ui")
add_test(NAME cahokia_graph_ui_clean COMMAND "${CMAKE_COMMAND}" -E rm -rf "${graph_ui_output}")
add_test(NAME cahokia_graph_ui COMMAND Cahokia)
set_tests_properties(cahokia_graph_ui_clean PROPERTIES FIXTURES_SETUP cahokia_graph_ui_output)
set_tests_properties(cahokia_graph_ui PROPERTIES
    FIXTURES_REQUIRED cahokia_graph_ui_output
    ENVIRONMENT "CAHOKIA_NETWORK_TEST=${graph_ui_output};CAHOKIA_NATIVE_TEST=1;CAHOKIA_SPARSE_TEST=1"
    # macOS aborts GPU work that starves the desktop, so never overlap it.
    RUN_SERIAL TRUE
    TIMEOUT 300)
