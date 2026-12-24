find_program(XCRUN_EXECUTABLE xcrun REQUIRED)

# add_shaders(APP SOURCES a.metal ... [HEADERS b.metal ...] [INCLUDES dir ...]
#             [OPTIONS flag ...])
#
# Compile the sources into the app's default.metallib and sign the app. A source's
# COMPILE_OPTIONS property adds flags after OPTIONS. HEADERS are the files the
# sources include. A change to any of them recompiles every source.
function(add_shaders app)
  cmake_parse_arguments(PARSE_ARGV 1 arg "" "" "SOURCES;HEADERS;INCLUDES;OPTIONS")
  list(TRANSFORM arg_INCLUDES PREPEND "-I")
  set(folder "${CMAKE_CURRENT_BINARY_DIR}/shaders")
  file(MAKE_DIRECTORY "${folder}")
  set(objects)
  foreach(source IN LISTS arg_SOURCES)
    cmake_path(GET source STEM name)
    cmake_path(ABSOLUTE_PATH source)
    get_source_file_property(extra "${source}" COMPILE_OPTIONS)
    if(NOT extra)
      set(extra)
    endif()
    add_custom_command(OUTPUT "${folder}/${name}.air"
      COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metal ${arg_OPTIONS} ${extra} ${arg_INCLUDES}
              -c "${source}" -o "${folder}/${name}.air"
      DEPENDS "${source}" ${arg_HEADERS} VERBATIM)
    list(APPEND objects "${folder}/${name}.air")
  endforeach()
  set(library "${folder}/default.metallib")
  add_custom_command(OUTPUT "${library}"
    COMMAND "${XCRUN_EXECUTABLE}" -sdk macosx metallib ${objects} -o "${library}"
    DEPENDS ${objects} VERBATIM)

  # List the shaders in Xcode without compiling them a second time.
  set_source_files_properties(${arg_SOURCES} ${arg_HEADERS} PROPERTIES HEADER_FILE_ONLY ON)
  target_sources(${app} PRIVATE ${arg_SOURCES} ${arg_HEADERS} "${library}")
  # Relink after a shader change so the copy and signature are never stale.
  set_property(TARGET ${app} APPEND PROPERTY LINK_DEPENDS "${library}")
  set(resources "$<TARGET_BUNDLE_CONTENT_DIR:${app}>/Resources")
  add_custom_command(TARGET ${app} POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${resources}"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${library}" "${resources}/default.metallib"
    COMMAND codesign --force --sign - "$<TARGET_BUNDLE_DIR:${app}>"
    VERBATIM)
endfunction()
