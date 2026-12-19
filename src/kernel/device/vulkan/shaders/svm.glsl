/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_SVM_GLSL
#define VULKAN_SHADERS_SVM_GLSL

#include "bvh2.glsl"
#include "rng.glsl"

/* Bindless 2D/3D image descriptors (set=0, binding=2/3; matches VulkanDevice) */
layout(set = 0, binding = 2) uniform sampler2D vk_tex2d[];
layout(set = 0, binding = 3) uniform sampler3D vk_tex3d[];

/* --------------------------------------------------------------------
 * SVM Constants (verified against src/kernel/svm/node_types_template.h
 * and src/kernel/svm/types.h)
 */

const uint SVM_STACK_SIZE = 64u;
const uint SVM_STACK_INVALID = 255u;
const uint SVM_INPUT_STACK_OFFSET_MASK = 0x7FC00000u;

/* Workgroup shared SVM stack: 64 threads * 64 floats = 16 KiB (<= 32 KiB limit).
 * Eliminates per-thread private scratch frame bloat and GLSL array copy-in/copy-out.
 * All shaders including svm.glsl must use local_size_x = 64. */
shared float s_svm_stack[64][SVM_STACK_SIZE];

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
const uint NODE_TEX_ENVIRONMENT = 61u;
const uint NODE_TEX_ENVIRONMENT_DERIVATIVE = 62u;
const uint NODE_TEX_SKY = 63u;
const uint NODE_TEX_GRADIENT = 64u;
const uint NODE_TEX_VORONOI = 65u;
const uint NODE_TEX_GABOR = 66u;
const uint NODE_TEX_WAVE = 67u;
const uint NODE_TEX_MAGIC = 68u;
const uint NODE_TEX_CHECKER = 69u;
const uint NODE_TEX_BRICK = 70u;
const uint NODE_TEX_WHITE_NOISE = 71u;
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
const int ATTR_STD_POSITION_UNDISPLACED = 14;
const uint ATTR_ELEMENT_NONE = 0u;
const uint ATTR_ELEMENT_FACE = (1u << 2u);
const uint ATTR_ELEMENT_VERTEX = (1u << 3u);
const uint ATTR_ELEMENT_CORNER = (1u << 4u);
const uint NODE_ATTR_FLOAT = 0u;
const uint NODE_ATTR_FLOAT2 = 1u;
const uint NODE_ATTR_FLOAT3 = 2u;

const uint NODE_BUMP_OFFSET_CENTER = 0u;
const uint NODE_BUMP_OFFSET_DX = 1u;
const uint NODE_BUMP_OFFSET_DY = 2u;

/* Noise & Wave enum constants (src/kernel/svm/types.h) */
const uint NODE_NOISE_MULTIFRACTAL = 0u;
const uint NODE_NOISE_FBM = 1u;
const uint NODE_NOISE_HYBRID_MULTIFRACTAL = 2u;
const uint NODE_NOISE_RIDGED_MULTIFRACTAL = 3u;
const uint NODE_NOISE_HETERO_TERRAIN = 4u;

const uint NODE_WAVE_BANDS = 0u;
const uint NODE_WAVE_RINGS = 1u;
const uint NODE_WAVE_BANDS_DIRECTION_X = 0u;
const uint NODE_WAVE_BANDS_DIRECTION_Y = 1u;
const uint NODE_WAVE_BANDS_DIRECTION_Z = 2u;
const uint NODE_WAVE_RINGS_DIRECTION_X = 0u;
const uint NODE_WAVE_RINGS_DIRECTION_Y = 1u;
const uint NODE_WAVE_RINGS_DIRECTION_Z = 2u;
const uint NODE_WAVE_PROFILE_SIN = 0u;
const uint NODE_WAVE_PROFILE_SAW = 1u;

const uint NODE_IMAGE_PROJ_FLAT = 0u;
const uint NODE_IMAGE_PROJ_BOX = 1u;
const uint NODE_IMAGE_PROJ_SPHERE = 2u;
const uint NODE_IMAGE_PROJ_TUBE = 3u;
const uint NODE_IMAGE_COMPRESS_AS_SRGB = 1u;
const uint NODE_IMAGE_ALPHA_UNASSOCIATE = 2u;

/* Vulkan BSDF Closure Types */
const uint VK_BSDF_NONE = 0u;
const uint VK_BSDF_DIFFUSE = 1u;
const uint VK_BSDF_OREN_NAYAR = 2u;
const uint VK_BSDF_GLOSSY_GGX = 3u;
const uint VK_BSDF_GLOSSY_BECKMANN = 4u;
const uint VK_BSDF_GLASS_GGX = 5u;
const uint VK_BSDF_GLASS_BECKMANN = 6u;
const uint VK_BSDF_REFRACTION_GGX = 7u;
const uint VK_BSDF_REFRACTION_BECKMANN = 8u;
const uint VK_BSDF_TRANSPARENT = 9u;
const uint VK_BSDF_TRANSLUCENT = 10u;

const int VK_MAX_CLOSURES = 4;

struct VkClosure {
  uint type;
  vec3 weight;
  vec3 color;
  vec3 N;
  float roughness; /* raw roughness for Oren-Nayar; alpha = sqr(roughness) for Microfacet */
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
  float dP;
  int object;
  int prim;
  int shader;
  int shader_flag;
  uint object_flag;
  bool backfacing;
};

/* Module-scope SVM outputs (avoids pass-by-value struct copies in GLSL) */
vec3 g_svm_emission;
vec3 g_svm_background;
vec3 g_svm_transparent_weight;
bool g_svm_has_holdout;
#ifndef SVM_NO_SURFACE_BSDF
int g_svm_num_closures;
VkClosure g_svm_closures[VK_MAX_CLOSURES];
#endif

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

void shader_setup_from_triangle_diff(int object,
                                     int prim,
                                     float u,
                                     float v,
                                     float t,
                                     vec3 ray_D,
                                     float ray_dP,
                                     float ray_dD,
                                     out VkShaderData sd)
{
  sd.u = u;
  sd.v = v;
  sd.ray_length = t;
  sd.dP = ray_dP + t * ray_dD;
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

void shader_setup_from_triangle(int object,
                                int prim,
                                float u,
                                float v,
                                float t,
                                vec3 ray_D,
                                out VkShaderData sd)
{
  shader_setup_from_triangle_diff(object, prim, u, v, t, ray_D, 0.0, 0.0, sd);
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
  sd.dP = 0.0;
  sd.object = OBJECT_NONE;
  sd.prim = PRIM_NONE;
  sd.shader = params.data.background.surface_shader;
  sd.shader_flag = ShaderBuf(params.arrays.shaders).v[sd.shader & int(SHADER_MASK)].flags;
  sd.object_flag = 0u;
  sd.backfacing = false;
}

vec3 object_inverse_pos(int obj, vec3 P)
{
  if (obj == OBJECT_NONE) {
    return P;
  }
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[obj];
  return transform_point(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], P);
}

vec3 object_inverse_dir(int obj, vec3 D)
{
  if (obj == OBJECT_NONE) {
    return D;
  }
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[obj];
  return transform_direction(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], D);
}

vec3 object_inverse_norm(int obj, vec3 N)
{
  if (obj == OBJECT_NONE) {
    return N;
  }
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[obj];
  return safe_normalize(transform_direction_transposed(kobj.tfm[0], kobj.tfm[1], kobj.tfm[2], N));
}

vec3 object_forward_norm(int obj, vec3 N)
{
  if (obj == OBJECT_NONE) {
    return N;
  }
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[obj];
  return safe_normalize(
      transform_direction_transposed(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], N));
}

void differential_from_compact(vec3 Ng, float dP, out vec3 dPdx, out vec3 dPdy)
{
  vec3 T, B;
  make_orthonormals(Ng, T, B);
  dPdx = dP * T;
  dPdy = dP * B;
}

vec3 maybe_ensure_valid_specular_reflection(VkShaderData sd, vec3 N)
{
  if ((sd.shader_flag & SD_USE_BUMP_MAP_CORRECTION) == 0) {
    return N;
  }
  if (N == sd.Ng) {
    return N;
  }
  return ensure_valid_specular_reflection(sd.Ng, sd.wi, N);
}

bool find_triangle_attribute(int obj, int prim, float su, float sv, int attr_id, out vec3 val)
{
  val = vec3(0.0);
  if (obj == OBJECT_NONE || params.arrays.attributes_map == 0ul) {
    return false;
  }
  uint attr_off = ObjectBuf(params.arrays.objects).v[obj].attribute_map_offset;
  AttributeMapBuf amap = AttributeMapBuf(params.arrays.attributes_map);
  uint64_t target_id = uint64_t(uint(attr_id));
  AttributeMap entry = amap.v[attr_off];
  int guard = 0;
  while (entry.id != target_id && guard < 128) {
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
  if ((elem & ATTR_ELEMENT_VERTEX) != 0u && prim != PRIM_NONE) {
    uvec3 vidx = Uvec3Buf(params.arrays.tri_vindex).v[prim];
    i0 = int(vidx.x);
    i1 = int(vidx.y);
    i2 = int(vidx.z);
    is_tri_interp = true;
  }
  else if ((elem & ATTR_ELEMENT_CORNER) != 0u && prim != PRIM_NONE) {
    i0 = prim * 3 + 0;
    i1 = prim * 3 + 1;
    i2 = prim * 3 + 2;
    is_tri_interp = true;
  }

  float w = 1.0 - su - sv;
  if (atype == NODE_ATTR_FLOAT3 && params.arrays.attributes_float3 != 0ul) {
    Vec3Buf buf = Vec3Buf(params.arrays.attributes_float3);
    if (is_tri_interp) {
      val = w * buf.v[base + i0] + su * buf.v[base + i1] + sv * buf.v[base + i2];
      return true;
    }
    else if ((elem & ATTR_ELEMENT_FACE) != 0u && prim != PRIM_NONE) {
      val = buf.v[base + prim];
      return true;
    }
  }
  else if (atype == NODE_ATTR_FLOAT2 && params.arrays.attributes_float2 != 0ul) {
    Vec2Buf buf = Vec2Buf(params.arrays.attributes_float2);
    if (is_tri_interp) {
      vec2 v2 = w * buf.v[base + i0] + su * buf.v[base + i1] + sv * buf.v[base + i2];
      val = vec3(v2, 0.0);
      return true;
    }
  }
  else if (atype == NODE_ATTR_FLOAT && params.arrays.attributes_float != 0ul) {
    F32Buf buf = F32Buf(params.arrays.attributes_float);
    if (is_tri_interp) {
      float f = w * buf.v[base + i0] + su * buf.v[base + i1] + sv * buf.v[base + i2];
      val = vec3(f);
      return true;
    }
  }
  return false;
}

/* --------------------------------------------------------------------
 * Procedural Texture Helpers (Exact Cycles Checker, Perlin 1D-4D, Wave, Sky)
 */

float svm_checker(vec3 p)
{
  p = (p + 0.000001) * 0.999999;
  int xi = abs(int(floor(p.x)));
  int yi = abs(int(floor(p.y)));
  int zi = abs(int(floor(p.z)));
  return (((xi & 1) == (yi & 1)) == ((zi & 1) != 0)) ? 1.0 : 0.0;
}

float perlin_fade(float t)
{
  return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

float perlin_grad1(uint h, float x)
{
  uint k = h & 15u;
  float g = 1.0 + float(k & 7u);
  return (((k & 8u) != 0u) ? -g : g) * x;
}

float perlin_grad2(uint h, float x, float y)
{
  uint k = h & 7u;
  float u = (k < 4u) ? x : y;
  float v = 2.0 * ((k < 4u) ? y : x);
  return (((k & 1u) != 0u) ? -u : u) + (((k & 2u) != 0u) ? -v : v);
}

float perlin_grad3(uint h, float x, float y, float z)
{
  uint k = h & 15u;
  float u = (k < 8u) ? x : y;
  float vt = (k == 12u || k == 14u) ? x : z;
  float v = (k < 4u) ? y : vt;
  return (((k & 1u) != 0u) ? -u : u) + (((k & 2u) != 0u) ? -v : v);
}

float perlin_grad4(uint h, float x, float y, float z, float w)
{
  uint k = h & 31u;
  float u = (k < 24u) ? x : y;
  float v = (k < 16u) ? y : z;
  float s = (k < 8u) ? z : w;
  return (((k & 1u) != 0u) ? -u : u) + (((k & 2u) != 0u) ? -v : v) + (((k & 4u) != 0u) ? -s : s);
}

float perlin_dim(uint dims, vec4 p)
{
  vec4 pf = floor(p);
  ivec4 I = ivec4(pf);
  vec4 f = p - pf;
  vec4 u = vec4(perlin_fade(f.x),
                (dims >= 2u) ? perlin_fade(f.y) : 0.0,
                (dims >= 3u) ? perlin_fade(f.z) : 0.0,
                (dims >= 4u) ? perlin_fade(f.w) : 0.0);

  int corners = 1 << int(dims);
  float r = 0.0;
  for (int c = 0; c < corners; ++c) {
    int bx = c & 1;
    int by = (c >> 1) & 1;
    int bz = (c >> 2) & 1;
    int bw = (c >> 3) & 1;

    float fx = f.x - float(bx);
    float fy = f.y - float(by);
    float fz = f.z - float(bz);
    float fw = f.w - float(bw);

    float w = (bx == 0) ? (1.0 - u.x) : u.x;
    float g;
    if (dims == 1u) {
      g = perlin_grad1(hash_uint(uint(I.x + bx)), fx);
    }
    else if (dims == 2u) {
      w *= (by == 0) ? (1.0 - u.y) : u.y;
      g = perlin_grad2(hash_uint2(uint(I.x + bx), uint(I.y + by)), fx, fy);
    }
    else if (dims == 3u) {
      w *= ((by == 0) ? (1.0 - u.y) : u.y) * ((bz == 0) ? (1.0 - u.z) : u.z);
      g = perlin_grad3(hash_uint3(uint(I.x + bx), uint(I.y + by), uint(I.z + bz)), fx, fy, fz);
    }
    else {
      w *= ((by == 0) ? (1.0 - u.y) : u.y) * ((bz == 0) ? (1.0 - u.z) : u.z) *
           ((bw == 0) ? (1.0 - u.w) : u.w);
      g = perlin_grad4(
          hash_uint4(uint(I.x + bx), uint(I.y + by), uint(I.z + bz), uint(I.w + bw)),
          fx, fy, fz, fw);
    }
    r += w * g;
  }
  return r;
}

float snoise_dim(uint dims, vec4 p)
{
  vec4 corr = 0.5 * vec4(abs(p.x) >= 1000000.0 ? 1.0 : 0.0,
                         abs(p.y) >= 1000000.0 ? 1.0 : 0.0,
                         abs(p.z) >= 1000000.0 ? 1.0 : 0.0,
                         abs(p.w) >= 1000000.0 ? 1.0 : 0.0);
  p = c_fmod4(p, 100000.0) + corr;
  float scale = (dims == 1u) ? 0.2500 : ((dims == 2u) ? 0.6616 : ((dims == 4u) ? 0.8344 : 0.9820));
  return scale * perlin_dim(dims, p);
}

float noise_select_dim(uint dims,
                       vec4 p,
                       float detail,
                       float roughness,
                       float lacunarity,
                       float offset,
                       float gain,
                       uint ntype,
                       bool do_norm)
{
  int octaves = int(detail);
  float rmd = detail - floor(detail);
  int total_iters = (rmd != 0.0 && ntype != NODE_NOISE_RIDGED_MULTIFRACTAL) ? (octaves + 2) :
                                                                              (octaves + 1);

  float fscale = 1.0;
  float amp = 1.0;
  float maxamp = 0.0;
  float sum = 0.0;
  float val = (ntype == NODE_NOISE_MULTIFRACTAL) ? 1.0 : 0.0;
  float weight = 1.0;
  float prev_sig = 0.0;

  for (int i = 0; i < total_iters; ++i) {
    bool is_rem = (i > octaves);
    if (ntype == NODE_NOISE_HYBRID_MULTIFRACTAL && weight <= 0.001) {
      break;
    }
    float t = snoise_dim(dims, p * fscale);

    if (ntype == NODE_NOISE_FBM) {
      if (is_rem) {
        float sum2 = sum + t * amp;
        return do_norm ? mix(0.5 * sum / maxamp + 0.5, 0.5 * sum2 / (maxamp + amp) + 0.5, rmd) :
                         mix(sum, sum2, rmd);
      }
      sum += t * amp;
      maxamp += amp;
    }
    else if (ntype == NODE_NOISE_MULTIFRACTAL) {
      val *= (is_rem ? (rmd * amp * t + 1.0) : (amp * t + 1.0));
    }
    else if (ntype == NODE_NOISE_HETERO_TERRAIN) {
      if (i == 0) {
        val = offset + t;
      }
      else {
        float inc = (t + offset) * amp * val;
        val += is_rem ? (rmd * inc) : inc;
      }
    }
    else if (ntype == NODE_NOISE_HYBRID_MULTIFRACTAL) {
      weight = min(weight, 1.0);
      float sig = (t + offset) * amp;
      val += is_rem ? (rmd * weight * sig) : (weight * sig);
      weight *= gain * sig;
    }
    else if (ntype == NODE_NOISE_RIDGED_MULTIFRACTAL) {
      if (i == 0) {
        float sig = offset - abs(t);
        prev_sig = sig * sig;
        val = prev_sig;
      }
      else {
        float w = saturatef(prev_sig * gain);
        float sig = offset - abs(t);
        prev_sig = sig * sig * w;
        val += prev_sig * amp;
      }
    }

    amp *= roughness;
    fscale *= lacunarity;
  }

  if (ntype == NODE_NOISE_FBM) {
    return do_norm ? (0.5 * sum / maxamp + 0.5) : sum;
  }
  return val;
}

vec4 noise_random_offset(uint dims, float seed)
{
  if (dims == 1u) {
    return vec4(100.0 + hash_float_to_float(seed) * 100.0, 0.0, 0.0, 0.0);
  }
  return vec4(100.0 + hash_float2_to_float(vec2(seed, 0.0)) * 100.0,
              100.0 + hash_float2_to_float(vec2(seed, 1.0)) * 100.0,
              100.0 + hash_float2_to_float(vec2(seed, 2.0)) * 100.0,
              100.0 + hash_float2_to_float(vec2(seed, 3.0)) * 100.0);
}

float svm_wave_eval(uint wtype,
                    uint bands_dir,
                    uint rings_dir,
                    uint profile,
                    vec3 p,
                    float distortion,
                    float detail,
                    float dscale,
                    float droughness,
                    float phase)
{
  p = (p + 0.000001) * 0.999999;
  float n;
  if (wtype == NODE_WAVE_BANDS) {
    if (bands_dir == NODE_WAVE_BANDS_DIRECTION_X) n = p.x * 20.0;
    else if (bands_dir == NODE_WAVE_BANDS_DIRECTION_Y) n = p.y * 20.0;
    else if (bands_dir == NODE_WAVE_BANDS_DIRECTION_Z) n = p.z * 20.0;
    else n = (p.x + p.y + p.z) * 10.0;
  }
  else {
    vec3 rp = p;
    if (rings_dir == NODE_WAVE_RINGS_DIRECTION_X) rp.x = 0.0;
    else if (rings_dir == NODE_WAVE_RINGS_DIRECTION_Y) rp.y = 0.0;
    else if (rings_dir == NODE_WAVE_RINGS_DIRECTION_Z) rp.z = 0.0;
    n = length(rp) * 20.0;
  }

  n += phase;
  if (distortion != 0.0) {
    float det = clamp(detail, 0.0, 15.0);
    float rgh = max(droughness, 0.0);
    int oct = int(det);
    float rmd = det - floor(det);
    float fscale = 1.0;
    float amp = 1.0;
    float maxamp = 0.0;
    float sum = 0.0;
    vec3 wp = p * dscale;
    int total = (rmd != 0.0) ? (oct + 2) : (oct + 1);
    float fbm = 0.5;
    for (int i = 0; i < total; ++i) {
      vec3 sp = wp * fscale;
      vec3 corr = 0.5 * vec3(abs(sp.x) >= 1000000.0 ? 1.0 : 0.0,
                             abs(sp.y) >= 1000000.0 ? 1.0 : 0.0,
                             abs(sp.z) >= 1000000.0 ? 1.0 : 0.0);
      float t = 0.9820 * perlin_dim(3u, vec4(c_fmod3(sp, 100000.0) + corr, 0.0));
      if (i > oct) {
        fbm = mix(0.5 * sum / maxamp + 0.5, 0.5 * (sum + t * amp) / (maxamp + amp) + 0.5, rmd);
        break;
      }
      sum += t * amp;
      maxamp += amp;
      amp *= rgh;
      fscale *= 2.0;
      fbm = 0.5 * sum / maxamp + 0.5;
    }
    n += distortion * (fbm * 2.0 - 1.0);
  }

  if (profile == NODE_WAVE_PROFILE_SIN) {
    return 0.5 + 0.5 * sin(n - M_PI_2_F);
  }
  if (profile == NODE_WAVE_PROFILE_SAW) {
    n /= M_2PI_F;
    return n - floor(n);
  }
  n /= M_2PI_F;
  return abs(n - floor(n + 0.5)) * 2.0;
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

float sky_perez_channel(U32Buf nodes, int off, float theta, float gamma)
{
  float c0 = uintBitsToFloat(nodes.v[off + 0]);
  float c1 = uintBitsToFloat(nodes.v[off + 1]);
  float c2 = uintBitsToFloat(nodes.v[off + 2]);
  float c3 = uintBitsToFloat(nodes.v[off + 3]);
  float c4 = uintBitsToFloat(nodes.v[off + 4]);
  float ctheta = cos(theta);
  float cgamma = cos(gamma);
  return (1.0 + c0 * exp(c1 / ctheta)) * (1.0 + c2 * exp(c3 * gamma) + c4 * cgamma * cgamma);
}

/* --------------------------------------------------------------------
 * Bindless 2D Image Texture Sampling (matches src/kernel/device/gpu/image.h)
 */

float vk_cubic_w0(float a) { return (1.0 / 6.0) * (a * (a * (-a + 3.0) - 3.0) + 1.0); }
float vk_cubic_w1(float a) { return (1.0 / 6.0) * (a * a * (3.0 * a - 6.0) + 4.0); }
float vk_cubic_w2(float a) { return (1.0 / 6.0) * (a * (a * (-3.0 * a + 3.0) + 3.0) + 1.0); }
float vk_cubic_w3(float a) { return (1.0 / 6.0) * (a * a * a); }

int vk_image_udim_map(int id, inout vec2 uv)
{
  if (id >= 0) {
    return id;
  }
  if (params.arrays.image_texture_udims == 0ul) {
    return int(KERNEL_IMAGE_NONE);
  }
  int tx = int(floor(uv.x));
  int ty = int(floor(uv.y));
  if (tx < 0 || ty < 0 || tx >= 10) {
    return int(KERNEL_IMAGE_NONE);
  }
  ImageUdimBuf udims = ImageUdimBuf(params.arrays.image_texture_udims);
  int udim_id = -id - 1;
  int num_udims = udims.v[udim_id++].tile;
  int tile = 1001 + 10 * ty + tx;
  for (int i = 0; i < num_udims; ++i) {
    KernelImageUDIM udim = udims.v[udim_id++];
    if (udim.tile == tile) {
      uv.x -= float(tx);
      uv.y -= float(ty);
      return udim.image_texture_id;
    }
  }
  return int(KERNEL_IMAGE_NONE);
}

vec4 vk_image_interp_2d(int image_texture_id, vec2 uv, vec4 missing_rgba)
{
  if (image_texture_id < 0 || uint(image_texture_id) == KERNEL_IMAGE_NONE ||
      params.arrays.image_textures == 0ul || params.arrays.image_info == 0ul)
  {
    return missing_rgba;
  }

  KernelImageTexture tex = ImageTexBuf(params.arrays.image_textures).v[image_texture_id];
  if (tex.image_info_id == KERNEL_IMAGE_NONE) {
    return missing_rgba;
  }

  KernelImageInfo info = ImageInfoBuf(params.arrays.image_info).v[tex.image_info_id];
  uint slot = uint(info.data);
  if (slot >= 4096u || info.width == 0u || info.height == 0u) {
    return missing_rgba;
  }

  vec4 r;
  if (info.interpolation == INTERPOLATION_CUBIC || info.interpolation == INTERPOLATION_SMART) {
    float x = uv.x * float(info.width) - 0.5;
    float y = uv.y * float(info.height) - 0.5;
    float px = floor(x);
    float py = floor(y);
    float fx = x - px;
    float fy = y - py;
    float g0x = vk_cubic_w0(fx) + vk_cubic_w1(fx);
    float g1x = vk_cubic_w2(fx) + vk_cubic_w3(fx);
    float g0y = vk_cubic_w0(fy) + vk_cubic_w1(fy);
    float g1y = vk_cubic_w2(fy) + vk_cubic_w3(fy);
    float x0 = (px + (vk_cubic_w1(fx) / g0x) - 0.5) * info.inv_width;
    float x1 = (px + (vk_cubic_w3(fx) / g1x) + 1.5) * info.inv_width;
    float y0 = (py + (vk_cubic_w1(fy) / g0y) - 0.5) * info.inv_height;
    float y1 = (py + (vk_cubic_w3(fy) / g1y) + 1.5) * info.inv_height;

    vec4 c00 = textureLod(vk_tex2d[nonuniformEXT(slot)], vec2(x0, y0), 0.0);
    vec4 c10 = textureLod(vk_tex2d[nonuniformEXT(slot)], vec2(x1, y0), 0.0);
    vec4 c01 = textureLod(vk_tex2d[nonuniformEXT(slot)], vec2(x0, y1), 0.0);
    vec4 c11 = textureLod(vk_tex2d[nonuniformEXT(slot)], vec2(x1, y1), 0.0);
    r = g0y * (g0x * c00 + g1x * c10) + g1y * (g0x * c01 + g1x * c11);
  }
  else {
    r = textureLod(vk_tex2d[nonuniformEXT(slot)], uv, 0.0);
  }

  uint dt = info.data_type;
  if (dt == IMAGE_DATA_TYPE_FLOAT || dt == IMAGE_DATA_TYPE_BYTE || dt == IMAGE_DATA_TYPE_HALF ||
      dt == IMAGE_DATA_TYPE_USHORT)
  {
    return vec4(r.x, r.x, r.x, 1.0);
  }
  return r;
}

vec4 svm_image_texture(int id, vec2 uv, uint flags, vec4 missing_rgba)
{
  int tex_id = vk_image_udim_map(id, uv);
  vec4 r = vk_image_interp_2d(tex_id, uv, missing_rgba);
  float alpha = r.w;
  if ((flags & NODE_IMAGE_ALPHA_UNASSOCIATE) != 0u && alpha != 1.0 && alpha != 0.0) {
    r.xyz /= alpha;
  }
  if ((flags & NODE_IMAGE_COMPRESS_AS_SRGB) != 0u) {
    r = color_srgb_to_linear_v4(r);
  }
  return r;
}

vec3 xyz_to_rgb_clamped(vec3 xyz)
{
  vec3 rgb = vec3(dot(params.data.film.xyz_to_r.xyz, xyz),
                  dot(params.data.film.xyz_to_g.xyz, xyz),
                  dot(params.data.film.xyz_to_b.xyz, xyz));
  return max(rgb, vec3(0.0));
}

/* --------------------------------------------------------------------
 * Shared-Memory SVM Stack Accessors (ZERO array copy overhead)
 */

float svm_stack_get(uint off)
{
  return (off < SVM_STACK_SIZE) ? s_svm_stack[gl_LocalInvocationID.x][off] : 0.0;
}

vec3 svm_stack_get3(uint off)
{
  if (off + 2u < SVM_STACK_SIZE) {
    uint lid = gl_LocalInvocationID.x;
    return vec3(s_svm_stack[lid][off + 0u],
                s_svm_stack[lid][off + 1u],
                s_svm_stack[lid][off + 2u]);
  }
  return vec3(0.0);
}

void svm_stack_set(uint off, float val)
{
  if (off < SVM_STACK_SIZE) {
    s_svm_stack[gl_LocalInvocationID.x][off] = val;
  }
}

void svm_stack_set3(uint off, vec3 val)
{
  if (off + 2u < SVM_STACK_SIZE) {
    uint lid = gl_LocalInvocationID.x;
    s_svm_stack[lid][off + 0u] = val.x;
    s_svm_stack[lid][off + 1u] = val.y;
    s_svm_stack[lid][off + 2u] = val.z;
  }
}

float svm_load_in_f(uint bits)
{
  if ((bits >> 8u) == (SVM_INPUT_STACK_OFFSET_MASK >> 8u)) {
    return svm_stack_get(bits & 0xFFu);
  }
  return uintBitsToFloat(bits);
}

vec3 svm_load_in_v3(U32Buf nodes, int off)
{
  uint bx = nodes.v[off + 0];
  if ((bx >> 8u) == (SVM_INPUT_STACK_OFFSET_MASK >> 8u)) {
    return svm_stack_get3(bx & 0xFFu);
  }
  return vec3(uintBitsToFloat(bx),
              uintBitsToFloat(nodes.v[off + 1]),
              uintBitsToFloat(nodes.v[off + 2]));
}

#ifndef SVM_NO_SURFACE_BSDF
void svm_add_closure(uint type, vec3 weight, vec3 color, vec3 N, float roughness, float ior)
{
  if (reduce_max_v3(weight) <= 1e-5) {
    return;
  }
  if (g_svm_num_closures < VK_MAX_CLOSURES) {
    int idx = g_svm_num_closures++;
    g_svm_closures[idx].type = type;
    g_svm_closures[idx].weight = weight;
    g_svm_closures[idx].color = color;
    g_svm_closures[idx].N = N;
    g_svm_closures[idx].roughness = roughness;
    g_svm_closures[idx].ior = ior;
  }
}
#endif

int svm_bsdf_payload_uints(uint ctype)
{
  if (ctype == CLOSURE_BSDF_DIFFUSE_ID || ctype == CLOSURE_BSDF_OREN_NAYAR_ID ||
      ctype == CLOSURE_BSDF_BURLEY_ID)
  {
    return 5;
  }
  if (ctype == CLOSURE_BSDF_MICROFACET_GGX_ID || ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_ID ||
      ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_ID ||
      ctype == CLOSURE_BSDF_ASHIKHMIN_SHIRLEY_ID)
  {
    return 7;
  }
  if (ctype == CLOSURE_BSDF_MICROFACET_GGX_GLASS_ID ||
      ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID ||
      ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID)
  {
    return 10;
  }
  if (ctype == CLOSURE_BSDF_MICROFACET_GGX_REFRACTION_ID ||
      ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_REFRACTION_ID ||
      ctype == CLOSURE_BSDF_DIFFUSE_TOON_ID || ctype == CLOSURE_BSDF_GLOSSY_TOON_ID)
  {
    return 3;
  }
  if (ctype == CLOSURE_BSDF_PRINCIPLED_ID) {
    return 46;
  }
  if (ctype == CLOSURE_BSDF_PHYSICAL_CONDUCTOR || ctype == CLOSURE_BSDF_F82_CONDUCTOR) {
    return 13;
  }
  if (ctype == CLOSURE_BSDF_HAIR_CHIANG_ID || ctype == CLOSURE_BSDF_HAIR_HUANG_ID) {
    return 26;
  }
  if (ctype == CLOSURE_BSDF_RAY_PORTAL_ID || ctype == CLOSURE_BSDF_HAIR_REFLECTION_ID ||
      ctype == CLOSURE_BSDF_HAIR_TRANSMISSION_ID)
  {
    return 4;
  }
  if (ctype == CLOSURE_BSSRDF_BURLEY_ID || ctype == CLOSURE_BSSRDF_RANDOM_WALK_ID ||
      ctype == CLOSURE_BSSRDF_RANDOM_WALK_LEGACY_ID ||
      ctype == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID)
  {
    return 8;
  }
  return 2;
}

/* --------------------------------------------------------------------
 * Main SVM Bytecode Evaluator (writes results to g_svm_* globals)
 */

void svm_eval_surface(inout VkShaderData sd, uint path_visibility, uint path_flag)
{
  g_svm_emission = vec3(0.0);
  g_svm_background = vec3(0.0);
  g_svm_transparent_weight = vec3(0.0);
  g_svm_has_holdout = false;
#ifndef SVM_NO_SURFACE_BSDF
  g_svm_num_closures = 0;
#endif

  if (params.arrays.svm_nodes == 0ul || sd.shader == SHADER_NONE) {
    return;
  }

  U32Buf nodes = U32Buf(params.arrays.svm_nodes);
  vec3 closure_weight = vec3(0.0);

  /* Entry jump table: 1 uint opcode + 3 uints SVMNodeShaderJump = 4 uints per shader */
  int offset = (sd.shader & int(SHADER_MASK)) * 4;

  for (int iter = 0; iter < 512; ++iter) {
    uint node_type = nodes.v[offset++];

    switch (node_type) {
    case NODE_END:
      return;
    case NODE_SHADER_JUMP: {
      int off_surface = int(nodes.v[offset + 0]);
      if (off_surface <= 0) {
        return;
      }
      offset = off_surface;
      break;
    }
    case NODE_PAD1:
    case NODE_NONE:
      break;
    case NODE_CLOSURE_SET_WEIGHT:
      closure_weight = vec3(uintBitsToFloat(nodes.v[offset + 0]),
                            uintBitsToFloat(nodes.v[offset + 1]),
                            uintBitsToFloat(nodes.v[offset + 2]));
      offset += 3;
      break;
    case NODE_CLOSURE_WEIGHT: {
      uint w_off = nodes.v[offset + 0] & 0xFFu;
      closure_weight = svm_stack_get3(w_off);
      offset += 1;
      break;
    }
    case NODE_EMISSION_WEIGHT: {
      vec3 col = svm_load_in_v3(nodes, offset + 0);
      float strength = svm_load_in_f(nodes.v[offset + 3]);
      closure_weight = col * strength;
      offset += 4;
      break;
    }
    case NODE_CLOSURE_EMISSION: {
      uint mw_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
      if (mw > 0.0) {
        g_svm_emission += closure_weight * mw;
      }
      break;
    }
    case NODE_CLOSURE_BACKGROUND: {
      uint mw_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
      if (mw > 0.0) {
        g_svm_background += closure_weight * mw;
      }
      break;
    }
    case NODE_CLOSURE_HOLDOUT: {
      uint mw_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
      if (mw > 0.0) {
        g_svm_has_holdout = true;
      }
      break;
    }
    case NODE_MIX_CLOSURE: {
      float fac = clamp(svm_load_in_f(nodes.v[offset + 0]), 0.0, 1.0);
      uint packed = nodes.v[offset + 1];
      uint in_off = packed & 0xFFu;
      uint w1_off = (packed >> 8u) & 0xFFu;
      uint w2_off = (packed >> 16u) & 0xFFu;
      offset += 2;
      float in_w = (in_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(in_off);
      svm_stack_set(w1_off, in_w * (1.0 - fac));
      svm_stack_set(w2_off, in_w * fac);
      break;
    }
    case NODE_JUMP_IF_ZERO: {
      int jump_off = int(nodes.v[offset + 0]);
      uint s_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (svm_stack_get(s_off) <= 0.0) {
        offset += jump_off;
      }
      break;
    }
    case NODE_JUMP_IF_ONE: {
      int jump_off = int(nodes.v[offset + 0]);
      uint s_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (svm_stack_get(s_off) >= 1.0) {
        offset += jump_off;
      }
      break;
    }
    case NODE_CLOSURE_BSDF: {
      uint ctype = nodes.v[offset + 0];
      uint mw_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
#ifdef SVM_NO_SURFACE_BSDF
      if (ctype == CLOSURE_BSDF_TRANSPARENT_ID) {
        float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
        if (mw > 0.0) {
          g_svm_transparent_weight += max(closure_weight * mw, vec3(0.0));
        }
      }
      else if (ctype == CLOSURE_BSDF_PRINCIPLED_ID) {
        float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
        if (mw > 0.0) {
          float alpha = saturatef(svm_load_in_f(nodes.v[offset + 11]));
          if (alpha < 1.0) {
            g_svm_transparent_weight += vec3(mw * (1.0 - alpha));
          }
          vec3 emit_col = svm_load_in_v3(nodes, offset + 22);
          float emit_str = svm_load_in_f(nodes.v[offset + 25]);
          if (emit_str > 0.0) {
            g_svm_emission += emit_col * (emit_str * mw * alpha);
          }
        }
      }
      offset += svm_bsdf_payload_uints(ctype);
#else
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
      bool reflective_caustics = (params.data.integrator.caustics_reflective != 0) ||
                                 ((path_visibility & PATH_RAY_VISIBILITY_DIFFUSE) == 0u);
      bool refractive_caustics = (params.data.integrator.caustics_refractive != 0) ||
                                 ((path_visibility & PATH_RAY_VISIBILITY_DIFFUSE) == 0u);

      if (ctype == CLOSURE_BSDF_DIFFUSE_ID || ctype == CLOSURE_BSDF_OREN_NAYAR_ID ||
          ctype == CLOSURE_BSDF_BURLEY_ID)
      {
        vec3 col = clamp(svm_load_in_v3(nodes, offset + 0), vec3(0.0), vec3(1.0));
        float rough = saturatef(svm_load_in_f(nodes.v[offset + 3]));
        uint n_off = nodes.v[offset + 4] & 0xFFu;
        offset += 5;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          uint btype = (rough < 1e-5) ? VK_BSDF_DIFFUSE : VK_BSDF_OREN_NAYAR;
          svm_add_closure(btype, max(closure_weight * mw, vec3(0.0)), col, N, rough, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_MICROFACET_GGX_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_ID ||
               ctype == CLOSURE_BSDF_ASHIKHMIN_SHIRLEY_ID)
      {
        vec3 col = max(svm_load_in_v3(nodes, offset + 0), vec3(0.0));
        float alpha = sqr(saturatef(svm_load_in_f(nodes.v[offset + 3])));
        uint n_off = nodes.v[offset + 6] & 0xFFu;
        offset += 7;
        if (mw > 0.0 && reflective_caustics) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          N = maybe_ensure_valid_specular_reflection(sd, N);
          uint btype = (ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_ID) ? VK_BSDF_GLOSSY_BECKMANN :
                                                                        VK_BSDF_GLOSSY_GGX;
          svm_add_closure(btype, max(closure_weight * mw, vec3(0.0)), col, N, alpha, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_MICROFACET_GGX_GLASS_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID)
      {
        vec3 col = max(svm_load_in_v3(nodes, offset + 0), vec3(0.0));
        float alpha = sqr(saturatef(svm_load_in_f(nodes.v[offset + 3])));
        float ior_in = max(svm_load_in_f(nodes.v[offset + 6]), 1e-5);
        uint n_off = nodes.v[offset + 9] & 0xFFu;
        offset += 10;
        if (mw > 0.0 && (reflective_caustics || refractive_caustics)) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          N = maybe_ensure_valid_specular_reflection(sd, N);
          float eta = sd.backfacing ? (1.0 / ior_in) : ior_in;
          uint btype = (ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID) ?
                           VK_BSDF_GLASS_BECKMANN :
                           VK_BSDF_GLASS_GGX;
          svm_add_closure(btype, col * mw, col, N, alpha, eta);
        }
      }
      else if (ctype == CLOSURE_BSDF_MICROFACET_GGX_REFRACTION_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_REFRACTION_ID)
      {
        float alpha = sqr(saturatef(svm_load_in_f(nodes.v[offset + 0])));
        float ior_in = max(svm_load_in_f(nodes.v[offset + 1]), 1e-5);
        uint n_off = nodes.v[offset + 2] & 0xFFu;
        offset += 3;
        if (mw > 0.0 && refractive_caustics) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          N = maybe_ensure_valid_specular_reflection(sd, N);
          float eta = sd.backfacing ? (1.0 / ior_in) : ior_in;
          uint btype = (ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_REFRACTION_ID) ?
                           VK_BSDF_REFRACTION_BECKMANN :
                           VK_BSDF_REFRACTION_GGX;
          svm_add_closure(btype, max(closure_weight * mw, vec3(0.0)), vec3(1.0), N, alpha, eta);
        }
      }
      else if (ctype == CLOSURE_BSDF_TRANSPARENT_ID) {
        offset += 2;
        if (mw > 0.0) {
          vec3 tw = max(closure_weight * mw, vec3(0.0));
          g_svm_transparent_weight += tw;
          svm_add_closure(VK_BSDF_TRANSPARENT, tw, tw, sd.N, 0.0, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_TRANSLUCENT_ID) {
        uint n_off = nodes.v[offset + 1] & 0xFFu;
        offset += 2;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          N = maybe_ensure_valid_specular_reflection(sd, N);
          svm_add_closure(
              VK_BSDF_TRANSLUCENT, max(closure_weight * mw, vec3(0.0)), vec3(1.0), N, 0.0, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_SHEEN_ID || ctype == CLOSURE_BSDF_ASHIKHMIN_VELVET_ID) {
        uint n_off = nodes.v[offset + 1] & 0xFFu;
        offset += 2;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          svm_add_closure(VK_BSDF_DIFFUSE, max(closure_weight * mw, vec3(0.0)), vec3(1.0), N, 0.0, 1.0);
        }
      }
      else if (ctype == CLOSURE_BSDF_PRINCIPLED_ID) {
        float ior_in = max(svm_load_in_f(nodes.v[offset + 1]), 1e-5);
        float alpha = sqr(saturatef(svm_load_in_f(nodes.v[offset + 2])));
        float diff_rough = saturatef(svm_load_in_f(nodes.v[offset + 3]));
        float metallic = saturatef(svm_load_in_f(nodes.v[offset + 5]));
        float trans_w = saturatef(svm_load_in_f(nodes.v[offset + 6]));
        vec3 base_col = max(svm_load_in_v3(nodes, offset + 8), vec3(0.0));
        float opacity = saturatef(svm_load_in_f(nodes.v[offset + 11]));
        uint n_off = nodes.v[offset + 13] & 0xFFu;
        vec3 emit_col = svm_load_in_v3(nodes, offset + 22);
        float emit_str = svm_load_in_f(nodes.v[offset + 25]);
        offset += 46;

        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          vec3 N_spec = maybe_ensure_valid_specular_reflection(sd, N);
          float w = mw;
          if (opacity < 1.0) {
            vec3 tw = vec3(w * (1.0 - opacity));
            g_svm_transparent_weight += tw;
            svm_add_closure(VK_BSDF_TRANSPARENT, tw, tw, N, 0.0, 1.0);
            w *= opacity;
          }
          if (emit_str > 0.0) {
            g_svm_emission += emit_col * emit_str * w;
          }
          if (metallic > 1e-5) {
            if (reflective_caustics) {
              svm_add_closure(VK_BSDF_GLOSSY_GGX, base_col * (metallic * w), base_col, N_spec, alpha, 1.0);
            }
            w *= (1.0 - metallic);
          }
          if (trans_w > 1e-5) {
            if (reflective_caustics || refractive_caustics) {
              float eta = sd.backfacing ? (1.0 / ior_in) : ior_in;
              svm_add_closure(VK_BSDF_GLASS_GGX, base_col * (trans_w * w), base_col, N_spec, alpha, eta);
            }
            w *= (1.0 - trans_w);
          }
          if (w > 1e-5) {
            uint dbtype = (diff_rough < 1e-5) ? VK_BSDF_DIFFUSE : VK_BSDF_OREN_NAYAR;
            svm_add_closure(dbtype, base_col * w, clamp(base_col, vec3(0.0), vec3(1.0)), N, diff_rough, 1.0);
          }
        }
      }
      else if (ctype == CLOSURE_BSDF_PHYSICAL_CONDUCTOR || ctype == CLOSURE_BSDF_F82_CONDUCTOR) {
        vec3 col = clamp(svm_load_in_v3(nodes, offset + 1), vec3(0.0), vec3(1.0));
        float alpha = sqr(saturatef(svm_load_in_f(nodes.v[offset + 7])));
        offset += 13;
        if (mw > 0.0 && reflective_caustics) {
          vec3 N_spec = maybe_ensure_valid_specular_reflection(sd, sd.N);
          svm_add_closure(VK_BSDF_GLOSSY_GGX, col * mw, col, N_spec, alpha, 1.0);
        }
      }
      else {
        offset += svm_bsdf_payload_uints(ctype);
      }
#endif
      break;
    }
    case NODE_VALUE_F:
    case NODE_VALUE_F_DERIVATIVE: {
      float val = uintBitsToFloat(nodes.v[offset + 0]);
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      svm_stack_set(out_off, val);
      break;
    }
    case NODE_VALUE_V:
    case NODE_VALUE_V_DERIVATIVE: {
      uint out_off = nodes.v[offset + 0] & 0xFFu;
      vec3 val = vec3(uintBitsToFloat(nodes.v[offset + 1]),
                      uintBitsToFloat(nodes.v[offset + 2]),
                      uintBitsToFloat(nodes.v[offset + 3]));
      offset += 4;
      svm_stack_set3(out_off, val);
      break;
    }
    case NODE_GEOMETRY:
    case NODE_GEOMETRY_DERIVATIVE: {
      uint u0 = nodes.v[offset + 0];
      uint gtype = u0 & 0xFFu;
      uint bump_off = (u0 >> 8u) & 0xFFu;
      uint out_off = (u0 >> 24u) & 0xFFu;
      float bump_fw = uintBitsToFloat(nodes.v[offset + 1]);
      offset += 2;
      vec3 P_eval = sd.P;
      if (node_type == NODE_GEOMETRY_DERIVATIVE && bump_off != NODE_BUMP_OFFSET_CENTER) {
        vec3 dPdx, dPdy;
        differential_from_compact(sd.Ng, sd.dP, dPdx, dPdy);
        P_eval += ((bump_off == NODE_BUMP_OFFSET_DX) ? dPdx : dPdy) * bump_fw;
      }
      vec3 data = P_eval;
      if (gtype == 1u) data = sd.N;
      else if (gtype == 2u) { vec3 T, B; make_orthonormals(sd.N, T, B); data = T; }
      else if (gtype == 3u) data = sd.wi;
      else if (gtype == 4u) data = sd.Ng;
      else if (gtype == 5u) data = vec3(sd.u, sd.v, 0.0);
      svm_stack_set3(out_off, data);
      break;
    }
    case NODE_TEX_COORD:
    case NODE_TEX_COORD_DERIVATIVE: {
      uint u0 = nodes.v[offset + 0];
      uint ttype = u0 & 0xFFu;
      uint bump_off = (u0 >> 8u) & 0xFFu;
      uint out_off = (u0 >> 24u) & 0xFFu;
      float bump_fw = uintBitsToFloat(nodes.v[offset + 1]);
      offset += 2;
      vec3 P_eval = sd.P;
      if (node_type == NODE_TEX_COORD_DERIVATIVE && bump_off != NODE_BUMP_OFFSET_CENTER) {
        vec3 dPdx, dPdy;
        differential_from_compact(sd.Ng, sd.dP, dPdx, dPdy);
        P_eval += ((bump_off == NODE_BUMP_OFFSET_DX) ? dPdx : dPdy) * bump_fw;
      }
      vec3 data = P_eval;
      if (ttype == 0u) {
        data = object_inverse_norm(sd.object, sd.N);
      }
      else if (ttype == 1u) {
        data = object_inverse_pos(sd.object, P_eval);
      }
      else if (ttype == 2u) {
        vec4 r0 = vec4(uintBitsToFloat(nodes.v[offset + 0]), uintBitsToFloat(nodes.v[offset + 1]),
                       uintBitsToFloat(nodes.v[offset + 2]), uintBitsToFloat(nodes.v[offset + 3]));
        vec4 r1 = vec4(uintBitsToFloat(nodes.v[offset + 4]), uintBitsToFloat(nodes.v[offset + 5]),
                       uintBitsToFloat(nodes.v[offset + 6]), uintBitsToFloat(nodes.v[offset + 7]));
        vec4 r2 = vec4(uintBitsToFloat(nodes.v[offset + 8]), uintBitsToFloat(nodes.v[offset + 9]),
                       uintBitsToFloat(nodes.v[offset + 10]), uintBitsToFloat(nodes.v[offset + 11]));
        offset += 12;
        data = transform_point(r0, r1, r2, P_eval);
      }
      else if (ttype == 3u) {
        vec3 Pcam = P_eval;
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
      svm_stack_set3(out_off, data);
      break;
    }
    case NODE_ATTR:
    case NODE_ATTR_DERIVATIVE: {
      int attr_id = int(nodes.v[offset + 0]);
      vec3 missing = svm_load_in_v3(nodes, offset + 1);
      float missing_a = svm_load_in_f(nodes.v[offset + 4]);
      uint u5 = nodes.v[offset + 5];
      uint out_off = u5 & 0xFFu;
      uint out_type = (u5 >> 8u) & 0xFFu;
      uint bump_off = (u5 >> 16u) & 0xFFu;
      float bump_fw = uintBitsToFloat(nodes.v[offset + 6]);
      offset += 7;

      vec3 P_eval = sd.P;
      float su = sd.u;
      float sv = sd.v;
      if (node_type == NODE_ATTR_DERIVATIVE && bump_off != NODE_BUMP_OFFSET_CENTER) {
        vec3 dPdx, dPdy;
        differential_from_compact(sd.Ng, sd.dP, dPdx, dPdy);
        vec3 step_P = ((bump_off == NODE_BUMP_OFFSET_DX) ? dPdx : dPdy) * bump_fw;
        P_eval += step_P;
        if (sd.object != OBJECT_NONE && sd.prim != PRIM_NONE) {
          vec3 v0, v1, v2;
          triangle_world_vertices(sd.object, sd.prim, v0, v1, v2);
          vec3 e0 = v1 - v0;
          vec3 e1 = v2 - v0;
          float d00 = dot(e0, e0);
          float d01 = dot(e0, e1);
          float d11 = dot(e1, e1);
          float denom = d00 * d11 - d01 * d01;
          if (abs(denom) > 1e-12) {
            float inv_d = 1.0 / denom;
            float s0 = dot(step_P, e0);
            float s1 = dot(step_P, e1);
            su += (d11 * s0 - d01 * s1) * inv_d;
            sv += (d00 * s1 - d01 * s0) * inv_d;
          }
        }
      }

      vec3 aval;
      bool found = find_triangle_attribute(sd.object, sd.prim, su, sv, attr_id, aval);
      if (!found) {
        if (attr_id == ATTR_STD_GENERATED) {
          aval = object_inverse_pos(sd.object, P_eval);
        }
        else if (out_type == 2u) {
          aval = vec3(missing_a);
        }
        else {
          aval = missing;
        }
      }
      if (out_type == 0u) {
        svm_stack_set3(out_off, aval);
      }
      else {
        svm_stack_set(out_off, average_v3(aval));
      }
      break;
    }
    case NODE_TEX_CHECKER: {
      vec3 col1 = svm_load_in_v3(nodes, offset + 0);
      vec3 col2 = svm_load_in_v3(nodes, offset + 3);
      float scale = svm_load_in_f(nodes.v[offset + 6]);
      uint u7 = nodes.v[offset + 7];
      uint co_off = u7 & 0xFFu;
      uint col_off = (u7 >> 8u) & 0xFFu;
      uint fac_off = (u7 >> 16u) & 0xFFu;
      offset += 8;

      vec3 co = (co_off < SVM_STACK_SIZE) ? svm_stack_get3(co_off) : sd.P;
      float f = svm_checker(co * scale);
      if (col_off != SVM_STACK_INVALID) {
        svm_stack_set3(col_off, (f == 1.0) ? col1 : col2);
      }
      if (fac_off != SVM_STACK_INVALID) {
        svm_stack_set(fac_off, f);
      }
      break;
    }
    case NODE_TEX_NOISE: {
      uint dims = nodes.v[offset + 0];
      uint ntype = nodes.v[offset + 1];
      bool do_norm = (nodes.v[offset + 2] != 0u);
      float w_in = svm_load_in_f(nodes.v[offset + 3]);
      float scale = svm_load_in_f(nodes.v[offset + 4]);
      float detail = clamp(svm_load_in_f(nodes.v[offset + 5]), 0.0, 15.0);
      float rough = max(svm_load_in_f(nodes.v[offset + 6]), 0.0);
      float lac = svm_load_in_f(nodes.v[offset + 7]);
      float n_off = svm_load_in_f(nodes.v[offset + 8]);
      float gain = svm_load_in_f(nodes.v[offset + 9]);
      float distort = svm_load_in_f(nodes.v[offset + 10]);
      uint u11 = nodes.v[offset + 11];
      uint vec_off = u11 & 0xFFu;
      uint val_off = (u11 >> 8u) & 0xFFu;
      uint col_off = (u11 >> 16u) & 0xFFu;
      offset += 12;

      vec3 v_in = (vec_off < SVM_STACK_SIZE) ? svm_stack_get3(vec_off) : sd.P;
      vec4 p = (dims == 1u) ? vec4(w_in * scale, 0.0, 0.0, 0.0) :
                              vec4(v_in * scale, w_in * scale);
      if (distort != 0.0) {
        vec4 d = vec4(0.0);
        for (uint ax = 0u; ax < dims; ++ax) {
          float dv = snoise_dim(dims, p + noise_random_offset(dims, float(ax))) * distort;
          if (ax == 0u) d.x = dv;
          else if (ax == 1u) d.y = dv;
          else if (ax == 2u) d.z = dv;
          else d.w = dv;
        }
        p += d;
      }

      int nch = (col_off != SVM_STACK_INVALID) ? 3 : 1;
      vec3 nres = vec3(0.0);
      float seed_base = float(dims);
      for (int ch = 0; ch < nch; ++ch) {
        vec4 sp = (ch == 0) ? p : (p + noise_random_offset(dims, seed_base + float(ch - 1)));
        float nv = noise_select_dim(dims, sp, detail, rough, lac, n_off, gain, ntype, do_norm);
        if (ch == 0) nres.x = nv;
        else if (ch == 1) nres.y = nv;
        else nres.z = nv;
      }
      if (val_off != SVM_STACK_INVALID) {
        svm_stack_set(val_off, nres.x);
      }
      if (col_off != SVM_STACK_INVALID) {
        svm_stack_set3(col_off, nres);
      }
      break;
    }
    case NODE_TEX_WAVE: {
      uint wtype = nodes.v[offset + 0];
      uint bands_dir = nodes.v[offset + 1];
      uint rings_dir = nodes.v[offset + 2];
      uint profile = nodes.v[offset + 3];
      float scale = svm_load_in_f(nodes.v[offset + 4]);
      float distort = svm_load_in_f(nodes.v[offset + 5]);
      float detail = svm_load_in_f(nodes.v[offset + 6]);
      float dscale = svm_load_in_f(nodes.v[offset + 7]);
      float drough = svm_load_in_f(nodes.v[offset + 8]);
      float phase = svm_load_in_f(nodes.v[offset + 9]);
      uint u10 = nodes.v[offset + 10];
      uint co_off = u10 & 0xFFu;
      uint col_off = (u10 >> 8u) & 0xFFu;
      uint fac_off = (u10 >> 16u) & 0xFFu;
      offset += 11;

      vec3 co = (co_off < SVM_STACK_SIZE) ? svm_stack_get3(co_off) : sd.P;
      float f = svm_wave_eval(
          wtype, bands_dir, rings_dir, profile, co * scale, distort, detail, dscale, drough, phase);
      if (fac_off != SVM_STACK_INVALID) {
        svm_stack_set(fac_off, f);
      }
      if (col_off != SVM_STACK_INVALID) {
        svm_stack_set3(col_off, vec3(f));
      }
      break;
    }
    case NODE_TEX_IMAGE:
    case NODE_TEX_IMAGE_DERIVATIVE:
    case NODE_TEX_IMAGE_BOX:
    case NODE_TEX_IMAGE_BOX_DERIVATIVE:
    case NODE_TEX_ENVIRONMENT:
    case NODE_TEX_ENVIRONMENT_DERIVATIVE: {
      int img_id = int(nodes.v[offset + 0]);
      uint param1 = nodes.v[offset + 1];
      vec3 missing_col = svm_load_in_v3(nodes, offset + 2);
      float missing_a = svm_load_in_f(nodes.v[offset + 5]);
      uint packed = nodes.v[offset + 6];
      uint flags = packed & 0xFFu;
      uint co_off = (packed >> 8u) & 0xFFu;
      uint out_off = (packed >> 16u) & 0xFFu;
      uint alpha_off = (packed >> 24u) & 0xFFu;
      offset += 7;

      bool is_box = (node_type == NODE_TEX_IMAGE_BOX || node_type == NODE_TEX_IMAGE_BOX_DERIVATIVE);
      bool is_env = (node_type == NODE_TEX_ENVIRONMENT ||
                     node_type == NODE_TEX_ENVIRONMENT_DERIVATIVE);
      vec3 co = (co_off < SVM_STACK_SIZE) ?
                    svm_stack_get3(co_off) :
                    (is_env ? sd.P : (is_box ? vec3(0.0) : vec3(sd.u, sd.v, 0.0)));
      vec4 missing_rgba = vec4(missing_col, missing_a);
      vec4 f = vec4(0.0);

      vec3 w = vec3(1.0, 0.0, 0.0);
      vec3 signed_N = vec3(0.0);
      int num_taps = 1;

      if (is_box) {
        float blend = uintBitsToFloat(param1);
        vec3 N = sd.N;
        if (sd.object != OBJECT_NONE && (sd.object_flag & SD_OBJECT_TRANSFORM_APPLIED) == 0u) {
          KernelObject kobj = ObjectBuf(params.arrays.objects).v[sd.object];
          N = normalize(transform_direction_transposed(kobj.tfm[0], kobj.tfm[1], kobj.tfm[2], N));
        }
        signed_N = N;
        N = abs(N);
        N /= max(N.x + N.y + N.z, 1e-7);

        w = vec3(0.0);
        float limit = 0.5 * (1.0 + blend);
        if (N.x > limit * (N.x + N.y) && N.x > limit * (N.x + N.z)) {
          w.x = 1.0;
        }
        else if (N.y > limit * (N.x + N.y) && N.y > limit * (N.y + N.z)) {
          w.y = 1.0;
        }
        else if (N.z > limit * (N.x + N.z) && N.z > limit * (N.y + N.z)) {
          w.z = 1.0;
        }
        else if (blend > 0.0) {
          if (N.z < (1.0 - limit) * (N.y + N.x)) {
            w.x = saturatef((N.x / (N.x + N.y) - 0.5 * (1.0 - blend)) / blend);
            w.y = 1.0 - w.x;
          }
          else if (N.x < (1.0 - limit) * (N.y + N.z)) {
            w.y = saturatef((N.y / (N.y + N.z) - 0.5 * (1.0 - blend)) / blend);
            w.z = 1.0 - w.y;
          }
          else if (N.y < (1.0 - limit) * (N.x + N.z)) {
            w.x = saturatef((N.x / (N.x + N.z) - 0.5 * (1.0 - blend)) / blend);
            w.z = 1.0 - w.x;
          }
          else {
            float denom = max(2.0 * limit - 1.0, 1e-6);
            w = ((2.0 - limit) * N + vec3(limit - 1.0)) / denom;
          }
        }
        else {
          w.x = 1.0;
        }
        num_taps = 3;
      }

      for (int tap = 0; tap < num_taps; ++tap) {
        float tw = (tap == 0) ? w.x : ((tap == 1) ? w.y : w.z);
        if (tw <= 0.0) {
          continue;
        }
        vec2 uv;
        if (is_box) {
          if (tap == 0) {
            uv = vec2((signed_N.x < 0.0) ? (1.0 - co.y) : co.y, co.z);
          }
          else if (tap == 1) {
            uv = vec2((signed_N.y > 0.0) ? (1.0 - co.x) : co.x, co.z);
          }
          else {
            uv = vec2((signed_N.z < 0.0) ? (1.0 - co.y) : co.y, co.x);
          }
        }
        else if (is_env) {
          vec3 dir = safe_normalize(co);
          uv = (param1 == 0u) ? direction_to_equirectangular(dir) : direction_to_mirrorball(dir);
        }
        else if (param1 == NODE_IMAGE_PROJ_SPHERE) {
          uv = map_to_sphere((co - vec3(0.5)) * 2.0);
        }
        else if (param1 == NODE_IMAGE_PROJ_TUBE) {
          uv = map_to_tube((co - vec3(0.5)) * 2.0);
        }
        else {
          uv = co.xy;
        }
        f += tw * svm_image_texture(img_id, uv, flags, missing_rgba);
      }

      if (out_off != SVM_STACK_INVALID) {
        svm_stack_set3(out_off, f.xyz);
      }
      if (alpha_off != SVM_STACK_INVALID) {
        svm_stack_set(alpha_off, f.w);
      }
      break;
    }
    case NODE_TEX_SKY: {
      uint sky_type = nodes.v[offset + 0];
      uint u1 = nodes.v[offset + 1];
      uint dir_off = u1 & 0xFFu;
      uint out_off = (u1 >> 8u) & 0xFFu;
      offset += 2;

      vec3 dir = (dir_off < SVM_STACK_SIZE) ? safe_normalize(svm_stack_get3(dir_off)) : sd.P;
      if (sky_type == 0u || sky_type == 1u) {
        float sunphi = uintBitsToFloat(nodes.v[offset + 0]);
        float suntheta = uintBitsToFloat(nodes.v[offset + 1]);
        float rad_x = uintBitsToFloat(nodes.v[offset + 2]);
        float rad_y = uintBitsToFloat(nodes.v[offset + 3]);
        float rad_z = uintBitsToFloat(nodes.v[offset + 4]);
        vec2 sph = direction_to_spherical(dir);
        float theta = min(sph.x, M_PI_2_F - 0.001);
        float phi = -sph.y + M_PI_2_F;
        float gamma = sky_angle_between(theta, phi, suntheta, sunphi);
        vec3 rgb;
        if (sky_type == 0u) {
          /* Preetham (xyY -> XYZ -> RGB) */
          float x = rad_y * sky_perez_channel(nodes, offset + 14, theta, gamma);
          float y = rad_z * sky_perez_channel(nodes, offset + 23, theta, gamma);
          float Y = rad_x * sky_perez_channel(nodes, offset + 5, theta, gamma);
          float X = (y != 0.0) ? ((Y / y) * x) : 0.0;
          float Z = (y != 0.0) ? ((Y / y) * (1.0 - x - y)) : 0.0;
          rgb = xyz_to_rgb_clamped(vec3(X, Y, Z));
        }
        else {
          /* Hosek-Wilkie */
          vec3 xyz = vec3(rad_x * sky_hosek_channel(nodes, offset + 5, theta, gamma),
                          rad_y * sky_hosek_channel(nodes, offset + 14, theta, gamma),
                          rad_z * sky_hosek_channel(nodes, offset + 23, theta, gamma));
          rgb = xyz_to_rgb_clamped(xyz * (M_2PI_F / 683.0));
        }
        offset += 32;
        svm_stack_set3(out_off, rgb);
      }
      else {
        /* Nishita single/multiple scattering (matches src/kernel/svm/sky.h:145-184) */
        vec3 pixel_bottom = vec3(uintBitsToFloat(nodes.v[offset + 0]),
                                 uintBitsToFloat(nodes.v[offset + 1]),
                                 uintBitsToFloat(nodes.v[offset + 2]));
        vec3 pixel_top = vec3(uintBitsToFloat(nodes.v[offset + 3]),
                              uintBitsToFloat(nodes.v[offset + 4]),
                              uintBitsToFloat(nodes.v[offset + 5]));
        float sun_elevation = uintBitsToFloat(nodes.v[offset + 6]);
        float sun_rotation = uintBitsToFloat(nodes.v[offset + 7]);
        float angular_diameter = uintBitsToFloat(nodes.v[offset + 8]);
        float sun_intensity = uintBitsToFloat(nodes.v[offset + 9]);
        float earth_intersection_angle = uintBitsToFloat(nodes.v[offset + 10]);
        int texture_id = int(nodes.v[offset + 11]);
        offset += 12;

        vec3 xyz = vec3(0.0);
        vec2 sph = direction_to_spherical(dir);
        vec3 sun_dir = spherical_to_direction(sun_elevation - M_PI_2_F, sun_rotation - M_PI_2_F);
        float sun_dir_angle = precise_angle(dir, sun_dir);
        float half_angular = angular_diameter * 0.5;
        float dir_elevation = M_PI_2_F - sph.x;

        if (angular_diameter >= 0.0 && sun_dir_angle < half_angular &&
            dir_elevation > earth_intersection_angle &&
            !(((path_flag & PATH_RAY_IMPORTANCE_BAKE) != 0u) &&
              (params.data.background.sun_weight > 0.0)))
        {
          float y_sun = ((dir_elevation - sun_elevation) / angular_diameter) + 0.5;
          float limb = 1.0 - 0.6 * (1.0 - safe_sqrtf(1.0 - sqr(sun_dir_angle / half_angular)));
          xyz = mix(pixel_bottom, pixel_top, y_sun) * (sun_intensity * limb);
        }

        float sx = fract((-sph.y - M_PI_2_F + sun_rotation) * M_1_2PI_F);
        float sy = copysignf(sqrt(abs(dir_elevation) * M_2_PI_F), dir_elevation) * 0.5 + 0.5;
        xyz += vk_image_interp_2d(texture_id, vec2(sx, sy), vec4(1.0, 0.0, 1.0, 1.0)).xyz;
        svm_stack_set3(out_off, xyz_to_rgb_clamped(xyz));
      }
      break;
    }
    case NODE_CONVERT:
    case NODE_CONVERT_DERIVATIVE: {
      uint ctype = nodes.v[offset + 0];
      uint u1 = nodes.v[offset + 1];
      uint from_off = u1 & 0xFFu;
      uint to_off = (u1 >> 8u) & 0xFFu;
      offset += 2;
      if (ctype == 0u) {
        svm_stack_set3(to_off, vec3(svm_stack_get(from_off)));
      }
      else if (ctype == 2u) {
        svm_stack_set(to_off, dot(params.data.film.rgb_to_y.xyz, svm_stack_get3(from_off)));
      }
      else if (ctype == 4u) {
        svm_stack_set(to_off, average_v3(svm_stack_get3(from_off)));
      }
      else {
        svm_stack_set(to_off, svm_stack_get(from_off));
      }
      break;
    }
    case NODE_MIX:
    case NODE_MIX_COLOR: {
      uint mtype = nodes.v[offset + 0];
      vec3 c1 = svm_load_in_v3(nodes, offset + 1);
      vec3 c2 = svm_load_in_v3(nodes, offset + 4);
      float fac = svm_load_in_f(nodes.v[offset + 7]);
      uint u8 = nodes.v[offset + 8];
      offset += 9;
      uint out_off = (node_type == NODE_MIX) ? (u8 & 0xFFu) : ((u8 >> 16u) & 0xFFu);
      float t = clamp(fac, 0.0, 1.0);
      vec3 out_c = mix(c1, c2, t);
      if (mtype == 1u) out_c = c1 + c2 * t;
      else if (mtype == 2u) out_c = mix(c1, c1 * c2, t);
      else if (mtype == 3u) out_c = c1 - c2 * t;
      svm_stack_set3(out_off, out_c);
      break;
    }
    case NODE_MIX_FLOAT: {
      float fac = svm_load_in_f(nodes.v[offset + 0]);
      float a = svm_load_in_f(nodes.v[offset + 1]);
      float b = svm_load_in_f(nodes.v[offset + 2]);
      uint u3 = nodes.v[offset + 3];
      uint use_clamp = u3 & 0xFFu;
      uint out_off = (u3 >> 8u) & 0xFFu;
      offset += 4;
      float t = (use_clamp != 0u) ? clamp(fac, 0.0, 1.0) : fac;
      svm_stack_set(out_off, mix(a, b, t));
      break;
    }
    case NODE_MIX_VECTOR: {
      vec3 a = svm_load_in_v3(nodes, offset + 0);
      vec3 b = svm_load_in_v3(nodes, offset + 3);
      float fac = svm_load_in_f(nodes.v[offset + 6]);
      uint u7 = nodes.v[offset + 7];
      uint use_clamp = u7 & 0xFFu;
      uint out_off = (u7 >> 8u) & 0xFFu;
      offset += 8;
      float t = (use_clamp != 0u) ? clamp(fac, 0.0, 1.0) : fac;
      svm_stack_set3(out_off, mix(a, b, t));
      break;
    }
    case NODE_MATH: {
      uint mtype = nodes.v[offset + 0];
      float a = svm_load_in_f(nodes.v[offset + 1]);
      float b = svm_load_in_f(nodes.v[offset + 2]);
      float c = svm_load_in_f(nodes.v[offset + 3]);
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
      svm_stack_set(out_off, r);
      break;
    }
    case NODE_CLAMP: {
      float mn = svm_load_in_f(nodes.v[offset + 1]);
      float mx = svm_load_in_f(nodes.v[offset + 2]);
      float val = svm_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      svm_stack_set(out_off, clamp(val, min(mn, mx), max(mn, mx)));
      break;
    }
    case NODE_INVERT: {
      vec3 col = svm_load_in_v3(nodes, offset + 0);
      float fac = svm_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      svm_stack_set3(out_off, mix(col, vec3(1.0) - col, fac));
      break;
    }
    case NODE_GAMMA: {
      vec3 col = svm_load_in_v3(nodes, offset + 0);
      float g = svm_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      svm_stack_set3(out_off, pow(max(col, vec3(0.0)), vec3(g)));
      break;
    }
    case NODE_FRESNEL: {
      float ior = max(svm_load_in_f(nodes.v[offset + 0]), 1e-5);
      uint u1 = nodes.v[offset + 1];
      uint n_off = u1 & 0xFFu;
      uint out_off = (u1 >> 8u) & 0xFFu;
      offset += 2;
      vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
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
      svm_stack_set(out_off, f);
      break;
    }
    case NODE_SEPARATE_VECTOR:
    case NODE_SEPARATE_VECTOR_DERIVATIVE: {
      vec3 v = svm_load_in_v3(nodes, offset + 0);
      uint u3 = nodes.v[offset + 3];
      uint idx = u3 & 0xFFu;
      uint out_off = (u3 >> 8u) & 0xFFu;
      offset += 4;
      float comp = (idx == 0u) ? v.x : ((idx == 1u) ? v.y : v.z);
      svm_stack_set(out_off, comp);
      break;
    }
    case NODE_COMBINE_VECTOR:
    case NODE_COMBINE_VECTOR_DERIVATIVE: {
      float val = svm_load_in_f(nodes.v[offset + 0]);
      uint u1 = nodes.v[offset + 1];
      uint idx = u1 & 0xFFu;
      uint out_off = (u1 >> 8u) & 0xFFu;
      offset += 2;
      svm_stack_set(out_off + idx, val);
      break;
    }
    case NODE_SEPARATE_COLOR: {
      vec3 col = svm_load_in_v3(nodes, offset + 1);
      uint u4 = nodes.v[offset + 4];
      offset += 5;
      svm_stack_set(u4 & 0xFFu, col.r);
      svm_stack_set((u4 >> 8u) & 0xFFu, col.g);
      svm_stack_set((u4 >> 16u) & 0xFFu, col.b);
      break;
    }
    case NODE_COMBINE_COLOR: {
      float r = svm_load_in_f(nodes.v[offset + 1]);
      float g = svm_load_in_f(nodes.v[offset + 2]);
      float b = svm_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      svm_stack_set3(out_off, vec3(r, g, b));
      break;
    }
    case NODE_LIGHT_PATH: {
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
      svm_stack_set(out_off, val);
      break;
    }
    case NODE_OBJECT_INFO: {
      uint itype = nodes.v[offset + 0];
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      if (sd.object != OBJECT_NONE) {
        KernelObject kobj = ObjectBuf(params.arrays.objects).v[sd.object];
        if (itype == 0u) svm_stack_set3(out_off, vec3(kobj.tfm[0].w, kobj.tfm[1].w, kobj.tfm[2].w));
        else if (itype == 1u) svm_stack_set3(out_off, kobj.color);
        else if (itype == 2u) svm_stack_set(out_off, kobj.alpha);
        else if (itype == 3u) svm_stack_set(out_off, kobj.pass_id);
        else if (itype == 5u) svm_stack_set(out_off, kobj.random_number);
      }
      break;
    }
    case NODE_CLOSURE_SET_NORMAL: {
      uint u0 = nodes.v[offset + 0];
      uint dir_off = u0 & 0xFFu;
      uint norm_off = (u0 >> 8u) & 0xFFu;
      offset += 1;
      vec3 N = safe_normalize(svm_stack_get3(dir_off));
      if (!is_zero_v3(N)) {
        sd.N = N;
        svm_stack_set3(norm_off, N);
      }
      break;
    }
    case NODE_ENTER_BUMP_EVAL: {
      uint st_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      svm_stack_set3(st_off + 0u, sd.P);
      svm_stack_set(st_off + 3u, sd.dP);
      break;
    }
    case NODE_LEAVE_BUMP_EVAL: {
      uint st_off = nodes.v[offset + 0] & 0xFFu;
      offset += 1;
      sd.P = svm_stack_get3(st_off + 0u);
      sd.dP = svm_stack_get(st_off + 3u);
      break;
    }
    case NODE_SET_BUMP: {
#ifdef SVM_NO_SURFACE_BSDF
      offset += 5;
#else
      float scale = svm_load_in_f(nodes.v[offset + 0]);
      float strength = max(svm_load_in_f(nodes.v[offset + 1]), 0.0);
      float bump_fw = uintBitsToFloat(nodes.v[offset + 2]);
      uint u3 = nodes.v[offset + 3];
      uint norm_off = u3 & 0xFFu;
      uint invert = (u3 >> 8u) & 0xFFu;
      uint use_obj_space = (u3 >> 16u) & 0xFFu;
      uint center_off = (u3 >> 24u) & 0xFFu;
      uint u4 = nodes.v[offset + 4];
      uint dx_off = u4 & 0xFFu;
      uint dy_off = (u4 >> 8u) & 0xFFu;
      uint out_off = (u4 >> 16u) & 0xFFu;
      offset += 5;

      vec3 normal_in = (norm_off == SVM_STACK_INVALID) ? sd.N : svm_stack_get3(norm_off);
      vec3 dPdx, dPdy;
      differential_from_compact(sd.Ng, sd.dP, dPdx, dPdy);
      if (use_obj_space != 0u && sd.object != OBJECT_NONE) {
        normal_in = object_inverse_norm(sd.object, normal_in);
        dPdx = object_inverse_dir(sd.object, dPdx);
        dPdy = object_inverse_dir(sd.object, dPdy);
      }

      vec3 Rx = cross(dPdy, normal_in);
      vec3 Ry = cross(normal_in, dPdx);
      float h_c = svm_stack_get(center_off);
      float h_x = svm_stack_get(dx_off);
      float h_y = svm_stack_get(dy_off);
      float det = dot(dPdx, Rx);
      vec3 surfgrad = (h_x - h_c) * Rx + (h_y - h_c) * Ry;
      if (invert != 0u) {
        scale = -scale;
      }
      float sgn_det = (det < 0.0) ? -1.0 : 1.0;
      vec3 normal_out = safe_normalize(bump_fw * abs(det) * normal_in - scale * sgn_det * surfgrad);
      if (is_zero_v3(normal_out)) {
        normal_out = normal_in;
      }
      else {
        normal_out = safe_normalize(strength * normal_out + (1.0 - strength) * normal_in);
        if (is_zero_v3(normal_out)) {
          normal_out = normal_in;
        }
      }
      if (use_obj_space != 0u && sd.object != OBJECT_NONE) {
        normal_out = object_forward_norm(sd.object, normal_out);
      }
      svm_stack_set3(out_off, normal_out);
#endif
      break;
    }
    case NODE_SET_DISPLACEMENT:
      offset += 1;
      break;
    case NODE_LAYER_WEIGHT:
      offset += 3;
      break;
    case NODE_DISPLACEMENT:
      offset += 5;
      break;
    case NODE_BRIGHTCONTRAST:
      offset += 6;
      break;
    case NODE_MIN_MAX:
      offset += 7;
      break;
    case NODE_HSV:
    case NODE_VECTOR_DISPLACEMENT:
      offset += 8;
      break;
    case NODE_TEX_GRADIENT:
      offset += 2;
      break;
    case NODE_TEX_WHITE_NOISE:
      offset += 3;
      break;
    case NODE_TEX_MAGIC:
      offset += 4;
      break;
    case NODE_TEX_BRICK:
      offset += 19;
      break;
    case NODE_TEX_VORONOI:
      offset += 12;
      break;
    case NODE_VECTOR_MATH:
    case NODE_VECTOR_MATH_DERIVATIVE:
      offset += 12;
      break;
    case NODE_TEXTURE_MAPPING:
    case NODE_TEXTURE_MAPPING_DERIVATIVE:
      offset += 13;
      break;
    case NODE_MAPPING:
    case NODE_MAPPING_DERIVATIVE:
      offset += 14;
      break;
    default:
      return;
    }
  }
}

#endif /* VULKAN_SHADERS_SVM_GLSL */
