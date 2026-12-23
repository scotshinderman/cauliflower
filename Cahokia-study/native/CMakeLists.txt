find_package(OpenVDB CONFIG REQUIRED)
find_program(XCRUN_EXECUTABLE xcrun REQUIRED)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD 20)

# The library holds everything but main(), so the app is also the command line.
add_library(cahokia_core STATIC
    # Volumes and geometry
    Assembly.cpp Recipe.cpp Image.cpp Shapes.cpp Mountain.cpp Fog.cpp HeroVolume.cpp
    NetworkVolume.cpp Shade.cpp Compare.cpp Billowy.cpp DensityProfile.cpp Hero.cpp
    HeroTransport.cpp HeroFinish.cpp SeedNoise.cpp
    # Metal
    MetalCapture.hpp MetalUtils.mm Renderer.mm NodeCompute.mm Sparse.mm
    # Windows
    Bitmap.mm Viewer.mm Canvas.mm Graph.mm BasicWindow.mm HeroWindow.mm Network.mm
    NetworkCanvas.mm NetworkTest.mm SeedRun.mm SeedSettings.mm MovieRun.mm
    # Commands
    CommandLine.mm Main.mm Tests.mm Verify.mm ShapeMain.cpp ShapeProbe.cpp
    MountainMain.cpp BillowyMain.cpp BillowyPreview.mm sites.cpp first_pass.cpp Octave.cpp
    WarpCompare.cpp FlowCompare.cpp FirstDifference.cpp HeroMeasure.cpp DisneyTransport.mm
    HeroThermo.mm HeroMinute.mm Shoulder.mm Animate.mm Fit.cpp)
set_property(TARGET cahokia_core PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
target_compile_options(cahokia_core PUBLIC "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
target_compile_definitions(cahokia_core
    PUBLIC
        CAHOKIA_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        CAHOKIA_GRAPH_SPARSE=1
        CAHOKIA_NODE_METAL=1
    PRIVATE
        RF01_SOURCE="${PROJECT_BINARY_DIR}/scenes/rf01/all.metal")
target_include_directories(cahokia_core PRIVATE "${PROJECT_SOURCE_DIR}/scenes/rf01")
# This command runs the atmospheric solver on its own, larger grid.
set_source_files_properties(HeroMinute.mm PROPERTIES COMPILE_DEFINITIONS "RF_N=384")
target_link_libraries(cahokia_core
    PUBLIC OpenVDB::openvdb rf01_common
    PRIVATE "-framework QuartzCore" "-framework AVFoundation" "-framework CoreVideo"
            "-framework CoreMedia" "-framework UniformTypeIdentifiers")
add_dependencies(cahokia_core rf01_shaders)

set(cahokia_resources Billowy.json assembly.txt)
set_source_files_properties(${cahokia_resources}
    PROPERTIES MACOSX_PACKAGE_LOCATION Resources HEADER_FILE_ONLY ON)
add_executable(Cahokia MACOSX_BUNDLE AppMain.mm ${cahokia_resources})
target_link_libraries(Cahokia PRIVATE cahokia_core "-framework Cocoa")
set_target_properties(Cahokia PROPERTIES
    MACOSX_BUNDLE_GUI_IDENTIFIER "local.cauliflower.Cahokia")

# Shaders include one another, so any change rebuilds all three libraries.
set(cahokia_shaders Diffusion.metal Lighting.metal LightingSettings.h Minute.metal Motion.metal
    NodeCompute.metal NodeComputeTypes.hpp Scatter.metal Sparse.metal)

# Compile the given sources into Resources/<name>.metallib in the app.
function(cahokia_metallib name)
  set(objects)
  foreach(source IN LISTS ARGN)
    get_filename_component(stem "${source}" NAME_WE)
    set(object "${CMAKE_CURRENT_BINARY_DIR}/${stem}.air")
    add_custom_command(OUTPUT "${object}"
      COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metal -fno-fast-math
              -I "${CMAKE_CURRENT_SOURCE_DIR}" -I "${PROJECT_BINARY_DIR}/scenes/rf01"
              -c "${CMAKE_CURRENT_SOURCE_DIR}/${source}" -o "${object}"
      DEPENDS "${source}" ${cahokia_shaders} "${PROJECT_BINARY_DIR}/scenes/rf01/all.metal"
      VERBATIM)
    list(APPEND objects "${object}")
  endforeach()
  set(library "${CMAKE_CURRENT_BINARY_DIR}/${name}.metallib")
  add_custom_command(OUTPUT "${library}"
    COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metallib ${objects} -o "${library}"
    DEPENDS ${objects} VERBATIM)
  add_custom_target(cahokia_${name}_metallib DEPENDS "${library}")
  add_dependencies(cahokia_${name}_metallib rf01_shaders)
  add_dependencies(Cahokia cahokia_${name}_metallib)
  # Relink after a shader-only change so the app never keeps a stale library.
  set_property(TARGET Cahokia APPEND PROPERTY LINK_DEPENDS "${library}")
  add_custom_command(TARGET Cahokia POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "${library}" "$<TARGET_BUNDLE_DIR:Cahokia>/Contents/Resources/${name}.metallib"
    VERBATIM)
endfunction()
cahokia_metallib(default Lighting.metal Motion.metal NodeCompute.metal)
cahokia_metallib(sparse SparseLibrary.metal)
cahokia_metallib(minute MinuteLibrary.metal)

# Animation runs the cloud solver as a helper, which compiles its own shaders.
set(tower_shaders "${PROJECT_BINARY_DIR}/scenes/rf01/tower-all.metal")
add_dependencies(Cahokia tower96 rf01_shaders)
set_property(TARGET Cahokia APPEND PROPERTY LINK_DEPENDS "$<TARGET_FILE:tower96>" "${tower_shaders}")
add_custom_command(TARGET Cahokia POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "$<TARGET_FILE:tower96>" "$<TARGET_BUNDLE_DIR:Cahokia>/Contents/MacOS/tower96"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "${tower_shaders}" "$<TARGET_BUNDLE_DIR:Cahokia>/Contents/Resources/tower-all.metal"
    VERBATIM)

# Sign last. Copying a resource afterwards would invalidate the signature.
add_custom_command(TARGET Cahokia POST_BUILD
    COMMAND codesign --force --sign - "$<TARGET_BUNDLE_DIR:Cahokia>"
    VERBATIM)
add_custom_target(cahokia_native DEPENDS Cahokia)

add_test(NAME cahokia_core_checks COMMAND "$<TARGET_FILE:Cahokia>" test)

# Drive the real graph window offscreen. It needs a logged-in Mac session but
# no Houdini or Disney files. Every run starts from an empty study folder.
set(graph_ui_output "${CMAKE_CURRENT_BINARY_DIR}/graph-ui")
add_test(NAME cahokia_graph_ui_clean COMMAND "${CMAKE_COMMAND}" -E rm -rf "${graph_ui_output}")
add_test(NAME cahokia_graph_ui COMMAND "$<TARGET_FILE:Cahokia>")
set_tests_properties(cahokia_graph_ui_clean PROPERTIES FIXTURES_SETUP cahokia_graph_ui_output)
set_tests_properties(cahokia_graph_ui PROPERTIES
    FIXTURES_REQUIRED cahokia_graph_ui_output
    ENVIRONMENT "CAHOKIA_NETWORK_TEST=${graph_ui_output};CAHOKIA_NATIVE_TEST=1;CAHOKIA_SPARSE_TEST=1"
    # macOS aborts GPU work that starves the desktop, so never overlap it.
    RUN_SERIAL TRUE
    TIMEOUT 300)
