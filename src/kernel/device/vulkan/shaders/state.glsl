/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_STATE_GLSL
#define VULKAN_SHADERS_STATE_GLSL

#include "params.glsl"
#include "rng.glsl"

/* --------------------------------------------------------------------
 * Render Pass Constants & Feature Bits
 * (Exact match to src/kernel/types.h and src/kernel/features.h)
 */

const int PASSMASK_AO = (1 << 4);
const int PASSMASK_DIFFUSE = (1 << 5);
const int PASSMASK_DIFFUSE_DIRECT = (1 << 6);
const int PASSMASK_DIFFUSE_INDIRECT = (1 << 7);
const int PASSMASK_GLOSSY = (1 << 8);
const int PASSMASK_GLOSSY_DIRECT = (1 << 9);
const int PASSMASK_GLOSSY_INDIRECT = (1 << 10);
const int PASSMASK_TRANSMISSION = (1 << 11);
const int PASSMASK_TRANSMISSION_DIRECT = (1 << 12);
const int PASSMASK_TRANSMISSION_INDIRECT = (1 << 13);
const int PASSMASK_VOLUME = (1 << 14);
const int PASSMASK_VOLUME_DIRECT = (1 << 15);
const int PASSMASK_VOLUME_INDIRECT = (1 << 16);
const int PASSMASK_VOLUME_SCATTER = (1 << 17);
const int PASSMASK_VOLUME_TRANSMIT = (1 << 18);

const int PASSMASK_DEPTH = (1 << 0);
const int PASSMASK_POSITION = (1 << 1);
const int PASSMASK_NORMAL = (1 << 2);
const int PASSMASK_ROUGHNESS = (1 << 3);
const int PASSMASK_UV = (1 << 4);
const int PASSMASK_OBJECT_ID = (1 << 5);
const int PASSMASK_MATERIAL_ID = (1 << 6);
const int PASSMASK_MOTION = (1 << 7);
const int PASSMASK_MOTION_WEIGHT = (1 << 8);
const int PASSMASK_CRYPTOMATTE = (1 << 9);
const int PASSMASK_AOV_COLOR = (1 << 10);
const int PASSMASK_AOV_VALUE = (1 << 11);
const int PASSMASK_ADAPTIVE_AUX_BUFFER = (1 << 12);
const int PASSMASK_SAMPLE_COUNT = (1 << 13);
const int PASSMASK_DIFFUSE_COLOR = (1 << 14);
const int PASSMASK_GLOSSY_COLOR = (1 << 15);
const int PASSMASK_TRANSMISSION_COLOR = (1 << 16);
const int PASSMASK_MIST = (1 << 17);

const int PASSMASK_DATA_WRITE_ANY = (PASSMASK_DEPTH | PASSMASK_POSITION | PASSMASK_NORMAL |
                                     PASSMASK_ROUGHNESS | PASSMASK_UV | PASSMASK_OBJECT_ID |
                                     PASSMASK_MATERIAL_ID | PASSMASK_DIFFUSE_COLOR |
                                     PASSMASK_GLOSSY_COLOR | PASSMASK_TRANSMISSION_COLOR |
                                     PASSMASK_MIST);

const uint64_t KERNEL_FEATURE_NODE_AOV = (uint64_t(1) << 7);
const uint64_t KERNEL_FEATURE_AO_PASS = (uint64_t(1) << 22);
const uint64_t KERNEL_FEATURE_AO_ADDITIVE = (uint64_t(1) << 23);
const uint64_t KERNEL_FEATURE_AO = (KERNEL_FEATURE_AO_PASS | KERNEL_FEATURE_AO_ADDITIVE);

const uint PATH_RAY_DENOISING_FEATURES = (1u << 17u);
const uint PATH_RAY_SHADOW_CATCHER_HIT = (1u << 21u);
/* Internal lazy-init sentinel (bit 31 unused by Cycles PathRayFlag) so denoising feature
 * state initializes cleanly on first surface/light/background hit even when init_from_camera
 * does not pre-set PATH_RAY_DENOISING_FEATURES. */
const uint VK_PATH_RAY_DENOISING_INIT = (1u << 31u);

/* --------------------------------------------------------------------
 * Main Path State Accessors
 */

uint state_get_render_pixel_index(int s)
{
  return U32Buf(params.state.path_render_pixel_index).v[s];
}
void state_set_render_pixel_index(int s, uint val)
{
  U32Buf(params.state.path_render_pixel_index).v[s] = val;
}

uint state_get_sample(int s)
{
  return U32Buf(params.state.path_sample).v[s];
}
void state_set_sample(int s, uint val)
{
  U32Buf(params.state.path_sample).v[s] = val;
}

uint state_get_bounce(int s)
{
  return uint(U16Buf(params.state.path_bounce).v[s]);
}
void state_set_bounce(int s, uint val)
{
  U16Buf(params.state.path_bounce).v[s] = uint16_t(val) | 0us;
}

uint state_get_transparent_bounce(int s)
{
  return uint(U16Buf(params.state.path_transparent_bounce).v[s]);
}
void state_set_transparent_bounce(int s, uint val)
{
  U16Buf(params.state.path_transparent_bounce).v[s] = uint16_t(val);
}

uint state_get_diffuse_bounce(int s)
{
  return uint(U16Buf(params.state.path_diffuse_bounce).v[s]);
}
void state_set_diffuse_bounce(int s, uint val)
{
  U16Buf(params.state.path_diffuse_bounce).v[s] = uint16_t(val);
}

uint state_get_glossy_bounce(int s)
{
  return uint(U16Buf(params.state.path_glossy_bounce).v[s]);
}
void state_set_glossy_bounce(int s, uint val)
{
  U16Buf(params.state.path_glossy_bounce).v[s] = uint16_t(val);
}

uint state_get_transmission_bounce(int s)
{
  return uint(U16Buf(params.state.path_transmission_bounce).v[s]);
}
void state_set_transmission_bounce(int s, uint val)
{
  U16Buf(params.state.path_transmission_bounce).v[s] = uint16_t(val);
}

uint state_get_queued_kernel(int s)
{
  return uint(U16Buf(params.state.path_queued_kernel).v[s]);
}
void state_set_queued_kernel(int s, uint val)
{
  U16Buf(params.state.path_queued_kernel).v[s] = uint16_t(val) | 0us;
}

uint state_get_rng_pixel(int s)
{
  return U32Buf(params.state.path_rng_pixel).v[s];
}
void state_set_rng_pixel(int s, uint val)
{
  U32Buf(params.state.path_rng_pixel).v[s] = val;
}

uint state_get_rng_offset(int s)
{
  return uint(U16Buf(params.state.path_rng_offset).v[s]);
}
void state_set_rng_offset(int s, uint val)
{
  U16Buf(params.state.path_rng_offset).v[s] = uint16_t(val);
}

uint state_get_visibility(int s)
{
  return uint(U8Buf(params.state.path_visibility).v[s]);
}
void state_set_visibility(int s, uint val)
{
  U8Buf(params.state.path_visibility).v[s] = uint8_t(val) | uint8_t(0u);
}

uint state_get_flag(int s)
{
  return U32Buf(params.state.path_flag).v[s];
}
void state_set_flag(int s, uint val)
{
  U32Buf(params.state.path_flag).v[s] = val;
}

float state_get_mis_ray_pdf(int s)
{
  return F32Buf(params.state.path_mis_ray_pdf).v[s];
}
void state_set_mis_ray_pdf(int s, float val)
{
  F32Buf(params.state.path_mis_ray_pdf).v[s] = val;
}

vec3 state_get_mis_origin_n(int s)
{
  return Vec3Buf(params.state.path_mis_origin_n).v[s];
}
void state_set_mis_origin_n(int s, vec3 val)
{
  Vec3Buf(params.state.path_mis_origin_n).v[s] = val;
}

float state_get_min_ray_pdf(int s)
{
  return F32Buf(params.state.path_min_ray_pdf).v[s];
}
void state_set_min_ray_pdf(int s, float val)
{
  F32Buf(params.state.path_min_ray_pdf).v[s] = val;
}

float state_get_continuation_prob(int s)
{
  return half_u16_to_float(U16Buf(params.state.path_continuation_prob).v[s]);
}
void state_set_continuation_prob(int s, float val)
{
  U16Buf(params.state.path_continuation_prob).v[s] = float_to_half_u16(val);
}

vec3 state_get_throughput(int s)
{
  return Vec3Buf(params.state.path_throughput).v[s];
}
void state_set_throughput(int s, vec3 val)
{
  Vec3Buf(params.state.path_throughput).v[s] = val;
}

uint state_get_shader_sort_key(int s)
{
  return U32Buf(params.state.path_shader_sort_key).v[s];
}
void state_set_shader_sort_key(int s, uint val)
{
  U32Buf(params.state.path_shader_sort_key).v[s] = val;
}

/* Ray */
vec3 state_get_ray_P(int s) { return Vec3Buf(params.state.ray_P).v[s]; }
void state_set_ray_P(int s, vec3 val) { Vec3Buf(params.state.ray_P).v[s] = val; }

vec3 state_get_ray_D(int s) { return Vec3Buf(params.state.ray_D).v[s]; }
void state_set_ray_D(int s, vec3 val) { Vec3Buf(params.state.ray_D).v[s] = val; }

float state_get_ray_tmin(int s) { return F32Buf(params.state.ray_tmin).v[s]; }
void state_set_ray_tmin(int s, float val) { F32Buf(params.state.ray_tmin).v[s] = val; }

float state_get_ray_tmax(int s) { return F32Buf(params.state.ray_tmax).v[s]; }
void state_set_ray_tmax(int s, float val) { F32Buf(params.state.ray_tmax).v[s] = val; }

float state_get_ray_dP(int s) { return F32Buf(params.state.ray_dP).v[s]; }
void state_set_ray_dP(int s, float val) { F32Buf(params.state.ray_dP).v[s] = val; }

float state_get_ray_dD(int s) { return half_u16_to_float(U16Buf(params.state.ray_dD).v[s]); }
void state_set_ray_dD(int s, float val) { U16Buf(params.state.ray_dD).v[s] = float_to_half_u16(val); }

float state_get_ray_time(int s) { return half_u16_to_float(U16Buf(params.state.ray_time).v[s]); }
void state_set_ray_time(int s, float val) { U16Buf(params.state.ray_time).v[s] = float_to_half_u16(val); }

/* Intersection */
float state_get_isect_t(int s) { return F32Buf(params.state.isect_t).v[s]; }
void state_set_isect_t(int s, float val) { F32Buf(params.state.isect_t).v[s] = val; }

float state_get_isect_u(int s) { return F32Buf(params.state.isect_u).v[s]; }
void state_set_isect_u(int s, float val) { F32Buf(params.state.isect_u).v[s] = val; }

float state_get_isect_v(int s) { return F32Buf(params.state.isect_v).v[s]; }
void state_set_isect_v(int s, float val) { F32Buf(params.state.isect_v).v[s] = val; }

int state_get_isect_prim(int s) { return I32Buf(params.state.isect_prim).v[s]; }
void state_set_isect_prim(int s, int val) { I32Buf(params.state.isect_prim).v[s] = val; }

int state_get_isect_object(int s) { return I32Buf(params.state.isect_object).v[s]; }
void state_set_isect_object(int s, int val) { I32Buf(params.state.isect_object).v[s] = val; }

int state_get_isect_type(int s) { return I32Buf(params.state.isect_type).v[s]; }
void state_set_isect_type(int s, int val) { I32Buf(params.state.isect_type).v[s] = val; }

/* --------------------------------------------------------------------
 * Shadow Path State Accessors
 */

uint shadow_get_render_pixel_index(int s) { return U32Buf(params.state.shadow_path_render_pixel_index).v[s]; }
void shadow_set_render_pixel_index(int s, uint val) { U32Buf(params.state.shadow_path_render_pixel_index).v[s] = val; }

uint shadow_get_sample(int s) { return U32Buf(params.state.shadow_path_sample).v[s]; }
void shadow_set_sample(int s, uint val) { U32Buf(params.state.shadow_path_sample).v[s] = val; }

uint shadow_get_rng_pixel(int s) { return U32Buf(params.state.shadow_path_rng_pixel).v[s]; }
void shadow_set_rng_pixel(int s, uint val) { U32Buf(params.state.shadow_path_rng_pixel).v[s] = val; }

uint shadow_get_rng_offset(int s) { return uint(U16Buf(params.state.shadow_path_rng_offset).v[s]); }
void shadow_set_rng_offset(int s, uint val) { U16Buf(params.state.shadow_path_rng_offset).v[s] = uint16_t(val); }

uint shadow_get_bounce(int s) { return uint(U16Buf(params.state.shadow_path_bounce).v[s]); }
void shadow_set_bounce(int s, uint val) { U16Buf(params.state.shadow_path_bounce).v[s] = uint16_t(val); }

uint shadow_get_transparent_bounce(int s) { return uint(U16Buf(params.state.shadow_path_transparent_bounce).v[s]); }
void shadow_set_transparent_bounce(int s, uint val) { U16Buf(params.state.shadow_path_transparent_bounce).v[s] = uint16_t(val); }

void shadow_set_diffuse_bounce(int s, uint val) { if (params.state.shadow_path_diffuse_bounce != 0ul) U16Buf(params.state.shadow_path_diffuse_bounce).v[s] = uint16_t(val); }
void shadow_set_glossy_bounce(int s, uint val) { if (params.state.shadow_path_glossy_bounce != 0ul) U16Buf(params.state.shadow_path_glossy_bounce).v[s] = uint16_t(val); }
void shadow_set_transmission_bounce(int s, uint val) { if (params.state.shadow_path_transmission_bounce != 0ul) U16Buf(params.state.shadow_path_transmission_bounce).v[s] = uint16_t(val); }

uint shadow_get_queued_kernel(int s) { return uint(U16Buf(params.state.shadow_path_queued_kernel).v[s]); }
void shadow_set_queued_kernel(int s, uint val) { U16Buf(params.state.shadow_path_queued_kernel).v[s] = uint16_t(val) | 0us; }

uint shadow_get_visibility(int s) { return uint(U8Buf(params.state.shadow_path_visibility).v[s]); }
void shadow_set_visibility(int s, uint val) { U8Buf(params.state.shadow_path_visibility).v[s] = uint8_t(val) | uint8_t(0u); }

uint shadow_get_flag(int s) { return U32Buf(params.state.shadow_path_flag).v[s]; }
void shadow_set_flag(int s, uint val) { U32Buf(params.state.shadow_path_flag).v[s] = val; }

vec3 shadow_get_throughput(int s) { return Vec3Buf(params.state.shadow_path_throughput).v[s]; }
void shadow_set_throughput(int s, vec3 val) { Vec3Buf(params.state.shadow_path_throughput).v[s] = val; }

uint shadow_get_packed_num_hits(int s) { return uint(U16Buf(params.state.shadow_path_packed_num_hits).v[s]); }
void shadow_set_packed_num_hits(int s, uint val) { U16Buf(params.state.shadow_path_packed_num_hits).v[s] = uint16_t(val); }

uint shadow_get_lightgroup(int s) { return uint(U8Buf(params.state.shadow_path_lightgroup).v[s]); }
void shadow_set_lightgroup(int s, uint val) { U8Buf(params.state.shadow_path_lightgroup).v[s] = uint8_t(val); }

vec3 shadow_get_ray_P(int s) { return Vec3Buf(params.state.shadow_ray_P).v[s]; }
void shadow_set_ray_P(int s, vec3 val) { Vec3Buf(params.state.shadow_ray_P).v[s] = val; }

vec3 shadow_get_ray_D(int s) { return Vec3Buf(params.state.shadow_ray_D).v[s]; }
void shadow_set_ray_D(int s, vec3 val) { Vec3Buf(params.state.shadow_ray_D).v[s] = val; }

float shadow_get_ray_tmin(int s) { return F32Buf(params.state.shadow_ray_tmin).v[s]; }
void shadow_set_ray_tmin(int s, float val) { F32Buf(params.state.shadow_ray_tmin).v[s] = val; }

float shadow_get_ray_tmax(int s) { return F32Buf(params.state.shadow_ray_tmax).v[s]; }
void shadow_set_ray_tmax(int s, float val) { F32Buf(params.state.shadow_ray_tmax).v[s] = val; }

float shadow_get_ray_dP(int s) { return F32Buf(params.state.shadow_ray_dP).v[s]; }
void shadow_set_ray_dP(int s, float val) { F32Buf(params.state.shadow_ray_dP).v[s] = val; }

int shadow_get_ray_self_light_object(int s) { return I32Buf(params.state.shadow_ray_self_light_object).v[s]; }
void shadow_set_ray_self_light_object(int s, int val) { I32Buf(params.state.shadow_ray_self_light_object).v[s] = val; }

int shadow_get_ray_self_light_prim(int s) { return I32Buf(params.state.shadow_ray_self_light_prim).v[s]; }
void shadow_set_ray_self_light_prim(int s, int val) { I32Buf(params.state.shadow_ray_self_light_prim).v[s] = val; }

float shadow_get_ray_time(int s) { return half_u16_to_float(U16Buf(params.state.shadow_ray_time).v[s]); }
void shadow_set_ray_time(int s, float val) { U16Buf(params.state.shadow_ray_time).v[s] = float_to_half_u16(val); }

float shadow_get_ray_dD(int s) { return half_u16_to_float(U16Buf(params.state.shadow_ray_dD).v[s]); }
void shadow_set_ray_dD(int s, float val) { U16Buf(params.state.shadow_ray_dD).v[s] = float_to_half_u16(val); }

/* --------------------------------------------------------------------
 * Wavefront Queue Transitions (matches src/kernel/integrator/state_flow.h)
 * Subgroup-coalesced atomic updates cut global queue_counter and
 * next_shadow_path_index atomic traffic up to 32x on wide SIMD GPUs.
 */

void queue_counter_add_uniform(uint kernel, int delta_sign)
{
  uint cnt = subgroupBallotBitCount(subgroupBallot(true));
  if (subgroupElect()) {
    atomicAdd(QueueCounterBuf(params.state.queue_counter).num_queued[kernel],
              int(cnt) * delta_sign);
  }
}

void queue_counter_add_coalesced(uint kernel, int delta_sign)
{
  for (;;) {
    uint cur_k = subgroupBroadcastFirst(kernel);
    if (kernel == cur_k) {
      uint cnt = subgroupBallotBitCount(subgroupBallot(true));
      if (subgroupElect()) {
        atomicAdd(QueueCounterBuf(params.state.queue_counter).num_queued[cur_k],
                  int(cnt) * delta_sign);
      }
      break;
    }
  }
}

void integrator_path_init(int state, uint next_kernel)
{
  queue_counter_add_coalesced(next_kernel, 1);
  state_set_queued_kernel(state, next_kernel);
}

void integrator_path_next(int state, uint current_kernel, uint next_kernel)
{
  queue_counter_add_uniform(current_kernel, -1);
  queue_counter_add_coalesced(next_kernel, 1);
  state_set_queued_kernel(state, next_kernel);
}

void integrator_path_next_sorted(int state, uint current_kernel, uint next_kernel, uint shader_key)
{
  uint divisor = max(params.state.sort_partition_divisor, 1u);
  uint key = shader_key + params.data.max_shaders * (uint(state) / divisor);
  queue_counter_add_uniform(current_kernel, -1);
  queue_counter_add_coalesced(next_kernel, 1);
  state_set_queued_kernel(state, next_kernel);
  state_set_shader_sort_key(state, key);

  uint64_t counter_bda = params.state.sort_key_counter[next_kernel];
  if (counter_bda != 0ul) {
    atomicAdd(I32Buf(counter_bda).v[key], 1);
  }
}

void integrator_path_terminate(int state, uint current_kernel)
{
  queue_counter_add_uniform(current_kernel, -1);
  state_set_queued_kernel(state, 0u);
}

int integrator_shadow_path_init(uint next_kernel)
{
  uvec4 active_mask = subgroupBallot(true);
  uint cnt = subgroupBallotBitCount(active_mask);
  uint lane_off = subgroupBallotExclusiveBitCount(active_mask);
  int base = 0;
  if (subgroupElect()) {
    base = atomicAdd(I32Buf(params.state.next_shadow_path_index).v[0], int(cnt));
  }
  int shadow_state = subgroupBroadcastFirst(base) + int(lane_off);
  queue_counter_add_coalesced(next_kernel, 1);
  shadow_set_queued_kernel(shadow_state, next_kernel);
  return shadow_state;
}

void integrator_shadow_path_next(int shadow_state, uint current_kernel, uint next_kernel)
{
  queue_counter_add_uniform(current_kernel, -1);
  queue_counter_add_coalesced(next_kernel, 1);
  shadow_set_queued_kernel(shadow_state, next_kernel);
}

void integrator_shadow_path_terminate(int shadow_state, uint current_kernel)
{
  queue_counter_add_uniform(current_kernel, -1);
  shadow_set_queued_kernel(shadow_state, 0u);
}

/* Shadow intersection array accessors (shadow_isect[0..3]) */
float shadow_get_isect_t(int sh, int idx) { return F32Buf(params.state.shadow_isect_t[idx]).v[sh]; }
float shadow_get_isect_u(int sh, int idx) { return F32Buf(params.state.shadow_isect_u[idx]).v[sh]; }
float shadow_get_isect_v(int sh, int idx) { return F32Buf(params.state.shadow_isect_v[idx]).v[sh]; }
int shadow_get_isect_prim(int sh, int idx) { return I32Buf(params.state.shadow_isect_prim[idx]).v[sh]; }
int shadow_get_isect_object(int sh, int idx) { return I32Buf(params.state.shadow_isect_object[idx]).v[sh]; }
int shadow_get_isect_type(int sh, int idx) { return I32Buf(params.state.shadow_isect_type[idx]).v[sh]; }

void shadow_set_isect(int sh, int idx, float t, float u, float v, int prim, int obj, int type)
{
  F32Buf(params.state.shadow_isect_t[idx]).v[sh] = t;
  F32Buf(params.state.shadow_isect_u[idx]).v[sh] = u;
  F32Buf(params.state.shadow_isect_v[idx]).v[sh] = v;
  I32Buf(params.state.shadow_isect_prim[idx]).v[sh] = prim;
  I32Buf(params.state.shadow_isect_object[idx]).v[sh] = obj;
  I32Buf(params.state.shadow_isect_type[idx]).v[sh] = type;
}

/* Extended MNEE & Subsurface state accessors */
uint state_get_mnee(int s)
{
  return (params.state.path_mnee != 0ul) ? uint(U8Buf(params.state.path_mnee).v[s]) : 0u;
}
void state_set_mnee(int s, uint v)
{
  if (params.state.path_mnee != 0ul) U8Buf(params.state.path_mnee).v[s] = uint8_t(v);
}

int state_get_mnee_shadow_state(int s)
{
  return (params.state_ext.path_mnee_shadow_state != 0ul) ?
             I32Buf(params.state_ext.path_mnee_shadow_state).v[s] :
             -1;
}
void state_set_mnee_shadow_state(int s, int v)
{
  if (params.state_ext.path_mnee_shadow_state != 0ul) {
    I32Buf(params.state_ext.path_mnee_shadow_state).v[s] = v;
  }
}

vec3 state_get_subsurface_radius(int s)
{
  return (params.state_ext.subsurface_radius != 0ul) ?
             Vec3Buf(params.state_ext.subsurface_radius).v[s] :
             vec3(0.0);
}
void state_set_subsurface_radius(int s, vec3 v)
{
  if (params.state_ext.subsurface_radius != 0ul) {
    Vec3Buf(params.state_ext.subsurface_radius).v[s] = v;
  }
}

vec3 state_get_subsurface_N(int s)
{
  return (params.state_ext.subsurface_N != 0ul) ?
             Vec3Buf(params.state_ext.subsurface_N).v[s] :
             vec3(0.0, 0.0, 1.0);
}
void state_set_subsurface_N(int s, vec3 v)
{
  if (params.state_ext.subsurface_N != 0ul) {
    Vec3Buf(params.state_ext.subsurface_N).v[s] = v;
  }
}

vec3 state_get_subsurface_albedo(int s)
{
  if (params.state_ext.subsurface_albedo == 0ul) return vec3(0.0);
  U16Buf b = U16Buf(params.state_ext.subsurface_albedo);
  vec2 xy = unpackHalf2x16(uint(b.v[s * 3 + 0]) | (uint(b.v[s * 3 + 1]) << 16u));
  vec2 zw = unpackHalf2x16(uint(b.v[s * 3 + 2]));
  return vec3(xy.x, xy.y, zw.x);
}
void state_set_subsurface_albedo(int s, vec3 v)
{
  if (params.state_ext.subsurface_albedo == 0ul) return;
  U16Buf b = U16Buf(params.state_ext.subsurface_albedo);
  uint p01 = packHalf2x16(v.xy);
  uint p2 = packHalf2x16(vec2(v.z, 0.0));
  b.v[s * 3 + 0] = uint16_t(p01 & 0xFFFFu);
  b.v[s * 3 + 1] = uint16_t(p01 >> 16u);
  b.v[s * 3 + 2] = uint16_t(p2 & 0xFFFFu);
}

float state_get_subsurface_anisotropy(int s)
{
  if (params.state_ext.subsurface_anisotropy == 0ul) return 0.0;
  return unpackHalf2x16(uint(U16Buf(params.state_ext.subsurface_anisotropy).v[s])).x;
}
void state_set_subsurface_anisotropy(int s, float v)
{
  if (params.state_ext.subsurface_anisotropy == 0ul) return;
  U16Buf(params.state_ext.subsurface_anisotropy).v[s] = uint16_t(packHalf2x16(vec2(v, 0.0)) & 0xFFFFu);
}

/* --------------------------------------------------------------------
 * State Compaction Copy Helpers (matches src/kernel/integrator/state_util.h)
 */

void copy_u8(uint64_t bda, int dst, int src) { if (bda != 0ul) U8Buf(bda).v[dst] = U8Buf(bda).v[src]; }
void copy_u16(uint64_t bda, int dst, int src) { if (bda != 0ul) U16Buf(bda).v[dst] = U16Buf(bda).v[src]; }
void copy_u32(uint64_t bda, int dst, int src) { if (bda != 0ul) U32Buf(bda).v[dst] = U32Buf(bda).v[src]; }
void copy_i32(uint64_t bda, int dst, int src) { if (bda != 0ul) I32Buf(bda).v[dst] = I32Buf(bda).v[src]; }
void copy_f32(uint64_t bda, int dst, int src) { if (bda != 0ul) F32Buf(bda).v[dst] = F32Buf(bda).v[src]; }
void copy_vec3(uint64_t bda, int dst, int src) { if (bda != 0ul) Vec3Buf(bda).v[dst] = Vec3Buf(bda).v[src]; }
void copy_half3(uint64_t bda, int dst, int src)
{
  if (bda != 0ul) {
    U16Buf b = U16Buf(bda);
    b.v[dst * 3 + 0] = b.v[src * 3 + 0];
    b.v[dst * 3 + 1] = b.v[src * 3 + 1];
    b.v[dst * 3 + 2] = b.v[src * 3 + 2];
  }
}

void integrator_state_move(int to_s, int from_s)
{
  uint64_t feat = params.data.kernel_features;

  copy_u32(params.state.path_render_pixel_index, to_s, from_s);
  copy_u32(params.state.path_sample, to_s, from_s);
  copy_u16(params.state.path_bounce, to_s, from_s);
  copy_u16(params.state.path_transparent_bounce, to_s, from_s);
  copy_u16(params.state.path_diffuse_bounce, to_s, from_s);
  copy_u16(params.state.path_glossy_bounce, to_s, from_s);
  copy_u16(params.state.path_transmission_bounce, to_s, from_s);
  copy_u16(params.state.path_queued_kernel, to_s, from_s);
  copy_u32(params.state.path_rng_pixel, to_s, from_s);
  copy_u16(params.state.path_rng_offset, to_s, from_s);
  copy_u8(params.state.path_visibility, to_s, from_s);
  copy_u32(params.state.path_flag, to_s, from_s);
  copy_f32(params.state.path_mis_ray_pdf, to_s, from_s);
  copy_vec3(params.state.path_mis_origin_n, to_s, from_s);
  copy_f32(params.state.path_min_ray_pdf, to_s, from_s);
  copy_u16(params.state.path_continuation_prob, to_s, from_s);
  copy_vec3(params.state.path_throughput, to_s, from_s);
  copy_u32(params.state.path_shader_sort_key, to_s, from_s);

  copy_vec3(params.state.ray_P, to_s, from_s);
  copy_vec3(params.state.ray_D, to_s, from_s);
  copy_f32(params.state.ray_tmin, to_s, from_s);
  copy_f32(params.state.ray_tmax, to_s, from_s);
  copy_f32(params.state.ray_dP, to_s, from_s);
  copy_u16(params.state.ray_dD, to_s, from_s);
  copy_u16(params.state.ray_time, to_s, from_s);

  copy_f32(params.state.isect_t, to_s, from_s);
  copy_f32(params.state.isect_u, to_s, from_s);
  copy_f32(params.state.isect_v, to_s, from_s);
  copy_i32(params.state.isect_prim, to_s, from_s);
  copy_i32(params.state.isect_object, to_s, from_s);
  copy_i32(params.state.isect_type, to_s, from_s);

  /* Optional feature-gated SoA blocks */
  copy_u16(params.state_ext.path_portal_bounce, to_s, from_s);
  copy_i32(params.state_ext.path_mis_ray_object, to_s, from_s);

  if ((feat & KERNEL_FEATURE_LIGHT_PASSES) != 0ul) {
    copy_half3(params.state_ext.path_pass_diffuse_weight, to_s, from_s);
    copy_half3(params.state_ext.path_pass_glossy_weight, to_s, from_s);
  }

  if ((feat & KERNEL_FEATURE_DENOISING) != 0ul) {
    copy_half3(params.state_ext.path_denoising_feature_throughput, to_s, from_s);
  }

  if ((feat & KERNEL_FEATURE_SUBSURFACE) != 0ul) {
    copy_vec3(params.state_ext.subsurface_radius, to_s, from_s);
    copy_vec3(params.state_ext.subsurface_N, to_s, from_s);
    copy_half3(params.state_ext.subsurface_albedo, to_s, from_s);
    copy_u16(params.state_ext.subsurface_anisotropy, to_s, from_s);
  }

  if ((feat & KERNEL_FEATURE_SHADOW_LINKING) != 0ul) {
    copy_u16(params.state_ext.shadow_link_dedicated_light_weight, to_s, from_s);
    copy_i32(params.state_ext.shadow_link_last_isect_prim, to_s, from_s);
    copy_i32(params.state_ext.shadow_link_last_isect_object, to_s, from_s);
  }

  if ((feat & KERNEL_FEATURE_VOLUME) != 0ul) {
    copy_u16(params.state.path_volume_bounce, to_s, from_s);
    copy_u16(params.state.path_volume_bounds_bounce, to_s, from_s);
    copy_f32(params.state.path_optical_depth, to_s, from_s);
    copy_f32(params.state.ray_previous_dt, to_s, from_s);
    uint vstack_sz = min(params.data_ext.integrator.volume_stack_size, 32u);
    for (uint vi = 0u; vi < vstack_sz; ++vi) {
      uint64_t obj_bda = params.state_ext.volume_stack_object[vi];
      uint64_t sh_bda = params.state_ext.volume_stack_shader[vi];
      if (obj_bda != 0ul) {
        I32Buf(obj_bda).v[to_s] = I32Buf(obj_bda).v[from_s];
      }
      int sh = SHADER_NONE;
      if (sh_bda != 0ul) {
        sh = I32Buf(sh_bda).v[from_s];
        I32Buf(sh_bda).v[to_s] = sh;
      }
      if (sh == SHADER_NONE) {
        break;
      }
    }
  }

  if ((feat & KERNEL_FEATURE_MNEE) != 0ul) {
    copy_u8(params.state.path_mnee, to_s, from_s);
    copy_i32(params.state_ext.path_mnee_shadow_state, to_s, from_s);
    if ((state_get_mnee(to_s) & PATH_MNEE_SAMPLED) != 0u) {
      int slot = state_get_mnee_shadow_state(to_s);
      if (slot >= 0 && params.state.shadow_isect_prim[2] != 0ul) {
        I32Buf(params.state.shadow_isect_prim[2]).v[slot] = to_s;
      }
    }
  }

  state_set_queued_kernel(from_s, 0u);
}

void integrator_shadow_state_move(int to_s, int from_s)
{
  uint64_t feat = params.data.kernel_features;
  uint queued_k = shadow_get_queued_kernel(from_s);

  copy_u32(params.state.shadow_path_render_pixel_index, to_s, from_s);
  copy_u32(params.state.shadow_path_sample, to_s, from_s);
  copy_u32(params.state.shadow_path_rng_pixel, to_s, from_s);
  copy_u16(params.state.shadow_path_rng_offset, to_s, from_s);
  copy_u16(params.state.shadow_path_bounce, to_s, from_s);
  copy_u16(params.state.shadow_path_transparent_bounce, to_s, from_s);
  copy_u16(params.state.shadow_path_diffuse_bounce, to_s, from_s);
  copy_u16(params.state.shadow_path_glossy_bounce, to_s, from_s);
  copy_u16(params.state.shadow_path_transmission_bounce, to_s, from_s);
  shadow_set_queued_kernel(to_s, queued_k);
  copy_u8(params.state.shadow_path_visibility, to_s, from_s);
  copy_u32(params.state.shadow_path_flag, to_s, from_s);
  copy_vec3(params.state.shadow_path_throughput, to_s, from_s);
  uint packed_hits = shadow_get_packed_num_hits(from_s);
  shadow_set_packed_num_hits(to_s, packed_hits);
  copy_u8(params.state.shadow_path_lightgroup, to_s, from_s);
  copy_f32(params.state.shadow_path_bsdf_eval_average, to_s, from_s);

  copy_vec3(params.state.shadow_ray_P, to_s, from_s);
  copy_vec3(params.state.shadow_ray_D, to_s, from_s);
  copy_f32(params.state.shadow_ray_tmin, to_s, from_s);
  copy_f32(params.state.shadow_ray_tmax, to_s, from_s);
  copy_f32(params.state.shadow_ray_dP, to_s, from_s);
  copy_i32(params.state.shadow_ray_self_light_object, to_s, from_s);
  copy_i32(params.state.shadow_ray_self_light_prim, to_s, from_s);
  copy_u16(params.state.shadow_ray_time, to_s, from_s);
  copy_u16(params.state.shadow_ray_dD, to_s, from_s);

  /* Copy only the shadow_isect slots actually live for this queued kernel. */
  if (queued_k == DEVICE_KERNEL_INTEGRATOR_SHADOW_PATH_MNEE_PENDING) {
    for (int i = 0; i < 3; ++i) {
      copy_f32(params.state.shadow_isect_t[i], to_s, from_s);
      copy_f32(params.state.shadow_isect_u[i], to_s, from_s);
      copy_f32(params.state.shadow_isect_v[i], to_s, from_s);
      copy_i32(params.state.shadow_isect_prim[i], to_s, from_s);
      copy_i32(params.state.shadow_isect_object[i], to_s, from_s);
      copy_i32(params.state.shadow_isect_type[i], to_s, from_s);
    }
  }
  else if (queued_k == DEVICE_KERNEL_INTEGRATOR_INTERSECT_SHADOW ||
           queued_k == DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_NEE)
  {
    /* Pre-intersection shadow paths only store (self_obj, self_prim) in slot 3. */
    copy_i32(params.state.shadow_isect_object[3], to_s, from_s);
    copy_i32(params.state.shadow_isect_prim[3], to_s, from_s);
  }
  else {
    uint num_hits = min(packed_hits & 0xFFFu, 4u);
    for (uint i = 0u; i < num_hits; ++i) {
      copy_f32(params.state.shadow_isect_t[i], to_s, from_s);
      copy_f32(params.state.shadow_isect_u[i], to_s, from_s);
      copy_f32(params.state.shadow_isect_v[i], to_s, from_s);
      copy_i32(params.state.shadow_isect_prim[i], to_s, from_s);
      copy_i32(params.state.shadow_isect_object[i], to_s, from_s);
      copy_i32(params.state.shadow_isect_type[i], to_s, from_s);
    }
  }

  copy_u16(params.state_ext.shadow_path_portal_bounce, to_s, from_s);

  if ((feat & (KERNEL_FEATURE_SHADOW_CATCHER | KERNEL_FEATURE_AO_ADDITIVE)) != 0ul) {
    copy_vec3(params.state_ext.shadow_path_unshadowed_throughput, to_s, from_s);
  }

  if ((feat & KERNEL_FEATURE_LIGHT_PASSES) != 0ul) {
    copy_half3(params.state_ext.shadow_path_pass_diffuse_weight, to_s, from_s);
    copy_half3(params.state_ext.shadow_path_pass_glossy_weight, to_s, from_s);
  }

  if ((feat & KERNEL_FEATURE_VOLUME) != 0ul) {
    copy_u16(params.state.shadow_path_volume_bounds_bounce, to_s, from_s);
    uint vstack_sz = min(params.data_ext.integrator.volume_stack_size, 32u);
    for (uint vi = 0u; vi < vstack_sz; ++vi) {
      uint64_t obj_bda = params.state_ext.shadow_volume_stack_object[vi];
      uint64_t sh_bda = params.state_ext.shadow_volume_stack_shader[vi];
      if (obj_bda != 0ul) {
        I32Buf(obj_bda).v[to_s] = I32Buf(obj_bda).v[from_s];
      }
      int sh = SHADER_NONE;
      if (sh_bda != 0ul) {
        sh = I32Buf(sh_bda).v[from_s];
        I32Buf(sh_bda).v[to_s] = sh;
      }
      if (sh == SHADER_NONE) {
        break;
      }
    }
  }

  shadow_set_queued_kernel(from_s, 0u);

  if (queued_k == DEVICE_KERNEL_INTEGRATOR_SHADOW_PATH_MNEE_PENDING &&
      params.state.shadow_isect_prim[2] != 0ul)
  {
    int main_s = I32Buf(params.state.shadow_isect_prim[2]).v[to_s];
    if (main_s >= 0) {
      state_set_mnee_shadow_state(main_s, to_s);
    }
  }
}

/* --------------------------------------------------------------------
 * Extended Pass State Accessors
 */

vec3 state_read_half3(uint64_t bda, int idx)
{
  if (bda == 0ul) {
    return vec3(0.0);
  }
  U16Buf b = U16Buf(bda);
  int base = idx * 3;
  return vec3(half_u16_to_float(b.v[base + 0]),
              half_u16_to_float(b.v[base + 1]),
              half_u16_to_float(b.v[base + 2]));
}

void state_write_half3(uint64_t bda, int idx, vec3 v)
{
  if (bda == 0ul) {
    return;
  }
  U16Buf b = U16Buf(bda);
  int base = idx * 3;
  b.v[base + 0] = float_to_half_u16(v.x);
  b.v[base + 1] = float_to_half_u16(v.y);
  b.v[base + 2] = float_to_half_u16(v.z);
}

vec3 state_get_pass_diffuse_weight(int s)
{
  return state_read_half3(params.state_ext.path_pass_diffuse_weight, s);
}
void state_set_pass_diffuse_weight(int s, vec3 v)
{
  state_write_half3(params.state_ext.path_pass_diffuse_weight, s, v);
}

vec3 state_get_pass_glossy_weight(int s)
{
  return state_read_half3(params.state_ext.path_pass_glossy_weight, s);
}
void state_set_pass_glossy_weight(int s, vec3 v)
{
  state_write_half3(params.state_ext.path_pass_glossy_weight, s, v);
}

vec3 state_get_denoising_feature_throughput(int s)
{
  return state_read_half3(params.state_ext.path_denoising_feature_throughput, s);
}
void state_set_denoising_feature_throughput(int s, vec3 v)
{
  state_write_half3(params.state_ext.path_denoising_feature_throughput, s, v);
}

vec3 shadow_get_pass_diffuse_weight(int sh)
{
  return state_read_half3(params.state_ext.shadow_path_pass_diffuse_weight, sh);
}
void shadow_set_pass_diffuse_weight(int sh, vec3 v)
{
  state_write_half3(params.state_ext.shadow_path_pass_diffuse_weight, sh, v);
}

vec3 shadow_get_pass_glossy_weight(int sh)
{
  return state_read_half3(params.state_ext.shadow_path_pass_glossy_weight, sh);
}
void shadow_set_pass_glossy_weight(int sh, vec3 v)
{
  state_write_half3(params.state_ext.shadow_path_pass_glossy_weight, sh, v);
}

vec3 shadow_get_unshadowed_throughput(int sh)
{
  return (params.state_ext.shadow_path_unshadowed_throughput != 0ul) ?
             Vec3Buf(params.state_ext.shadow_path_unshadowed_throughput).v[sh] :
             vec3(0.0);
}
void shadow_set_unshadowed_throughput(int sh, vec3 v)
{
  if (params.state_ext.shadow_path_unshadowed_throughput != 0ul) {
    Vec3Buf(params.state_ext.shadow_path_unshadowed_throughput).v[sh] = v;
  }
}

void path_denoising_lazy_init(int state, inout uint path_flag)
{
  if ((params.data.kernel_features & KERNEL_FEATURE_DENOISING) == 0ul) {
    return;
  }
  if ((path_flag & VK_PATH_RAY_DENOISING_INIT) == 0u) {
    if ((path_flag & PATH_RAY_DENOISING_FEATURES) == 0u) {
      path_flag |= PATH_RAY_DENOISING_FEATURES;
      state_set_denoising_feature_throughput(state, vec3(1.0));
    }
    path_flag |= VK_PATH_RAY_DENOISING_INIT;
    state_set_flag(state, path_flag);
  }
}

/* --------------------------------------------------------------------
 * Camera Depth / Distance Helpers (matches src/kernel/camera/camera.h)
 */

float camera_z_depth(vec3 P)
{
  if (params.data.cam.type == CAMERA_PERSPECTIVE || params.data.cam.type == CAMERA_ORTHOGRAPHIC) {
    return transform_point(params.data.cam.worldtocamera[0],
                           params.data.cam.worldtocamera[1],
                           params.data.cam.worldtocamera[2],
                           P)
        .z;
  }
  vec3 camP = vec3(params.data.cam.cameratoworld[0].w,
                   params.data.cam.cameratoworld[1].w,
                   params.data.cam.cameratoworld[2].w);
  return length(P - camP);
}

float camera_distance(vec3 P)
{
  vec3 camP = vec3(params.data.cam.cameratoworld[0].w,
                   params.data.cam.cameratoworld[1].w,
                   params.data.cam.cameratoworld[2].w);
  if (params.data.cam.type == CAMERA_ORTHOGRAPHIC) {
    vec3 camD = vec3(params.data.cam.cameratoworld[0].z,
                     params.data.cam.cameratoworld[1].z,
                     params.data.cam.cameratoworld[2].z);
    return abs(dot(P - camP, camD));
  }
  return length(P - camP);
}

/* --------------------------------------------------------------------
 * Film Render Buffer Accumulation Helpers (fp32 atomicAdd & sample-0 overwrite)
 */

void film_overwrite_float(uint64_t pixel_base, int pass_offset, float val)
{
  F32Buf(pixel_base + uint64_t(pass_offset) * 4ul).v[0] = val;
}

void film_overwrite_vec3(uint64_t pixel_base, int pass_offset, vec3 val)
{
  F32Buf buf = F32Buf(pixel_base + uint64_t(pass_offset) * 4ul);
  buf.v[0] = val.x;
  buf.v[1] = val.y;
  buf.v[2] = val.z;
}

uint64_t film_pixel_base_addr(uint64_t render_buffer, uint pixel_index)
{
  return render_buffer + uint64_t(pixel_index) * uint64_t(params.data.film.pass_stride) * 4ul;
}

void film_add_float(uint64_t pixel_base, int pass_offset, float val)
{
  if (val != 0.0) {
    atomicAdd(F32Buf(pixel_base + uint64_t(pass_offset) * 4ul).v[0], val);
  }
}

void film_add_vec3(uint64_t pixel_base, int pass_offset, vec3 val)
{
  F32Buf buf = F32Buf(pixel_base + uint64_t(pass_offset) * 4ul);
  if (val.x != 0.0) {
    atomicAdd(buf.v[0], val.x);
  }
  if (val.y != 0.0) {
    atomicAdd(buf.v[1], val.y);
  }
  if (val.z != 0.0) {
    atomicAdd(buf.v[2], val.z);
  }
}

void film_add_vec4(uint64_t pixel_base, int pass_offset, vec4 val)
{
  F32Buf buf = F32Buf(pixel_base + uint64_t(pass_offset) * 4ul);
  if (val.x != 0.0) {
    atomicAdd(buf.v[0], val.x);
  }
  if (val.y != 0.0) {
    atomicAdd(buf.v[1], val.y);
  }
  if (val.z != 0.0) {
    atomicAdd(buf.v[2], val.z);
  }
  if (val.w != 0.0) {
    atomicAdd(buf.v[3], val.w);
  }
}

vec3 film_clamp_light(vec3 L, int bounce)
{
  L = ensure_finite_v3(L);
  float limit = (bounce > 0) ? params.data.integrator.sample_clamp_indirect :
                               params.data.integrator.sample_clamp_direct;
  float s = reduce_add_v3(abs(L));
  if (s > limit && limit > 0.0) {
    L *= limit / s;
  }
  return L;
}

void film_write_adaptive_buffer(uint64_t pixel_base, uint sample_idx, vec3 contribution)
{
  int aux_off = params.data.film.pass_adaptive_aux_buffer;
  if (aux_off == PASS_UNUSED || is_zero_v3(contribution)) {
    return;
  }
  if (sample_is_class_A(sample_idx)) {
    film_add_vec3(pixel_base, aux_off, contribution * 2.0);
  }
}

bool film_need_sample_pixel(uint64_t render_buffer, uint pixel_index)
{
  int aux_off = params.data.film.pass_adaptive_aux_buffer;
  if (aux_off == PASS_UNUSED) {
    return true;
  }
  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
  return F32Buf(pixel_base + uint64_t(aux_off + 3) * 4ul).v[0] == 0.0;
}

uint film_write_sample(uint64_t render_buffer,
                       uint pixel_index,
                       uint scheduled_sample,
                       uint sample_offset)
{
  int count_off = params.data.film.pass_sample_count;
  if (count_off == PASS_UNUSED) {
    return scheduled_sample;
  }
  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
  uint prev = atomicAdd(U32Buf(pixel_base + uint64_t(count_off) * 4ul).v[0], 1u);
  return prev + sample_offset;
}

void film_write_combined(uint64_t render_buffer,
                         uint pixel_index,
                         uint sample_idx,
                         vec3 contribution)
{
  if (render_buffer == 0ul || is_zero_v3(contribution)) {
    return;
  }
  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
  if ((params.data.film.light_pass_flag & PASSMASK_COMBINED) != 0 &&
      params.data.film.pass_combined != PASS_UNUSED)
  {
    film_add_vec3(pixel_base, params.data.film.pass_combined, contribution);
  }
  film_write_adaptive_buffer(pixel_base, sample_idx, contribution);
}

void film_write_combined_transparent(uint64_t render_buffer,
                                     uint pixel_index,
                                     uint sample_idx,
                                     vec3 contribution,
                                     float transparent)
{
  if (render_buffer == 0ul || (is_zero_v3(contribution) && transparent == 0.0)) {
    return;
  }
  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
  if ((params.data.film.light_pass_flag & PASSMASK_COMBINED) != 0 &&
      params.data.film.pass_combined != PASS_UNUSED)
  {
    film_add_vec4(pixel_base, params.data.film.pass_combined, vec4(contribution, transparent));
  }
  film_write_adaptive_buffer(pixel_base, sample_idx, contribution);
}

void film_write_transparent(uint64_t render_buffer, uint pixel_index, float transparent)
{
  if (render_buffer == 0ul || transparent == 0.0) {
    return;
  }
  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
  if ((params.data.film.light_pass_flag & PASSMASK_COMBINED) != 0 &&
      params.data.film.pass_combined != PASS_UNUSED)
  {
    film_add_float(pixel_base, params.data.film.pass_combined + 3, transparent);
  }
}

/* Matches src/kernel/film/light_passes.h: film_write_emission_or_background_pass */
void film_write_emission_or_background_pass(int state,
                                            uint path_flag,
                                            int bounce,
                                            vec3 contribution,
                                            uint64_t pixel_base,
                                            int pass,
                                            int lightgroup)
{
  bool has_extra_light = (params.data.film.light_pass_flag & ~PASSMASK_COMBINED) != 0;
  bool has_denoise_albedo = ((params.data.kernel_features & KERNEL_FEATURE_DENOISING) != 0ul) &&
                            (params.data_ext.film.pass_denoising_albedo != PASS_UNUSED);
  bool has_lightgroup = (params.data_ext.film.pass_lightgroup != PASS_UNUSED);
  if ((!has_extra_light && !has_denoise_albedo && !has_lightgroup) || is_zero_v3(contribution)) {
    return;
  }

  /* Denoising albedo for directly/specularly visible emitters & background */
  if (has_denoise_albedo && (path_flag & PATH_RAY_DENOISING_FEATURES) != 0u) {
    vec3 dft = state_get_denoising_feature_throughput(state);
    film_add_vec3(pixel_base, params.data_ext.film.pass_denoising_albedo, dft * contribution);
  }

  bool is_shadowcatcher = (path_flag & PATH_RAY_SHADOW_CATCHER_HIT) != 0u;
  if (!is_shadowcatcher && lightgroup != LIGHTGROUP_NONE && has_lightgroup) {
    film_add_vec3(pixel_base, params.data_ext.film.pass_lightgroup + 3 * lightgroup, contribution);
  }

  int pass_offset = PASS_UNUSED;
  if ((path_flag & PATH_RAY_ANY_PASS) == 0u) {
    pass_offset = pass;
  }
  else if (is_shadowcatcher) {
    return;
  }
  else if ((params.data.kernel_features & KERNEL_FEATURE_LIGHT_PASSES) != 0ul) {
    if ((path_flag & PATH_RAY_SURFACE_PASS) != 0u) {
      vec3 dw = state_get_pass_diffuse_weight(state);
      vec3 gw = state_get_pass_glossy_weight(state);

      int glossy_off = (bounce == 1) ? params.data_ext.film.pass_glossy_direct :
                                       params.data_ext.film.pass_glossy_indirect;
      if (glossy_off != PASS_UNUSED) {
        film_add_vec3(pixel_base, glossy_off, gw * contribution);
      }

      int trans_off = (bounce == 1) ? params.data_ext.film.pass_transmission_direct :
                                      params.data_ext.film.pass_transmission_indirect;
      if (trans_off != PASS_UNUSED) {
        vec3 tw = vec3(1.0) - dw - gw;
        film_add_vec3(pixel_base, trans_off, tw * contribution);
      }

      pass_offset = (bounce == 1) ? params.data_ext.film.pass_diffuse_direct :
                                    params.data_ext.film.pass_diffuse_indirect;
      if (pass_offset != PASS_UNUSED) {
        contribution *= dw;
      }
    }
    else if ((path_flag & PATH_RAY_VOLUME_PASS) != 0u) {
      pass_offset = (bounce == 1) ? params.data_ext.film.pass_volume_direct :
                                    params.data_ext.film.pass_volume_indirect;
    }
  }

  if (pass_offset != PASS_UNUSED) {
    film_add_vec3(pixel_base, pass_offset, contribution);
  }
}

/* Matches src/kernel/film/light_passes.h: film_write_direct_light */
void film_write_direct_light(int sh,
                             uint64_t render_buffer,
                             uint pixel_index,
                             uint sample_idx,
                             int bounce,
                             vec3 contribution)
{
  if (render_buffer == 0ul || is_zero_v3(contribution)) {
    return;
  }
  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
  uint shadow_flag = shadow_get_flag(sh);
  uint shadow_vis = shadow_get_visibility(sh);

  /* Ambient occlusion shadow rays */
  if ((shadow_flag & PATH_RAY_SHADOW_FOR_AO) != 0u) {
    if ((params.data.kernel_features & KERNEL_FEATURE_AO_PASS) != 0ul &&
        (shadow_vis & PATH_RAY_VISIBILITY_CAMERA) != 0u &&
        params.data_ext.film.pass_ao != PASS_UNUSED)
    {
      film_add_vec3(pixel_base, params.data_ext.film.pass_ao, contribution);
    }
    if ((params.data.kernel_features & KERNEL_FEATURE_AO_ADDITIVE) != 0ul) {
      vec3 ao_weight = shadow_get_unshadowed_throughput(sh);
      film_write_combined(render_buffer, pixel_index, sample_idx, contribution * ao_weight);
    }
    return;
  }

  /* Combined + adaptive sampling */
  if ((params.data.film.light_pass_flag & PASSMASK_COMBINED) != 0 &&
      params.data.film.pass_combined != PASS_UNUSED)
  {
    film_add_vec3(pixel_base, params.data.film.pass_combined, contribution);
  }
  film_write_adaptive_buffer(pixel_base, sample_idx, contribution);

  /* Coarse fast-path check: zero overhead on Combined-only renders */
  if ((params.data.film.light_pass_flag & ~PASSMASK_COMBINED) == 0 &&
      params.data_ext.film.pass_lightgroup == PASS_UNUSED)
  {
    return;
  }
  if ((shadow_flag & PATH_RAY_SHADOW_CATCHER_HIT) != 0u) {
    return;
  }

  int lightgroup = int(shadow_get_lightgroup(sh)) - 1;
  if (lightgroup != LIGHTGROUP_NONE && params.data_ext.film.pass_lightgroup != PASS_UNUSED) {
    film_add_vec3(pixel_base, params.data_ext.film.pass_lightgroup + 3 * lightgroup, contribution);
  }

  if ((params.data.kernel_features & KERNEL_FEATURE_LIGHT_PASSES) == 0ul) {
    return;
  }

  int pass_offset = PASS_UNUSED;
  if ((shadow_flag & PATH_RAY_SURFACE_PASS) != 0u) {
    vec3 dw = shadow_get_pass_diffuse_weight(sh);
    vec3 gw = shadow_get_pass_glossy_weight(sh);

    int glossy_off = (bounce == 0) ? params.data_ext.film.pass_glossy_direct :
                                     params.data_ext.film.pass_glossy_indirect;
    if (glossy_off != PASS_UNUSED) {
      film_add_vec3(pixel_base, glossy_off, gw * contribution);
    }

    int trans_off = (bounce == 0) ? params.data_ext.film.pass_transmission_direct :
                                    params.data_ext.film.pass_transmission_indirect;
    if (trans_off != PASS_UNUSED) {
      vec3 tw = vec3(1.0) - dw - gw;
      film_add_vec3(pixel_base, trans_off, tw * contribution);
    }

    pass_offset = (bounce == 0) ? params.data_ext.film.pass_diffuse_direct :
                                  params.data_ext.film.pass_diffuse_indirect;
    if (pass_offset != PASS_UNUSED) {
      contribution *= dw;
    }
  }
  else if ((shadow_flag & PATH_RAY_VOLUME_PASS) != 0u) {
    pass_offset = (bounce == 0) ? params.data_ext.film.pass_volume_direct :
                                  params.data_ext.film.pass_volume_indirect;
  }

  if (pass_offset != PASS_UNUSED) {
    film_add_vec3(pixel_base, pass_offset, contribution);
  }
}

/* Matches src/kernel/film/data_passes.h: film_write_data_passes_background */
void film_write_data_passes_background(uint path_flag,
                                       uint sample_idx,
                                       uint64_t render_buffer,
                                       uint pixel_index)
{
  int flag = params.data.film.pass_flag;
  if (render_buffer == 0ul || sample_idx != 0u ||
      (flag & (PASSMASK_DEPTH | PASSMASK_OBJECT_ID | PASSMASK_MATERIAL_ID | PASSMASK_POSITION)) == 0 ||
      (path_flag & PATH_RAY_TRANSPARENT_BACKGROUND) == 0u ||
      (path_flag & (PATH_RAY_SHADOW_CATCHER_PASS | PATH_RAY_SINGLE_PASS_DONE)) != 0u)
  {
    return;
  }

  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
  if ((flag & PASSMASK_DEPTH) != 0 && params.data.film.pass_depth != PASS_UNUSED) {
    film_overwrite_float(pixel_base, params.data.film.pass_depth, 0.0);
  }
  if ((flag & PASSMASK_OBJECT_ID) != 0 && params.data_ext.film.pass_object_id != PASS_UNUSED) {
    film_overwrite_float(pixel_base, params.data_ext.film.pass_object_id, 0.0);
  }
  if ((flag & PASSMASK_MATERIAL_ID) != 0 && params.data_ext.film.pass_material_id != PASS_UNUSED) {
    film_overwrite_float(pixel_base, params.data_ext.film.pass_material_id, 0.0);
  }
  if ((flag & PASSMASK_POSITION) != 0 && params.data.film.pass_position != PASS_UNUSED) {
    film_overwrite_vec3(pixel_base, params.data.film.pass_position, vec3(0.0));
  }
}

/* Matches src/kernel/film/denoising_passes.h: film_write_denoising_features_background */
void film_write_denoising_features_background(int state,
                                              uint path_flag,
                                              int bounce,
                                              vec3 ray_P,
                                              vec3 ray_D,
                                              uint64_t render_buffer,
                                              uint pixel_index)
{
  if ((params.data.kernel_features & KERNEL_FEATURE_DENOISING) == 0ul || render_buffer == 0ul ||
      params.data_ext.film.pass_denoising_depth == PASS_UNUSED || bounce != 0 ||
      (path_flag & PATH_RAY_DENOISING_FEATURES) == 0u ||
      (path_flag & PATH_RAY_SHADOW_CATCHER_PASS) != 0u)
  {
    return;
  }

  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
  vec3 dft = state_get_denoising_feature_throughput(state);

  uint vbb = (params.state.path_volume_bounds_bounce != 0ul) ?
                 uint(U16Buf(params.state.path_volume_bounds_bounce).v[state]) :
                 0u;
  bool wrote_first_segment = (state_get_transparent_bounce(state) != 0u || vbb != 0u);

  float farclip_depth;
  if (params.data.cam.nearclip < 0.0 || params.data.cam.cliplength == FLT_MAX ||
      wrote_first_segment)
  {
    farclip_depth = params.data.cam.cliplength;
  }
  else {
    farclip_depth = params.data.cam.nearclip + params.data.cam.cliplength;
  }

  if (params.data.cam.cliplength == FLT_MAX) {
    film_overwrite_float(pixel_base, params.data_ext.film.pass_denoising_depth, farclip_depth);
  }
  else {
    if (wrote_first_segment) {
      vec3 prev_P = ray_P + ray_D * state_get_ray_tmin(state);
      farclip_depth -= camera_z_depth(prev_P) - camera_z_depth(ray_P);
    }
    if (params.data.cam.type == CAMERA_PERSPECTIVE) {
      vec3 camD = vec3(params.data.cam.cameratoworld[0].z,
                       params.data.cam.cameratoworld[1].z,
                       params.data.cam.cameratoworld[2].z);
      float denom = dot(ray_D, camD);
      if (abs(denom) > 1e-7) {
        farclip_depth = farclip_depth / denom;
      }
    }
    float dval = farclip_depth * average_v3(dft);
    if (isfinite_f(dval)) {
      film_add_float(pixel_base, params.data_ext.film.pass_denoising_depth, dval);
    }
  }
}

#endif /* VULKAN_SHADERS_STATE_GLSL */
