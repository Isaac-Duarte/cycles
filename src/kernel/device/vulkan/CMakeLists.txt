# SPDX-FileCopyrightText: 2026 Blender Foundation
#
# SPDX-License-Identifier: Apache-2.0

find_program(VULKAN_GLSLC_EXECUTABLE NAMES glslc REQUIRED)
find_program(VULKAN_SPIRV_VAL_EXECUTABLE NAMES spirv-val)

set(VULKAN_SHADER_DIR "${CMAKE_CURRENT_SOURCE_DIR}/shaders")

set(VULKAN_SHADER_HEADERS
  ${VULKAN_SHADER_DIR}/common.glsl
  ${VULKAN_SHADER_DIR}/params.glsl
  ${VULKAN_SHADER_DIR}/params_ext.glsl
  ${VULKAN_SHADER_DIR}/rng.glsl
  ${VULKAN_SHADER_DIR}/state.glsl
  ${VULKAN_SHADER_DIR}/bvh2.glsl
  ${VULKAN_SHADER_DIR}/svm.glsl
  ${VULKAN_SHADER_DIR}/light.glsl
  ${VULKAN_SHADER_DIR}/volume.glsl
)

set(VULKAN_COMPUTE_SHADERS
  integrator_reset
  integrator_init_from_camera
  integrator_intersect_closest
  integrator_intersect_shadow
  integrator_intersect_volume_stack
  integrator_shade_background
  integrator_shade_surface
  integrator_shade_shadow
  integrator_shade_light_nee
  integrator_shade_light_forward
  integrator_shade_volume
  integrator_shade_volume_ray_marching
  integrator_queued_paths_array
  integrator_queued_shadow_paths_array
  integrator_active_paths_array
  integrator_sorted_paths_array
  integrator_terminated_paths_array
  integrator_terminated_shadow_paths_array
  integrator_compact_paths_array
  integrator_compact_shadow_paths_array
  integrator_compact_states
  integrator_compact_shadow_states
  prefix_sum
  adaptive_sampling_convergence_check
  adaptive_sampling_filter_x
  adaptive_sampling_filter_y
  volume_guiding_filter_x
  volume_guiding_filter_y
  shader_eval_background
  shader_eval_volume_density
)

set(VULKAN_SPV_OUTPUTS "")

foreach(shader_name ${VULKAN_COMPUTE_SHADERS})
  set(shader_src "${VULKAN_SHADER_DIR}/${shader_name}.comp")
  set(shader_spv "${CMAKE_CURRENT_BINARY_DIR}/${shader_name}.spv")

  if(VULKAN_SPIRV_VAL_EXECUTABLE)
    add_custom_command(
      OUTPUT ${shader_spv}
      COMMAND ${VULKAN_GLSLC_EXECUTABLE}
        --target-env=vulkan1.4
        --target-spv=spv1.6
        -O
        -I ${VULKAN_SHADER_DIR}
        ${shader_src}
        -o ${shader_spv}
      COMMAND ${VULKAN_SPIRV_VAL_EXECUTABLE}
        --target-env vulkan1.4
        --scalar-block-layout
        ${shader_spv}
      DEPENDS ${shader_src} ${VULKAN_SHADER_HEADERS}
      COMMENT "Compiling & validating Vulkan SPIR-V shader ${shader_name}.spv"
    )
  else()
    add_custom_command(
      OUTPUT ${shader_spv}
      COMMAND ${VULKAN_GLSLC_EXECUTABLE}
        --target-env=vulkan1.4
        --target-spv=spv1.6
        -O
        -I ${VULKAN_SHADER_DIR}
        ${shader_src}
        -o ${shader_spv}
      DEPENDS ${shader_src} ${VULKAN_SHADER_HEADERS}
      COMMENT "Compiling Vulkan SPIR-V shader ${shader_name}.spv"
    )
  endif()

  delayed_install("${CMAKE_CURRENT_BINARY_DIR}" "${shader_name}.spv" ${CYCLES_INSTALL_PATH}/lib/vulkan)
  list(APPEND VULKAN_SPV_OUTPUTS ${shader_spv})
endforeach()

add_custom_target(cycles_kernel_vulkan
  ALL
  DEPENDS ${VULKAN_SPV_OUTPUTS}
  SOURCES ${VULKAN_SHADER_HEADERS}
)
cycles_set_solution_folder(cycles_kernel_vulkan)
