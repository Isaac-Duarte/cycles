/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_PARAMS_EXT_GLSL
#define VULKAN_SHADERS_PARAMS_EXT_GLSL

#include "params.glsl"

/* --------------------------------------------------------------------
 * Append-Only Extended ABI Mirrors (src/kernel/device/vulkan/params.h)
 *
 * Accessed via BDA off `pc.params_bda` so `params.glsl` stays untouched:
 *   - VulkanKernelDataExt      @ pc.params_bda + 2144ul (1056 bytes)
 *   - VulkanIntegratorStateExt @ pc.params_bda + 3200ul (1160 bytes)
 *   - VulkanFilmConvert        @ pc.params_bda + 4360ul (96 bytes)
 */

const uint64_t VULKAN_PARAMS_DATA_EXT_OFFSET = 2144ul;
const uint64_t VULKAN_PARAMS_STATE_EXT_OFFSET = 3200ul;
const uint64_t VULKAN_PARAMS_FILM_CONVERT_OFFSET = 4360ul;

const uint VKEXT_MAX_VOLUME_STACK_SIZE = 32u;
const uint VKEXT_LIGHT_LINK_SET_MAX = 64u;

/* Additional Volume / Shadow Linking / Feature Constants (namespaced VKEXT_ to avoid
 * any collision with common.glsl / params.glsl updates from parallel branches). */
const uint64_t VKEXT_KERNEL_FEATURE_VOLUME = (uint64_t(1) << 18);
const uint64_t VKEXT_KERNEL_FEATURE_LIGHT_PASSES = (uint64_t(1) << 21);
const uint64_t VKEXT_KERNEL_FEATURE_LIGHT_LINKING = (uint64_t(1) << 28);
const uint64_t VKEXT_KERNEL_FEATURE_SHADOW_LINKING = (uint64_t(1) << 29);

const int VKEXT_SD_HAS_LIGHT_PATH_NODE = (1 << 13);
const int VKEXT_SD_HAS_VOLUME = (1 << 18);
const int VKEXT_SD_HAS_ONLY_VOLUME = (1 << 19);
const int VKEXT_SD_HETEROGENEOUS_VOLUME = (1 << 20);
const int VKEXT_SD_VOLUME_EQUIANGULAR = (1 << 22);
const int VKEXT_SD_VOLUME_MIS = (1 << 23);
const int VKEXT_SD_VOLUME_CUBIC = (1 << 24);
const int VKEXT_SD_NEED_VOLUME_ATTRIBUTES = (1 << 28);

const uint VKEXT_SD_OBJECT_HAS_VOLUME = (1u << 4u);
const uint VKEXT_SD_OBJECT_HAS_VOLUME_ATTRIBUTES = (1u << 8u);
const uint VKEXT_SD_OBJECT_CAUSTICS_RECEIVER = (1u << 9u);

const uint VKEXT_PATH_RAY_TERMINATE = (PATH_RAY_TERMINATE_ON_NEXT_SURFACE |
                                       PATH_RAY_TERMINATE_IN_NEXT_VOLUME |
                                       PATH_RAY_TERMINATE_AFTER_TRANSPARENT |
                                       PATH_RAY_TERMINATE_AFTER_VOLUME);
const uint VKEXT_PATH_RAY_VOLUME_PRIMARY_TRANSMIT = (1u << 24u);
const uint VKEXT_PATH_RAY_SHADOW_FOR_LIGHT_LINKING = (1u << 25u);
const uint VKEXT_PATH_RAY_EXTINCTION = (1u << 26u);

const uint64_t VKEXT_LIGHT_LINK_MASK_ALL = ~uint64_t(0);

const int VKEXT_PRNG_VOLUME_PHASE = 3;
const int VKEXT_PRNG_VOLUME_RESERVOIR = 4;
const int VKEXT_PRNG_VOLUME_COLOR_CHANNEL = 4;
const int VKEXT_PRNG_VOLUME_SCATTER_DISTANCE = 5;
const int VKEXT_PRNG_VOLUME_EXPANSION_ORDER = 6;
const int VKEXT_PRNG_VOLUME_OFFSET = 6;
const int VKEXT_PRNG_VOLUME_SHADE_OFFSET = 7;
const int VKEXT_PRNG_BAKE_VOLUME_DENSITY_EVAL = 0;

const int VKEXT_VOLUME_BOUNDS_MAX = 1024;
const int VKEXT_VOLUME_OCTREE_MAX_DEPTH = 7;
const float VKEXT_VOLUME_THROUGHPUT_EPSILON = 1e-6;
const float VKEXT_VOLUME_SAMPLE_PDF_CUTOFF = 1e-8;
const float VKEXT_ID_NONE = 0.0;

/* --------------------------------------------------------------------
 * Extended Structs (scalar layout, exact match to C++ static_asserts;
 * namespaced VkExt* so params.glsl can independently declare Vulkan*Ext).
 */

struct VkExtTables {
  int filter_table_offset;
  int ggx_E;
  int ggx_Eavg;
  int ggx_glass_E;

  int ggx_glass_Eavg;
  int ggx_glass_inv_E;
  int ggx_glass_inv_Eavg;
  int sheen_ltc;

  int ggx_gen_schlick_ior_s;
  int ggx_gen_schlick_s;
  int thin_film_table;
  int pad0;
};

struct VkExtCamera {
  int use_dof_or_motion_blur;
  int num_motion_steps;
  int have_perspective_motion;
  int shutter_table_offset;

  int panorama_type;
  int rolling_shutter_type;
  int motion_position;
  int pad0;

  float fisheye_fov;
  float fisheye_lens;
  float fisheye_lens_polynomial_bias;
  float rolling_shutter_duration;

  vec4 equirectangular_range;
  vec4 fisheye_lens_polynomial_coefficients;
  vec4 central_cylindrical_range;

  float interocular_offset;
  float convergence_distance;
  float pole_merge_angle_from;
  float pole_merge_angle_to;

  vec4 ndctoworld[4];
  vec4 worldtoscreen[4];
  vec4 worldtondc[4];
  vec4 perspective_pre[4];
  vec4 perspective_post[4];
};

struct VkExtIntegrator {
  int ao_bounces;
  float ao_bounces_distance;
  float ao_bounces_factor;
  float ao_additive_factor;

  float differential_widen_scale;
  int use_caustics;
  int blue_noise_sequence_length;
  int use_volumes;

  int volume_ray_marching;
  int volume_max_steps;
  int has_shadow_catcher;
  int direct_light_sampling_type;

  float background_map_dD;
  int bvh_curve_subdivisions;
  uint bvh_use_hwrt;
  uint volume_stack_size;
};

struct VkExtFilm {
  vec4 rec709_to_r;
  vec4 rec709_to_g;
  vec4 rec709_to_b;
  vec4 white_xyz;

  int pass_roughness;
  int pass_motion;
  int pass_motion_weight;
  int pass_object_id;

  int pass_material_id;
  int pass_glossy_color;
  int pass_transmission_color;
  int pass_diffuse_direct;

  int pass_diffuse_indirect;
  int pass_glossy_direct;
  int pass_glossy_indirect;
  int pass_transmission_direct;

  int pass_transmission_indirect;
  int pass_volume_direct;
  int pass_volume_indirect;
  int pass_volume_scatter;

  int pass_volume_transmit;
  int pass_volume_majorant;
  int pass_volume_majorant_sample_count;
  int pass_ao;

  int pass_mist;
  float mist_start;
  float mist_inv_depth;
  float mist_falloff;

  int pass_aov_color;
  int pass_aov_value;
  int pass_lightgroup;
  int pass_shadow_catcher;

  int pass_shadow_catcher_sample_count;
  int pass_shadow_catcher_matte;
  int pass_denoising_albedo;
  int pass_denoising_normal;

  int pass_denoising_roughness;
  int pass_denoising_depth;
  int pass_cryptomatte;
  int cryptomatte_passes;

  int cryptomatte_depth;
  int denoising_pass_flag;
  int use_approximate_shadow_catcher;
  int pad0;
};

struct VkExtScene {
  float scene_time;
  float scene_frame;
  int bake_use;
  int bake_object_index;

  int bake_tri_offset;
  int bake_use_camera;
  float image_mip_bias;
  uint pad0;

  uint light_link_sets[64];
};

struct VkExtKernelData {
  VkExtTables tables;
  VkExtCamera cam;
  VkExtIntegrator integrator;
  VkExtFilm film;
  VkExtScene scene;
};

struct VkExtIntegratorState {
  uint64_t path_portal_bounce;
  uint64_t path_mnee_shadow_state;
  uint64_t path_mis_ray_object;
  uint64_t path_pass_diffuse_weight;
  uint64_t path_pass_glossy_weight;
  uint64_t path_denoising_feature_throughput;

  uint64_t subsurface_radius;
  uint64_t subsurface_N;
  uint64_t subsurface_albedo;
  uint64_t subsurface_anisotropy;

  uint64_t volume_stack_object[32];
  uint64_t volume_stack_shader[32];

  uint64_t shadow_volume_stack_object[32];
  uint64_t shadow_volume_stack_shader[32];

  uint64_t shadow_path_portal_bounce;
  uint64_t shadow_path_unshadowed_throughput;
  uint64_t shadow_path_pass_diffuse_weight;
  uint64_t shadow_path_pass_glossy_weight;

  uint64_t shadow_link_dedicated_light_weight;
  uint64_t shadow_link_last_isect_prim;
  uint64_t shadow_link_last_isect_object;
};

struct VkExtFilmConvert {
  int pass_offset;
  int pass_stride;

  int pass_use_exposure;
  int pass_use_filter;

  int pass_divide;
  int pass_indirect;

  int pass_combined;
  int pass_sample_count;
  int pass_adaptive_aux_buffer;
  int pass_motion_weight;
  int pass_shadow_catcher;
  int pass_shadow_catcher_sample_count;
  int pass_shadow_catcher_matte;
  int pass_background;

  float scale;
  float exposure;
  float scale_exposure;

  int use_approximate_shadow_catcher;
  int use_approximate_shadow_catcher_background;
  int show_active_pixels;

  int num_components;
  int pixel_stride;
  int is_denoised;
  int pad1;
};

/* Buffer references to extended param blocks */
layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer VkExtKernelDataBuf
{
  VkExtKernelData v;
};

layout(buffer_reference, scalar, buffer_reference_align = 8) readonly buffer VkExtIntegratorStateBuf
{
  VkExtIntegratorState v;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer VkExtFilmConvertBuf
{
  VkExtFilmConvert v;
};

#define params_data_ext VkExtKernelDataBuf(pc.params_bda + VULKAN_PARAMS_DATA_EXT_OFFSET).v
#define params_state_ext VkExtIntegratorStateBuf(pc.params_bda + VULKAN_PARAMS_STATE_EXT_OFFSET).v

/* Volume Octree Structs (src/kernel/types.h) */
struct VkExtOctreeRoot {
  vec3 scale;
  int id;
  vec3 translation;
  int shader;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer VkExtOctreeRootBuf
{
  VkExtOctreeRoot v[];
};

struct VkExtOctreeNode {
  int parent;
  int first_child;
  float sigma_min;
  float sigma_max;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer VkExtOctreeNodeBuf
{
  VkExtOctreeNode v[];
};

/* --------------------------------------------------------------------
 * RGBE Encoding / Decoding (exact match to src/util/types_rgbe.h)
 */

uint rgb_to_rgbe_u32(vec3 rgb)
{
  const float RGBE_MAX = 65280.0;
  float max_v = min(reduce_max_v3(abs(rgb)), RGBE_MAX);
  if (max_v < ldexp(0.5, -23)) {
    return 0u;
  }

  int e = max(-16, int(floor(log2(max_v)))) + 1;
  float v = ldexp(1.0, 8 - e);

  if (int(round(max_v * v)) == 256) {
    e += 1;
    v *= 0.5;
  }

  uint sign_bits = ((floatBitsToUint(rgb.x) >> 31u) << 7u) |
                   ((floatBitsToUint(rgb.y) >> 31u) << 6u) |
                   ((floatBitsToUint(rgb.z) >> 31u) << 5u);

  vec3 q = min(round(abs(rgb) * v), vec3(255.0));
  uint r = uint(q.x) & 0xFFu;
  uint g = uint(q.y) & 0xFFu;
  uint b = uint(q.z) & 0xFFu;
  uint eb = (uint(e + 15) & 0x1Fu) | sign_bits;
  return r | (g << 8u) | (b << 16u) | (eb << 24u);
}

vec3 rgbe_u32_to_rgb(uint bits)
{
  if (uintBitsToFloat(bits) == 0.0) {
    return vec3(0.0);
  }
  uint r = bits & 0xFFu;
  uint g = (bits >> 8u) & 0xFFu;
  uint b = (bits >> 16u) & 0xFFu;
  uint eb = (bits >> 24u) & 0xFFu;

  int e = int(eb & 0x1Fu);
  float f = ldexp(1.0, e - 23);
  vec3 res = vec3(float(r), float(g), float(b)) * f;

  res.x = uintBitsToFloat(floatBitsToUint(res.x) | ((eb & 0x80u) << 24u));
  res.y = uintBitsToFloat(floatBitsToUint(res.y) | ((eb & 0x40u) << 25u));
  res.z = uintBitsToFloat(floatBitsToUint(res.z) | ((eb & 0x20u) << 26u));
  return res;
}

/* --------------------------------------------------------------------
 * Packed Half3 Helpers (6 bytes per element: uint16_t[3])
 */

vec3 read_packed_half3(uint64_t bda, int idx)
{
  if (bda == 0ul) {
    return vec3(0.0);
  }
  U16Buf buf = U16Buf(bda);
  int base = idx * 3;
  return vec3(half_u16_to_float(buf.v[base + 0]),
              half_u16_to_float(buf.v[base + 1]),
              half_u16_to_float(buf.v[base + 2]));
}

void write_packed_half3(uint64_t bda, int idx, vec3 val)
{
  if (bda == 0ul) {
    return;
  }
  U16Buf buf = U16Buf(bda);
  int base = idx * 3;
  buf.v[base + 0] = float_to_half_u16(val.x);
  buf.v[base + 1] = float_to_half_u16(val.y);
  buf.v[base + 2] = float_to_half_u16(val.z);
}

/* --------------------------------------------------------------------
 * Extended Path & Shadow State Accessors
 */

uint state_get_volume_bounce(int s)
{
  return (params.state.path_volume_bounce != 0ul) ?
             uint(U16Buf(params.state.path_volume_bounce).v[s]) :
             0u;
}

void state_set_volume_bounce(int s, uint val)
{
  if (params.state.path_volume_bounce != 0ul) {
    U16Buf(params.state.path_volume_bounce).v[s] = uint16_t(val);
  }
}

uint state_get_volume_bounds_bounce(int s)
{
  return (params.state.path_volume_bounds_bounce != 0ul) ?
             uint(U16Buf(params.state.path_volume_bounds_bounce).v[s]) :
             0u;
}

void state_set_volume_bounds_bounce(int s, uint val)
{
  if (params.state.path_volume_bounds_bounce != 0ul) {
    U16Buf(params.state.path_volume_bounds_bounce).v[s] = uint16_t(val);
  }
}

uint shadow_get_volume_bounds_bounce(int sh)
{
  return (params.state.shadow_path_volume_bounds_bounce != 0ul) ?
             uint(U16Buf(params.state.shadow_path_volume_bounds_bounce).v[sh]) :
             0u;
}

void shadow_set_volume_bounds_bounce(int sh, uint val)
{
  if (params.state.shadow_path_volume_bounds_bounce != 0ul) {
    U16Buf(params.state.shadow_path_volume_bounds_bounce).v[sh] = uint16_t(val);
  }
}

float state_get_optical_depth(int s)
{
  return (params.state.path_optical_depth != 0ul) ? F32Buf(params.state.path_optical_depth).v[s] :
                                                    0.0;
}

void state_set_optical_depth(int s, float val)
{
  if (params.state.path_optical_depth != 0ul) {
    F32Buf(params.state.path_optical_depth).v[s] = val;
  }
}

void state_set_ray_previous_dt(int s, float val)
{
  if (params.state.ray_previous_dt != 0ul) {
    F32Buf(params.state.ray_previous_dt).v[s] = val;
  }
}

int state_get_mis_ray_object(int s)
{
  uint64_t bda = params_state_ext.path_mis_ray_object;
  return (bda != 0ul) ? I32Buf(bda).v[s] : OBJECT_NONE;
}

void state_set_mis_ray_object(int s, int val)
{
  uint64_t bda = params_state_ext.path_mis_ray_object;
  if (bda != 0ul) {
    I32Buf(bda).v[s] = val;
  }
}

uint state_get_shadow_link_weight(int s)
{
  uint64_t bda = params_state_ext.shadow_link_dedicated_light_weight;
  return (bda != 0ul) ? uint(U16Buf(bda).v[s]) : 0u;
}

void state_set_shadow_link_weight(int s, uint val)
{
  uint64_t bda = params_state_ext.shadow_link_dedicated_light_weight;
  if (bda != 0ul) {
    U16Buf(bda).v[s] = uint16_t(val);
  }
}

int state_get_shadow_link_last_prim(int s)
{
  uint64_t bda = params_state_ext.shadow_link_last_isect_prim;
  return (bda != 0ul) ? I32Buf(bda).v[s] : PRIM_NONE;
}

void state_set_shadow_link_last_prim(int s, int val)
{
  uint64_t bda = params_state_ext.shadow_link_last_isect_prim;
  if (bda != 0ul) {
    I32Buf(bda).v[s] = val;
  }
}

int state_get_shadow_link_last_object(int s)
{
  uint64_t bda = params_state_ext.shadow_link_last_isect_object;
  return (bda != 0ul) ? I32Buf(bda).v[s] : OBJECT_NONE;
}

void state_set_shadow_link_last_object(int s, int val)
{
  uint64_t bda = params_state_ext.shadow_link_last_isect_object;
  if (bda != 0ul) {
    I32Buf(bda).v[s] = val;
  }
}

/* --------------------------------------------------------------------
 * Volume Guiding Denoised Pass Offsets
 *
 * Per src/scene/film.cpp (finalize_passes + passes_order_compare), passes are
 * sorted descending by num_components then ascending by PassType.
 * PASS_VOLUME_SCATTER (DENOISED) and PASS_VOLUME_TRANSMIT (DENOISED) are 1-component
 * RGBE passes with the smallest PassType of any 1-component pass (18, 19 < PASS_DEPTH 32),
 * so they always occupy the 2 float slots immediately preceding the first 1-component
 * data pass (which always includes pass_sample_count / pass_volume_majorant).
 */

void volume_guiding_denoised_offsets(out int out_scatter_denoised, out int out_transmit_denoised)
{
  out_scatter_denoised = PASS_UNUSED;
  out_transmit_denoised = PASS_UNUSED;

  if (params_data_ext.film.pass_volume_scatter == PASS_UNUSED ||
      params_data_ext.film.pass_volume_transmit == PASS_UNUSED)
  {
    return;
  }

  int min_1comp = params.data.film.pass_stride;
  int p;

  p = params.data.film.pass_depth;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params.data.film.pass_sample_count;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);

  p = params_data_ext.film.pass_roughness;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_motion_weight;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_object_id;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_material_id;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_volume_majorant;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_volume_majorant_sample_count;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_mist;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_aov_value;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_shadow_catcher_sample_count;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_denoising_roughness;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);
  p = params_data_ext.film.pass_denoising_depth;
  if (p != PASS_UNUSED) min_1comp = min(min_1comp, p);

  if (min_1comp >= 2 && min_1comp <= params.data.film.pass_stride) {
    out_scatter_denoised = min_1comp - 2;
    out_transmit_denoised = min_1comp - 1;
  }
}

/* --------------------------------------------------------------------
 * Light Linking Helpers (src/kernel/integrator/shadow_linking.h)
 */

bool light_link_object_match(int object_receiver, int object_emitter)
{
  if ((params.data.kernel_features & VKEXT_KERNEL_FEATURE_LIGHT_LINKING) == 0ul) {
    return true;
  }
  if (object_receiver == OBJECT_NONE || object_emitter == OBJECT_NONE) {
    return true;
  }
  uint receiver_set = ObjectBuf(params.arrays.objects).v[object_receiver].receiver_light_set;
  uint64_t membership = ObjectBuf(params.arrays.objects).v[object_emitter].light_set_membership;
  return (membership & (uint64_t(1) << receiver_set)) != 0ul;
}

/* --------------------------------------------------------------------
 * Lightweight Volume Stack Helpers (0 B shared memory)
 *
 * Matches src/kernel/integrator/volume_stack.h. Placed in params_ext.glsl so
 * wavefront routing kernels (init_from_camera, intersect_closest,
 * intersect_volume_stack, compact_shadow_states, shade_surface_common) can
 * inspect and update the volume stack without pulling in volume SVM.
 */

struct VkVolumeStackEntry {
  int object;
  int shader;
};

VkVolumeStackEntry volume_stack_read(int state, int i)
{
  VkVolumeStackEntry e;
  uint64_t ob_bda = params_state_ext.volume_stack_object[i];
  uint64_t sh_bda = params_state_ext.volume_stack_shader[i];
  e.object = (ob_bda != 0ul) ? I32Buf(ob_bda).v[state] : OBJECT_NONE;
  e.shader = (sh_bda != 0ul) ? I32Buf(sh_bda).v[state] : SHADER_NONE;
  return e;
}

void volume_stack_write(int state, int i, int obj, int sh)
{
  uint64_t ob_bda = params_state_ext.volume_stack_object[i];
  uint64_t sh_bda = params_state_ext.volume_stack_shader[i];
  if (ob_bda != 0ul) {
    I32Buf(ob_bda).v[state] = obj;
  }
  if (sh_bda != 0ul) {
    I32Buf(sh_bda).v[state] = sh;
  }
}

VkVolumeStackEntry shadow_volume_stack_read(int sh_state, int i)
{
  VkVolumeStackEntry e;
  uint64_t ob_bda = params_state_ext.shadow_volume_stack_object[i];
  uint64_t sh_bda = params_state_ext.shadow_volume_stack_shader[i];
  e.object = (ob_bda != 0ul) ? I32Buf(ob_bda).v[sh_state] : OBJECT_NONE;
  e.shader = (sh_bda != 0ul) ? I32Buf(sh_bda).v[sh_state] : SHADER_NONE;
  return e;
}

void shadow_volume_stack_write(int sh_state, int i, int obj, int sh)
{
  uint64_t ob_bda = params_state_ext.shadow_volume_stack_object[i];
  uint64_t sh_bda = params_state_ext.shadow_volume_stack_shader[i];
  if (ob_bda != 0ul) {
    I32Buf(ob_bda).v[sh_state] = obj;
  }
  if (sh_bda != 0ul) {
    I32Buf(sh_bda).v[sh_state] = sh;
  }
}

VkVolumeStackEntry volume_stack_read_any(int s, int i, bool is_shadow)
{
  return is_shadow ? shadow_volume_stack_read(s, i) : volume_stack_read(s, i);
}

void volume_stack_copy_to_shadow(int sh_state, int state)
{
  if ((params.data.kernel_features & VKEXT_KERNEL_FEATURE_VOLUME) == 0ul) {
    return;
  }
  int max_sz = int(min(params_data_ext.integrator.volume_stack_size, VKEXT_MAX_VOLUME_STACK_SIZE));
  for (int i = 0; i < max_sz; ++i) {
    VkVolumeStackEntry e = volume_stack_read(state, i);
    shadow_volume_stack_write(sh_state, i, e.object, e.shader);
    if (e.shader == SHADER_NONE) {
      break;
    }
  }
}

bool volume_stack_is_empty(int state)
{
  if ((params.data.kernel_features & VKEXT_KERNEL_FEATURE_VOLUME) == 0ul) {
    return true;
  }
  return volume_stack_read(state, 0).shader == SHADER_NONE;
}

bool shadow_volume_stack_is_empty(int sh_state)
{
  if ((params.data.kernel_features & VKEXT_KERNEL_FEATURE_VOLUME) == 0ul) {
    return true;
  }
  return shadow_volume_stack_read(sh_state, 0).shader == SHADER_NONE;
}

void volume_stack_clean(int state)
{
  if (params.data.background.volume_shader != SHADER_NONE) {
    volume_stack_write(state, 1, OBJECT_NONE, SHADER_NONE);
  }
  else {
    volume_stack_write(state, 0, OBJECT_NONE, SHADER_NONE);
  }
}

void volume_stack_enter_exit(int state, int obj, int sh, int sh_flag, bool backfacing)
{
  if ((sh_flag & VKEXT_SD_HAS_VOLUME) == 0) {
    return;
  }
  int max_sz = int(min(params_data_ext.integrator.volume_stack_size, VKEXT_MAX_VOLUME_STACK_SIZE));
  if (max_sz <= 1) {
    return;
  }

  if (backfacing) {
    for (int i = 0; i < max_sz - 1; ++i) {
      VkVolumeStackEntry e = volume_stack_read(state, i);
      if (e.shader == SHADER_NONE) {
        break;
      }
      if (e.object == obj && e.shader == sh) {
        int last = i;
        while (last + 1 < max_sz - 1 && volume_stack_read(state, last + 1).shader != SHADER_NONE) {
          ++last;
        }
        if (last != i) {
          VkVolumeStackEntry last_e = volume_stack_read(state, last);
          volume_stack_write(state, i, last_e.object, last_e.shader);
        }
        volume_stack_write(state, last, OBJECT_NONE, SHADER_NONE);
        return;
      }
    }
  }
  else {
    int i = 0;
    for (; i < max_sz - 1; ++i) {
      VkVolumeStackEntry e = volume_stack_read(state, i);
      if (e.shader == SHADER_NONE) {
        break;
      }
      if (e.object == obj && e.shader == sh) {
        return;
      }
    }
    if (i >= max_sz - 1) {
      return;
    }
    volume_stack_write(state, i, obj, sh);
    volume_stack_write(state, i + 1, OBJECT_NONE, SHADER_NONE);
  }
}

void shadow_volume_stack_enter_exit(int sh_state, int obj, int sh, int sh_flag, bool backfacing)
{
  if ((sh_flag & VKEXT_SD_HAS_VOLUME) == 0) {
    return;
  }
  int max_sz = int(min(params_data_ext.integrator.volume_stack_size, VKEXT_MAX_VOLUME_STACK_SIZE));
  if (max_sz <= 1) {
    return;
  }

  if (backfacing) {
    for (int i = 0; i < max_sz - 1; ++i) {
      VkVolumeStackEntry e = shadow_volume_stack_read(sh_state, i);
      if (e.shader == SHADER_NONE) {
        break;
      }
      if (e.object == obj && e.shader == sh) {
        int last = i;
        while (last + 1 < max_sz - 1 &&
               shadow_volume_stack_read(sh_state, last + 1).shader != SHADER_NONE)
        {
          ++last;
        }
        if (last != i) {
          VkVolumeStackEntry last_e = shadow_volume_stack_read(sh_state, last);
          shadow_volume_stack_write(sh_state, i, last_e.object, last_e.shader);
        }
        shadow_volume_stack_write(sh_state, last, OBJECT_NONE, SHADER_NONE);
        return;
      }
    }
  }
  else {
    int i = 0;
    for (; i < max_sz - 1; ++i) {
      VkVolumeStackEntry e = shadow_volume_stack_read(sh_state, i);
      if (e.shader == SHADER_NONE) {
        break;
      }
      if (e.object == obj && e.shader == sh) {
        return;
      }
    }
    if (i >= max_sz - 1) {
      return;
    }
    shadow_volume_stack_write(sh_state, i, obj, sh);
    shadow_volume_stack_write(sh_state, i + 1, OBJECT_NONE, SHADER_NONE);
  }
}

/* Convenience surface-boundary enter/exit hook for shade_surface_common / intersect_closest.
 * Expects unflipped geometric normal Ng (respecting SD_OBJECT_NEGATIVE_SCALE) and ray direction. */
void vk_volume_surface_enter_exit(
    int state, int object, int raw_shader, int shader_flag, vec3 ray_D, vec3 Ng)
{
  if ((params.data.kernel_features & VKEXT_KERNEL_FEATURE_VOLUME) == 0ul ||
      (shader_flag & VKEXT_SD_HAS_VOLUME) == 0)
  {
    return;
  }
  bool backfacing = (dot(Ng, -ray_D) < 0.0);
  volume_stack_enter_exit(state, object, raw_shader, shader_flag, backfacing);
}

#endif /* VULKAN_SHADERS_PARAMS_EXT_GLSL */
