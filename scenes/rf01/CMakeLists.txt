# Keep runtime names compatible with build.sh, test-viewer.sh and render-sequence.sh.
find_package(Python3 REQUIRED COMPONENTS Interpreter)
option(RF01_PAIR_FINE "Read a 192-wide first recording instead of 96" OFF)
set(RF01_SPIN "" CACHE FILEPATH "First saved simulation (.bin)")
set(RF01_FINE "" CACHE FILEPATH "Second saved simulation (192-wide .bin)")
set(RF01_REFERENCE "" CACHE PATH "Directory of PyCLES reference PNGs")
set(RF01_DECK "" CACHE PATH "Directory of rendered 3D PNGs")

add_library(rf01_common INTERFACE)
target_include_directories(rf01_common INTERFACE "${PROJECT_SOURCE_DIR}/src")
target_compile_options(rf01_common INTERFACE -fobjc-arc)
target_link_libraries(rf01_common INTERFACE "-framework Metal" "-framework Cocoa")

# Independent of the Disney renderer. Keep the legacy raw format available
# on Macs without OpenVDB and in the standalone shell build.
option(RF01_OPENVDB "Enable RF01 field recordings when available" ON)
if(RF01_OPENVDB)
  find_package(OpenVDB CONFIG QUIET)
  if(TARGET OpenVDB::openvdb)
    add_library(rf01_vdb STATIC DensityVDB.cpp)
    # Prefer Homebrew headers over other OpenVDB versions on the SDK search path.
    set_property(TARGET rf01_vdb PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
    target_link_libraries(rf01_vdb PRIVATE OpenVDB::openvdb)
    target_compile_definitions(rf01_vdb PUBLIC RF01_VDB=1)
  else()
    message(STATUS "RF01 will use raw liquid density files (OpenVDB unavailable)")
  endif()
endif()

# Metal is compiled at runtime. Generate the WENO function once for both grids.
set(out "${CMAKE_CURRENT_BINARY_DIR}")
add_custom_command(OUTPUT face.metal all.metal fine.metal tower-all.metal
  COMMAND "${CMAKE_COMMAND}" "-Dpython=${Python3_EXECUTABLE}" -P "${CMAKE_CURRENT_SOURCE_DIR}/shaders.cmake"
  DEPENDS generate.py pressure.metal bomex.metal flow.metal tower.metal shaders.cmake VERBATIM)
add_custom_target(rf01_shaders DEPENDS face.metal all.metal fine.metal tower-all.metal)

foreach(n IN ITEMS 96 192)
  set(suffix "")
  if(n EQUAL 192)
    set(suffix 192)
  endif()
  set(solver rf01_solve${suffix})
  add_executable(${solver} solve.mm)
  set_target_properties(${solver} PROPERTIES OUTPUT_NAME solve${suffix})
  add_dependencies(${solver} rf01_shaders)
  add_library(rf01_live${n} OBJECT live.mm)
  foreach(target IN ITEMS ${solver} rf01_live${n})
    target_compile_definitions(${target} PRIVATE RF_N=${n})
    target_link_libraries(${target} PRIVATE rf01_common)
  endforeach()
  add_test(NAME rf01_solver_${n} COMMAND ${solver})
  # One cloud, fed from below or evolved from a given shape. Cahokia bundles tower96.
  add_executable(tower${n} tower.mm)
  target_compile_definitions(tower${n} PRIVATE RF_N=${n})
  target_link_libraries(tower${n} PRIVATE rf01_common)
  add_dependencies(tower${n} rf01_shaders)
endforeach()

configure_file(deck.metal deck.metal COPYONLY)
add_library(rf01_deck STATIC DeckRenderer.mm)
target_link_libraries(rf01_deck PUBLIC rf01_common)
if(TARGET rf01_vdb)
  target_link_libraries(rf01_deck PUBLIC rf01_vdb)
  foreach(n IN ITEMS 96 192)
    target_link_libraries(rf01_live${n} PUBLIC rf01_vdb)
  endforeach()
endif()
add_executable(rf01_render deck.mm)
target_link_libraries(rf01_render PRIVATE rf01_deck)
set_target_properties(rf01_render PROPERTIES OUTPUT_NAME deck)

add_test(NAME rf01_tower COMMAND tower96)

add_executable(rf01_viewer MACOSX_BUNDLE viewer.mm Studio.mm Canvas.mm RunPanel.mm)
target_compile_definitions(rf01_viewer PRIVATE RF_N=$<IF:$<BOOL:${RF01_PAIR_FINE}>,192,96>)
target_link_libraries(rf01_viewer PRIVATE rf01_live96 rf01_live192 rf01_deck
  "-framework AVFoundation" "-framework CoreVideo" "-framework CoreMedia")
add_dependencies(rf01_viewer rf01_shaders)
set(bundle local.cauliflower.rf01)
if(RF01_PAIR_FINE)
  string(APPEND bundle .inversion)
elseif(RF01_FINE)
  string(APPEND bundle .comparison)
endif()
set_target_properties(rf01_viewer PROPERTIES OUTPUT_NAME RF01
  MACOSX_BUNDLE_GUI_IDENTIFIER "${bundle}" MACOSX_BUNDLE_BUNDLE_VERSION 1)

# Repackage on shader or recording changes even if no host sources changed.
set(inputs "${out}/all.metal" "${out}/deck.metal")
foreach(file IN ITEMS RF01_SPIN RF01_FINE)
  if(${file})
    list(APPEND inputs "${${file}}")
  endif()
endforeach()
foreach(dir IN ITEMS RF01_REFERENCE RF01_DECK)
  if(${dir})
    file(GLOB images CONFIGURE_DEPENDS "${${dir}}/*.png")
    if(NOT images)
      message(FATAL_ERROR "No PNG files in ${${dir}}")
    endif()
    list(APPEND inputs ${images})
  endif()
endforeach()
configure_file(package.cmake.in package.cmake @ONLY)
set_property(TARGET rf01_viewer APPEND PROPERTY LINK_DEPENDS "${out}/package.cmake" ${inputs})
add_custom_command(TARGET rf01_viewer POST_BUILD
  COMMAND "${CMAKE_COMMAND}" "-Dapp=$<TARGET_BUNDLE_DIR:rf01_viewer>" -P "${out}/package.cmake"
  COMMAND codesign --force --sign - "$<TARGET_BUNDLE_DIR:rf01_viewer>"
  COMMAND codesign --verify "$<TARGET_BUNDLE_DIR:rf01_viewer>" VERBATIM)

add_custom_target(rf01 DEPENDS rf01_solve rf01_solve192 rf01_viewer rf01_render)

find_path(RF01_PYCLES_INCLUDE advection_interpolation.h
  HINTS "$ENV{PYCLES}/Csrc" "$ENV{HOME}/dev/pycles/Csrc")
if(RF01_PYCLES_INCLUDE)
  configure_file(check.metal check.metal COPYONLY)
  add_executable(rf01_check check.mm)
  target_include_directories(rf01_check PRIVATE "${RF01_PYCLES_INCLUDE}")
  target_link_libraries(rf01_check PRIVATE rf01_common)
  add_dependencies(rf01_check rf01_shaders)
  add_dependencies(rf01 rf01_check)
  add_test(NAME rf01_interpolation COMMAND rf01_check)
endif()

add_test(NAME rf01_recording COMMAND "${Python3_EXECUTABLE}"
  "${CMAKE_CURRENT_SOURCE_DIR}/test-recording.py" "$<TARGET_FILE:rf01_viewer>")
set_tests_properties(rf01_recording PROPERTIES RUN_SERIAL TRUE TIMEOUT 240)

if(TARGET rf01_vdb)
  add_executable(rf01_convert convert.cpp)
  target_link_libraries(rf01_convert PRIVATE rf01_vdb)
  add_dependencies(rf01 rf01_convert)

  add_executable(rf01_resample resample.mm)
  target_link_libraries(rf01_resample PRIVATE rf01_common rf01_live96 rf01_live192)
  add_dependencies(rf01_resample rf01_shaders)
  add_dependencies(rf01 rf01_resample)
  add_executable(rf01_faces recover.mm)
  target_link_libraries(rf01_faces PRIVATE rf01_common rf01_vdb)
  add_dependencies(rf01 rf01_faces)
endif()

add_executable(bomex bomex.mm)
target_compile_definitions(bomex PRIVATE RF_N=192)
target_link_libraries(bomex PRIVATE rf01_common)
add_dependencies(bomex rf01_shaders)
add_dependencies(rf01 bomex)
add_test(NAME rf01_bomex COMMAND bomex)
add_test(NAME rf01_bomex_recording COMMAND "${Python3_EXECUTABLE}"
  "${CMAKE_CURRENT_SOURCE_DIR}/test-recording.py" "$<TARGET_FILE:rf01_viewer>")
set_tests_properties(rf01_bomex_recording PROPERTIES RUN_SERIAL TRUE TIMEOUT 240 ENVIRONMENT "BOMEX_TEST=1")
add_executable(bomex_clouds clouds.mm)
target_link_libraries(bomex_clouds PRIVATE rf01_common)
add_dependencies(rf01 bomex_clouds)
add_test(NAME rf01_bomex_calm COMMAND bomex)
set_tests_properties(rf01_bomex_calm PROPERTIES ENVIRONMENT "BOMEX_CALM=1")
