add_executable(RF01 MACOSX_BUNDLE
    main.mm Commands.cpp
    # Solver
    "${PROJECT_SOURCE_DIR}/src/Compute.mm" physics.mm engine.mm sim.mm integrate.mm
    snapshot.cpp profiles.mm solve.mm bomex.mm
    # Recording
    live.mm Checkpoint.mm Recording.mm RecordingTest.mm DensityIO.mm Movie.mm
    # Window
    viewer.mm Canvas.mm RunPanel.mm Studio.mm DeckRenderer.mm
    # Other commands
    clouds.mm deck.mm weno.mm convert.cpp recover.mm resample.mm)
target_include_directories(RF01 PRIVATE "${PROJECT_SOURCE_DIR}/src")
target_link_libraries(RF01 PRIVATE "-framework Cocoa" "-framework Metal"
    "-framework AVFoundation" "-framework CoreVideo" "-framework CoreMedia")
set_target_properties(RF01 PROPERTIES
    MACOSX_BUNDLE_GUI_IDENTIFIER local.cauliflower.rf01 MACOSX_BUNDLE_BUNDLE_VERSION 1
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER local.cauliflower.rf01)
add_shaders(RF01
    SOURCES solver.metal deck.metal weno.metal
    HEADERS pressure.metal bomex.metal face.metal flow.metal)

# Without OpenVDB, recordings use raw files.
option(RF01_OPENVDB "Record RF01 fields as OpenVDB when it is installed" ON)
if(RF01_OPENVDB)
  find_package(OpenVDB CONFIG QUIET)
endif()
if(RF01_OPENVDB AND TARGET OpenVDB::openvdb)
  target_sources(RF01 PRIVATE DensityVDB.cpp)
  target_compile_definitions(RF01 PRIVATE RF01_VDB=1)
  target_link_libraries(RF01 PRIVATE OpenVDB::openvdb)
  # Prefer Homebrew headers over other OpenVDB versions on the SDK search path.
  set_property(TARGET RF01 PROPERTY NO_SYSTEM_FROM_IMPORTED ON)
endif()

set(rf01 "$<TARGET_FILE:RF01>")
add_test(NAME rf01_solver_96 COMMAND "${rf01}" solve)
add_test(NAME rf01_solver_192 COMMAND "${rf01}" solve cells=192)
add_test(NAME rf01_bomex COMMAND "${rf01}" bomex)
add_test(NAME rf01_bomex_calm COMMAND "${rf01}" bomex calm=1)

# Compare the interpolation with the original if a PyCLES checkout is present.
find_path(RF01_PYCLES_INCLUDE advection_interpolation.h
    HINTS "$ENV{PYCLES}/Csrc" "$ENV{HOME}/dev/pycles/Csrc")
if(RF01_PYCLES_INCLUDE)
  target_include_directories(RF01 PRIVATE "${RF01_PYCLES_INCLUDE}")
  target_compile_definitions(RF01 PRIVATE RF01_PYCLES=1)
  add_test(NAME rf01_interpolation COMMAND "${rf01}" weno)
endif()

find_package(Python3 COMPONENTS Interpreter)
if(Python3_FOUND)
  # face.metal is checked in, so only its test needs Python.
  add_test(NAME rf01_generated COMMAND "${Python3_EXECUTABLE}" generate.py --check face.metal
      WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
  foreach(name IN ITEMS rf01_recording rf01_bomex_recording)
    add_test(NAME ${name} COMMAND "${Python3_EXECUTABLE}"
        "${CMAKE_CURRENT_SOURCE_DIR}/test-recording.py" "${rf01}")
    set_tests_properties(${name} PROPERTIES RUN_SERIAL TRUE TIMEOUT 240)
  endforeach()
  set_tests_properties(rf01_bomex_recording PROPERTIES ENVIRONMENT "BOMEX_TEST=1")
endif()
