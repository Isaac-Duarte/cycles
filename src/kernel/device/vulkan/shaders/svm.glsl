/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_SVM_GLSL
#define VULKAN_SHADERS_SVM_GLSL

#include "bvh2.glsl"

/* --------------------------------------------------------------------
 * SVM Constants (verified against src/kernel/svm/node_types_template.h
 * and src/kernel/svm/types.h)
 */

const uint SVM_STACK_SIZE = 255u;
const uint SVM_STACK_INVALID = 255u;
const uint SVM_INPUT_STACK_OFFSET_MASK = 0x7FC00000u;

const uint NODE_END = 0u;
const uint NODE_SHADER_JUMP = 1u;
const uint NODE_CLOSURE_BSDF = 2u;
const uint NODE_CLOSURE_EMISSION = 3u;
const uint NODE_CLOSURE_BACKGROUND = 4u;
const uint NODE_CLOSURE_SET_WEIGHT = 5u;
const uint NODE_CLOSURE_WEIGHT = 6u;
const uint NODE_EMISSION_WEIGHT = 7u;
const uint NODE_MIX_CLOSURE = 8u;
const uint NODE_JUMP_IF_ZERO = 9u;
const uint NODE_JUMP_IF_ONE = 10u;
const uint NODE_GEOMETRY = 11u;
const uint NODE_GEOMETRY_DERIVATIVE = 12u;
const uint NODE_CONVERT = 13u;
const uint NODE_CONVERT_DERIVATIVE = 14u;
const uint NODE_TEX_COORD = 15u;
const uint NODE_TEX_COORD_DERIVATIVE = 16u;
const uint NODE_VALUE_F = 17u;
const uint NODE_VALUE_F_DERIVATIVE = 18u;
const uint NODE_VALUE_V = 19u;
const uint NODE_VALUE_V_DERIVATIVE = 20u;
const uint NODE_ATTR = 21u;
const uint NODE_ATTR_DERIVATIVE = 22u;
const uint NODE_SET_DISPLACEMENT = 23u;
const uint NODE_DISPLACEMENT = 24u;
const uint NODE_VECTOR_DISPLACEMENT = 25u;
const uint NODE_TEX_IMAGE = 26u;
const uint NODE_TEX_IMAGE_DERIVATIVE = 27u;
const uint NODE_TEX_IMAGE_BOX = 28u;
const uint NODE_TEX_IMAGE_BOX_DERIVATIVE = 29u;
const uint NODE_TEX_NOISE = 30u;
const uint NODE_SET_BUMP = 31u;
const uint NODE_CLOSURE_SET_NORMAL = 32u;
const uint NODE_ENTER_BUMP_EVAL = 33u;
const uint NODE_LEAVE_BUMP_EVAL = 34u;
const uint NODE_HSV = 35u;
const uint NODE_CLOSURE_HOLDOUT = 36u;
const uint NODE_FRESNEL = 37u;
const uint NODE_LAYER_WEIGHT = 38u;
const uint NODE_MATH = 42u;
const uint NODE_VECTOR_MATH = 45u;
const uint NODE_VECTOR_MATH_DERIVATIVE = 46u;
const uint NODE_GAMMA = 48u;
const uint NODE_BRIGHTCONTRAST = 49u;
const uint NODE_LIGHT_PATH = 50u;
const uint NODE_OBJECT_INFO = 51u;
const uint NODE_TEXTURE_MAPPING = 55u;
const uint NODE_TEXTURE_MAPPING_DERIVATIVE = 56u;
const uint NODE_MAPPING = 57u;
const uint NODE_MAPPING_DERIVATIVE = 58u;
const uint NODE_MIN_MAX = 59u;
const uint NODE_TEX_SKY = 63u;
const uint NODE_TEX_CHECKER = 69u;
const uint NODE_INVERT = 80u;
const uint NODE_MIX = 81u;
const uint NODE_SEPARATE_COLOR = 82u;
const uint NODE_COMBINE_COLOR = 83u;
const uint NODE_SEPARATE_VECTOR = 84u;
const uint NODE_SEPARATE_VECTOR_DERIVATIVE = 85u;
const uint NODE_COMBINE_VECTOR = 86u;
const uint NODE_COMBINE_VECTOR_DERIVATIVE = 87u;
const uint NODE_CLAMP = 97u;
const uint NODE_MIX_COLOR = 105u;
const uint NODE_MIX_FLOAT = 106u;
const uint NODE_MIX_VECTOR = 107u;
const uint NODE_NONE = 110u;
const uint NODE_PAD1 = 111u;

/* ClosureType IDs (verified against src/kernel/svm/types.h) */
const uint CLOSURE_BSDF_DIFFUSE_ID = 2u;
const uint CLOSURE_BSDF_OREN_NAYAR_ID = 3u;
const uint CLOSURE_BSDF_BURLEY_ID = 5u;
const uint CLOSURE_BSDF_SHEEN_ID = 7u;
const uint CLOSURE_BSDF_DIFFUSE_TOON_ID = 8u;
const uint CLOSURE_BSDF_TRANSLUCENT_ID = 9u;
const uint CLOSURE_BSDF_PHYSICAL_CONDUCTOR = 10u;
const uint CLOSURE_BSDF_F82_CONDUCTOR = 11u;
const uint CLOSURE_BSDF_MICROFACET_GGX_ID = 12u;
const uint CLOSURE_BSDF_MICROFACET_BECKMANN_ID = 13u;
const uint CLOSURE_BSDF_MICROFACET_MULTI_GGX_ID = 14u;
const uint CLOSURE_BSDF_ASHIKHMIN_SHIRLEY_ID = 15u;
const uint CLOSURE_BSDF_ASHIKHMIN_VELVET_ID = 16u;
const uint CLOSURE_BSDF_GLOSSY_TOON_ID = 18u;
const uint CLOSURE_BSDF_HAIR_REFLECTION_ID = 19u;
const uint CLOSURE_BSDF_MICROFACET_BECKMANN_REFRACTION_ID = 20u;
const uint CLOSURE_BSDF_MICROFACET_GGX_REFRACTION_ID = 21u;
const uint CLOSURE_BSDF_HAIR_TRANSMISSION_ID = 23u;
const uint CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID = 24u;
const uint CLOSURE_BSDF_MICROFACET_GGX_GLASS_ID = 25u;
const uint CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID = 26u;
const uint CLOSURE_BSDF_HAIR_CHIANG_ID = 27u;
const uint CLOSURE_BSDF_HAIR_HUANG_ID = 28u;
const uint CLOSURE_BSDF_RAY_PORTAL_ID = 29u;
const uint CLOSURE_BSDF_TRANSPARENT_ID = 30u;
const uint CLOSURE_BSSRDF_BURLEY_ID = 31u;
const uint CLOSURE_BSSRDF_RANDOM_WALK_ID = 32u;
const uint CLOSURE_BSSRDF_RANDOM_WALK_LEGACY_ID = 33u;
const uint CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID = 34u;
const uint CLOSURE_BSDF_PRINCIPLED_ID = 43u;

/* Attribute constants (src/kernel/types.h) */
const int ATTR_STD_NONE = 0;
const int ATTR_STD_UV = 5;
const int ATTR_STD_GENERATED = 11;
const uint ATTR_ELEMENT_NONE = 0u;
const uint ATTR_ELEMENT_FACE = (1u << 2u);
const uint ATTR_ELEMENT_VERTEX = (1u << 3u);
const uint ATTR_ELEMENT_CORNER = (1u << 4u);
const uint ATTR_ELEMENT_IS_NORMAL = (1u << 9u);
const uint NODE_ATTR_FLOAT = 0u;
const uint NODE_ATTR_FLOAT2 = 1u;
const uint NODE_ATTR_FLOAT3 = 2u;
const uint NODE_ATTR_FLOAT4 = 3u;
const uint NODE_ATTR_RGBA = 4u;

/* Simplified Vulkan BSDF Closure Types */
const uint VK_BSDF_NONE = 0u;
const uint VK_BSDF_DIFFUSE = 1u;
const uint VK_BSDF_GLOSSY = 2u;
const uint VK_BSDF_GLASS = 3u;
const uint VK_BSDF_TRANSPARENT = 4u;

const int VK_MAX_CLOSURES = 4;

struct VkClosure {
  uint type;
  vec3 weight;
  vec3 N;
  float roughness;
  float ior;
};

struct VkShaderData {
  vec3 P;
  vec3 N;
  vec3 Ng;
  vec3 wi;
  float u;
  float v;
  float ray_length;
  int object;
  int prim;
  int shader;
  int shader_flag;
  uint object_flag;
  bool backfacing;
};

struct VkSvmResult {
  vec3 emission;
  vec3 background;
  vec3 transparent_weight;
  bool has_holdout;
  int num_closures;
  VkClosure closures[VK_MAX_CLOSURES];
};

/* --------------------------------------------------------------------
 * Shader Data & Attribute Setup
 */

bool shader_constant_emission(int shader_id, out vec3 L)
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

void shader_setup_from_triangle(int object,
                                int prim,
                                float u,
                                float v,
                                float t,
                                vec3 ray_D,
                                out VkShaderData sd)
{
  sd.u = u;
  sd.v = v;
  sd.ray_length = t;
  sd.object = object;
  sd.prim = prim;
  sd.wi = -ray_D;
  sd.object_flag = U32Buf(params.arrays.object_flag).v[object];
  sd.shader = int(U32Buf(params.arrays.tri_shader).v[prim]);
  sd.shader_flag = ShaderBuf(params.arrays.shaders).v[sd.shader & int(SHADER_MASK)].flags;

  KernelObject kobj = ObjectBuf(params.arrays.objects).v[object];
  uvec3 vidx = Uvec3Buf(params.arrays.tri_vindex).v[prim];
  Vec3Buf verts = Vec3Buf(params.arrays.tri_verts);
  vec3 v0 = verts.v[kobj.position_offset + int(vidx.x)];
  vec3 v1 = verts.v[kobj.position_offset + int(vidx.y)];
  vec3 v2 = verts.v[kobj.position_offset + int(vidx.z)];

  vec3 P = v0 + u * (v1 - v0) + v * (v2 - v0);
  bool neg_scale_applied = ((sd.object_flag & SD_OBJECT_NEGATIVE_SCALE) != 0u) &&
                           ((sd.object_flag & SD_OBJECT_TRANSFORM_APPLIED) != 0u);
  vec3 Ng = neg_scale_applied ? normalize(cross(v2 - v0, v1 - v0)) :
                                normalize(cross(v1 - v0, v2 - v0));
  vec3 N = Ng;

  if ((uint(sd.shader) & SHADER_SMOOTH_NORMAL) != 0u && params.arrays.attributes_normal != 0ul) {
    int i0, i1, i2;
    if ((sd.object_flag & SD_OBJECT_HAS_CORNER_NORMALS) != 0u) {
      i0 = prim * 3 + 0;
      i1 = prim * 3 + 1;
      i2 = prim * 3 + 2;
    }
    else {
      i0 = int(vidx.x);
      i1 = int(vidx.y);
      i2 = int(vidx.z);
    }
    U32Buf norms = U32Buf(params.arrays.attributes_normal);
    vec3 n0 = decode_packed_normal(norms.v[kobj.normal_offset + i0]);
    vec3 n1 = decode_packed_normal(norms.v[kobj.normal_offset + i1]);
    vec3 n2 = decode_packed_normal(norms.v[kobj.normal_offset + i2]);
    vec3 Ns = safe_normalize((1.0 - u - v) * n0 + u * n1 + v * n2);
    if (!is_zero_v3(Ns)) {
      N = Ns;
    }
  }

  if ((sd.object_flag & SD_OBJECT_TRANSFORM_APPLIED) == 0u) {
    P = transform_point(kobj.tfm[0], kobj.tfm[1], kobj.tfm[2], P);
    Ng = normalize(transform_direction_transposed(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], Ng));
    N = normalize(transform_direction_transposed(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], N));
  }

  sd.backfacing = (dot(Ng, sd.wi) < 0.0);
  if (sd.backfacing) {
    Ng = -Ng;
    N = -N;
  }

  sd.P = P;
  sd.Ng = Ng;
  sd.N = N;
}

void shader_setup_from_background(vec3 ray_D, out VkShaderData sd)
{
  sd.P = ray_D;
  sd.N = -ray_D;
  sd.Ng = -ray_D;
  sd.wi = -ray_D;
  sd.u = 0.0;
  sd.v = 0.0;
  sd.ray_length = FLT_MAX;
  sd.object = OBJECT_NONE;
  sd.prim = PRIM_NONE;
  sd.shader = params.data.background.surface_shader;
  sd.shader_flag = ShaderBuf(params.arrays.shaders).v[sd.shader & int(SHADER_MASK)].flags;
  sd.object_flag = 0u;
  sd.backfacing = false;
}

vec3 object_inverse_pos(VkShaderData sd, vec3 P)
{
  if (sd.object == OBJECT_NONE) {
    return P;
  }
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[sd.object];
  return transform_point(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], P);
}

vec3 object_inverse_norm(VkShaderData sd, vec3 N)
{
  if (sd.object == OBJECT_NONE) {
    return N;
  }
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[sd.object];
  return safe_normalize(transform_direction_transposed(kobj.tfm[0], kobj.tfm[1], kobj.tfm[2], N));
}

bool find_triangle_attribute(VkShaderData sd, int attr_id, out vec3 val)
{
  val = vec3(0.0);
  if (sd.object == OBJECT_NONE || params.arrays.attributes_map == 0ul) {
    return false;
  }
  uint attr_off = ObjectBuf(params.arrays.objects).v[sd.object].attribute_map_offset;
  AttributeMapBuf amap = AttributeMapBuf(params.arrays.attributes_map);
  uint64_t target_id = uint64_t(uint(attr_id));
  AttributeMap entry = amap.v[attr_off];
  int guard = 0;
  while (entry.id != target_id && guard < 256) {
    ++guard;
    if (entry.id == 0ul) {
      if (uint(entry.element) == 0u) {
        return false;
      }
      attr_off = uint(entry.offset);
    }
    else {
      attr_off += 2u; /* ATTR_PRIM_TYPES = 2 */
    }
    entry = amap.v[attr_off];
  }
  if (entry.id != target_id || uint(entry.element) == ATTR_ELEMENT_NONE) {
    return false;
  }

  uint elem = uint(entry.element);
  uint atype = uint(entry.type);
  int base = entry.offset;

  int i0 = 0, i1 = 0, i2 = 0;
  bool is_tri_interp = false;
  if ((elem & ATTR_ELEMENT_VERTEX) != 0u && sd.prim != PRIM_NONE) {
    uvec3 vidx = Uvec3Buf(params.arrays.tri_vindex).v[sd.prim];
    i0 = int(vidx.x);
    i1 = int(vidx.y);
    i2 = int(vidx.z);
    is_tri_interp = true;
  }
  else if ((elem & ATTR_ELEMENT_CORNER) != 0u && sd.prim != PRIM_NONE) {
    i0 = sd.prim * 3 + 0;
    i1 = sd.prim * 3 + 1;
    i2 = sd.prim * 3 + 2;
    is_tri_interp = true;
  }

  float w = 1.0 - sd.u - sd.v;
  if (atype == NODE_ATTR_FLOAT3 && params.arrays.attributes_float3 != 0ul) {
    Vec3Buf buf = Vec3Buf(params.arrays.attributes_float3);
    if (is_tri_interp) {
      val = w * buf.v[base + i0] + sd.u * buf.v[base + i1] + sd.v * buf.v[base + i2];
      return true;
    }
    else if ((elem & ATTR_ELEMENT_FACE) != 0u && sd.prim != PRIM_NONE) {
      val = buf.v[base + sd.prim];
      return true;
    }
  }
  else if (atype == NODE_ATTR_FLOAT2 && params.arrays.attributes_float2 != 0ul) {
    Vec2Buf buf = Vec2Buf(params.arrays.attributes_float2);
    if (is_tri_interp) {
      vec2 v2 = w * buf.v[base + i0] + sd.u * buf.v[base + i1] + sd.v * buf.v[base + i2];
      val = vec3(v2, 0.0);
      return true;
    }
  }
  else if (atype == NODE_ATTR_FLOAT && params.arrays.attributes_float != 0ul) {
    F32Buf buf = F32Buf(params.arrays.attributes_float);
    if (is_tri_interp) {
      float f = w * buf.v[base + i0] + sd.u * buf.v[base + i1] + sd.v * buf.v[base + i2];
      val = vec3(f);
      return true;
    }
  }
  return false;
}

/* --------------------------------------------------------------------
 * Procedural Texture Helpers (Checker, Noise, Preetham/Hosek Sky)
 */

float svm_checker(vec3 p)
{
  p = (p + 0.000001) * 0.999999;
  int xi = abs(int(floor(p.x)));
  int yi = abs(int(floor(p.y)));
  int zi = abs(int(floor(p.z)));
  return (((xi & 1) == (yi & 1)) == ((zi & 1) != 0)) ? 1.0 : 0.0;
}

float hash_vec3_f(vec3 p)
{
  uvec3 q = floatBitsToUint(p);
  uint h = q.x * 1664525u + 1013904223u;
  h ^= (q.y * 22695477u + 1u);
  h ^= (q.z * 1103515245u + 12345u);
  h ^= h >> 16u;
  h *= 0x7feb352du;
  h ^= h >> 15u;
  h *= 0x846ca68bu;
  h ^= h >> 16u;
  return float(h >> 8u) * (1.0 / 16777216.0);
}

float value_noise_3d(vec3 p)
{
  vec3 i = floor(p);
  vec3 f = fract(p);
  vec3 u = f * f * (3.0 - 2.0 * f);
  float n000 = hash_vec3_f(i + vec3(0, 0, 0));
  float n100 = hash_vec3_f(i + vec3(1, 0, 0));
  float n010 = hash_vec3_f(i + vec3(0, 1, 0));
  float n110 = hash_vec3_f(i + vec3(1, 1, 0));
  float n001 = hash_vec3_f(i + vec3(0, 0, 1));
  float n101 = hash_vec3_f(i + vec3(1, 0, 1));
  float n011 = hash_vec3_f(i + vec3(0, 1, 1));
  float n111 = hash_vec3_f(i + vec3(1, 1, 1));
  return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
             mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y),
             u.z);
}

float fbm_noise_3d(vec3 p, float detail, float roughness, float lacunarity)
{
  float fscale = 1.0;
  float amp = 1.0;
  float sum = 0.0;
  float maxamp = 0.0;
  int octaves = clamp(int(detail) + 1, 1, 8);
  for (int i = 0; i < octaves; ++i) {
    sum += value_noise_3d(p * fscale) * amp;
    maxamp += amp;
    amp *= clamp(roughness, 0.0, 1.0);
    fscale *= lacunarity;
  }
  return (maxamp > 0.0) ? (sum / maxamp) : 0.5;
}

float sky_angle_between(float thetav, float phiv, float theta, float phi)
{
  float cospsi = sin(thetav) * sin(theta) * cos(phi - phiv) + cos(thetav) * cos(theta);
  return safe_acosf(cospsi);
}

float sky_hosek_channel(U32Buf nodes, int cfg_off, float theta, float gamma)
{
  float c0 = uintBitsToFloat(nodes.v[cfg_off + 0]);
  float c1 = uintBitsToFloat(nodes.v[cfg_off + 1]);
  float c2 = uintBitsToFloat(nodes.v[cfg_off + 2]);
  float c3 = uintBitsToFloat(nodes.v[cfg_off + 3]);
  float c4 = uintBitsToFloat(nodes.v[cfg_off + 4]);
  float c5 = uintBitsToFloat(nodes.v[cfg_off + 5]);
  float c6 = uintBitsToFloat(nodes.v[cfg_off + 6]);
  float c7 = uintBitsToFloat(nodes.v[cfg_off + 7]);
  float c8 = uintBitsToFloat(nodes.v[cfg_off + 8]);

  float ctheta = cos(theta);
  float cgamma = cos(gamma);
  float expM = exp(c4 * gamma);
  float rayM = cgamma * cgamma;
  float mieBase = max(1.0 + c8 * c8 - 2.0 * c8 * cgamma, 1e-6);
  float mieM = (1.0 + rayM) / (mieBase * sqrt(mieBase));
  float zenith = safe_sqrtf(ctheta);
  return (1.0 + c0 * exp(c1 / (ctheta + 0.01))) *
         (c2 + c3 * expM + c5 * rayM + c6 * mieM + c7 * zenith);
}

vec3 xyz_to_rgb_clamped(vec3 xyz)
{
  vec3 rgb = vec3(dot(params.data.film.xyz_to_r.xyz, xyz),
                  dot(params.data.film.xyz_to_g.xyz, xyz),
                  dot(params.data.film.xyz_to_b.xyz, xyz));
  return max(rgb, vec3(0.0));
}

/* --------------------------------------------------------------------
 * SVM Stack Load/Store Helpers
 */

float svm_load_in_f(const float stack[SVM_STACK_SIZE], uint bits)
{
  if ((bits >> 8u) == (SVM_INPUT_STACK_OFFSET_MASK >> 8u)) {
    return stack[bits & 0xFFu];
  }
  return uintBitsToFloat(bits);
}

vec3 svm_load_in_v3(const float stack[SVM_STACK_SIZE], U32Buf nodes, int off)
{
  uint bx = nodes.v[off + 0];
  if ((bx >> 8u) == (SVM_INPUT_STACK_OFFSET_MASK >> 8u)) {
    uint s = bx & 0xFFu;
    return vec3(stack[s], stack[s + 1u], stack[s + 2u]);
  }
  return vec3(uintBitsToFloat(bx),
              uintBitsToFloat(nodes.v[off + 1]),
              uintBitsToFloat(nodes.v[off + 2]));
}

vec3 svm_load_v3(const float stack[SVM_STACK_SIZE], uint off)
{
  return vec3(stack[off], stack[off + 1u], stack[off + 2u]);
}

void svm_store_f(inout float stack[SVM_STACK_SIZE], uint off, float val)
{
  if (off < SVM_STACK_SIZE) {
    stack[off] = val;
  }
}

void svm_store_v3(inout float stack[SVM_STACK_SIZE], uint off, vec3 val)
{
  if (off + 2u < SVM_STACK_SIZE) {
    stack[off + 0u] = val.x;
    stack[off + 1u] = val.y;
    stack[off + 2u] = val.z;
  }
}

void svm_add_closure(inout VkSvmResult res, uint type, vec3 weight, vec3 N, float roughness, float ior)
{
  if (reduce_max_v3(weight) <= 1e-5) {
    return;
  }
  if (res.num_closures < VK_MAX_CLOSURES) {
    int idx = res.num_closures++;
    res.closures[idx].type = type;
    res.closures[idx].weight = weight;
    res.closures[idx].N = N;
    res.closures[idx].roughness = roughness;
    res.closures[idx].ior = ior;
  }
}

/* --------------------------------------------------------------------
 * Main SVM Bytecode Evaluator
 */

void svm_eval_surface(VkShaderData sd, uint path_visibility, uint path_flag, out VkSvmResult res)
{
  res.emission = vec3(0.0);
  res.background = vec3(0.0);
  res.transparent_weight = vec3(0.0);
  res.has_holdout = false;
  res.num_closures = 0;

  if (params.arrays.svm_nodes == 0ul || sd.shader == SHADER_NONE) {
    return;
  }

  U32Buf nodes = U32Buf(params.arrays.svm_nodes);
  float stack[SVM_STACK_SIZE];
  vec3 closure_weight = vec3(0.0);

  /* Entry jump table: 1 uint opcode + 3 uints SVMNodeShaderJump = 4 uints per shader */
  int offset = (sd.shader & int(SHADER_MASK)) * 4;

  for (int iter = 0; iter < 1024; ++iter) {
    uint node_type = nodes.v[offset++];

    if (node_type == NODE_END) {
      return;
    }
    else if (node_type == NODE_SHADER_JUMP) {
      int off_surface = int(nodes.v[offset + 0]);
      if (off_surface <= 0) {
        return;
      }
      offset = off_surface;
    }
    else if (node_type == NODE_PAD1 || node_type == NODE_NONE) {
      continue;
    }
    else if (node_type == NODE_CLOSURE_SET_WEIGHT) {
      closure_weight = vec3(uintBitsToFloat(nodes.v[offset + 0]),
                            uintBitsToFloat(nodes.v[offset + 1]),
                            uintBitsToFloat(nodes.v[offset + 2]));
      offset += 3;
    }
    else if (node_type == NODE_CLOSURE_WEIGHT) {
      uint w_off = nodes.v[offset + 0] & 0xFFu;
      closure_weight = svm_load_v3(stack, w_off);
      offset += 1;
    }
    else if (node_type == NODE_EMISSION_WEIGHT) {
      vec3 col = svm_load_in_v3(stack, nodes, offset + 0);
      float strength = svm_load_in_f(stack, nodes.v[offset + 3]);
      closure_weight = col * strength;
      offset += 4;
    }
    else if (node_type == NODE_CLOSURE_EMISSION) {
      uint mw_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : stack[mw_off];
      if (mw > 0.0) {
        res.emission += closure_weight * mw;
      }
    }
    else if (node_type == NODE_CLOSURE_BACKGROUND) {
      uint mw_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : stack[mw_off];
      if (mw > 0.0) {
        res.background += closure_weight * mw;
      }
    }
    else if (node_type == NODE_CLOSURE_HOLDOUT) {
      uint mw_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : stack[mw_off];
      if (mw > 0.0) {
        res.has_holdout = true;
      }
    }
    else if (node_type == NODE_MIX_CLOSURE) {
      float fac = clamp(svm_load_in_f(stack, nodes.v[offset + 0]), 0.0, 1.0);
      uint packed = nodes.v[offset + 1];
      uint in_off = packed & 0xFFu;
      uint w1_off = (packed >> 8u) & 0xFFu;
      uint w2_off = (packed >> 16u) & 0xFFu;
      offset += 2;
      float in_w = (in_off == SVM_STACK_INVALID) ? 1.0 : stack[in_off];
      svm_store_f(stack, w1_off, in_w * (1.0 - fac));
      svm_store_f(stack, w2_off, in_w * fac);
    }
    else if (node_type == NODE_JUMP_IF_ZERO) {
      int jump_off = int(nodes.v[offset + 0]);
      uint s_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (s_off < SVM_STACK_SIZE && stack[s_off] <= 0.0) {
        offset += jump_off;
      }
    }
    else if (node_type == NODE_JUMP_IF_ONE) {
      int jump_off = int(nodes.v[offset + 0]);
      uint s_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (s_off < SVM_STACK_SIZE && stack[s_off] >= 1.0) {
        offset += jump_off;
      }
    }
    else if (node_type == NODE_CLOSURE_BSDF) {
      uint ctype = nodes.v[offset + 0];
      uint mw_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : stack[mw_off];

      if (ctype == CLOSURE_BSDF_DIFFUSE_ID || ctype == CLOSURE_BSDF_OREN_NAYAR_ID ||
          ctype == CLOSURE_BSDF_BURLEY_ID)
      {
        float rough = svm_load_in_f(stack, nodes.v[offset + 3]);
        uint n_off = nodes.v[offset + 4] & 0xFFu;
        offset += 5;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_load_v3(stack, n_off));
          if (is_zero_v3(N)) N = sd.N;
          svm_add_closure(res, VK_BSDF_DIFFUSE, max(closure_weight * mw, vec3(0.0)), N, rough, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_MICROFACET_GGX_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_ID ||
               ctype == CLOSURE_BSDF_ASHIKHMIN_SHIRLEY_ID)
      {
        float rough = saturatef(svm_load_in_f(stack, nodes.v[offset + 3]));
        uint n_off = nodes.v[offset + 6] & 0xFFu;
        offset += 7;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_load_v3(stack, n_off));
          if (is_zero_v3(N)) N = sd.N;
          svm_add_closure(res, VK_BSDF_GLOSSY, max(closure_weight * mw, vec3(0.0)), N, rough, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_MICROFACET_GGX_GLASS_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID)
      {
        vec3 col = max(svm_load_in_v3(stack, nodes, offset + 0), vec3(0.0));
        float rough = saturatef(svm_load_in_f(stack, nodes.v[offset + 3]));
        float ior = max(svm_load_in_f(stack, nodes.v[offset + 6]), 1e-4);
        uint n_off = nodes.v[offset + 9] & 0xFFu;
        offset += 10;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_load_v3(stack, n_off));
          if (is_zero_v3(N)) N = sd.N;
          svm_add_closure(res, VK_BSDF_GLASS, col * mw, N, rough, ior);
        }
      }
      else if (ctype == CLOSURE_BSDF_MICROFACET_GGX_REFRACTION_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_REFRACTION_ID)
      {
        float rough = saturatef(svm_load_in_f(stack, nodes.v[offset + 0]));
        float ior = max(svm_load_in_f(stack, nodes.v[offset + 1]), 1e-4);
        uint n_off = nodes.v[offset + 2] & 0xFFu;
        offset += 3;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_load_v3(stack, n_off));
          if (is_zero_v3(N)) N = sd.N;
          svm_add_closure(res, VK_BSDF_GLASS, max(closure_weight * mw, vec3(0.0)), N, rough, ior);
        }
      }
      else if (ctype == CLOSURE_BSDF_TRANSPARENT_ID) {
        offset += 2;
        if (mw > 0.0) {
          vec3 tw = max(closure_weight * mw, vec3(0.0));
          res.transparent_weight += tw;
          svm_add_closure(res, VK_BSDF_TRANSPARENT, tw, sd.N, 0.0, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_TRANSLUCENT_ID || ctype == CLOSURE_BSDF_SHEEN_ID ||
               ctype == CLOSURE_BSDF_ASHIKHMIN_VELVET_ID)
      {
        uint n_off = nodes.v[offset + 1] & 0xFFu;
        offset += 2;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_load_v3(stack, n_off));
          if (is_zero_v3(N)) N = sd.N;
          svm_add_closure(res, VK_BSDF_DIFFUSE, max(closure_weight * mw, vec3(0.0)), N, 0.0, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_PRINCIPLED_ID) {
        /* Exact offsets in SVMNodePrincipledBsdfData (46 uints) */
        float ior = max(svm_load_in_f(stack, nodes.v[offset + 1]), 1e-4);
        float rough = saturatef(svm_load_in_f(stack, nodes.v[offset + 2]));
        float metallic = saturatef(svm_load_in_f(stack, nodes.v[offset + 5]));
        float trans_w = saturatef(svm_load_in_f(stack, nodes.v[offset + 6]));
        vec3 base_col = max(svm_load_in_v3(stack, nodes, offset + 8), vec3(0.0));
        float alpha = saturatef(svm_load_in_f(stack, nodes.v[offset + 11]));
        uint n_off = nodes.v[offset + 13] & 0xFFu;
        vec3 emit_col = svm_load_in_v3(stack, nodes, offset + 22);
        float emit_str = svm_load_in_f(stack, nodes.v[offset + 25]);
        offset += 46;

        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_load_v3(stack, n_off));
          if (is_zero_v3(N)) N = sd.N;
          float w = mw;
          if (alpha < 1.0) {
            vec3 tw = vec3(w * (1.0 - alpha));
            res.transparent_weight += tw;
            svm_add_closure(res, VK_BSDF_TRANSPARENT, tw, N, 0.0, 1.0);
            w *= alpha;
          }
          if (emit_str > 0.0) {
            res.emission += emit_col * emit_str * w;
          }
          if (metallic > 1e-5) {
            svm_add_closure(res, VK_BSDF_GLOSSY, base_col * (metallic * w), N, rough, 1.0);
            w *= (1.0 - metallic);
          }
          if (trans_w > 1e-5) {
            svm_add_closure(res, VK_BSDF_GLASS, base_col * (trans_w * w), N, rough, ior);
            w *= (1.0 - trans_w);
          }
          if (w > 1e-5) {
            svm_add_closure(res, VK_BSDF_DIFFUSE, base_col * w, N, 0.0, 1.0);
          }
        }
      }
      else if (ctype == CLOSURE_BSDF_PHYSICAL_CONDUCTOR || ctype == CLOSURE_BSDF_F82_CONDUCTOR) {
        vec3 col = clamp(svm_load_in_v3(stack, nodes, offset + 1), vec3(0.0), vec3(1.0));
        float rough = saturatef(svm_load_in_f(stack, nodes.v[offset + 7]));
        offset += 13;
        if (mw > 0.0) {
          svm_add_closure(res, VK_BSDF_GLOSSY, col * mw, sd.N, rough, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_HAIR_CHIANG_ID || ctype == CLOSURE_BSDF_HAIR_HUANG_ID) {
        offset += 26;
      }
      else if (ctype == CLOSURE_BSDF_DIFFUSE_TOON_ID || ctype == CLOSURE_BSDF_GLOSSY_TOON_ID) {
        offset += 3;
      }
      else if (ctype == CLOSURE_BSDF_RAY_PORTAL_ID || ctype == CLOSURE_BSDF_HAIR_REFLECTION_ID ||
               ctype == CLOSURE_BSDF_HAIR_TRANSMISSION_ID)
      {
        offset += 4;
      }
      else if (ctype == CLOSURE_BSSRDF_BURLEY_ID || ctype == CLOSURE_BSSRDF_RANDOM_WALK_ID ||
               ctype == CLOSURE_BSSRDF_RANDOM_WALK_LEGACY_ID ||
               ctype == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID)
      {
        offset += 8;
      }
      else {
        offset += 2;
      }
    }
    else if (node_type == NODE_VALUE_F || node_type == NODE_VALUE_F_DERIVATIVE) {
      float val = uintBitsToFloat(nodes.v[offset + 0]);
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      svm_store_f(stack, out_off, val);
    }
    else if (node_type == NODE_VALUE_V || node_type == NODE_VALUE_V_DERIVATIVE) {
      uint out_off = nodes.v[offset + 0] & 0xFFu;
      vec3 val = vec3(uintBitsToFloat(nodes.v[offset + 1]),
                      uintBitsToFloat(nodes.v[offset + 2]),
                      uintBitsToFloat(nodes.v[offset + 3]));
      offset += 4;
      svm_store_v3(stack, out_off, val);
    }
    else if (node_type == NODE_GEOMETRY || node_type == NODE_GEOMETRY_DERIVATIVE) {
      uint u0 = nodes.v[offset + 0];
      uint gtype = u0 & 0xFFu;
      uint out_off = (u0 >> 24u) & 0xFFu;
      offset += 2;
      vec3 data = vec3(0.0);
      if (gtype == 0u) data = sd.P;
      else if (gtype == 1u) data = sd.N;
      else if (gtype == 2u) { vec3 T, B; make_orthonormals(sd.N, T, B); data = T; }
      else if (gtype == 3u) data = sd.wi;
      else if (gtype == 4u) data = sd.Ng;
      else if (gtype == 5u) data = vec3(sd.u, sd.v, 0.0);
      svm_store_v3(stack, out_off, data);
    }
    else if (node_type == NODE_TEX_COORD || node_type == NODE_TEX_COORD_DERIVATIVE) {
      uint u0 = nodes.v[offset + 0];
      uint ttype = u0 & 0xFFu;
      uint out_off = (u0 >> 24u) & 0xFFu;
      offset += 2;
      vec3 data = vec3(0.0);
      if (ttype == 0u) {
        data = object_inverse_norm(sd, sd.N);
      }
      else if (ttype == 1u) {
        data = object_inverse_pos(sd, sd.P);
      }
      else if (ttype == 2u) {
        /* NODE_TEXCO_OBJECT_WITH_TRANSFORM: followed by 12-uint PackedTransform */
        vec4 r0 = vec4(uintBitsToFloat(nodes.v[offset + 0]), uintBitsToFloat(nodes.v[offset + 1]),
                       uintBitsToFloat(nodes.v[offset + 2]), uintBitsToFloat(nodes.v[offset + 3]));
        vec4 r1 = vec4(uintBitsToFloat(nodes.v[offset + 4]), uintBitsToFloat(nodes.v[offset + 5]),
                       uintBitsToFloat(nodes.v[offset + 6]), uintBitsToFloat(nodes.v[offset + 7]));
        vec4 r2 = vec4(uintBitsToFloat(nodes.v[offset + 8]), uintBitsToFloat(nodes.v[offset + 9]),
                       uintBitsToFloat(nodes.v[offset + 10]), uintBitsToFloat(nodes.v[offset + 11]));
        offset += 12;
        data = transform_point(r0, r1, r2, sd.P);
      }
      else if (ttype == 3u) {
        vec3 Pcam = sd.P;
        if (sd.object == OBJECT_NONE) {
          Pcam += vec3(params.data.cam.cameratoworld[0].w,
                       params.data.cam.cameratoworld[1].w,
                       params.data.cam.cameratoworld[2].w);
        }
        data = transform_point(params.data.cam.worldtocamera[0],
                               params.data.cam.worldtocamera[1],
                               params.data.cam.worldtocamera[2],
                               Pcam);
      }
      else if (ttype == 5u) {
        data = (sd.object != OBJECT_NONE) ? -reflect(sd.wi, sd.N) : sd.wi;
      }
      else {
        data = sd.P;
      }
      svm_store_v3(stack, out_off, data);
    }
    else if (node_type == NODE_ATTR || node_type == NODE_ATTR_DERIVATIVE) {
      int attr_id = int(nodes.v[offset + 0]);
      vec3 missing = svm_load_in_v3(stack, nodes, offset + 1);
      float missing_a = svm_load_in_f(stack, nodes.v[offset + 4]);
      uint u5 = nodes.v[offset + 5];
      uint out_off = u5 & 0xFFu;
      uint out_type = (u5 >> 8u) & 0xFFu;
      offset += 7;

      vec3 aval;
      bool found = find_triangle_attribute(sd, attr_id, aval);
      if (!found) {
        if (attr_id == ATTR_STD_GENERATED) {
          aval = object_inverse_pos(sd, sd.P);
        }
        else if (out_type == 2u) {
          aval = vec3(missing_a);
        }
        else {
          aval = missing;
        }
      }
      if (out_type == 0u) {
        svm_store_v3(stack, out_off, aval);
      }
      else {
        svm_store_f(stack, out_off, average_v3(aval));
      }
    }
    else if (node_type == NODE_TEX_CHECKER) {
      vec3 col1 = svm_load_in_v3(stack, nodes, offset + 0);
      vec3 col2 = svm_load_in_v3(stack, nodes, offset + 3);
      float scale = svm_load_in_f(stack, nodes.v[offset + 6]);
      uint u7 = nodes.v[offset + 7];
      uint co_off = u7 & 0xFFu;
      uint col_off = (u7 >> 8u) & 0xFFu;
      uint fac_off = (u7 >> 16u) & 0xFFu;
      offset += 8;

      vec3 co = (co_off < SVM_STACK_SIZE) ? svm_load_v3(stack, co_off) : sd.P;
      float f = svm_checker(co * scale);
      if (col_off != SVM_STACK_INVALID) {
        svm_store_v3(stack, col_off, (f == 1.0) ? col1 : col2);
      }
      if (fac_off != SVM_STACK_INVALID) {
        svm_store_f(stack, fac_off, f);
      }
    }
    else if (node_type == NODE_TEX_NOISE) {
      float scale = svm_load_in_f(stack, nodes.v[offset + 4]);
      float detail = svm_load_in_f(stack, nodes.v[offset + 5]);
      float rough = svm_load_in_f(stack, nodes.v[offset + 6]);
      float lac = svm_load_in_f(stack, nodes.v[offset + 7]);
      uint u11 = nodes.v[offset + 11];
      uint vec_off = u11 & 0xFFu;
      uint val_off = (u11 >> 8u) & 0xFFu;
      uint col_off = (u11 >> 16u) & 0xFFu;
      offset += 12;

      vec3 p = ((vec_off < SVM_STACK_SIZE) ? svm_load_v3(stack, vec_off) : sd.P) * scale;
      float v0 = fbm_noise_3d(p, detail, rough, lac);
      if (val_off != SVM_STACK_INVALID) {
        svm_store_f(stack, val_off, v0);
      }
      if (col_off != SVM_STACK_INVALID) {
        float v1 = fbm_noise_3d(p + vec3(13.7, -7.3, 5.1), detail, rough, lac);
        float v2 = fbm_noise_3d(p + vec3(-4.9, 19.3, -11.7), detail, rough, lac);
        svm_store_v3(stack, col_off, vec3(v0, v1, v2));
      }
    }
    else if (node_type == NODE_TEX_SKY) {
      uint sky_type = nodes.v[offset + 0];
      uint u1 = nodes.v[offset + 1];
      uint dir_off = u1 & 0xFFu;
      uint out_off = (u1 >> 8u) & 0xFFu;
      offset += 2;

      vec3 dir = (dir_off < SVM_STACK_SIZE) ? safe_normalize(svm_load_v3(stack, dir_off)) : sd.P;
      if (sky_type == 0u || sky_type == 1u) {
        /* Preetham or Hosek-Wilkie (32 uints payload) */
        float sunphi = uintBitsToFloat(nodes.v[offset + 0]);
        float suntheta = uintBitsToFloat(nodes.v[offset + 1]);
        float rad_x = uintBitsToFloat(nodes.v[offset + 2]);
        float rad_y = uintBitsToFloat(nodes.v[offset + 3]);
        float rad_z = uintBitsToFloat(nodes.v[offset + 4]);
        float theta = min(safe_acosf(dir.z), M_PI_2_F - 0.001);
        float phi = -atan(dir.y, dir.x) + M_PI_2_F;
        float gamma = sky_angle_between(theta, phi, suntheta, sunphi);
        vec3 xyz = vec3(rad_x * sky_hosek_channel(nodes, offset + 5, theta, gamma),
                        rad_y * sky_hosek_channel(nodes, offset + 14, theta, gamma),
                        rad_z * sky_hosek_channel(nodes, offset + 23, theta, gamma));
        /* Hosek uses CIE XYZ directly, scaled by 2*pi/683 in Cycles */
        vec3 rgb = xyz_to_rgb_clamped(xyz * (M_2PI_F / 683.0));
        offset += 32;
        svm_store_v3(stack, out_off, rgb);
      }
      else {
        /* Nishita sky (12 uints payload) */
        vec3 bottom = vec3(uintBitsToFloat(nodes.v[offset + 0]),
                           uintBitsToFloat(nodes.v[offset + 1]),
                           uintBitsToFloat(nodes.v[offset + 2]));
        vec3 top = vec3(uintBitsToFloat(nodes.v[offset + 3]),
                        uintBitsToFloat(nodes.v[offset + 4]),
                        uintBitsToFloat(nodes.v[offset + 5]));
        offset += 12;
        svm_store_v3(stack, out_off, mix(bottom, top, saturatef(dir.z)));
      }
    }
    else if (node_type == NODE_CONVERT || node_type == NODE_CONVERT_DERIVATIVE) {
      uint ctype = nodes.v[offset + 0];
      uint u1 = nodes.v[offset + 1];
      uint from_off = u1 & 0xFFu;
      uint to_off = (u1 >> 8u) & 0xFFu;
      offset += 2;
      if (ctype == 0u || ctype == 6u) {
        /* FV / IF */
        float f = stack[from_off];
        if (ctype == 0u) svm_store_v3(stack, to_off, vec3(f));
        else svm_store_f(stack, to_off, float(floatBitsToInt(f)));
      }
      else if (ctype == 2u) {
        /* CF: color to float luminance */
        vec3 c = svm_load_v3(stack, from_off);
        svm_store_f(stack, to_off, dot(params.data.film.rgb_to_y.xyz, c));
      }
      else if (ctype == 4u) {
        /* VF: vector to float average */
        vec3 c = svm_load_v3(stack, from_off);
        svm_store_f(stack, to_off, average_v3(c));
      }
      else {
        svm_store_f(stack, to_off, stack[from_off]);
      }
    }
    else if (node_type == NODE_MIX || node_type == NODE_MIX_COLOR) {
      uint mtype = nodes.v[offset + 0];
      vec3 c1 = svm_load_in_v3(stack, nodes, offset + 1);
      vec3 c2 = svm_load_in_v3(stack, nodes, offset + 4);
      float fac = svm_load_in_f(stack, nodes.v[offset + 7]);
      uint u8 = nodes.v[offset + 8];
      offset += 9;
      uint out_off = (node_type == NODE_MIX) ? (u8 & 0xFFu) : ((u8 >> 16u) & 0xFFu);
      float t = clamp(fac, 0.0, 1.0);
      vec3 out_c = mix(c1, c2, t);
      if (mtype == 1u) out_c = c1 + c2 * t;
      else if (mtype == 2u) out_c = mix(c1, c1 * c2, t);
      else if (mtype == 3u) out_c = c1 - c2 * t;
      svm_store_v3(stack, out_off, out_c);
    }
    else if (node_type == NODE_MIX_FLOAT) {
      float fac = svm_load_in_f(stack, nodes.v[offset + 0]);
      float a = svm_load_in_f(stack, nodes.v[offset + 1]);
      float b = svm_load_in_f(stack, nodes.v[offset + 2]);
      uint u3 = nodes.v[offset + 3];
      uint use_clamp = u3 & 0xFFu;
      uint out_off = (u3 >> 8u) & 0xFFu;
      offset += 4;
      float t = (use_clamp != 0u) ? clamp(fac, 0.0, 1.0) : fac;
      svm_store_f(stack, out_off, mix(a, b, t));
    }
    else if (node_type == NODE_MIX_VECTOR) {
      vec3 a = svm_load_in_v3(stack, nodes, offset + 0);
      vec3 b = svm_load_in_v3(stack, nodes, offset + 3);
      float fac = svm_load_in_f(stack, nodes.v[offset + 6]);
      uint u7 = nodes.v[offset + 7];
      uint use_clamp = u7 & 0xFFu;
      uint out_off = (u7 >> 8u) & 0xFFu;
      offset += 8;
      float t = (use_clamp != 0u) ? clamp(fac, 0.0, 1.0) : fac;
      svm_store_v3(stack, out_off, mix(a, b, t));
    }
    else if (node_type == NODE_MATH) {
      uint mtype = nodes.v[offset + 0];
      float a = svm_load_in_f(stack, nodes.v[offset + 1]);
      float b = svm_load_in_f(stack, nodes.v[offset + 2]);
      float c = svm_load_in_f(stack, nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      float r = a;
      if (mtype == 0u) r = a + b;
      else if (mtype == 1u) r = a - b;
      else if (mtype == 2u) r = a * b;
      else if (mtype == 3u) r = (b != 0.0) ? (a / b) : 0.0;
      else if (mtype == 10u) r = pow(max(a, 0.0), b);
      else if (mtype == 12u) r = min(a, b);
      else if (mtype == 13u) r = max(a, b);
      else if (mtype == 18u) r = abs(a);
      else if (mtype == 36u) r = a * b + c;
      svm_store_f(stack, out_off, r);
    }
    else if (node_type == NODE_CLAMP) {
      float mn = svm_load_in_f(stack, nodes.v[offset + 1]);
      float mx = svm_load_in_f(stack, nodes.v[offset + 2]);
      float val = svm_load_in_f(stack, nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      svm_store_f(stack, out_off, clamp(val, min(mn, mx), max(mn, mx)));
    }
    else if (node_type == NODE_INVERT) {
      vec3 col = svm_load_in_v3(stack, nodes, offset + 0);
      float fac = svm_load_in_f(stack, nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      svm_store_v3(stack, out_off, mix(col, vec3(1.0) - col, fac));
    }
    else if (node_type == NODE_GAMMA) {
      vec3 col = svm_load_in_v3(stack, nodes, offset + 0);
      float g = svm_load_in_f(stack, nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      svm_store_v3(stack, out_off, pow(max(col, vec3(0.0)), vec3(g)));
    }
    else if (node_type == NODE_FRESNEL) {
      float ior = max(svm_load_in_f(stack, nodes.v[offset + 0]), 1e-5);
      uint u1 = nodes.v[offset + 1];
      uint n_off = u1 & 0xFFu;
      uint out_off = (u1 >> 8u) & 0xFFu;
      offset += 2;
      vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_load_v3(stack, n_off));
      float eta = sd.backfacing ? (1.0 / ior) : ior;
      float c = abs(dot(sd.wi, N));
      float g2 = eta * eta - 1.0 + c * c;
      float f = 1.0;
      if (g2 > 0.0) {
        float g = sqrt(g2);
        float A = (g - c) / (g + c);
        float B = (c * (g + c) - 1.0) / (c * (g - c) + 1.0);
        f = 0.5 * A * A * (1.0 + B * B);
      }
      svm_store_f(stack, out_off, f);
    }
    else if (node_type == NODE_SEPARATE_VECTOR || node_type == NODE_SEPARATE_VECTOR_DERIVATIVE) {
      vec3 v = svm_load_in_v3(stack, nodes, offset + 0);
      uint u3 = nodes.v[offset + 3];
      uint idx = u3 & 0xFFu;
      uint out_off = (u3 >> 8u) & 0xFFu;
      offset += 4;
      float comp = (idx == 0u) ? v.x : ((idx == 1u) ? v.y : v.z);
      svm_store_f(stack, out_off, comp);
    }
    else if (node_type == NODE_COMBINE_VECTOR || node_type == NODE_COMBINE_VECTOR_DERIVATIVE) {
      float val = svm_load_in_f(stack, nodes.v[offset + 0]);
      uint u1 = nodes.v[offset + 1];
      uint idx = u1 & 0xFFu;
      uint out_off = (u1 >> 8u) & 0xFFu;
      offset += 2;
      svm_store_f(stack, out_off + idx, val);
    }
    else if (node_type == NODE_SEPARATE_COLOR) {
      vec3 col = svm_load_in_v3(stack, nodes, offset + 1);
      uint u4 = nodes.v[offset + 4];
      offset += 5;
      svm_store_f(stack, u4 & 0xFFu, col.r);
      svm_store_f(stack, (u4 >> 8u) & 0xFFu, col.g);
      svm_store_f(stack, (u4 >> 16u) & 0xFFu, col.b);
    }
    else if (node_type == NODE_COMBINE_COLOR) {
      float r = svm_load_in_f(stack, nodes.v[offset + 1]);
      float g = svm_load_in_f(stack, nodes.v[offset + 2]);
      float b = svm_load_in_f(stack, nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      svm_store_v3(stack, out_off, vec3(r, g, b));
    }
    else if (node_type == NODE_LIGHT_PATH) {
      uint ptype = nodes.v[offset + 0];
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      float val = 0.0;
      if (ptype == 0u) val = ((path_visibility & PATH_RAY_VISIBILITY_CAMERA) != 0u) ? 1.0 : 0.0;
      else if (ptype == 1u) val = ((path_visibility & PATH_RAY_VISIBILITY_SHADOW) != 0u) ? 1.0 : 0.0;
      else if (ptype == 2u) val = ((path_visibility & PATH_RAY_VISIBILITY_DIFFUSE) != 0u) ? 1.0 : 0.0;
      else if (ptype == 3u) val = ((path_visibility & PATH_RAY_VISIBILITY_GLOSSY) != 0u) ? 1.0 : 0.0;
      else if (ptype == 8u) val = sd.backfacing ? 1.0 : 0.0;
      else if (ptype == 9u) val = sd.ray_length;
      svm_store_f(stack, out_off, val);
    }
    else if (node_type == NODE_OBJECT_INFO) {
      uint itype = nodes.v[offset + 0];
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (sd.object != OBJECT_NONE) {
        KernelObject kobj = ObjectBuf(params.arrays.objects).v[sd.object];
        if (itype == 0u) svm_store_v3(stack, out_off, vec3(kobj.tfm[0].w, kobj.tfm[1].w, kobj.tfm[2].w));
        else if (itype == 1u) svm_store_v3(stack, out_off, kobj.color);
        else if (itype == 2u) svm_store_f(stack, out_off, kobj.alpha);
        else if (itype == 3u) svm_store_f(stack, out_off, kobj.pass_id);
        else if (itype == 5u) svm_store_f(stack, out_off, kobj.random_number);
      }
    }
    else if (node_type == NODE_CLOSURE_SET_NORMAL || node_type == NODE_ENTER_BUMP_EVAL ||
             node_type == NODE_LEAVE_BUMP_EVAL || node_type == NODE_SET_DISPLACEMENT)
    {
      offset += 1;
    }
    else if (node_type == NODE_LAYER_WEIGHT) {
      offset += 3;
    }
    else if (node_type == NODE_SET_BUMP || node_type == NODE_DISPLACEMENT) {
      offset += 5;
    }
    else if (node_type == NODE_BRIGHTCONTRAST) {
      offset += 6;
    }
    else if (node_type == NODE_TEX_IMAGE || node_type == NODE_TEX_IMAGE_DERIVATIVE ||
             node_type == NODE_MIN_MAX)
    {
      offset += 7;
    }
    else if (node_type == NODE_HSV || node_type == NODE_TEX_IMAGE_BOX ||
             node_type == NODE_TEX_IMAGE_BOX_DERIVATIVE || node_type == NODE_VECTOR_DISPLACEMENT)
    {
      offset += 8;
    }
    else if (node_type == NODE_VECTOR_MATH || node_type == NODE_VECTOR_MATH_DERIVATIVE) {
      offset += 12;
    }
    else if (node_type == NODE_TEXTURE_MAPPING || node_type == NODE_TEXTURE_MAPPING_DERIVATIVE) {
      offset += 13;
    }
    else if (node_type == NODE_MAPPING || node_type == NODE_MAPPING_DERIVATIVE) {
      offset += 14;
    }
    else {
      /* Unknown opcode: stop safely to avoid corrupting offset */
      return;
    }
  }
}

#endif /* VULKAN_SHADERS_SVM_GLSL */
