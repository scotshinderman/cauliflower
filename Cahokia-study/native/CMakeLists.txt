find_package(OpenVDB CONFIG REQUIRED)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD 20)
add_library(cahokia_core Assembly.cpp Recipe.cpp Image.cpp Renderer.mm)
set_property(TARGET cahokia_core PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
target_compile_options(cahokia_core PUBLIC "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
target_link_libraries(cahokia_core PRIVATE OpenVDB::openvdb "-framework Metal" "-framework Foundation")

add_executable(cahokia_render Main.mm)
target_link_libraries(cahokia_render PRIVATE cahokia_core)
target_compile_definitions(cahokia_render PRIVATE CAHOKIA_DIR="${CMAKE_CURRENT_SOURCE_DIR}")

add_executable(cahokia_tests Tests.mm)
target_link_libraries(cahokia_tests PRIVATE cahokia_core)
target_compile_definitions(cahokia_tests PRIVATE CAHOKIA_DIR="${CMAKE_CURRENT_SOURCE_DIR}")

add_test(NAME cahokia_core_checks COMMAND cahokia_tests)

set(study_resources Billowy.json Lighting.metal LightingSettings.h Motion.metal assembly.txt)
# Xcode compiles Scatter through Lighting.metal, sharing the camera and phase code.
if(NOT CMAKE_GENERATOR STREQUAL "Xcode")
  list(APPEND study_resources Scatter.metal)
endif()
set_source_files_properties(${study_resources} PROPERTIES MACOSX_PACKAGE_LOCATION Resources HEADER_FILE_ONLY ON)
add_executable(Cahokia MACOSX_BUNDLE Viewer.mm Canvas.mm Graph.mm ${study_resources})
set_source_files_properties(
  Viewer.mm Canvas.mm Graph.mm BasicWindow.mm Network.mm HeroWindow.mm SeedRun.mm
  PROPERTIES COMPILE_OPTIONS -fobjc-arc)
target_link_libraries(Cahokia PRIVATE "-framework Cocoa" "-framework QuartzCore")
set_target_properties(Cahokia PROPERTIES MACOSX_BUNDLE_GUI_IDENTIFIER "local.cauliflower.Cahokia")

# Pure C++ point and volume operations, usable without Metal or AppKit.
add_library(cahokia_nodes Shapes.cpp Mountain.cpp Fog.cpp HeroVolume.cpp)
set_property(TARGET cahokia_nodes PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
target_link_libraries(cahokia_nodes PUBLIC OpenVDB::openvdb)
add_executable(shape_run ShapeMain.cpp)
add_executable(shape_probe ShapeProbe.cpp)
add_executable(mountain_run MountainMain.cpp)
set_property(TARGET mountain_run PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
target_link_libraries(mountain_run PRIVATE cahokia_nodes)
add_library(cahokia_basic NetworkVolume.cpp Shade.cpp Compare.cpp)
set_property(TARGET cahokia_basic PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
target_link_libraries(cahokia_basic PUBLIC cahokia_core cahokia_nodes)
add_executable(basic_check Verify.mm)
target_compile_definitions(basic_check PRIVATE CAHOKIA_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(basic_check PRIVATE cahokia_basic)
target_sources(Cahokia PRIVATE BasicWindow.mm Network.mm HeroWindow.mm SeedRun.mm)
target_link_libraries(Cahokia PRIVATE cahokia_basic)
add_executable(basic_fit Fit.cpp)
target_link_libraries(basic_fit PRIVATE cahokia_basic)

add_executable(billowy_run BillowyMain.cpp DensityProfile.cpp Billowy.cpp)
set_property(TARGET billowy_run PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
target_link_libraries(billowy_run PRIVATE cahokia_nodes)
add_executable(billowy_preview BillowyPreview.mm)
target_compile_definitions(billowy_preview PRIVATE CAHOKIA_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(billowy_preview PRIVATE cahokia_nodes cahokia_core "-framework Cocoa")
set_property(TARGET billowy_preview PROPERTY NO_SYSTEM_FROM_IMPORTED ON)

# Probe the same surface sites in Houdini and the native first pass.
add_executable(billowy_sites sites.cpp)
add_executable(billowy_first first_pass.cpp Billowy.cpp)
target_link_libraries(billowy_sites PRIVATE cahokia_nodes)
target_link_libraries(billowy_first PRIVATE cahokia_nodes)
set_property(TARGET billowy_sites billowy_first PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
add_executable(billowy_octave Octave.cpp)
add_executable(billowy_warp WarpCompare.cpp)
add_executable(billowy_flow FlowCompare.cpp)
add_executable(billowy_diff FirstDifference.cpp)
target_link_libraries(billowy_diff PRIVATE cahokia_nodes)
set_property(TARGET billowy_diff PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
add_executable(billowy_hero Hero.cpp HeroTransport.cpp HeroFinish.cpp)
target_link_libraries(billowy_hero PRIVATE cahokia_nodes)
set_property(TARGET billowy_hero PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
add_executable(hero_measure HeroMeasure.cpp)
target_link_libraries(hero_measure PRIVATE cahokia_nodes)
set_property(TARGET hero_measure PROPERTY NO_SYSTEM_FROM_IMPORTED ON)

# Seeded coefficients are generated without Houdini or OpenVDB linkage.
add_executable(seed_noise SeedNoise.cpp Mountain.cpp)

# Stage tools live beside the app executable. Relink and re-sign if a helper changes.
foreach(helper IN ITEMS seed_noise shape_run mountain_run billowy_run billowy_hero)
  add_dependencies(Cahokia ${helper})
  set_property(TARGET Cahokia APPEND PROPERTY LINK_DEPENDS "$<TARGET_FILE:${helper}>")
  add_custom_command(TARGET Cahokia POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:${helper}>" "$<TARGET_FILE_DIR:Cahokia>"
    VERBATIM)
endforeach()
add_custom_command(TARGET Cahokia POST_BUILD COMMAND codesign --force --sign - "$<TARGET_BUNDLE_DIR:Cahokia>")

# Export the Disney viewer grid and linear transport passes for Mitsuba.
add_executable(disney_transport DisneyTransport.mm)
target_compile_definitions(disney_transport PRIVATE CAHOKIA_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(disney_transport PRIVATE cahokia_basic)

# Only the RF01 thermo kernel is dispatched. No velocity or pressure step.
add_executable(hero_thermo HeroThermo.mm)
add_dependencies(hero_thermo rf01_shaders)
target_link_libraries(hero_thermo PRIVATE cahokia_basic rf01_common)
target_compile_definitions(hero_thermo PRIVATE
    RF01_SOURCE="${PROJECT_BINARY_DIR}/scenes/rf01/all.metal"
    CAHOKIA_DIR="${CMAKE_CURRENT_SOURCE_DIR}")

add_executable(hero_minute HeroMinute.mm)
target_link_libraries(hero_minute PRIVATE rf01_common)
target_include_directories(hero_minute PRIVATE "${PROJECT_SOURCE_DIR}/scenes/rf01")
target_compile_definitions(hero_minute PRIVATE RF_N=384
  RF_SHADER="${PROJECT_BINARY_DIR}/scenes/rf01/all.metal"
  MINUTE_SRC="${CMAKE_CURRENT_SOURCE_DIR}")
add_dependencies(hero_minute rf01_shaders)

add_executable(hero_shoulder Shoulder.mm)
target_compile_definitions(hero_shoulder PRIVATE CAHOKIA_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(hero_shoulder PRIVATE cahokia_basic)

# Viewer and headless procedural workflow, without the capture probes or LES.
add_custom_target(cahokia_native DEPENDS
    Cahokia cahokia_tests cahokia_render billowy_preview disney_transport hero_shoulder)

# Keep node MSL separate from the app's default preview library. Both
# headless and bundled helpers run the same embedded shader source.
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS NodeCompute.metal)
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/NodeCompute.metal" NODE_SHADER)
configure_file(NodeSource.hpp.in NodeSource.hpp @ONLY)
add_library(cahokia_compute STATIC NodeCompute.mm)
target_include_directories(cahokia_compute PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
target_compile_options(cahokia_compute PRIVATE -fobjc-arc)
target_link_libraries(cahokia_compute PRIVATE OpenVDB::openvdb "-framework Metal" "-framework Foundation")
set_property(TARGET cahokia_compute PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
foreach(node_target IN ITEMS billowy_run billowy_hero)
  target_compile_definitions(${node_target} PRIVATE CAHOKIA_NODE_METAL=1)
  target_link_libraries(${node_target} PRIVATE cahokia_compute)
endforeach()

# Compile the same preview integrator against the sparse field sampler.
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS Sparse.metal Lighting.metal LightingSettings.h Scatter.metal)
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/Sparse.metal" SPARSE_KERNELS)
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/LightingSettings.h" SPARSE_SETTINGS)
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/Lighting.metal" PREVIEW)
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/Scatter.metal" SPARSE_SCATTER)
string(REPLACE "#include \"Scatter.metal\"" "${SPARSE_SCATTER}" PREVIEW "${PREVIEW}")
configure_file(SparseSource.hpp.in SparseSource.hpp @ONLY)
add_executable(hero_sparse Sparse.mm)
# The renderer retains atlas bindings after cache eviction. Xcode needs
# per-file ARC flags for Objective-C++ in the mixed C++ library.
set_source_files_properties(Sparse.mm Renderer.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
target_include_directories(hero_sparse PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
target_link_libraries(hero_sparse PRIVATE cahokia_core "-framework Cocoa" "-framework Metal")
add_dependencies(cahokia_native hero_sparse)

target_sources(Cahokia PRIVATE Sparse.mm)
target_include_directories(Cahokia PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
target_compile_definitions(Cahokia PRIVATE CAHOKIA_GRAPH_SPARSE=1)
target_link_libraries(Cahokia PRIVATE "-framework Metal")
