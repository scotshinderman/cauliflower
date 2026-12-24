cmake_minimum_required(VERSION 3.20)
project(CloudSim LANGUAGES CXX OBJCXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_OBJCXX_STANDARD 20)
add_compile_options(-fobjc-arc) # Xcode ignores per-language conditions here.
include(cmake/Shaders.cmake)
enable_testing()

# Each builds one app, which is also its own command line.
add_subdirectory(scenes/rf01)
option(CAHOKIA "Build the Cahokia renderer and graph viewer (needs OpenVDB)" ON)
if(CAHOKIA)
  add_subdirectory(Cahokia-study/native)
endif()
