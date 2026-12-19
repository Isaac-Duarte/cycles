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
  ${VULKAN_SHADER_DIR}/film_convert_common.glsl
  ${VULKAN_SHADER_DIR}/shade_surface_common.glsl
)

set(VULKAN_COMPUTE_SHADERS
  integrator_reset
  integrator_init_from_camera
  integrator_intersect_closest
  integrator_intersect_shadow
  integrator_intersect_volume_stack
  integrator_intersect_dedicated_light
  integrator_intersect_subsurface
  integrator_intersect_mnee
  integrator_shade_background
  integrator_shade_surface
  integrator_shade_surface_raytrace
  integrator_shade_shadow
  integrator_shade_light_nee
  integrator_shade_light_forward
  integrator_shade_volume
  integrator_shade_volume_ray_marching
  integrator_shade_dedicated_light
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
  cryptomatte_postprocess
  shader_eval_background
  shader_eval_displace
  shader_eval_volume_density
  film_convert_combined
  film_convert_combined_half_rgba
  film_convert_float
  film_convert_float3
  film_convert_float4
)

# Parameterized film_convert_* variants compiled from film_convert_dispatch.comp
# (format: "kernel_name:FILM_VARIANT_CONST:CHANNELS:HALF_RGBA")
set(VULKAN_FILM_CONVERT_DISPATCH_VARIANTS
  "film_convert_depth:FILM_VARIANT_DEPTH:1:0"
  "film_convert_depth_half_rgba:FILM_VARIANT_DEPTH:1:1"
  "film_convert_mist:FILM_VARIANT_MIST:1:0"
  "film_convert_mist_half_rgba:FILM_VARIANT_MIST:1:1"
  "film_convert_volume_majorant:FILM_VARIANT_VOLUME_MAJORANT:1:0"
  "film_convert_volume_majorant_half_rgba:FILM_VARIANT_VOLUME_MAJORANT:1:1"
  "film_convert_sample_count:FILM_VARIANT_SAMPLE_COUNT:1:0"
  "film_convert_sample_count_half_rgba:FILM_VARIANT_SAMPLE_COUNT:1:1"
  "film_convert_float_half_rgba:FILM_VARIANT_FLOAT:1:1"
  "film_convert_light_path:FILM_VARIANT_LIGHT_PATH:3:0"
  "film_convert_light_path_half_rgba:FILM_VARIANT_LIGHT_PATH:3:1"
  "film_convert_rgbe:FILM_VARIANT_RGBE:3:0"
  "film_convert_rgbe_half_rgba:FILM_VARIANT_RGBE:3:1"
  "film_convert_float3_half_rgba:FILM_VARIANT_FLOAT3:3:1"
  "film_convert_motion:FILM_VARIANT_MOTION:4:0"
  "film_convert_motion_half_rgba:FILM_VARIANT_MOTION:4:1"
  "film_convert_cryptomatte:FILM_VARIANT_CRYPTOMATTE:4:0"
  "film_convert_cryptomatte_half_rgba:FILM_VARIANT_CRYPTOMATTE:4:1"
  "film_convert_shadow_catcher:FILM_VARIANT_SHADOW_CATCHER:4:0"
  "film_convert_shadow_catcher_half_rgba:FILM_VARIANT_SHADOW_CATCHER:4:1"
  "film_convert_shadow_catcher_matte_with_shadow:FILM_VARIANT_SHADOW_CATCHER_MATTE_WITH_SHADOW:4:0"
  "film_convert_shadow_catcher_matte_with_shadow_half_rgba:FILM_VARIANT_SHADOW_CATCHER_MATTE_WITH_SHADOW:4:1"
  "film_convert_float4_half_rgba:FILM_VARIANT_FLOAT4:4:1"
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

set(VULKAN_FILM_CONVERT_DISPATCH_SRC "${VULKAN_SHADER_DIR}/film_convert_dispatch.comp")
foreach(fc_entry ${VULKAN_FILM_CONVERT_DISPATCH_VARIANTS})
  string(REPLACE ":" ";" fc_parts "${fc_entry}")
  list(GET fc_parts 0 fc_name)
  list(GET fc_parts 1 fc_variant)
  list(GET fc_parts 2 fc_channels)
  list(GET fc_parts 3 fc_half_rgba)
  set(shader_spv "${CMAKE_CURRENT_BINARY_DIR}/${fc_name}.spv")

  if(VULKAN_SPIRV_VAL_EXECUTABLE)
    add_custom_command(
      OUTPUT ${shader_spv}
      COMMAND ${VULKAN_GLSLC_EXECUTABLE}
        --target-env=vulkan1.4
        --target-spv=spv1.6
        -O
        -DFILM_VARIANT=${fc_variant}
        -DFILM_CHANNELS=${fc_channels}
        -DFILM_HALF_RGBA=${fc_half_rgba}
        -I ${VULKAN_SHADER_DIR}
        ${VULKAN_FILM_CONVERT_DISPATCH_SRC}
        -o ${shader_spv}
      COMMAND ${VULKAN_SPIRV_VAL_EXECUTABLE}
        --target-env vulkan1.4
        --scalar-block-layout
        ${shader_spv}
      DEPENDS ${VULKAN_FILM_CONVERT_DISPATCH_SRC} ${VULKAN_SHADER_HEADERS}
      COMMENT "Compiling & validating Vulkan SPIR-V shader ${fc_name}.spv"
    )
  else()
    add_custom_command(
      OUTPUT ${shader_spv}
      COMMAND ${VULKAN_GLSLC_EXECUTABLE}
        --target-env=vulkan1.4
        --target-spv=spv1.6
        -O
        -DFILM_VARIANT=${fc_variant}
        -DFILM_CHANNELS=${fc_channels}
        -DFILM_HALF_RGBA=${fc_half_rgba}
        -I ${VULKAN_SHADER_DIR}
        ${VULKAN_FILM_CONVERT_DISPATCH_SRC}
        -o ${shader_spv}
      DEPENDS ${VULKAN_FILM_CONVERT_DISPATCH_SRC} ${VULKAN_SHADER_HEADERS}
      COMMENT "Compiling Vulkan SPIR-V shader ${fc_name}.spv"
    )
  endif()

  delayed_install("${CMAKE_CURRENT_BINARY_DIR}" "${fc_name}.spv" ${CYCLES_INSTALL_PATH}/lib/vulkan)
  list(APPEND VULKAN_SPV_OUTPUTS ${shader_spv})
endforeach()

add_custom_target(cycles_kernel_vulkan
  ALL
  DEPENDS ${VULKAN_SPV_OUTPUTS}
  SOURCES ${VULKAN_SHADER_HEADERS}
)
cycles_set_solution_folder(cycles_kernel_vulkan)
