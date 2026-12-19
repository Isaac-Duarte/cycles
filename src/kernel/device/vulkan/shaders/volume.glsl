/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_VOLUME_GLSL
#define VULKAN_SHADERS_VOLUME_GLSL

#include "bvh2.glsl"
#include "params_ext.glsl"
#include "state.glsl"

/* --------------------------------------------------------------------
 * Self-Contained Volume SVM Stack (12 KiB shared memory, 0 B private stack)
 *
 * All shaders including volume.glsl MUST use local_size_x = 64.
 * Borealis AGX3c safe: ZERO pass-by-value arrays, <= 12 KiB shared memory.
 */

const uint VOL_SVM_STACK_INVALID = 255u;
const uint VOL_SVM_INPUT_STACK_OFFSET_MASK = 0x7FC00000u;

#ifdef VULKAN_SHADERS_SVM_GLSL
#  define VOL_SHARED_STACK s_svm_stack
#else
shared float s_vol_stack[SPEC_SVM_STACK_SIZE][32];
#  define VOL_SHARED_STACK s_vol_stack
#endif

/* Volume SVM NodeType constants (src/kernel/svm/node_types_template.h) */
const uint VNODE_END = 0u;
const uint VNODE_SHADER_JUMP = 1u;
const uint VNODE_CLOSURE_BSDF = 2u;
const uint VNODE_CLOSURE_EMISSION = 3u;
const uint VNODE_CLOSURE_BACKGROUND = 4u;
const uint VNODE_CLOSURE_SET_WEIGHT = 5u;
const uint VNODE_CLOSURE_WEIGHT = 6u;
const uint VNODE_EMISSION_WEIGHT = 7u;
const uint VNODE_MIX_CLOSURE = 8u;
const uint VNODE_JUMP_IF_ZERO = 9u;
const uint VNODE_JUMP_IF_ONE = 10u;
const uint VNODE_GEOMETRY = 11u;
const uint VNODE_GEOMETRY_DERIVATIVE = 12u;
const uint VNODE_CONVERT = 13u;
const uint VNODE_CONVERT_DERIVATIVE = 14u;
const uint VNODE_TEX_COORD = 15u;
const uint VNODE_TEX_COORD_DERIVATIVE = 16u;
const uint VNODE_VALUE_F = 17u;
const uint VNODE_VALUE_F_DERIVATIVE = 18u;
const uint VNODE_VALUE_V = 19u;
const uint VNODE_VALUE_V_DERIVATIVE = 20u;
const uint VNODE_ATTR = 21u;
const uint VNODE_ATTR_DERIVATIVE = 22u;
const uint VNODE_SET_DISPLACEMENT = 23u;
const uint VNODE_DISPLACEMENT = 24u;
const uint VNODE_VECTOR_DISPLACEMENT = 25u;
const uint VNODE_TEX_IMAGE = 26u;
const uint VNODE_TEX_IMAGE_DERIVATIVE = 27u;
const uint VNODE_TEX_IMAGE_BOX = 28u;
const uint VNODE_TEX_IMAGE_BOX_DERIVATIVE = 29u;
const uint VNODE_TEX_NOISE = 30u;
const uint VNODE_SET_BUMP = 31u;
const uint VNODE_CLOSURE_SET_NORMAL = 32u;
const uint VNODE_ENTER_BUMP_EVAL = 33u;
const uint VNODE_LEAVE_BUMP_EVAL = 34u;
const uint VNODE_HSV = 35u;
const uint VNODE_CLOSURE_HOLDOUT = 36u;
const uint VNODE_FRESNEL = 37u;
const uint VNODE_LAYER_WEIGHT = 38u;
const uint VNODE_CLOSURE_VOLUME = 39u;
const uint VNODE_VOLUME_COEFFICIENTS = 40u;
const uint VNODE_PRINCIPLED_VOLUME = 41u;
const uint VNODE_MATH = 42u;
const uint VNODE_VECTOR_MATH = 45u;
const uint VNODE_VECTOR_MATH_DERIVATIVE = 46u;
const uint VNODE_GAMMA = 48u;
const uint VNODE_BRIGHTCONTRAST = 49u;
const uint VNODE_LIGHT_PATH = 50u;
const uint VNODE_OBJECT_INFO = 51u;
const uint VNODE_TEXTURE_MAPPING = 55u;
const uint VNODE_TEXTURE_MAPPING_DERIVATIVE = 56u;
const uint VNODE_MAPPING = 57u;
const uint VNODE_MAPPING_DERIVATIVE = 58u;
const uint VNODE_MIN_MAX = 59u;
const uint VNODE_TEX_CHECKER = 69u;
const uint VNODE_INVERT = 80u;
const uint VNODE_MIX = 81u;
const uint VNODE_SEPARATE_COLOR = 82u;
const uint VNODE_COMBINE_COLOR = 83u;
const uint VNODE_SEPARATE_VECTOR = 84u;
const uint VNODE_SEPARATE_VECTOR_DERIVATIVE = 85u;
const uint VNODE_COMBINE_VECTOR = 86u;
const uint VNODE_COMBINE_VECTOR_DERIVATIVE = 87u;
const uint VNODE_MAP_RANGE = 95u;
const uint VNODE_CLAMP = 97u;
const uint VNODE_MIX_COLOR = 105u;
const uint VNODE_MIX_FLOAT = 106u;
const uint VNODE_MIX_VECTOR = 107u;
const uint VNODE_NONE = 110u;
const uint VNODE_PAD1 = 111u;

/* Volume ClosureType IDs (src/kernel/svm/types.h) */
const uint VCLOSURE_VOLUME_ID = 36u;
const uint VCLOSURE_VOLUME_ABSORPTION_ID = 37u;
const uint VCLOSURE_VOLUME_HENYEY_GREENSTEIN_ID = 38u;
const uint VCLOSURE_VOLUME_MIE_ID = 39u;
const uint VCLOSURE_VOLUME_FOURNIER_FORAND_ID = 40u;
const uint VCLOSURE_VOLUME_RAYLEIGH_ID = 41u;
const uint VCLOSURE_VOLUME_DRAINE_ID = 42u;

/* Attribute constants */
const int VATTR_STD_GENERATED = 11;
const int VATTR_STD_GENERATED_TRANSFORM = 12;
const uint VATTR_ELEMENT_NONE = 0u;
const uint VATTR_ELEMENT_OBJECT = (1u << 0u);
const uint VATTR_ELEMENT_MESH = (1u << 1u);
const uint VATTR_NODE_FLOAT = 0u;
const uint VATTR_NODE_FLOAT2 = 1u;
const uint VATTR_NODE_FLOAT3 = 2u;
const uint VATTR_NODE_FLOAT4 = 3u;
const uint VATTR_NODE_RGBA = 4u;

/* Volume sampling method enum */
const int VOLUME_SAMPLE_NONE = 0;
const int VOLUME_SAMPLE_DISTANCE = 1;
const int VOLUME_SAMPLE_EQUIANGULAR = 2;
const int VOLUME_SAMPLE_MIS = 3;

const int VOL_MAX_PHASES = 4;

/* Module-scope volume SVM output (avoids large struct copies on AGX3c) */
vec3 g_vol_sigma_t;
vec3 g_vol_sigma_s;
vec3 g_vol_emission;
int g_vol_num_phases;
vec3 g_vol_phase_weight[VOL_MAX_PHASES];
float g_vol_phase_g[VOL_MAX_PHASES];

/* --------------------------------------------------------------------
 * Transposed Shared Stack Accessors ([slot][lane] conflict-free)
 */

float vol_stack_get(uint off)
{
  return (off < SPEC_SVM_STACK_SIZE) ? VOL_SHARED_STACK[off][gl_LocalInvocationID.x] : 0.0;
}

void vol_stack_set(uint off, float val)
{
  if (off < SPEC_SVM_STACK_SIZE) {
    VOL_SHARED_STACK[off][gl_LocalInvocationID.x] = val;
  }
}

vec3 vol_stack_get3(uint off)
{
  if (off + 2u < SPEC_SVM_STACK_SIZE) {
    uint lid = gl_LocalInvocationID.x;
    return vec3(VOL_SHARED_STACK[off + 0u][lid],
                VOL_SHARED_STACK[off + 1u][lid],
                VOL_SHARED_STACK[off + 2u][lid]);
  }
  return vec3(0.0);
}

void vol_stack_set3(uint off, vec3 v)
{
  if (off + 2u < SPEC_SVM_STACK_SIZE) {
    uint lid = gl_LocalInvocationID.x;
    VOL_SHARED_STACK[off + 0u][lid] = v.x;
    VOL_SHARED_STACK[off + 1u][lid] = v.y;
    VOL_SHARED_STACK[off + 2u][lid] = v.z;
  }
}

float vol_load_in_f(uint bits)
{
  if ((bits >> 8u) == (VOL_SVM_INPUT_STACK_OFFSET_MASK >> 8u)) {
    return vol_stack_get(bits & 0xFFu);
  }
  return uintBitsToFloat(bits);
}

vec3 vol_load_in_v3(U32Buf nodes, int off)
{
  uint b0 = nodes.v[off];
  if ((b0 >> 8u) == (VOL_SVM_INPUT_STACK_OFFSET_MASK >> 8u)) {
    return vol_stack_get3(b0 & 0xFFu);
  }
  return vec3(uintBitsToFloat(b0),
              uintBitsToFloat(nodes.v[off + 1]),
              uintBitsToFloat(nodes.v[off + 2]));
}

/* --------------------------------------------------------------------
 * Volume Stack Property Queries (stack read/write/enter_exit live in params_ext.glsl)
 */

float volume_object_density(int object)
{
  if (object == OBJECT_NONE || params.arrays.objects == 0ul) {
    return 1.0;
  }
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[object];
  if ((kobj.primitive_type & PRIMITIVE_TRIANGLE) != 0) {
    return kobj.volume_density;
  }
  return 1.0;
}

bool volume_entry_is_homogeneous(int object, int shader)
{
  int sflag = ShaderBuf(params.arrays.shaders).v[shader & int(SHADER_MASK)].flags;
  if ((sflag & VKEXT_SD_HETEROGENEOUS_VOLUME) != 0) {
    return false;
  }
  if ((sflag & VKEXT_SD_NEED_VOLUME_ATTRIBUTES) != 0) {
    if (object == params.data.background.object_index || object == OBJECT_NONE) {
      return true;
    }
    uint oflag = U32Buf(params.arrays.object_flag).v[object];
    if ((oflag & VKEXT_SD_OBJECT_HAS_VOLUME_ATTRIBUTES) != 0u) {
      return false;
    }
  }
  return true;
}

bool volume_stack_is_homogeneous_any(int state, bool is_shadow)
{
  int max_sz = int(min(params_data_ext.integrator.volume_stack_size, VKEXT_MAX_VOLUME_STACK_SIZE));
  for (int i = 0; i < max_sz; ++i) {
    VkVolumeStackEntry e = volume_stack_read_any(state, i, is_shadow);
    if (e.shader == SHADER_NONE) {
      return true;
    }
    if (!volume_entry_is_homogeneous(e.object, e.shader)) {
      return false;
    }
  }
  return true;
}

bool volume_stack_is_homogeneous(int state)
{
  return volume_stack_is_homogeneous_any(state, false);
}

float volume_stack_step_size_any(int state, bool is_shadow)
{
  float step_size = FLT_MAX;
  if (params.arrays.volume_step_size == 0ul) {
    return step_size;
  }
  F32Buf step_buf = F32Buf(params.arrays.volume_step_size);
  int max_sz = int(min(params_data_ext.integrator.volume_stack_size, VKEXT_MAX_VOLUME_STACK_SIZE));
  for (int i = 0; i < max_sz; ++i) {
    VkVolumeStackEntry e = volume_stack_read_any(state, i, is_shadow);
    if (e.shader == SHADER_NONE) {
      break;
    }
    if (!volume_entry_is_homogeneous(e.object, e.shader) && e.object != OBJECT_NONE) {
      step_size = min(step_buf.v[e.object], step_size);
    }
  }
  return step_size;
}

float volume_stack_step_size(int state)
{
  return volume_stack_step_size_any(state, false);
}

int volume_stack_sample_method(int state)
{
  int method = VOLUME_SAMPLE_NONE;
  int max_sz = int(min(params_data_ext.integrator.volume_stack_size, VKEXT_MAX_VOLUME_STACK_SIZE));
  for (int i = 0; i < max_sz; ++i) {
    VkVolumeStackEntry e = volume_stack_read(state, i);
    if (e.shader == SHADER_NONE) {
      break;
    }
    int sflag = ShaderBuf(params.arrays.shaders).v[e.shader & int(SHADER_MASK)].flags;
    if ((sflag & VKEXT_SD_VOLUME_MIS) != 0) {
      return VOLUME_SAMPLE_MIS;
    }
    else if ((sflag & VKEXT_SD_VOLUME_EQUIANGULAR) != 0) {
      if (method == VOLUME_SAMPLE_DISTANCE) {
        return VOLUME_SAMPLE_MIS;
      }
      method = VOLUME_SAMPLE_EQUIANGULAR;
    }
    else {
      if (method == VOLUME_SAMPLE_EQUIANGULAR) {
        return VOLUME_SAMPLE_MIS;
      }
      method = VOLUME_SAMPLE_DISTANCE;
    }
  }
  return method;
}

/* --------------------------------------------------------------------
 * Volume Attribute & Coordinate Helpers
 */

bool vol_find_attr(int obj, int attr_id, out AttributeMap out_entry)
{
  out_entry.id = 0ul;
  out_entry.offset = -1;
  out_entry.element = uint16_t(0u);
  out_entry.type = uint8_t(0u);
  out_entry.pad = uint8_t(0u);

  if (obj == OBJECT_NONE || params.arrays.attributes_map == 0ul || params.arrays.objects == 0ul) {
    return false;
  }
  uint attr_off = ObjectBuf(params.arrays.objects).v[obj].attribute_map_offset;
  AttributeMapBuf amap = AttributeMapBuf(params.arrays.attributes_map);
  uint64_t target_id = uint64_t(uint(attr_id));
  AttributeMap entry = amap.v[attr_off];
  for (int guard = 0; guard < 128 && entry.id != target_id; ++guard) {
    if (entry.id == 0ul) {
      if (uint(entry.element) == 0u) {
        return false;
      }
      attr_off = uint(entry.offset);
    }
    else {
      attr_off += 2u;
    }
    entry = amap.v[attr_off];
  }
  if (entry.id != target_id || uint(entry.element) == VATTR_ELEMENT_NONE) {
    return false;
  }
  out_entry = entry;
  return true;
}

vec3 vol_object_inverse_pos(int obj, vec3 P)
{
  if (obj == OBJECT_NONE || params.arrays.objects == 0ul) {
    return P;
  }
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[obj];
  return transform_point(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], P);
}

vec3 vol_normalized_position(int obj, vec3 P)
{
  if (obj == OBJECT_NONE) {
    return P;
  }
  P = vol_object_inverse_pos(obj, P);
  AttributeMap desc;
  if (vol_find_attr(obj, VATTR_STD_GENERATED_TRANSFORM, desc) &&
      params.arrays.attributes_float4 != 0ul)
  {
    Vec4Buf af4 = Vec4Buf(params.arrays.attributes_float4);
    vec4 r0 = af4.v[desc.offset + 0];
    vec4 r1 = af4.v[desc.offset + 1];
    vec4 r2 = af4.v[desc.offset + 2];
    P = transform_point(r0, r1, r2, P);
  }
  return P;
}

/* Exact Cycles checker texture (src/kernel/svm/checker.h) */
float vol_svm_checker(vec3 p)
{
  p = (p + vec3(0.000001)) * 0.999999;
  int xi = abs(int(floor(p.x)));
  int yi = abs(int(floor(p.y)));
  int zi = abs(int(floor(p.z)));
  return (((xi & 1) == (yi & 1)) == ((zi & 1) != 0)) ? 1.0 : 0.0;
}

/* 3D Perlin gradient noise (matching Cycles src/kernel/svm/noise.h) */
float vol_fade(float t)
{
  return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

float vol_grad3(uint h, float x, float y, float z)
{
  uint h15 = h & 15u;
  float u = (h15 < 8u) ? x : y;
  float vt = (h15 == 12u || h15 == 14u) ? x : z;
  float v = (h15 < 4u) ? y : vt;
  return (((h15 & 1u) != 0u) ? -u : u) + (((h15 & 2u) != 0u) ? -v : v);
}

float vol_perlin_3d(vec3 p)
{
  vec3 fp = floor(p);
  ivec3 ip = ivec3(fp);
  vec3 f = p - fp;
  vec3 u = vec3(vol_fade(f.x), vol_fade(f.y), vol_fade(f.z));

  float acc = 0.0;
  for (int corner = 0; corner < 8; ++corner) {
    int dx = corner & 1;
    int dy = (corner >> 1) & 1;
    int dz = (corner >> 2) & 1;
    float wx = (dx == 0) ? (1.0 - u.x) : u.x;
    float wy = (dy == 0) ? (1.0 - u.y) : u.y;
    float wz = (dz == 0) ? (1.0 - u.z) : u.z;
    uint h = hash_uint3(uint(ip.x + dx), uint(ip.y + dy), uint(ip.z + dz));
    acc += wx * wy * wz * vol_grad3(h, f.x - float(dx), f.y - float(dy), f.z - float(dz));
  }
  return 0.9820 * acc;
}

float vol_fbm_3d(vec3 p, float detail, float roughness, float lacunarity)
{
  float fscale = 1.0;
  float amp = 1.0;
  float maxamp = 0.0;
  float sum = 0.0;
  float d = clamp(detail, 0.0, 15.0);
  int oct = int(d);
  float rmd = d - float(oct);
  int total_oct = (rmd != 0.0) ? (oct + 1) : oct;
  float rough = clamp(roughness, 0.0, 1.0);
  for (int i = 0; i <= total_oct; ++i) {
    float n = vol_perlin_3d(p * fscale);
    if (i <= oct) {
      sum += n * amp;
      maxamp += amp;
      amp *= rough;
      fscale *= lacunarity;
    }
    else {
      float sum2 = sum + n * amp;
      sum = mix(sum / max(maxamp, 1e-6), sum2 / max(maxamp + amp, 1e-6), rmd);
      return clamp(0.5 + 0.5 * sum, 0.0, 1.0);
    }
  }
  return clamp(0.5 + 0.5 * (sum / max(maxamp, 1e-6)), 0.0, 1.0);
}

mat3 vol_euler_to_mat3(vec3 euler)
{
  float cx = cos(euler.x), sx = sin(euler.x);
  float cy = cos(euler.y), sy = sin(euler.y);
  float cz = cos(euler.z), sz = sin(euler.z);
  return mat3(vec3(cy * cz, cy * sz, -sy),
              vec3(sy * sx * cz - cx * sz, sy * sx * sz + cx * cz, cy * sx),
              vec3(sy * cx * cz + sx * sz, sy * cx * sz - sx * cz, cy * cx));
}

/* --------------------------------------------------------------------
 * Phase Closure Registration & Henyey-Greenstein Math
 */

void vol_add_phase(vec3 weight, float g)
{
  if (reduce_max_v3(weight) <= 0.0) {
    return;
  }
  float gc = clamp(g, -0.999, 0.999);
  /* Merge identical g phases */
  for (int i = 0; i < g_vol_num_phases; ++i) {
    if (abs(g_vol_phase_g[i] - gc) < 1e-5) {
      g_vol_phase_weight[i] += weight;
      return;
    }
  }
  if (g_vol_num_phases < VOL_MAX_PHASES) {
    g_vol_phase_weight[g_vol_num_phases] = weight;
    g_vol_phase_g[g_vol_num_phases] = gc;
    ++g_vol_num_phases;
  }
}

float phase_henyey_greenstein(float cos_theta, float g)
{
  if (abs(g) < 1e-3) {
    return 0.25 * M_1_PI_F;
  }
  float fac = 1.0 + g * (g - 2.0 * cos_theta);
  return (1.0 - g * g) / (4.0 * M_PI_F * fac * safe_sqrtf(fac));
}

vec3 phase_henyey_greenstein_sample(vec3 D, float g, vec2 rand, out float pdf)
{
  float cos_theta = 1.0 - 2.0 * rand.x;
  if (abs(g) >= 1e-3) {
    float k = (1.0 - g * g) / (1.0 - g * cos_theta);
    cos_theta = (1.0 + g * g - k * k) / (2.0 * g);
  }
  cos_theta = clamp(cos_theta, -1.0, 1.0);
  pdf = phase_henyey_greenstein(cos_theta, g);

  float sin_theta = safe_sqrtf(1.0 - cos_theta * cos_theta);
  float phi = M_2PI_F * rand.y;
  vec3 T, B;
  make_orthonormals(D, T, B);
  return normalize(T * (sin_theta * cos(phi)) + B * (sin_theta * sin(phi)) + D * cos_theta);
}

/* --------------------------------------------------------------------
 * Volume SVM Bytecode Evaluator (evaluates ONE volume stack entry and
 * ACCUMULATES into g_vol_sigma_t / g_vol_sigma_s / g_vol_emission / phases)
 */

void svm_eval_volume_entry(vec3 P,
                           vec3 wi,
                           float ray_length,
                           int object,
                           int shader,
                           uint path_visibility,
                           uint path_flag,
                           bool alloc_phases)
{
  if (params.arrays.svm_nodes == 0ul || shader == SHADER_NONE) {
    return;
  }

  U32Buf nodes = U32Buf(params.arrays.svm_nodes);
  vec3 closure_weight = vec3(0.0);
  float obj_density = volume_object_density(object);
  bool skip_emission = ((path_visibility & PATH_RAY_VISIBILITY_SHADOW) != 0u) ||
                       ((path_flag & VKEXT_PATH_RAY_EXTINCTION) != 0u);

  /* Entry jump table: 1 uint opcode + 3 uints SVMNodeShaderJump = 4 uints per shader */
  int offset = (shader & int(SHADER_MASK)) * 4;

  for (int iter = 0; iter < 4096; ++iter) {
    uint node_type = nodes.v[offset++];

    switch (node_type) {
    case VNODE_END:
      return;
    case VNODE_SHADER_JUMP: {
      int off_volume = int(nodes.v[offset + 1]);
      if (off_volume <= 0) {
        return;
      }
      offset = off_volume;
      break;
    }
    case VNODE_PAD1:
    case VNODE_NONE:
      break;
    case VNODE_CLOSURE_SET_WEIGHT:
      closure_weight = vec3(uintBitsToFloat(nodes.v[offset + 0]),
                            uintBitsToFloat(nodes.v[offset + 1]),
                            uintBitsToFloat(nodes.v[offset + 2]));
      offset += 3;
      break;
    case VNODE_CLOSURE_WEIGHT: {
      uint w_off = nodes.v[offset + 0] & 0xFFu;
      closure_weight = vol_stack_get3(w_off);
      offset += 1;
      break;
    }
    case VNODE_EMISSION_WEIGHT: {
      vec3 col = vol_load_in_v3(nodes, offset + 0);
      float strength = vol_load_in_f(nodes.v[offset + 3]);
      closure_weight = col * strength;
      offset += 4;
      break;
    }
    case VNODE_CLOSURE_EMISSION: {
      uint mw_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      if (!skip_emission) {
        float mw = (mw_off == VOL_SVM_STACK_INVALID) ? 1.0 : vol_stack_get(mw_off);
        if (mw > 0.0) {
          g_vol_emission += max(closure_weight * (mw * obj_density), vec3(0.0));
        }
      }
      break;
    }
    case VNODE_CLOSURE_VOLUME: {
      uint ctype = nodes.v[offset + 0];
      float density = vol_load_in_f(nodes.v[offset + 1]);
      float param1 = vol_load_in_f(nodes.v[offset + 2]);
      /* float param_extra = vol_load_in_f(nodes.v[offset + 3]); */
      uint mw_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;

      float mw = (mw_off == VOL_SVM_STACK_INVALID) ? 1.0 : vol_stack_get(mw_off);
      if (mw > 0.0) {
        float d = mw * max(density, 0.0) * obj_density;
        vec3 w = closure_weight;
        if (ctype == VCLOSURE_VOLUME_ABSORPTION_ID) {
          w = vec3(1.0) - w;
        }
        w = max(w * d, vec3(0.0));
        if (ctype >= VCLOSURE_VOLUME_HENYEY_GREENSTEIN_ID && ctype <= VCLOSURE_VOLUME_DRAINE_ID) {
          g_vol_sigma_s += w;
          if (alloc_phases) {
            float g_val = (ctype == VCLOSURE_VOLUME_RAYLEIGH_ID) ? 0.0 : param1;
            vol_add_phase(w, g_val);
          }
        }
        g_vol_sigma_t += w;
      }
      break;
    }
    case VNODE_VOLUME_COEFFICIENTS: {
      uint ctype = nodes.v[offset + 0];
      vec3 abs_c = max(vol_load_in_v3(nodes, offset + 1), vec3(0.0));
      vec3 emit_c = max(vol_load_in_v3(nodes, offset + 4), vec3(0.0));
      float param1 = vol_load_in_f(nodes.v[offset + 7]);
      /* float param_extra = vol_load_in_f(nodes.v[offset + 8]); */
      uint mw_off = nodes.v[offset + 9] & 0xFFu;
      offset += 10;

      float mw = (mw_off == VOL_SVM_STACK_INVALID) ? 1.0 : vol_stack_get(mw_off);
      if (mw > 0.0) {
        float w = mw * obj_density;
        vec3 sc = max(closure_weight, vec3(0.0));
        if (reduce_max_v3(sc) > 0.0 && ctype >= VCLOSURE_VOLUME_HENYEY_GREENSTEIN_ID &&
            ctype <= VCLOSURE_VOLUME_DRAINE_ID)
        {
          g_vol_sigma_s += w * sc;
          if (alloc_phases) {
            float g_val = (ctype == VCLOSURE_VOLUME_RAYLEIGH_ID) ? 0.0 : param1;
            vol_add_phase(w * sc, g_val);
          }
        }
        g_vol_sigma_t += w * (sc + abs_c);
        if (!skip_emission && reduce_max_v3(emit_c) > 0.0) {
          g_vol_emission += w * emit_c;
        }
      }
      break;
    }
    case VNODE_PRINCIPLED_VOLUME: {
      vec3 abs_col = vol_load_in_v3(nodes, offset + 0);
      vec3 emit_col = vol_load_in_v3(nodes, offset + 3);
      /* vec3 bb_tint = vol_load_in_v3(nodes, offset + 6); */
      float density = vol_load_in_f(nodes.v[offset + 9]);
      float aniso = vol_load_in_f(nodes.v[offset + 10]);
      float emit_str = vol_load_in_f(nodes.v[offset + 11]);
      /* float bb = vol_load_in_f(nodes.v[offset + 12]); */
      /* float temp = vol_load_in_f(nodes.v[offset + 13]); */
      /* int attr_density = int(nodes.v[offset + 14]); */
      /* int attr_color = int(nodes.v[offset + 15]); */
      /* int attr_temp = int(nodes.v[offset + 16]); */
      uint mw_off = nodes.v[offset + 17] & 0xFFu;
      offset += 18;

      float mw = (mw_off == VOL_SVM_STACK_INVALID) ? 1.0 : vol_stack_get(mw_off);
      if (mw > 0.0) {
        float w = mw * obj_density;
        float d = w * max(density, 0.0);
        if (d > 0.0) {
          vec3 col = max(closure_weight, vec3(0.0));
          vec3 ac = max(sqrt(max(abs_col, vec3(0.0))), vec3(0.0));
          vec3 absorption = max(vec3(1.0) - col, vec3(0.0)) * max(vec3(1.0) - ac, vec3(0.0));
          g_vol_sigma_s += col * d;
          g_vol_sigma_t += (col + absorption) * d;
          if (alloc_phases) {
            vol_add_phase(col * d, aniso);
          }
        }
        if (!skip_emission && emit_str > 0.0) {
          g_vol_emission += max(emit_str * emit_col * w, vec3(0.0));
        }
      }
      break;
    }
    case VNODE_MIX_CLOSURE: {
      float fac = clamp(vol_load_in_f(nodes.v[offset + 0]), 0.0, 1.0);
      uint packed = nodes.v[offset + 1];
      uint in_off = packed & 0xFFu;
      uint w1_off = (packed >> 8u) & 0xFFu;
      uint w2_off = (packed >> 16u) & 0xFFu;
      offset += 2;
      float in_w = (in_off == VOL_SVM_STACK_INVALID) ? 1.0 : vol_stack_get(in_off);
      vol_stack_set(w1_off, in_w * (1.0 - fac));
      vol_stack_set(w2_off, in_w * fac);
      break;
    }
    case VNODE_JUMP_IF_ZERO: {
      int jump_off = int(nodes.v[offset + 0]);
      uint s_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (vol_stack_get(s_off) <= 0.0) {
        offset += jump_off;
      }
      break;
    }
    case VNODE_JUMP_IF_ONE: {
      int jump_off = int(nodes.v[offset + 0]);
      uint s_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (vol_stack_get(s_off) >= 1.0) {
        offset += jump_off;
      }
      break;
    }
    case VNODE_VALUE_F:
    case VNODE_VALUE_F_DERIVATIVE: {
      float val = uintBitsToFloat(nodes.v[offset + 0]);
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      vol_stack_set(out_off, val);
      break;
    }
    case VNODE_VALUE_V:
    case VNODE_VALUE_V_DERIVATIVE: {
      uint out_off = nodes.v[offset + 0] & 0xFFu;
      vec3 val = vec3(uintBitsToFloat(nodes.v[offset + 1]),
                      uintBitsToFloat(nodes.v[offset + 2]),
                      uintBitsToFloat(nodes.v[offset + 3]));
      offset += 4;
      vol_stack_set3(out_off, val);
      break;
    }
    case VNODE_GEOMETRY:
    case VNODE_GEOMETRY_DERIVATIVE: {
      uint u0 = nodes.v[offset + 0];
      uint gtype = u0 & 0xFFu;
      uint out_off = (u0 >> 24u) & 0xFFu;
      offset += 2;
      vec3 data = P;
      if (gtype == 3u) {
        data = wi;
      }
      else if (gtype == 1u || gtype == 4u) {
        data = -wi;
      }
      else if (gtype == 2u || gtype == 5u) {
        data = vec3(0.0);
      }
      vol_stack_set3(out_off, data);
      break;
    }
    case VNODE_TEX_COORD:
    case VNODE_TEX_COORD_DERIVATIVE: {
      uint u0 = nodes.v[offset + 0];
      uint ttype = u0 & 0xFFu;
      uint out_off = (u0 >> 24u) & 0xFFu;
      offset += 2;
      vec3 data = P;
      if (ttype == 0u) {
        data = vec3(0.0);
      }
      else if (ttype == 1u) {
        data = vol_object_inverse_pos(object, P);
      }
      else if (ttype == 2u) {
        vec4 r0 = vec4(uintBitsToFloat(nodes.v[offset + 0]), uintBitsToFloat(nodes.v[offset + 1]),
                       uintBitsToFloat(nodes.v[offset + 2]), uintBitsToFloat(nodes.v[offset + 3]));
        vec4 r1 = vec4(uintBitsToFloat(nodes.v[offset + 4]), uintBitsToFloat(nodes.v[offset + 5]),
                       uintBitsToFloat(nodes.v[offset + 6]), uintBitsToFloat(nodes.v[offset + 7]));
        vec4 r2 = vec4(uintBitsToFloat(nodes.v[offset + 8]), uintBitsToFloat(nodes.v[offset + 9]),
                       uintBitsToFloat(nodes.v[offset + 10]), uintBitsToFloat(nodes.v[offset + 11]));
        offset += 12;
        data = transform_point(r0, r1, r2, P);
      }
      else if (ttype == 3u) {
        vec3 Pcam = P;
        if (object == OBJECT_NONE) {
          Pcam += vec3(params.data.cam.cameratoworld[0].w,
                       params.data.cam.cameratoworld[1].w,
                       params.data.cam.cameratoworld[2].w);
        }
        data = transform_point(params.data.cam.worldtocamera[0],
                               params.data.cam.worldtocamera[1],
                               params.data.cam.worldtocamera[2],
                               Pcam);
      }
      else if (ttype == 8u) {
        /* NODE_TEXCO_VOLUME_GENERATED */
        data = vol_normalized_position(object, P);
      }
      vol_stack_set3(out_off, data);
      break;
    }
    case VNODE_ATTR:
    case VNODE_ATTR_DERIVATIVE: {
      int attr_id = int(nodes.v[offset + 0]);
      vec3 missing = vol_load_in_v3(nodes, offset + 1);
      float missing_a = vol_load_in_f(nodes.v[offset + 4]);
      uint u5 = nodes.v[offset + 5];
      uint out_off = u5 & 0xFFu;
      uint out_type = (u5 >> 8u) & 0xFFu;
      offset += 7;

      vec4 aval = vec4(missing, missing_a);
      AttributeMap desc;
      if (vol_find_attr(object, attr_id, desc)) {
        uint elem = uint(desc.element);
        uint atype = uint(desc.type);
        if ((elem & (VATTR_ELEMENT_OBJECT | VATTR_ELEMENT_MESH)) != 0u) {
          if (atype == VATTR_NODE_FLOAT && params.arrays.attributes_float != 0ul) {
            float f = F32Buf(params.arrays.attributes_float).v[desc.offset];
            aval = vec4(f, f, f, 1.0);
          }
          else if (atype == VATTR_NODE_FLOAT2 && params.arrays.attributes_float2 != 0ul) {
            vec2 f2 = Vec2Buf(params.arrays.attributes_float2).v[desc.offset];
            aval = vec4(f2, 0.0, 1.0);
          }
          else if (atype == VATTR_NODE_FLOAT3 && params.arrays.attributes_float3 != 0ul) {
            aval = vec4(Vec3Buf(params.arrays.attributes_float3).v[desc.offset], 1.0);
          }
          else if ((atype == VATTR_NODE_FLOAT4 || atype == VATTR_NODE_RGBA) &&
                   params.arrays.attributes_float4 != 0ul)
          {
            aval = Vec4Buf(params.arrays.attributes_float4).v[desc.offset];
          }
        }
      }
      else if (attr_id == VATTR_STD_GENERATED) {
        aval = vec4(vol_normalized_position(object, P), 1.0);
      }

      if (out_type == 0u) {
        vol_stack_set3(out_off, aval.xyz);
      }
      else if (out_type == 2u) {
        vol_stack_set(out_off, aval.w);
      }
      else {
        vol_stack_set(out_off, average_v3(aval.xyz));
      }
      break;
    }
    case VNODE_TEX_CHECKER: {
      vec3 col1 = vol_load_in_v3(nodes, offset + 0);
      vec3 col2 = vol_load_in_v3(nodes, offset + 3);
      float scale = vol_load_in_f(nodes.v[offset + 6]);
      uint u7 = nodes.v[offset + 7];
      uint co_off = u7 & 0xFFu;
      uint col_off = (u7 >> 8u) & 0xFFu;
      uint fac_off = (u7 >> 16u) & 0xFFu;
      offset += 8;

      vec3 co = (co_off < SPEC_SVM_STACK_SIZE) ? vol_stack_get3(co_off) : P;
      float f = vol_svm_checker(co * scale);
      if (col_off != VOL_SVM_STACK_INVALID) {
        vol_stack_set3(col_off, (f == 1.0) ? col1 : col2);
      }
      if (fac_off != VOL_SVM_STACK_INVALID) {
        vol_stack_set(fac_off, f);
      }
      break;
    }
    case VNODE_TEX_NOISE: {
      float scale = vol_load_in_f(nodes.v[offset + 4]);
      float detail = vol_load_in_f(nodes.v[offset + 5]);
      float rough = vol_load_in_f(nodes.v[offset + 6]);
      float lac = vol_load_in_f(nodes.v[offset + 7]);
      uint u11 = nodes.v[offset + 11];
      uint vec_off = u11 & 0xFFu;
      uint val_off = (u11 >> 8u) & 0xFFu;
      uint col_off = (u11 >> 16u) & 0xFFu;
      offset += 12;

      vec3 p = ((vec_off < SPEC_SVM_STACK_SIZE) ? vol_stack_get3(vec_off) : P) * scale;
      int nch = (col_off != VOL_SVM_STACK_INVALID) ? 3 : 1;
      vec3 nres = vec3(0.0);
      for (int ch = 0; ch < nch; ++ch) {
        vec3 sp = (ch == 0) ? p :
                              ((ch == 1) ? (p + vec3(13.7, -7.3, 5.1)) :
                                           (p + vec3(-4.9, 19.3, -11.7)));
        float nv = vol_fbm_3d(sp, detail, rough, lac);
        if (ch == 0) nres.x = nv;
        else if (ch == 1) nres.y = nv;
        else nres.z = nv;
      }
      if (val_off != VOL_SVM_STACK_INVALID) {
        vol_stack_set(val_off, nres.x);
      }
      if (col_off != VOL_SVM_STACK_INVALID) {
        vol_stack_set3(col_off, nres);
      }
      break;
    }
    case VNODE_MAPPING:
    case VNODE_MAPPING_DERIVATIVE: {
      uint mtype = nodes.v[offset + 0];
      vec3 v = vol_load_in_v3(nodes, offset + 1);
      vec3 loc = vol_load_in_v3(nodes, offset + 4);
      vec3 rot = vol_load_in_v3(nodes, offset + 7);
      vec3 sc = vol_load_in_v3(nodes, offset + 10);
      uint out_off = nodes.v[offset + 13] & 0xFFu;
      offset += 14;

      mat3 R = vol_euler_to_mat3(rot);
      vec3 res = v;
      if (mtype == 0u) {
        res = R * (v * sc) + loc;
      }
      else if (mtype == 1u) {
        vec3 inv_s = vec3((sc.x != 0.0) ? (1.0 / sc.x) : 0.0,
                          (sc.y != 0.0) ? (1.0 / sc.y) : 0.0,
                          (sc.z != 0.0) ? (1.0 / sc.z) : 0.0);
        res = (transpose(R) * (v - loc)) * inv_s;
      }
      else if (mtype == 2u) {
        res = R * (v * sc);
      }
      else if (mtype == 3u) {
        vec3 inv_s = vec3((sc.x != 0.0) ? (1.0 / sc.x) : 0.0,
                          (sc.y != 0.0) ? (1.0 / sc.y) : 0.0,
                          (sc.z != 0.0) ? (1.0 / sc.z) : 0.0);
        res = safe_normalize(R * (v * inv_s));
      }
      vol_stack_set3(out_off, res);
      break;
    }
    case VNODE_TEXTURE_MAPPING:
    case VNODE_TEXTURE_MAPPING_DERIVATIVE: {
      uint u0 = nodes.v[offset + 0];
      uint vec_off = u0 & 0xFFu;
      uint out_off = (u0 >> 8u) & 0xFFu;
      vec4 r0 = vec4(uintBitsToFloat(nodes.v[offset + 1]), uintBitsToFloat(nodes.v[offset + 2]),
                     uintBitsToFloat(nodes.v[offset + 3]), uintBitsToFloat(nodes.v[offset + 4]));
      vec4 r1 = vec4(uintBitsToFloat(nodes.v[offset + 5]), uintBitsToFloat(nodes.v[offset + 6]),
                     uintBitsToFloat(nodes.v[offset + 7]), uintBitsToFloat(nodes.v[offset + 8]));
      vec4 r2 = vec4(uintBitsToFloat(nodes.v[offset + 9]), uintBitsToFloat(nodes.v[offset + 10]),
                     uintBitsToFloat(nodes.v[offset + 11]), uintBitsToFloat(nodes.v[offset + 12]));
      offset += 13;
      vol_stack_set3(out_off, transform_point(r0, r1, r2, vol_stack_get3(vec_off)));
      break;
    }
    case VNODE_MIN_MAX: {
      uint u0 = nodes.v[offset + 0];
      uint vec_off = u0 & 0xFFu;
      uint out_off = (u0 >> 8u) & 0xFFu;
      vec3 mn = vec3(uintBitsToFloat(nodes.v[offset + 1]),
                     uintBitsToFloat(nodes.v[offset + 2]),
                     uintBitsToFloat(nodes.v[offset + 3]));
      vec3 mx = vec3(uintBitsToFloat(nodes.v[offset + 4]),
                     uintBitsToFloat(nodes.v[offset + 5]),
                     uintBitsToFloat(nodes.v[offset + 6]));
      offset += 7;
      vol_stack_set3(out_off, clamp(vol_stack_get3(vec_off), mn, mx));
      break;
    }
    case VNODE_MATH: {
      uint mtype = nodes.v[offset + 0];
      float a = vol_load_in_f(nodes.v[offset + 1]);
      float b = vol_load_in_f(nodes.v[offset + 2]);
      float c = vol_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      float r = a;
      if (mtype == 0u) r = a + b;
      else if (mtype == 1u) r = a - b;
      else if (mtype == 2u) r = a * b;
      else if (mtype == 3u) r = (b != 0.0) ? (a / b) : 0.0;
      else if (mtype == 4u) r = sin(a);
      else if (mtype == 5u) r = cos(a);
      else if (mtype == 6u) r = tan(a);
      else if (mtype == 10u) r = safe_powf(max(a, 0.0), b);
      else if (mtype == 11u) r = (a > 0.0 && b > 0.0 && b != 1.0) ? (log(a) / log(b)) : 0.0;
      else if (mtype == 12u) r = min(a, b);
      else if (mtype == 13u) r = max(a, b);
      else if (mtype == 14u) r = floor(a + 0.5);
      else if (mtype == 15u) r = (a < b) ? 1.0 : 0.0;
      else if (mtype == 16u) r = (a > b) ? 1.0 : 0.0;
      else if (mtype == 17u) r = safe_fmod_f(a, b);
      else if (mtype == 18u) r = abs(a);
      else if (mtype == 19u) r = atan(a, b);
      else if (mtype == 20u) r = floor(a);
      else if (mtype == 21u) r = ceil(a);
      else if (mtype == 22u) r = a - floor(a);
      else if (mtype == 23u) r = safe_sqrtf(a);
      else if (mtype == 24u) r = (a > 0.0) ? inversesqrt(a) : 0.0;
      else if (mtype == 25u) r = (a == 0.0) ? 0.0 : sign(a);
      else if (mtype == 26u) r = exp(a);
      else if (mtype == 36u) r = a * b + c;
      vol_stack_set(out_off, r);
      break;
    }
    case VNODE_VECTOR_MATH:
    case VNODE_VECTOR_MATH_DERIVATIVE: {
      uint mtype = nodes.v[offset + 0];
      vec3 a = vol_load_in_v3(nodes, offset + 1);
      vec3 b = vol_load_in_v3(nodes, offset + 4);
      vec3 c = vol_load_in_v3(nodes, offset + 7);
      float p1 = vol_load_in_f(nodes.v[offset + 10]);
      uint u11 = nodes.v[offset + 11];
      uint val_off = u11 & 0xFFu;
      uint vec_off = (u11 >> 8u) & 0xFFu;
      offset += 12;

      vec3 vr = vec3(0.0);
      float fr = 0.0;
      if (mtype == 0u) vr = a + b;
      else if (mtype == 1u) vr = a - b;
      else if (mtype == 2u) vr = a * b;
      else if (mtype == 3u) vr = vec3((b.x != 0.0) ? a.x / b.x : 0.0,
                                      (b.y != 0.0) ? a.y / b.y : 0.0,
                                      (b.z != 0.0) ? a.z / b.z : 0.0);
      else if (mtype == 4u) vr = cross(a, b);
      else if (mtype == 5u) { float d = dot(b, b); vr = (d != 0.0) ? (dot(a, b) / d) * b : vec3(0.0); }
      else if (mtype == 6u) vr = reflect(a, safe_normalize(b));
      else if (mtype == 7u) fr = dot(a, b);
      else if (mtype == 8u) fr = length(a - b);
      else if (mtype == 9u) fr = length(a);
      else if (mtype == 10u) vr = a * p1;
      else if (mtype == 11u) vr = safe_normalize(a);
      else if (mtype == 13u) vr = floor(a);
      else if (mtype == 14u) vr = ceil(a);
      else if (mtype == 16u) vr = fract(a);
      else if (mtype == 17u) vr = abs(a);
      else if (mtype == 18u) vr = min(a, b);
      else if (mtype == 19u) vr = max(a, b);
      else if (mtype == 21u) vr = sin(a);
      else if (mtype == 22u) vr = cos(a);
      else if (mtype == 23u) vr = tan(a);
      else if (mtype == 26u) vr = a * b + c;
      else if (mtype == 28u) vr = sign(a);
      else if (mtype == 29u) vr = floor(a + vec3(0.5));

      if (val_off != VOL_SVM_STACK_INVALID) {
        vol_stack_set(val_off, fr);
      }
      if (vec_off != VOL_SVM_STACK_INVALID) {
        vol_stack_set3(vec_off, vr);
      }
      break;
    }
    case VNODE_CONVERT:
    case VNODE_CONVERT_DERIVATIVE: {
      uint ctype = nodes.v[offset + 0];
      uint u1 = nodes.v[offset + 1];
      uint from_off = u1 & 0xFFu;
      uint to_off = (u1 >> 8u) & 0xFFu;
      offset += 2;
      if (ctype == 0u) {
        vol_stack_set3(to_off, vec3(vol_stack_get(from_off)));
      }
      else if (ctype == 2u) {
        vol_stack_set(to_off, dot(params.data.film.rgb_to_y.xyz, vol_stack_get3(from_off)));
      }
      else if (ctype == 4u) {
        vol_stack_set(to_off, average_v3(vol_stack_get3(from_off)));
      }
      else {
        vol_stack_set(to_off, vol_stack_get(from_off));
      }
      break;
    }
    case VNODE_MIX:
    case VNODE_MIX_COLOR: {
      uint mtype = nodes.v[offset + 0];
      vec3 c1 = vol_load_in_v3(nodes, offset + 1);
      vec3 c2 = vol_load_in_v3(nodes, offset + 4);
      float fac = vol_load_in_f(nodes.v[offset + 7]);
      uint u8 = nodes.v[offset + 8];
      offset += 9;
      uint out_off = (node_type == VNODE_MIX) ? (u8 & 0xFFu) : ((u8 >> 16u) & 0xFFu);
      float t = clamp(fac, 0.0, 1.0);
      vec3 out_c = mix(c1, c2, t);
      if (mtype == 1u) out_c = c1 + c2 * t;
      else if (mtype == 2u) out_c = mix(c1, c1 * c2, t);
      else if (mtype == 3u) out_c = c1 - c2 * t;
      vol_stack_set3(out_off, out_c);
      break;
    }
    case VNODE_MIX_FLOAT: {
      float fac = vol_load_in_f(nodes.v[offset + 0]);
      float a = vol_load_in_f(nodes.v[offset + 1]);
      float b = vol_load_in_f(nodes.v[offset + 2]);
      uint u3 = nodes.v[offset + 3];
      uint use_clamp = u3 & 0xFFu;
      uint out_off = (u3 >> 8u) & 0xFFu;
      offset += 4;
      vol_stack_set(out_off, mix(a, b, (use_clamp != 0u) ? clamp(fac, 0.0, 1.0) : fac));
      break;
    }
    case VNODE_MIX_VECTOR: {
      vec3 a = vol_load_in_v3(nodes, offset + 0);
      vec3 b = vol_load_in_v3(nodes, offset + 3);
      float fac = vol_load_in_f(nodes.v[offset + 6]);
      uint u7 = nodes.v[offset + 7];
      uint use_clamp = u7 & 0xFFu;
      uint out_off = (u7 >> 8u) & 0xFFu;
      offset += 8;
      vol_stack_set3(out_off, mix(a, b, (use_clamp != 0u) ? clamp(fac, 0.0, 1.0) : fac));
      break;
    }
    case VNODE_CLAMP: {
      float mn = vol_load_in_f(nodes.v[offset + 1]);
      float mx = vol_load_in_f(nodes.v[offset + 2]);
      float val = vol_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      vol_stack_set(out_off, clamp(val, min(mn, mx), max(mn, mx)));
      break;
    }
    case VNODE_MAP_RANGE: {
      uint rtype = nodes.v[offset + 0];
      float val = vol_load_in_f(nodes.v[offset + 1]);
      float from_min = vol_load_in_f(nodes.v[offset + 2]);
      float from_max = vol_load_in_f(nodes.v[offset + 3]);
      float to_min = vol_load_in_f(nodes.v[offset + 4]);
      float to_max = vol_load_in_f(nodes.v[offset + 5]);
      float steps = vol_load_in_f(nodes.v[offset + 6]);
      uint out_off = nodes.v[offset + 7] & 0xFFu;
      offset += 8;
      float res = 0.0;
      if (from_max != from_min) {
        float fac = (val - from_min) / (from_max - from_min);
        if (rtype == 1u) {
          fac = (steps > 0.0) ? (floor(fac * (steps + 1.0)) / steps) : 0.0;
        }
        else if (rtype == 2u) {
          float t = saturatef((from_min > from_max) ? (1.0 - (val - from_max) / (from_min - from_max)) : fac);
          fac = t * t * (3.0 - 2.0 * t);
        }
        else if (rtype == 3u) {
          fac = (from_min > from_max) ? (1.0 - smootherstep_f(from_max, from_min, val)) : smootherstep_f(from_min, from_max, val);
        }
        res = to_min + fac * (to_max - to_min);
      }
      vol_stack_set(out_off, res);
      break;
    }
    case VNODE_INVERT: {
      vec3 col = vol_load_in_v3(nodes, offset + 0);
      float fac = vol_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      vol_stack_set3(out_off, mix(col, vec3(1.0) - col, fac));
      break;
    }
    case VNODE_GAMMA: {
      vec3 col = vol_load_in_v3(nodes, offset + 0);
      float g = vol_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      vol_stack_set3(out_off, vec3(safe_powf(col.x, g), safe_powf(col.y, g), safe_powf(col.z, g)));
      break;
    }
    case VNODE_SEPARATE_VECTOR:
    case VNODE_SEPARATE_VECTOR_DERIVATIVE: {
      vec3 v = vol_load_in_v3(nodes, offset + 0);
      uint u3 = nodes.v[offset + 3];
      uint idx = u3 & 0xFFu;
      uint out_off = (u3 >> 8u) & 0xFFu;
      offset += 4;
      vol_stack_set(out_off, (idx == 0u) ? v.x : ((idx == 1u) ? v.y : v.z));
      break;
    }
    case VNODE_COMBINE_VECTOR:
    case VNODE_COMBINE_VECTOR_DERIVATIVE: {
      float val = vol_load_in_f(nodes.v[offset + 0]);
      uint u1 = nodes.v[offset + 1];
      uint idx = u1 & 0xFFu;
      uint out_off = (u1 >> 8u) & 0xFFu;
      offset += 2;
      vol_stack_set(out_off + idx, val);
      break;
    }
    case VNODE_SEPARATE_COLOR: {
      vec3 col = vol_load_in_v3(nodes, offset + 1);
      uint u4 = nodes.v[offset + 4];
      offset += 5;
      vol_stack_set(u4 & 0xFFu, col.r);
      vol_stack_set((u4 >> 8u) & 0xFFu, col.g);
      vol_stack_set((u4 >> 16u) & 0xFFu, col.b);
      break;
    }
    case VNODE_COMBINE_COLOR: {
      float r = vol_load_in_f(nodes.v[offset + 1]);
      float g = vol_load_in_f(nodes.v[offset + 2]);
      float b = vol_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      vol_stack_set3(out_off, vec3(r, g, b));
      break;
    }
    case VNODE_LIGHT_PATH: {
      uint ptype = nodes.v[offset + 0];
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      float val = 0.0;
      if (ptype == 0u) val = ((path_visibility & PATH_RAY_VISIBILITY_CAMERA) != 0u) ? 1.0 : 0.0;
      else if (ptype == 1u) val = ((path_visibility & PATH_RAY_VISIBILITY_SHADOW) != 0u) ? 1.0 : 0.0;
      else if (ptype == 2u) val = ((path_visibility & PATH_RAY_VISIBILITY_DIFFUSE) != 0u) ? 1.0 : 0.0;
      else if (ptype == 3u) val = ((path_visibility & PATH_RAY_VISIBILITY_GLOSSY) != 0u) ? 1.0 : 0.0;
      else if (ptype == 7u) val = ((path_visibility & PATH_RAY_VISIBILITY_VOLUME_SCATTER) != 0u) ? 1.0 : 0.0;
      else if (ptype == 9u) val = ray_length;
      vol_stack_set(out_off, val);
      break;
    }
    case VNODE_OBJECT_INFO: {
      uint itype = nodes.v[offset + 0];
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (object != OBJECT_NONE) {
        KernelObject kobj = ObjectBuf(params.arrays.objects).v[object];
        if (itype == 0u) vol_stack_set3(out_off, vec3(kobj.tfm[0].w, kobj.tfm[1].w, kobj.tfm[2].w));
        else if (itype == 1u) vol_stack_set3(out_off, kobj.color);
        else if (itype == 2u) vol_stack_set(out_off, kobj.alpha);
        else if (itype == 3u) vol_stack_set(out_off, kobj.pass_id);
        else if (itype == 5u) vol_stack_set(out_off, kobj.random_number);
      }
      break;
    }
    case VNODE_CLOSURE_BACKGROUND:
    case VNODE_CLOSURE_HOLDOUT:
    case VNODE_CLOSURE_SET_NORMAL:
    case VNODE_ENTER_BUMP_EVAL:
    case VNODE_LEAVE_BUMP_EVAL:
    case VNODE_SET_DISPLACEMENT:
      offset += 1;
      break;
    case VNODE_FRESNEL:
      offset += 2;
      break;
    case VNODE_LAYER_WEIGHT:
      offset += 3;
      break;
    case VNODE_SET_BUMP:
    case VNODE_DISPLACEMENT:
      offset += 5;
      break;
    case VNODE_BRIGHTCONTRAST:
      offset += 6;
      break;
    case VNODE_TEX_IMAGE:
    case VNODE_TEX_IMAGE_DERIVATIVE:
      offset += 7;
      break;
    case VNODE_HSV:
    case VNODE_TEX_IMAGE_BOX:
    case VNODE_TEX_IMAGE_BOX_DERIVATIVE:
      offset += 8;
      break;
    case VNODE_VECTOR_DISPLACEMENT:
      offset += 9;
      break;
    default:
      return;
    }
  }
}

/* Evaluate full active volume stack (main or shadow) at point P */
bool volume_shader_sample_stack_any(int state,
                                    bool is_shadow,
                                    vec3 P,
                                    vec3 wi,
                                    float ray_length,
                                    uint path_visibility,
                                    uint path_flag,
                                    bool alloc_phases)
{
  g_vol_sigma_t = vec3(0.0);
  g_vol_sigma_s = vec3(0.0);
  g_vol_emission = vec3(0.0);
  g_vol_num_phases = 0;

  int max_sz = int(min(params_data_ext.integrator.volume_stack_size, VKEXT_MAX_VOLUME_STACK_SIZE));
  for (int i = 0; i < max_sz; ++i) {
    VkVolumeStackEntry e = volume_stack_read_any(state, i, is_shadow);
    if (e.shader == SHADER_NONE) {
      break;
    }
    svm_eval_volume_entry(
        P, wi, ray_length, e.object, e.shader, path_visibility, path_flag, alloc_phases);
  }
  return (reduce_max_v3(g_vol_sigma_t) > 0.0 || reduce_max_v3(g_vol_sigma_s) > 0.0 ||
          reduce_max_v3(g_vol_emission) > 0.0);
}

bool volume_shader_sample_stack(int state,
                                vec3 P,
                                vec3 wi,
                                float ray_length,
                                uint path_visibility,
                                uint path_flag,
                                bool alloc_phases)
{
  return volume_shader_sample_stack_any(
      state, false, P, wi, ray_length, path_visibility, path_flag, alloc_phases);
}

/* --------------------------------------------------------------------
 * Volume Integration Math Helpers (src/kernel/integrator/shade_volume.h)
 */

vec3 volume_color_transmittance(vec3 sigma_t, float t)
{
  return vec3((sigma_t.x > 0.0) ? exp(-sigma_t.x * t) : 1.0,
              (sigma_t.y > 0.0) ? exp(-sigma_t.y * t) : 1.0,
              (sigma_t.z > 0.0) ? exp(-sigma_t.z * t) : 1.0);
}

vec3 volume_safe_divide_color(vec3 a, vec3 b, float fallback)
{
  return vec3((b.x > 0.0) ? (a.x / b.x) : fallback,
              (b.y > 0.0) ? (a.y / b.y) : fallback,
              (b.z > 0.0) ? (a.z / b.z) : fallback);
}

vec3 volume_emission_integrate(vec3 sigma_t, vec3 emission, float t)
{
  if (is_zero_v3(emission) || t <= 0.0) {
    return vec3(0.0);
  }
  vec3 tau = sigma_t * t;
  vec3 fac = vec3((tau.x > 1e-5) ? ((1.0 - exp(-tau.x)) / sigma_t.x) : (t * (1.0 - 0.5 * tau.x)),
                  (tau.y > 1e-5) ? ((1.0 - exp(-tau.y)) / sigma_t.y) : (t * (1.0 - 0.5 * tau.y)),
                  (tau.z > 1e-5) ? ((1.0 - exp(-tau.z)) / sigma_t.z) : (t * (1.0 - 0.5 * tau.z)));
  return emission * fac;
}

float volume_channel_get(vec3 v, int ch)
{
  return (ch == 0) ? v.x : ((ch == 1) ? v.y : v.z);
}

int volume_sample_channel(vec3 albedo, vec3 throughput, inout float rand, out vec3 channel_pdf)
{
  vec3 w = abs(throughput * albedo);
  float sum = w.x + w.y + w.z;
  if (sum <= 0.0) {
    channel_pdf = vec3(1.0 / 3.0);
  }
  else {
    channel_pdf = w / sum;
  }
  if (rand < channel_pdf.x) {
    rand = (channel_pdf.x > 0.0) ? (rand / channel_pdf.x) : 0.0;
    return 0;
  }
  float p01 = channel_pdf.x + channel_pdf.y;
  if (rand < p01) {
    rand = (channel_pdf.y > 0.0) ? ((rand - channel_pdf.x) / channel_pdf.y) : 0.0;
    return 1;
  }
  rand = (channel_pdf.z > 0.0) ? ((rand - p01) / channel_pdf.z) : 0.0;
  return 2;
}

float sample_exponential_bounded(float rand, float lambda, float tmin, float tmax)
{
  if (lambda <= 0.0) {
    return mix(tmin, tmax, rand);
  }
  float atten = 1.0 - exp(lambda * (tmin - tmax));
  if (atten <= 1e-7) {
    return mix(tmin, tmax, rand);
  }
  return clamp(tmin - log(max(1.0 - rand * atten, 1e-7)) / lambda, tmin, tmax);
}

vec3 pdf_exponential_bounded(float x, vec3 lambda, float tmin, float tmax)
{
  float xc = clamp(x, tmin, tmax);
  float inv_len = (tmax > tmin) ? (1.0 / (tmax - tmin)) : 0.0;
  vec3 res;
  for (int c = 0; c < 3; ++c) {
    float l = volume_channel_get(lambda, c);
    float val;
    if (l <= 0.0) {
      val = inv_len;
    }
    else {
      float atten = exp(-l * tmin) - exp(-l * tmax);
      val = (atten > 0.0) ? (l * exp(-l * xc) / atten) : inv_len;
    }
    if (c == 0) res.x = val;
    else if (c == 1) res.y = val;
    else res.z = val;
  }
  return res;
}

float volume_equiangular_sample(vec3 ray_P,
                                vec3 ray_D,
                                vec3 light_P,
                                float tmin,
                                float tmax,
                                float xi,
                                out float pdf)
{
  float delta = dot(light_P - ray_P, ray_D);
  float D = length(light_P - ray_P - ray_D * delta);
  if (D <= 0.0 || tmax <= tmin) {
    pdf = 0.0;
    return tmin;
  }
  float theta_a = atan(tmin - delta, D);
  float theta_b = atan(tmax - delta, D);
  float theta_d = theta_b - theta_a;
  if (theta_d < 1e-6) {
    pdf = 1.0 / (tmax - tmin);
    return mix(tmin, tmax, xi);
  }
  float t_ = D * tan(mix(theta_a, theta_b, xi));
  pdf = D / (theta_d * (D * D + t_ * t_));
  return clamp(delta + t_, tmin, tmax);
}

float volume_equiangular_pdf(vec3 ray_P,
                             vec3 ray_D,
                             vec3 light_P,
                             float tmin,
                             float tmax,
                             float sample_t)
{
  float delta = dot(light_P - ray_P, ray_D);
  float D = length(light_P - ray_P - ray_D * delta);
  if (D <= 0.0 || tmax <= tmin) {
    return 0.0;
  }
  float theta_a = atan(tmin - delta, D);
  float theta_b = atan(tmax - delta, D);
  float theta_d = theta_b - theta_a;
  if (theta_d < 1e-6) {
    return 1.0 / (tmax - tmin);
  }
  float t_ = sample_t - delta;
  return D / (theta_d * (D * D + t_ * t_));
}

/* --------------------------------------------------------------------
 * Self-Contained Volume Light Sampling (no svm.glsl dependency!)
 */

struct VkVolLightSample {
  vec3 P;
  vec3 Ng;
  vec3 D;
  float t;
  float pdf;
  float eval_fac;
  float pdf_selection;
  int shader;
  int object;
  int prim;
  int type;
  int group;
  int emitter_id;
};

bool vol_shader_constant_emission(int shader_id, out vec3 L)
{
  int idx = shader_id & int(SHADER_MASK);
  KernelShader ks = ShaderBuf(params.arrays.shaders).v[idx];
  if ((ks.flags & SD_HAS_CONSTANT_EMISSION) != 0) {
    L = ks.constant_emission;
    return true;
  }
  L = vec3(0.0);
  return false;
}

bool vol_light_tree_sample(float rand, out int emitter_id, out int mesh_object, out float pdf_sel)
{
  emitter_id = -1;
  mesh_object = OBJECT_NONE;
  pdf_sel = 1.0;

  if (params.arrays.light_tree_nodes == 0ul || params.arrays.light_tree_emitters == 0ul) {
    return false;
  }

  LightTreeNodeBuf nodes = LightTreeNodeBuf(params.arrays.light_tree_nodes);
  LightTreeEmitterBuf emitters = LightTreeEmitterBuf(params.arrays.light_tree_emitters);

  int node_index = 0;
  float u = clamp(rand, 0.0, 0.9999999);

  for (int depth = 0; depth < 64; ++depth) {
    KernelLightTreeNode knode = nodes.v[node_index];
    uint ntype = uint(knode.type);

    if (ntype >= LIGHT_TREE_LEAF) {
      int count = knode.num_emitters;
      if (count <= 0) {
        return false;
      }
      int first = knode.child0;
      float total_e = 0.0;
      for (int i = 0; i < count; ++i) {
        total_e += max(emitters.v[first + i].energy, 0.0);
      }

      int selected = first + count - 1;
      float picked_prob = 1.0 / float(count);
      if (total_e > 0.0) {
        float target = u * total_e;
        float accum = 0.0;
        for (int i = 0; i < count; ++i) {
          float e = max(emitters.v[first + i].energy, 0.0);
          if (accum + e >= target && e > 0.0) {
            selected = first + i;
            picked_prob = e / total_e;
            u = clamp((target - accum) / e, 0.0, 0.9999999);
            break;
          }
          accum += e;
        }
      }
      else {
        int idx = min(int(u * float(count)), count - 1);
        selected = first + idx;
        picked_prob = 1.0 / float(count);
        u = clamp(u * float(count) - float(idx), 0.0, 0.9999999);
      }

      pdf_sel *= picked_prob;
      KernelLightTreeEmitter ke = emitters.v[selected];
      if (ke.prim_id >= 0 && ke.object_id == OBJECT_NONE) {
        mesh_object = ke.prim_id;
        node_index = ke.extra;
        if (uint(nodes.v[node_index].type) == LIGHT_TREE_INSTANCE) {
          node_index = nodes.v[node_index].child0;
        }
        continue;
      }

      emitter_id = selected;
      return true;
    }

    int left_idx = knode.child0;
    int right_idx = knode.child1;
    float e_l = max(nodes.v[left_idx].energy, 0.0);
    float e_r = max(nodes.v[right_idx].energy, 0.0);
    float tot = e_l + e_r;
    if (tot <= 0.0) {
      return false;
    }
    float p_l = e_l / tot;
    if (u < p_l) {
      node_index = left_idx;
      pdf_sel *= p_l;
      u = (p_l > 0.0) ? clamp(u / p_l, 0.0, 0.9999999) : 0.0;
    }
    else {
      node_index = right_idx;
      float p_r = 1.0 - p_l;
      pdf_sel *= p_r;
      u = (p_r > 0.0) ? clamp((u - p_l) / p_r, 0.0, 0.9999999) : 0.0;
    }
  }
  return false;
}

int vol_light_dist_sample_idx(float rand)
{
  LightDistBuf dist = LightDistBuf(params.arrays.light_distribution);
  int first = 0;
  int len = params.data.integrator.num_distribution + 1;
  while (len > 0) {
    int half_len = len >> 1;
    int middle = first + half_len;
    if (rand < dist.v[middle].totarea) {
      len = half_len;
    }
    else {
      first = middle + 1;
      len = len - half_len - 1;
    }
  }
  return clamp(first - 1, 0, max(params.data.integrator.num_distribution - 1, 0));
}

bool vol_lamp_sample_pos(int lamp,
                         vec2 rand,
                         vec3 P,
                         bool in_volume_segment,
                         inout VkVolLightSample ls)
{
  KernelLight kl = LightBuf(params.arrays.lights).v[lamp];
  ls.type = kl.type;
  ls.shader = kl.shader_id;
  ls.object = kl.object_id;
  ls.prim = lamp;
  ls.group = ObjectBuf(params.arrays.objects).v[kl.object_id].lightgroup;

  if (kl.type == LIGHT_POINT || kl.type == LIGHT_SPOT) {
    vec3 to_light = kl.co - P;
    float dist;
    ls.D = safe_normalize_len(to_light, dist);
    if (dist <= 0.0) {
      if (in_volume_segment) {
        ls.P = kl.co;
        ls.t = 0.0;
        ls.pdf = 1.0;
        ls.eval_fac = kl.u[4];
        return true;
      }
      return false;
    }
    ls.P = kl.co;
    ls.Ng = -ls.D;
    ls.t = dist;
    ls.eval_fac = kl.u[4];
    float radius = kl.u[3];
    bool is_sphere = (floatBitsToInt(kl.u[8]) != 0);

    if (is_sphere && radius > 0.0 && dist > radius) {
      float sin_t2 = min((radius * radius) / (dist * dist), 1.0);
      float one_minus_cos = (sin_t2 < 0.01) ? (sin_t2 * (0.5 + 0.125 * sin_t2)) :
                                              (1.0 - safe_sqrtf(1.0 - sin_t2));
      float cos_theta = 1.0 - rand.x * one_minus_cos;
      float sin_theta = safe_sqrtf(1.0 - cos_theta * cos_theta);
      float phi = M_2PI_F * rand.y;
      vec3 T, B;
      make_orthonormals(ls.D, T, B);
      ls.D = normalize(T * (sin_theta * cos(phi)) + B * (sin_theta * sin(phi)) + ls.D * cos_theta);
      ls.t = dist * cos_theta - safe_sqrtf(radius * radius - dist * dist * (1.0 - cos_theta * cos_theta));
      ls.P = P + ls.D * ls.t;
      ls.Ng = safe_normalize(ls.P - kl.co);
      ls.P = kl.co + ls.Ng * radius;
      float solid_angle = M_2PI_F * one_minus_cos;
      ls.pdf = (solid_angle > 0.0) ? (1.0 / solid_angle) : 0.0;
    }
    else if (is_sphere && radius > 0.0) {
      /* Inside sphere */
      float z = 1.0 - 2.0 * rand.x;
      float r = safe_sqrtf(1.0 - z * z);
      float phi = M_2PI_F * rand.y;
      ls.D = vec3(r * cos(phi), r * sin(phi), z);
      ls.pdf = 0.25 * M_1_PI_F;
      float b = dot(P - kl.co, ls.D);
      ls.t = -b + safe_sqrtf(b * b + radius * radius - dist * dist);
      ls.P = P + ls.D * ls.t;
      ls.Ng = safe_normalize(ls.P - kl.co);
    }
    else {
      /* Point / disk light */
      ls.pdf = 1.0;
      ls.eval_fac /= (dist * dist);
    }

    if (kl.type == LIGHT_SPOT) {
      vec3 spot_dir = vec3(kl.u[0], kl.u[1], kl.u[2]);
      float cos_a = dot(-ls.D, spot_dir);
      float cos_half = kl.u[5];
      float spot_smooth = kl.u[7];
      float atten = smoothstep(0.0, 1.0, (cos_a - cos_half) * spot_smooth);
      ls.eval_fac *= atten;
      if (!in_volume_segment && ls.eval_fac <= 0.0) {
        return false;
      }
    }
    return in_volume_segment || (ls.pdf > 0.0 && ls.eval_fac > 0.0);
  }
  else if (kl.type == LIGHT_AREA) {
    vec3 axis_u = vec3(kl.u[0], kl.u[1], kl.u[2]);
    float len_u = kl.u[3];
    vec3 axis_v = vec3(kl.u[4], kl.u[5], kl.u[6]);
    float len_v = kl.u[7];
    vec3 dir = vec3(kl.u[8], kl.u[9], kl.u[10]);
    float invarea = abs(kl.u[11]);

    ls.P = kl.co + axis_u * ((rand.x - 0.5) * len_u) + axis_v * ((rand.y - 0.5) * len_v);
    ls.Ng = dir;
    ls.D = safe_normalize_len(ls.P - P, ls.t);
    float cos_l = dot(-ls.D, ls.Ng);
    if (!in_volume_segment && (cos_l <= 0.0 || ls.t <= 0.0)) {
      return false;
    }
    ls.eval_fac = M_1_PI_F * invarea;
    ls.pdf = (cos_l > 0.0 && ls.t > 0.0) ? ((ls.t * ls.t * invarea) / cos_l) : 0.0;
    return in_volume_segment || (ls.pdf > 0.0);
  }
  else if (kl.type == LIGHT_SUN) {
    float unused;
    ls.Ng = sample_uniform_cone(kl.co, kl.u[1], rand, unused, ls.pdf);
    ls.P = ls.Ng;
    ls.D = -ls.Ng;
    ls.t = FLT_MAX;
    ls.eval_fac = kl.u[4];
    return ls.pdf > 0.0;
  }
  else if (kl.type == LIGHT_BACKGROUND) {
    float z = 1.0 - 2.0 * rand.x;
    float r = safe_sqrtf(1.0 - z * z);
    float phi = M_2PI_F * rand.y;
    vec3 D = vec3(r * cos(phi), r * sin(phi), z);
    ls.D = D;
    ls.P = -D;
    ls.Ng = -D;
    ls.t = FLT_MAX;
    ls.eval_fac = 1.0;
    ls.pdf = 0.25 * M_1_PI_F;
    return true;
  }

  return false;
}

bool vol_triangle_sample_pos(int prim,
                             int object,
                             vec2 rand,
                             vec3 P,
                             bool in_volume_segment,
                             inout VkVolLightSample ls)
{
  vec3 v0, v1, v2;
  triangle_world_vertices(object, prim, v0, v1, v2);
  vec3 N0 = cross(v1 - v0, v2 - v0);
  if ((U32Buf(params.arrays.object_flag).v[object] & SD_OBJECT_NEGATIVE_SCALE) != 0u) {
    N0 = -N0;
  }
  float Nl = length(N0);
  if (Nl <= 0.0) {
    return false;
  }
  ls.Ng = N0 / Nl;
  float area = 0.5 * Nl;
  ls.shader = int(U32Buf(params.arrays.tri_shader).v[prim]) | int(SHADER_USE_MIS);

  float u = rand.x, v = rand.y;
  if (v > u) {
    u *= 0.5;
    v -= u;
  }
  else {
    v *= 0.5;
    u -= v;
  }
  ls.P = (1.0 - u - v) * v0 + u * v1 + v * v2;
  ls.D = safe_normalize_len(ls.P - P, ls.t);

  float cos_pi = abs(dot(ls.Ng, -ls.D));
  if (!in_volume_segment) {
    int sflags = ShaderBuf(params.arrays.shaders).v[ls.shader & int(SHADER_MASK)].flags;
    int side_flag = (dot(ls.Ng, ls.P - P) > 0.0) ? SD_MIS_BACK : SD_MIS_FRONT;
    if ((sflags & side_flag) == 0 || cos_pi <= 0.0 || ls.t <= 0.0) {
      return false;
    }
  }
  ls.pdf = (cos_pi > 0.0 && area > 0.0) ? ((ls.t * ls.t) / (cos_pi * area)) : 0.0;
  ls.eval_fac = 1.0;
  ls.object = object;
  ls.prim = prim;
  ls.type = LIGHT_TRIANGLE;
  ls.group = ObjectBuf(params.arrays.objects).v[object].lightgroup;
  if (params.data.integrator.use_light_tree == 0) {
    ls.pdf_selection = area * params.data.integrator.distribution_pdf_triangles;
  }
  return in_volume_segment || (ls.pdf > 0.0);
}

bool vol_light_sample(vec3 rand_light,
                      vec3 P,
                      int bounce,
                      bool in_volume_segment,
                      out VkVolLightSample ls)
{
  ls.P = vec3(0.0);
  ls.Ng = vec3(0.0);
  ls.D = vec3(0.0);
  ls.t = 0.0;
  ls.pdf = 0.0;
  ls.eval_fac = 0.0;
  ls.pdf_selection = 1.0;
  ls.shader = SHADER_NONE;
  ls.object = OBJECT_NONE;
  ls.prim = PRIM_NONE;
  ls.type = LIGHT_POINT;
  ls.group = LIGHTGROUP_NONE;
  ls.emitter_id = -1;

  if (params.data.integrator.use_direct_light == 0) {
    return false;
  }

  int prim = PRIM_NONE;
  int object_id = OBJECT_NONE;
  int vis_flag = 0;

  if (params.data.integrator.use_light_tree != 0) {
    int mesh_obj = OBJECT_NONE;
    if (!vol_light_tree_sample(rand_light.z, ls.emitter_id, mesh_obj, ls.pdf_selection)) {
      return false;
    }
    KernelLightTreeEmitter ke =
        LightTreeEmitterBuf(params.arrays.light_tree_emitters).v[ls.emitter_id];
    prim = ke.prim_id;
    vis_flag = ke.visibility_flag;
    object_id = (prim >= 0 && mesh_obj != OBJECT_NONE) ? mesh_obj : ke.object_id;
  }
  else {
    if (params.data.integrator.num_distribution <= 0 || params.arrays.light_distribution == 0ul) {
      return false;
    }
    ls.emitter_id = vol_light_dist_sample_idx(rand_light.z);
    ls.pdf_selection = params.data.integrator.distribution_pdf_lights;
    KernelLightDistribution kd = LightDistBuf(params.arrays.light_distribution).v[ls.emitter_id];
    prim = kd.prim;
    object_id = kd.object_id;
    vis_flag = kd.visibility_flag;
  }

  if (prim >= 0) {
    if (!vol_triangle_sample_pos(prim, object_id, rand_light.xy, P, in_volume_segment, ls)) {
      return false;
    }
    ls.shader |= vis_flag;
  }
  else {
    int lamp = ~prim;
    if (lamp < 0 || lamp >= params.data.integrator.num_lights || params.arrays.lights == 0ul) {
      return false;
    }
    if (float(bounce) > LightBuf(params.arrays.lights).v[lamp].max_bounces) {
      return false;
    }
    if (!vol_lamp_sample_pos(lamp, rand_light.xy, P, in_volume_segment, ls)) {
      return false;
    }
  }

  if ((uint(ls.shader) & SHADER_EXCLUDE_SCATTER) != 0u) {
    return false;
  }

  ls.pdf *= ls.pdf_selection;
  return in_volume_segment || (ls.pdf > 0.0);
}

/* Clip [tmin, tmax] to the front half-space of area/triangle lights */
bool vol_clip_valid_ray_segment(vec3 ray_P,
                                vec3 ray_D,
                                VkVolLightSample ls,
                                inout float tmin,
                                inout float tmax)
{
  if (ls.type == LIGHT_AREA) {
    KernelLight kl = LightBuf(params.arrays.lights).v[ls.prim];
    vec3 dir = vec3(kl.u[8], kl.u[9], kl.u[10]);
    float d0 = dot(ray_P - kl.co, dir);
    float dd = dot(ray_D, dir);
    if (dd > 1e-7) {
      float t_plane = -d0 / dd;
      tmin = max(tmin, t_plane);
    }
    else if (dd < -1e-7) {
      float t_plane = -d0 / dd;
      tmax = min(tmax, t_plane);
    }
    else if (d0 <= 0.0) {
      return false;
    }
  }
  return tmax > tmin;
}

/* --------------------------------------------------------------------
 * Direct Light & Indirect Phase Scattering in Volumes
 */

struct VkVolPhases {
  int num;
  vec3 w[VOL_MAX_PHASES];
  float g[VOL_MAX_PHASES];
};

void vol_copy_global_phases(out VkVolPhases dst)
{
  dst.num = g_vol_num_phases;
  for (int i = 0; i < VOL_MAX_PHASES; ++i) {
    dst.w[i] = g_vol_phase_weight[i];
    dst.g[i] = g_vol_phase_g[i];
  }
}

void vol_eval_phases(VkVolPhases phases, vec3 wi, vec3 wo, out vec3 eval_out, out float pdf_out)
{
  eval_out = vec3(0.0);
  pdf_out = 0.0;
  float total_w = 0.0;
  for (int i = 0; i < phases.num; ++i) {
    total_w += max(average_v3(phases.w[i]), 0.0);
  }
  if (total_w <= 0.0) {
    return;
  }
  float cos_theta = dot(-wi, wo);
  for (int i = 0; i < phases.num; ++i) {
    float p = phase_henyey_greenstein(cos_theta, phases.g[i]);
    float sw = max(average_v3(phases.w[i]), 0.0) / total_w;
    eval_out += phases.w[i] * p;
    pdf_out += sw * p;
  }
}

void vol_integrate_direct_light(int state,
                                vec3 P,
                                vec3 wi,
                                VkVolPhases phases,
                                vec3 throughput,
                                uint rng_pixel,
                                uint sample_idx,
                                uint rng_offset,
                                int bounce,
                                VkVolLightSample ls_init)
{
  if (params.data.integrator.use_direct_light == 0 || ls_init.emitter_id < 0 || phases.num <= 0) {
    return;
  }
  if (reduce_max_v3(throughput) <= 0.0) {
    return;
  }

  vec3 rand_light = path_rng_3D(rng_pixel, sample_idx, rng_offset + uint(PRNG_LIGHT));
  VkVolLightSample ls;
  if (!vol_light_sample(rand_light, P, bounce, false, ls)) {
    return;
  }

  vec3 phase_eval;
  float phase_pdf;
  vol_eval_phases(phases, wi, ls.D, phase_eval, phase_pdf);
  if (reduce_max_v3(phase_eval) <= 0.0) {
    return;
  }

  vec3 light_eval = vec3(1.0);
  bool is_constant = vol_shader_constant_emission(ls.shader, light_eval);
  if (ls.type != LIGHT_TRIANGLE && ls.prim >= 0 && params.arrays.lights != 0ul) {
    light_eval *= LightBuf(params.arrays.lights).v[ls.prim].strength;
  }
  if (is_constant && reduce_max_v3(light_eval) <= 0.0) {
    return;
  }

  bool is_delta = (ls.type == LIGHT_POINT || ls.type == LIGHT_SPOT) &&
                  (ls.prim >= 0 && LightBuf(params.arrays.lights).v[ls.prim].u[3] <= 0.0);
  float mis_weight = (is_delta || params.data.integrator.use_light_mis == 0) ?
                         1.0 :
                         power_heuristic(ls.pdf, phase_pdf);

  /* Normalize phase_eval by total scatter weight (already baked into throughput via sigma_s) */
  vec3 sigma_s_sum = vec3(0.0);
  for (int i = 0; i < phases.num; ++i) {
    sigma_s_sum += phases.w[i];
  }
  vec3 norm_phase = volume_safe_divide_color(phase_eval, sigma_s_sum, 0.0);
  vec3 contrib = norm_phase * light_eval * (ls.eval_fac / ls.pdf * mis_weight);
  vec3 shadow_tp = throughput * contrib;
  if (reduce_max_v3(shadow_tp) <= 0.0) {
    return;
  }

  uint next_kernel = is_constant ? DEVICE_KERNEL_INTEGRATOR_INTERSECT_SHADOW :
                                   DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_NEE;
  int sh = integrator_shadow_path_init(next_kernel);

  float ray_tmin = ((uint(ls.shader) & SHADER_CAST_SHADOW) == 0u) ? FLT_MAX : 0.0;
  shadow_set_ray_P(sh, P);
  shadow_set_ray_D(sh, ls.D);
  shadow_set_ray_tmin(sh, ray_tmin);
  shadow_set_ray_tmax(sh, ls.t);
  shadow_set_ray_dP(sh, 0.0);
  shadow_set_ray_dD(sh, 0.0);
  shadow_set_ray_time(sh, state_get_ray_time(state));
  shadow_set_ray_self_light_object(sh, ls.object);
  shadow_set_ray_self_light_prim(sh, ls.prim);

  I32Buf(params.state.shadow_isect_object[3]).v[sh] = OBJECT_NONE;
  I32Buf(params.state.shadow_isect_prim[3]).v[sh] = PRIM_NONE;

  uint path_vis = state_get_visibility(state);
  uint sh_flag = state_get_flag(state);
  if (bounce == 0) {
    path_vis |= PATH_RAY_VISIBILITY_VOLUME_SCATTER;
    sh_flag &= ~VKEXT_PATH_RAY_VOLUME_PRIMARY_TRANSMIT;
  }
  if ((sh_flag & PATH_RAY_ANY_PASS) == 0u) {
    sh_flag |= PATH_RAY_VOLUME_PASS;
  }

  shadow_set_render_pixel_index(sh, state_get_render_pixel_index(state));
  shadow_set_sample(sh, sample_idx);
  shadow_set_rng_pixel(sh, rng_pixel);
  shadow_set_rng_offset(sh, rng_offset);
  shadow_set_bounce(sh, uint(bounce));
  shadow_set_transparent_bounce(sh, state_get_transparent_bounce(state));
  shadow_set_visibility(sh, path_vis);
  shadow_set_flag(sh, sh_flag);
  shadow_set_throughput(sh, shadow_tp);
  shadow_set_packed_num_hits(sh, 0u);
  shadow_set_lightgroup(sh, uint(ls.group + 1));

  if (params.state.shadow_path_bsdf_eval_average != 0ul) {
    F32Buf(params.state.shadow_path_bsdf_eval_average).v[sh] = average_v3(contrib);
  }
  shadow_set_volume_bounds_bounce(sh, state_get_volume_bounds_bounce(state));
  volume_stack_copy_to_shadow(sh, state);
}

bool vol_integrate_indirect_scatter(int state,
                                    vec3 scatter_P,
                                    vec3 ray_P,
                                    vec3 ray_D,
                                    float ray_tmin,
                                    float ray_tmax,
                                    VkVolPhases phases,
                                    uint rng_pixel,
                                    uint sample_idx,
                                    uint rng_offset,
                                    int vol_object)
{
  if (phases.num <= 0) {
    return false;
  }

  vec2 rand_phase = path_rng_2D(rng_pixel, sample_idx, rng_offset + uint(VKEXT_PRNG_VOLUME_PHASE));

  float total_w = 0.0;
  vec3 sigma_s_sum = vec3(0.0);
  for (int i = 0; i < phases.num; ++i) {
    total_w += max(average_v3(phases.w[i]), 0.0);
    sigma_s_sum += phases.w[i];
  }
  if (total_w <= 0.0) {
    return false;
  }

  /* Pick phase closure */
  int picked = phases.num - 1;
  float r_pick = rand_phase.x * total_w;
  float accum = 0.0;
  for (int i = 0; i < phases.num; ++i) {
    float cw = max(average_v3(phases.w[i]), 0.0);
    if (r_pick <= accum + cw) {
      picked = i;
      rand_phase.x = (cw > 0.0) ? clamp((r_pick - accum) / cw, 0.0, 0.9999999) : 0.0;
      break;
    }
    accum += cw;
  }

  float sampled_pdf = 0.0;
  vec3 phase_wo = phase_henyey_greenstein_sample(ray_D, phases.g[picked], rand_phase, sampled_pdf);

  vec3 phase_eval;
  float phase_pdf;
  vol_eval_phases(phases, -ray_D, phase_wo, phase_eval, phase_pdf);
  if (phase_pdf <= 0.0 || reduce_max_v3(phase_eval) <= 0.0) {
    return false;
  }

  /* Phase weight normalized by sigma_s_sum (sigma_s was already multiplied in distance sampling) */
  vec3 phase_weight = volume_safe_divide_color(phase_eval, sigma_s_sum, 0.0) / phase_pdf;
  vec3 throughput = state_get_throughput(state) * phase_weight;
  if (reduce_max_v3(throughput) <= 0.0) {
    return false;
  }
  state_set_throughput(state, throughput);

  /* Update ray */
  state_set_ray_P(state, scatter_P);
  state_set_ray_D(state, normalize(phase_wo));
  state_set_ray_tmin(state, 0.0);
  state_set_ray_tmax(state, FLT_MAX);
  if (params.data.integrator.use_light_tree != 0) {
    state_set_ray_previous_dt(state, ray_tmax - ray_tmin);
  }
  state_set_isect_prim(state, PRIM_NONE);
  state_set_isect_object(state, vol_object);
  state_set_isect_type(state, PRIMITIVE_NONE);

  /* Update path state (matching path_state_next LABEL_VOLUME_SCATTER) */
  uint next_bounce = state_get_bounce(state) + 1u;
  uint next_vol_bounce = state_get_volume_bounce(state) + 1u;
  uint path_flag = state_get_flag(state);

  if (int(next_bounce) >= params.data.integrator.max_bounce) {
    path_flag |= PATH_RAY_TERMINATE_AFTER_TRANSPARENT;
  }
  path_flag &= ~(PATH_RAY_REFLECT | PATH_RAY_SINGULAR | PATH_RAY_TRANSPARENT |
                 PATH_RAY_IMPORTANCE_BAKE | PATH_RAY_MIS_SKIP | PATH_RAY_MIS_HAD_TRANSMISSION);
  path_flag |= PATH_RAY_MIS_HAD_TRANSMISSION;
  path_flag &= ~PATH_RAY_TRANSPARENT_BACKGROUND;
  if ((path_flag & PATH_RAY_ANY_PASS) == 0u) {
    path_flag |= PATH_RAY_VOLUME_PASS;
  }
  if (int(next_vol_bounce) >= params.data.integrator.max_volume_bounce) {
    path_flag |= PATH_RAY_TERMINATE_AFTER_TRANSPARENT;
  }
  if (next_bounce == 1u) {
    path_flag &= ~VKEXT_PATH_RAY_VOLUME_PRIMARY_TRANSMIT;
  }

  state_set_bounce(state, next_bounce);
  state_set_volume_bounce(state, next_vol_bounce);
  state_set_visibility(state, PATH_RAY_VISIBILITY_VOLUME_SCATTER);
  state_set_flag(state, path_flag);
  state_set_mis_ray_pdf(state, phase_pdf);
  state_set_mis_origin_n(state, scatter_P - (ray_P + ray_D * ray_tmin));
  state_set_min_ray_pdf(state, min(phase_pdf, state_get_min_ray_pdf(state)));
  state_set_rng_offset(state, rng_offset + uint(PRNG_BOUNCE_NUM));
  if ((params.data.kernel_features & VKEXT_KERNEL_FEATURE_LIGHT_LINKING) != 0ul) {
    state_set_mis_ray_object(state, vol_object);
  }
  return true;
}

/* --------------------------------------------------------------------
 * Volume Shadow Attenuation (for integrator_shade_shadow)
 */

void volume_shadow_attenuate(int sh,
                             vec3 ray_P,
                             vec3 ray_D,
                             float seg_tmin,
                             float seg_tmax,
                             inout vec3 throughput)
{
  if (seg_tmax <= seg_tmin || shadow_volume_stack_is_empty(sh)) {
    return;
  }

  uint sh_flag = shadow_get_flag(sh) | VKEXT_PATH_RAY_EXTINCTION;
  bool is_homog = volume_stack_is_homogeneous_any(sh, true);
  float seg_len = seg_tmax - seg_tmin;
  int max_steps = 1;
  float step_size = seg_len;
  float jitter = 0.0;

  if (!is_homog) {
    step_size = volume_stack_step_size_any(sh, true);
    if (step_size <= 0.0 || step_size >= FLT_MAX * 0.5) {
      step_size = max(seg_len * 0.0625, 1e-3);
    }
    max_steps = clamp(params_data_ext.integrator.volume_max_steps, 64, 1024);
    if (seg_len < FLT_MAX * 0.5) {
      step_size = max(step_size, seg_len / float(max_steps));
    }
    jitter = path_rng_1D(shadow_get_rng_pixel(sh),
                         shadow_get_sample(sh),
                         shadow_get_rng_offset(sh) + uint(VKEXT_PRNG_VOLUME_OFFSET));
  }

  float t0 = seg_tmin;
  vec3 tau = vec3(0.0);
  for (int step = 0; step < max_steps && t0 < seg_tmax; ++step) {
    float t1 = is_homog ? seg_tmax : min(t0 + step_size, seg_tmax);
    float seg_dt = t1 - t0;
    if (seg_dt <= 0.0) {
      break;
    }
    float t_sample = is_homog ? seg_tmin : (t0 + seg_dt * ((step == 0) ? jitter : 0.5));
    if (volume_shader_sample_stack_any(sh,
                                       true,
                                       ray_P + ray_D * t_sample,
                                       -ray_D,
                                       seg_dt,
                                       PATH_RAY_VISIBILITY_SHADOW,
                                       sh_flag,
                                       false))
    {
      if (is_homog && seg_dt >= FLT_MAX * 0.5) {
        if (reduce_max_v3(g_vol_sigma_t) > 0.0) {
          throughput = vec3(0.0);
          return;
        }
      }
      else {
        tau += max(g_vol_sigma_t, vec3(0.0)) * seg_dt;
        if (min(tau.x, min(tau.y, tau.z)) > 20.0) {
          throughput = vec3(0.0);
          return;
        }
      }
    }
    t0 = t1;
  }
  throughput *= exp(-tau);
}

/* --------------------------------------------------------------------
 * Next Kernel Transition After Shade Volume
 */

void volume_next_kernel_after_attenuated(int state, uint current_kernel)
{
  int isect_prim = state_get_isect_prim(state);
  if (isect_prim != PRIM_NONE) {
    int isect_type = state_get_isect_type(state);
    if ((isect_type & PRIMITIVE_LAMP) != 0) {
      integrator_path_next(state, current_kernel, DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_FORWARD);
      return;
    }

    int raw_shader = int(U32Buf(params.arrays.tri_shader).v[isect_prim]);
    int shader_id = raw_shader & int(SHADER_MASK);
    int shader_flags = ShaderBuf(params.arrays.shaders).v[shader_id].flags;
    int isect_obj = state_get_isect_object(state);

    /* Volume-only boundary surface pass-through (exact match to integrate_surface_volume_only_bounce) */
    if ((shader_flags & VKEXT_SD_HAS_ONLY_VOLUME) != 0) {
      uint path_flag = state_get_flag(state);
      float cont_prob = ((path_flag & PATH_RAY_TERMINATE_ON_NEXT_SURFACE) != 0u) ?
                            0.0 :
                            state_get_continuation_prob(state);
      if (cont_prob <= 0.0) {
        integrator_path_terminate(state, current_kernel);
        return;
      }
      if (cont_prob < 1.0) {
        state_set_throughput(state, state_get_throughput(state) / cont_prob);
      }

      uint vbb = state_get_volume_bounds_bounce(state) + 1u;
      state_set_volume_bounds_bounce(state, vbb);
      if (int(vbb) > VKEXT_VOLUME_BOUNDS_MAX) {
        integrator_path_terminate(state, current_kernel);
        return;
      }

      vec3 v0, v1, v2;
      triangle_world_vertices(isect_obj, isect_prim, v0, v1, v2);
      vec3 Ng = cross(v1 - v0, v2 - v0);
      if ((U32Buf(params.arrays.object_flag).v[isect_obj] & SD_OBJECT_NEGATIVE_SCALE) != 0u) {
        Ng = -Ng;
      }
      vk_volume_surface_enter_exit(
          state, isect_obj, raw_shader, shader_flags, state_get_ray_D(state), Ng);

      state_set_ray_tmin(state, intersection_t_offset(state_get_isect_t(state)));
      state_set_rng_offset(state, state_get_rng_offset(state) + uint(PRNG_BOUNCE_NUM));
      integrator_path_next(state, current_kernel, DEVICE_KERNEL_INTEGRATOR_INTERSECT_CLOSEST);
      return;
    }

    uint obj_flag = U32Buf(params.arrays.object_flag).v[isect_obj];
    bool use_caustics = (params_data_ext.integrator.use_caustics != 0) &&
                        ((obj_flag & VKEXT_SD_OBJECT_CAUSTICS_RECEIVER) != 0u);
    bool use_raytrace = (shader_flags & SD_HAS_RAYTRACE) != 0;

    if (use_caustics && !use_raytrace) {
      integrator_path_next(state, current_kernel, DEVICE_KERNEL_INTEGRATOR_INTERSECT_MNEE);
    }
    else if (use_raytrace) {
      integrator_path_next_sorted(
          state, current_kernel, DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE_RAYTRACE, uint(shader_id));
    }
    else {
      integrator_path_next_sorted(
          state, current_kernel, DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE, uint(shader_id));
    }
    return;
  }

  int bounce = int(state_get_bounce(state));
  bool skip_lights = ((params.data.integrator.filter_closures & FILTER_CLOSURE_DIRECT_LIGHT) != 0) &&
                     (bounce == 1);
  if (skip_lights) {
    integrator_path_terminate(state, current_kernel);
  }
  else {
    integrator_path_next(state, current_kernel, DEVICE_KERNEL_INTEGRATOR_SHADE_BACKGROUND);
  }
}

/* --------------------------------------------------------------------
 * Volume Octree Majorant Query (for heterogeneous null-scattering)
 */

bool vol_octree_find_root(int object, int shader, out VkExtOctreeRoot out_root)
{
  out_root.scale = vec3(0.0);
  out_root.id = -1;
  out_root.translation = vec3(0.0);
  out_root.shader = SHADER_NONE;

  if (object == OBJECT_NONE || params.arrays.volume_tree_root_ids == 0ul ||
      params.arrays.volume_tree_roots == 0ul || params.arrays.volume_tree_nodes == 0ul)
  {
    return false;
  }

  int root_idx = I32Buf(params.arrays.volume_tree_root_ids).v[object];
  if (root_idx < 0) {
    return false;
  }
  VkExtOctreeRootBuf roots = VkExtOctreeRootBuf(params.arrays.volume_tree_roots);
  int masked_sh = shader & int(SHADER_MASK);
  for (int guard = 0; guard < 32 && root_idx >= 0; ++guard) {
    VkExtOctreeRoot kr = roots.v[root_idx];
    if (kr.shader == masked_sh) {
      out_root = kr;
      return (kr.id >= 0);
    }
    --root_idx;
  }
  return false;
}

/* Query leaf majorant sigma_max and exit distance t_exit along ray in octree */
float vol_octree_query_majorant(int state,
                                vec3 ray_P,
                                vec3 ray_D,
                                float t_cur,
                                float ray_tmax,
                                out float t_exit)
{
  t_exit = ray_tmax;
  float total_majorant = 0.0;
  VkExtOctreeNodeBuf nodes = VkExtOctreeNodeBuf(params.arrays.volume_tree_nodes);
  int max_sz = int(min(params_data_ext.integrator.volume_stack_size, VKEXT_MAX_VOLUME_STACK_SIZE));

  for (int i = 0; i < max_sz; ++i) {
    VkVolumeStackEntry e = volume_stack_read(state, i);
    if (e.shader == SHADER_NONE) {
      break;
    }
    VkExtOctreeRoot kr;
    if (!vol_octree_find_root(e.object, e.shader, kr)) {
      continue;
    }

    float obj_d = volume_object_density(e.object);
    int node_idx = kr.id;
    VkExtOctreeNode kn = nodes.v[node_idx];

    vec3 local_P = ray_P;
    vec3 local_D = ray_D;
    if ((U32Buf(params.arrays.object_flag).v[e.object] & SD_OBJECT_TRANSFORM_APPLIED) == 0u) {
      KernelObject kobj = ObjectBuf(params.arrays.objects).v[e.object];
      local_P = transform_point(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], ray_P);
      local_D = transform_direction(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], ray_D);
    }

    if (isfinite_f(kr.scale.x) && isfinite_f(kr.scale.y) && isfinite_f(kr.scale.z) &&
        kr.scale.x > 0.0 && kr.scale.y > 0.0 && kr.scale.z > 0.0)
    {
      vec3 oct_P = (local_P + local_D * t_cur) * kr.scale + kr.translation;
      vec3 oct_D = local_D * kr.scale;
      if (all(greaterThanEqual(oct_P, vec3(1.0))) && all(lessThan(oct_P, vec3(2.0)))) {
        /* Descend octree to leaf */
        uint mask_x = (oct_D.x > 0.0) ? 1u : 0u;
        uint mask_y = (oct_D.y > 0.0) ? 2u : 0u;
        uint mask_z = (oct_D.z > 0.0) ? 4u : 0u;
        uint oct_mask = mask_x | mask_y | mask_z;

        vec3 mir_P = vec3((oct_D.x > 0.0) ? (3.0 - oct_P.x) : oct_P.x,
                          (oct_D.y > 0.0) ? (3.0 - oct_P.y) : oct_P.y,
                          (oct_D.z > 0.0) ? (3.0 - oct_P.z) : oct_P.z);
        mir_P = clamp(mir_P, vec3(1.0), vec3(1.9999999));
        uvec3 cur_u = floatBitsToUint(mir_P);
        vec3 neg_D = -abs(oct_D);
        vec3 orig_P = mir_P - neg_D * t_cur;

        uint scale_bits = 23u;
        for (int d = 0; d < VKEXT_VOLUME_OCTREE_MAX_DEPTH && kn.first_child != -1; ++d) {
          scale_bits -= 1u;
          uint ox = (cur_u.x >> scale_bits) & 1u;
          uint oy = ((cur_u.y >> scale_bits) & 1u) << 1u;
          uint oz = ((cur_u.z >> scale_bits) & 1u) << 2u;
          int octant = int((ox | oy | oz) ^ oct_mask);
          node_idx = kn.first_child + octant;
          kn = nodes.v[node_idx];
        }

        uint bmask = ~0u << scale_bits;
        vec3 bbox_min = vec3(uintBitsToFloat(cur_u.x & bmask),
                             uintBitsToFloat(cur_u.y & bmask),
                             uintBitsToFloat(cur_u.z & bmask));
        vec3 d_box = bbox_min - mir_P;
        float tx = (neg_D.x < -1e-20) ? (t_cur + d_box.x / neg_D.x) : FLT_MAX;
        float ty = (neg_D.y < -1e-20) ? (t_cur + d_box.y / neg_D.y) : FLT_MAX;
        float tz = (neg_D.z < -1e-20) ? (t_cur + d_box.z / neg_D.z) : FLT_MAX;
        float seg_exit = min(tx, min(ty, tz));
        t_exit = min(t_exit, max(seg_exit, t_cur + 1e-5));
      }
    }

    total_majorant += max(kn.sigma_max * obj_d, 0.0);
  }

  return total_majorant;
}

#endif /* VULKAN_SHADERS_VOLUME_GLSL */
