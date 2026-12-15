set(src "${CMAKE_CURRENT_LIST_DIR}")
execute_process(COMMAND "${python}" "${src}/generate.py"
  OUTPUT_VARIABLE face COMMAND_ERROR_IS_FATAL ANY)
file(READ "${src}/pressure.metal" pressure)
file(READ "${src}/flow.metal" flow)
file(WRITE face.metal "${face}")
file(WRITE all.metal "${pressure}${face}${flow}")
file(WRITE fine.metal "#define RF_N 192\n${pressure}${face}${flow}")
