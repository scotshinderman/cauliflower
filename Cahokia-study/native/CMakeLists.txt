find_package(OpenVDB CONFIG REQUIRED)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD 20)

set(cahokia_sources
    Assembly.cpp Recipe.cpp Image.cpp Renderer.mm MetalCapture.hpp MetalUtils.mm Bitmap.mm
    Shapes.cpp Mountain.cpp Fog.cpp HeroVolume.cpp
    NetworkVolume.cpp Shade.cpp Compare.cpp
    Billowy.cpp DensityProfile.cpp HeroTransport.cpp HeroFinish.cpp
    NodeCompute.mm Sparse.mm
    Main.mm Tests.mm Verify.mm CommandLine.mm
    Viewer.mm Canvas.mm Graph.mm BasicWindow.mm Network.mm NetworkCanvas.mm HeroWindow.mm SeedRun.mm SeedSettings.mm
    ShapeMain.cpp ShapeProbe.cpp MountainMain.cpp BillowyMain.cpp
    BillowyPreview.mm sites.cpp first_pass.cpp Octave.cpp WarpCompare.cpp
    FlowCompare.cpp FirstDifference.cpp Hero.cpp HeroMeasure.cpp SeedNoise.cpp
    DisneyTransport.mm HeroThermo.mm HeroMinute.mm Shoulder.mm Fit.cpp)

add_library(cahokia_core STATIC ${cahokia_sources})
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
set_source_files_properties(HeroThermo.mm PROPERTIES
    COMPILE_DEFINITIONS "RF01_SOURCE=\"${PROJECT_BINARY_DIR}/scenes/rf01/all.metal\"")
set_source_files_properties(HeroMinute.mm PROPERTIES
    COMPILE_FLAGS "-I${PROJECT_SOURCE_DIR}/scenes/rf01"
    COMPILE_DEFINITIONS "RF_N=384")
target_link_libraries(cahokia_core
    PUBLIC OpenVDB::openvdb rf01_common
    PRIVATE "-framework QuartzCore")
add_dependencies(cahokia_core rf01_shaders)

set(cahokia_resources Billowy.json assembly.txt)
set_source_files_properties(${cahokia_resources}
    PROPERTIES MACOSX_PACKAGE_LOCATION Resources HEADER_FILE_ONLY ON)
set(cahokia_metal_sources Lighting.metal Motion.metal NodeCompute.metal)
set_source_files_properties(${cahokia_metal_sources} SparseLibrary.metal
    PROPERTIES HEADER_FILE_ONLY ON)
add_executable(Cahokia MACOSX_BUNDLE
    AppMain.mm ${cahokia_resources} ${cahokia_metal_sources})
set_source_files_properties(AppMain.mm PROPERTIES COMPILE_OPTIONS -fobjc-arc)
target_link_libraries(Cahokia PRIVATE cahokia_core "-framework Cocoa")
set_target_properties(Cahokia PROPERTIES
    MACOSX_BUNDLE_GUI_IDENTIFIER "local.cauliflower.Cahokia"
    XCODE_ATTRIBUTE_MTL_FAST_MATH "NO")

find_program(XCRUN_EXECUTABLE xcrun REQUIRED)
set(sparse_air "${CMAKE_CURRENT_BINARY_DIR}/SparseLibrary.air")
set(sparse_metallib "${CMAKE_CURRENT_BINARY_DIR}/sparse.metallib")
add_custom_command(OUTPUT "${sparse_air}"
  COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metal -fno-fast-math
          -I "${CMAKE_CURRENT_SOURCE_DIR}" -c
          "${CMAKE_CURRENT_SOURCE_DIR}/SparseLibrary.metal" -o "${sparse_air}"
  DEPENDS SparseLibrary.metal Sparse.metal Diffusion.metal NodeCompute.metal Lighting.metal
          LightingSettings.h Scatter.metal
  VERBATIM)
add_custom_command(OUTPUT "${sparse_metallib}"
  COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metallib "${sparse_air}" -o "${sparse_metallib}"
  DEPENDS "${sparse_air}"
  VERBATIM)
add_custom_target(cahokia_sparse_metallib DEPENDS "${sparse_metallib}")
add_dependencies(Cahokia cahokia_sparse_metallib)
add_custom_command(TARGET Cahokia POST_BUILD
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different
          "${sparse_metallib}" "$<TARGET_BUNDLE_DIR:Cahokia>/Contents/Resources/sparse.metallib"
  VERBATIM)

set(minute_air "${CMAKE_CURRENT_BINARY_DIR}/MinuteLibrary.air")
set(minute_metallib "${CMAKE_CURRENT_BINARY_DIR}/minute.metallib")
add_custom_command(OUTPUT "${minute_air}"
  COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metal -fno-fast-math
          -I "${CMAKE_CURRENT_SOURCE_DIR}" -I "${PROJECT_BINARY_DIR}/scenes/rf01"
          -c "${CMAKE_CURRENT_SOURCE_DIR}/MinuteLibrary.metal" -o "${minute_air}"
  DEPENDS MinuteLibrary.metal Minute.metal Lighting.metal LightingSettings.h Scatter.metal
          "${PROJECT_BINARY_DIR}/scenes/rf01/all.metal"
  VERBATIM)
add_custom_command(OUTPUT "${minute_metallib}"
  COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metallib "${minute_air}" -o "${minute_metallib}"
  DEPENDS "${minute_air}"
  VERBATIM)
add_custom_target(cahokia_minute_metallib DEPENDS "${minute_metallib}")
add_dependencies(cahokia_minute_metallib rf01_shaders)
add_dependencies(Cahokia cahokia_minute_metallib)
add_custom_command(TARGET Cahokia POST_BUILD
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different
          "${minute_metallib}" "$<TARGET_BUNDLE_DIR:Cahokia>/Contents/Resources/minute.metallib"
  VERBATIM)

set(metal_air_files)
foreach(shader IN LISTS cahokia_metal_sources)
  get_filename_component(shader_name "${shader}" NAME_WE)
  set(air "${CMAKE_CURRENT_BINARY_DIR}/${shader_name}.air")
  add_custom_command(OUTPUT "${air}"
    COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metal
            -fno-fast-math -I "${CMAKE_CURRENT_SOURCE_DIR}" -c
            "${CMAKE_CURRENT_SOURCE_DIR}/${shader}" -o "${air}"
    DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/${shader}"
            Lighting.metal LightingSettings.h Scatter.metal NodeCompute.metal Motion.metal
    VERBATIM)
  list(APPEND metal_air_files "${air}")
endforeach()
set(metallib "${CMAKE_CURRENT_BINARY_DIR}/default.metallib")
add_custom_command(OUTPUT "${metallib}"
  COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metallib ${metal_air_files} -o "${metallib}"
  DEPENDS ${metal_air_files}
  VERBATIM)
add_custom_target(cahokia_metallib DEPENDS "${metallib}")
add_dependencies(Cahokia cahokia_metallib)
add_custom_command(TARGET Cahokia POST_BUILD
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different
          "${metallib}" "$<TARGET_BUNDLE_DIR:Cahokia>/Contents/Resources/default.metallib"
  VERBATIM)

add_custom_command(TARGET Cahokia POST_BUILD
    COMMAND codesign --force --sign - "$<TARGET_BUNDLE_DIR:Cahokia>"
    VERBATIM)

add_test(NAME cahokia_core_checks COMMAND "$<TARGET_FILE:Cahokia>" test)
add_custom_target(cahokia_native DEPENDS Cahokia)
