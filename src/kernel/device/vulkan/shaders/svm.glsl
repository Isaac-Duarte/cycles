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

const uint SVM_STACK_INVALID = 255u;
const uint SVM_INPUT_STACK_OFFSET_MASK = 0x7FC00000u;

/* Transposed workgroup shared SVM stack: [slot][lane] eliminates 32-way bank
 * conflicts and specializes depth via SPEC_SVM_STACK_SIZE (e.g. 32 slots = 8 KiB,
 * doubling AGX3c occupancy). All shaders including svm.glsl must use local_size_x = 64. */
shared float s_svm_stack[SPEC_SVM_STACK_SIZE][32];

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
const uint NODE_RGB_RAMP = 47u;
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
const uint NODE_LIGHT_FALLOFF = 73u;
const uint NODE_CURVES = 75u;
const uint NODE_TANGENT = 76u;
const uint NODE_TANGENT_DERIVATIVE = 77u;
const uint NODE_NORMAL_MAP = 78u;
const uint NODE_INVERT = 80u;
const uint NODE_MIX = 81u;
const uint NODE_SEPARATE_COLOR = 82u;
const uint NODE_COMBINE_COLOR = 83u;
const uint NODE_SEPARATE_VECTOR = 84u;
const uint NODE_SEPARATE_VECTOR_DERIVATIVE = 85u;
const uint NODE_COMBINE_VECTOR = 86u;
const uint NODE_COMBINE_VECTOR_DERIVATIVE = 87u;
const uint NODE_WAVELENGTH = 93u;
const uint NODE_BLACKBODY = 94u;
const uint NODE_MAP_RANGE = 95u;
const uint NODE_VECTOR_MAP_RANGE = 96u;
const uint NODE_CLAMP = 97u;
const uint NODE_BEVEL = 98u;
const uint NODE_AMBIENT_OCCLUSION = 99u;
const uint NODE_AOV_START = 101u;
const uint NODE_AOV_COLOR = 102u;
const uint NODE_AOV_VALUE = 103u;
const uint NODE_FLOAT_CURVE = 104u;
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

/* Attribute constants (src/kernel/types.h & src/kernel/svm/types.h) */
const int ATTR_STD_NONE = 0;
const int ATTR_STD_UV = 5;
const int ATTR_STD_GENERATED = 11;
const int ATTR_STD_POSITION_UNDISPLACED = 14;
const uint ATTR_ELEMENT_NONE = 0u;
const uint ATTR_ELEMENT_OBJECT = (1u << 0u);
const uint ATTR_ELEMENT_MESH = (1u << 1u);
const uint ATTR_ELEMENT_FACE = (1u << 2u);
const uint ATTR_ELEMENT_VERTEX = (1u << 3u);
const uint ATTR_ELEMENT_CORNER = (1u << 4u);
const uint ATTR_ELEMENT_IS_NORMAL = (1u << 9u);
const uint ATTR_ELEMENT_IS_BYTE = (1u << 10u);
const uint NODE_ATTR_FLOAT = 0u;
const uint NODE_ATTR_FLOAT2 = 1u;
const uint NODE_ATTR_FLOAT3 = 2u;
const uint NODE_ATTR_FLOAT4 = 3u;
const uint NODE_ATTR_RGBA = 4u;
const uint NODE_ATTR_MATRIX = 5u;
const uint NODE_ATTR_QUATERNION = 6u;
const uint NODE_ATTR_SPHERICAL_HARMONICS_REST = 7u;
const uint NODE_ATTR_OUTPUT_FLOAT3 = 0u;
const uint NODE_ATTR_OUTPUT_FLOAT = 1u;
const uint NODE_ATTR_OUTPUT_FLOAT_ALPHA = 2u;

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
const uint VK_BSDF_SHEEN = 11u;
const uint VK_BSDF_BSSRDF = 12u;

/* Microfacet Fresnel Modes */
const uint VK_FRESNEL_NONE = 0u;
const uint VK_FRESNEL_DIELECTRIC = 1u;
const uint VK_FRESNEL_GEN_SCHLICK = 2u;
const uint VK_FRESNEL_F82 = 3u;

/* Octahedral unit-vector packing into snorm2x16 (0x80008000u sentinel = zero vector). */
uint vk_oct_pack_unit(vec3 v)
{
  if (dot(v, v) < 1e-12) {
    return 0x80008000u;
  }
  vec2 p = v.xy / max(abs(v.x) + abs(v.y) + abs(v.z), 1e-12);
  if (v.z < 0.0) {
    vec2 s = vec2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);
    p = (1.0 - abs(p.yx)) * s;
  }
  return packSnorm2x16(p);
}

vec3 vk_oct_unpack_unit(uint bits)
{
  if (bits == 0x80008000u) {
    return vec3(0.0);
  }
  vec2 p = unpackSnorm2x16(bits);
  vec3 v = vec3(p.x, p.y, 1.0 - abs(p.x) - abs(p.y));
  if (v.z < 0.0) {
    vec2 s = vec2(v.x >= 0.0 ? 1.0 : -1.0, v.y >= 0.0 ? 1.0 : -1.0);
    v.xy = (1.0 - abs(v.yx)) * s;
  }
  return normalize(v);
}

/* Compact 52-byte BSDF closure (fp32 weight/N/sample_weight, fp16 color/f90/roughness/ior,
 * snorm2x16 octahedral tangent) to keep private TPS scratch <= 416 B even at 8 closures. */
struct VkClosure {
  uint type_fresnel_ior; /* bits 0..7: VK_BSDF_*; 8..15: fresnel/sss; 16..31: fp16 ior */
  vec3 weight;           /* fp32 HDR closure weight */
  vec3 N;                /* fp32 shading normal */
  float sample_weight;   /* fp32 closure sampling weight */
  uvec4 packed_cf;       /* .x: color.xy, .y: color.z|f90.x, .z: f90.yz, .w: roughness|alpha_y */
  uint packed_T;         /* octahedral snorm2x16 unit tangent */
};

uint closure_get_type(VkClosure sc)
{
  return sc.type_fresnel_ior & 0xFFu;
}
uint closure_get_fresnel_type(VkClosure sc)
{
  return (sc.type_fresnel_ior >> 8u) & 0xFFu;
}
float closure_get_ior(VkClosure sc)
{
  return unpackHalf2x16(sc.type_fresnel_ior >> 16u).x;
}
vec3 closure_get_color(VkClosure sc)
{
  vec2 xy = unpackHalf2x16(sc.packed_cf.x);
  vec2 z0 = unpackHalf2x16(sc.packed_cf.y);
  return vec3(xy.x, xy.y, z0.x);
}
vec3 closure_get_f90_or_b(VkClosure sc)
{
  vec2 z0 = unpackHalf2x16(sc.packed_cf.y);
  vec2 yz = unpackHalf2x16(sc.packed_cf.z);
  return vec3(z0.y, yz.x, yz.y);
}
vec2 closure_get_roughness_xy(VkClosure sc)
{
  return unpackHalf2x16(sc.packed_cf.w);
}
float closure_get_roughness(VkClosure sc)
{
  return unpackHalf2x16(sc.packed_cf.w).x;
}
float closure_get_alpha_y(VkClosure sc)
{
  return unpackHalf2x16(sc.packed_cf.w).y;
}
void closure_set_roughness_xy(inout VkClosure sc, float rx, float ry)
{
  sc.packed_cf.w = packHalf2x16(vec2(rx, ry));
}
vec3 closure_get_T(VkClosure sc)
{
  return vk_oct_unpack_unit(sc.packed_T);
}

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
  uvec4 ray_bounces; /* x=bounce, y=diffuse, z=glossy, w=(transparent | (transmission << 16)) */
  uvec3 rng_info;    /* x=rng_pixel, y=sample_idx, z=rng_offset (for shader raytrace AO/Bevel) */
};

/* Module-scope SVM outputs (avoids pass-by-value struct copies in GLSL) */
vec3 g_svm_emission;
vec3 g_svm_background;
vec3 g_svm_transparent_weight;
bool g_svm_has_holdout;
/* Set to pixel_base by shade_surface / shade_background when AOV passes are active (0ul otherwise). */
uint64_t g_svm_aov_pixel_base = 0ul;
#ifndef SVM_NO_SURFACE_BSDF
int g_svm_num_closures;
VkClosure g_svm_closures[SPEC_MAX_CLOSURES];
#endif

/* --------------------------------------------------------------------
 * Shader Data & Attribute Setup
 */

bool shader_constant_emission(int shader_id, inout vec3 L)
{
  if (shader_id == SHADER_NONE || params.arrays.shaders == 0ul) {
    return false;
  }
  int idx = shader_id & int(SHADER_MASK);
  KernelShader ks = ShaderBuf(params.arrays.shaders).v[idx];
  if ((ks.flags & SD_HAS_CONSTANT_EMISSION) != 0) {
    L = ks.constant_emission;
    return true;
  }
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
  sd.ray_bounces = uvec4(0u);
  sd.rng_info = uvec3(0u);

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
  sd.shader_flag = (sd.shader != SHADER_NONE && params.arrays.shaders != 0ul) ?
                       ShaderBuf(params.arrays.shaders).v[sd.shader & int(SHADER_MASK)].flags :
                       0;
  sd.object_flag = 0u;
  sd.backfacing = false;
  sd.ray_bounces = uvec4(0u);
  sd.rng_info = uvec3(0u);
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

vec4 vk_fetch_attr_uchar4(int offset)
{
  uint packed = U32Buf(params.arrays.attributes_uchar4).v[offset];
  vec4 rec709 = color_srgb_to_linear_v4(unpackUnorm4x8(packed));
  vec3 rgb = (params.data.film.is_rec709 != 0) ?
                 rec709.xyz :
                 vec3(dot(params.data_ext.film.rec709_to_r.xyz, rec709.xyz),
                      dot(params.data_ext.film.rec709_to_g.xyz, rec709.xyz),
                      dot(params.data_ext.film.rec709_to_b.xyz, rec709.xyz));
  return vec4(rgb, rec709.w);
}

bool find_triangle_attribute_ex(int obj,
                                int prim,
                                float su,
                                float sv,
                                int attr_id,
                                out vec4 val,
                                out uint out_atype)
{
  val = vec4(0.0, 0.0, 0.0, 1.0);
  out_atype = NODE_ATTR_FLOAT3;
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
  out_atype = atype;

  if (atype == NODE_ATTR_SPHERICAL_HARMONICS_REST) {
    val = vec4(0.0, 0.0, 0.0, 1.0);
    return true;
  }

  int i0 = 0, i1 = 0, i2 = 0;
  bool is_tri_interp = false;
  if ((elem & (ATTR_ELEMENT_OBJECT | ATTR_ELEMENT_MESH)) != 0u) {
    i0 = 0;
  }
  else if (prim == PRIM_NONE) {
    return false;
  }
  else if ((elem & ATTR_ELEMENT_VERTEX) != 0u) {
    uvec3 vidx = Uvec3Buf(params.arrays.tri_vindex).v[prim];
    i0 = int(vidx.x);
    i1 = int(vidx.y);
    i2 = int(vidx.z);
    is_tri_interp = true;
  }
  else if ((elem & ATTR_ELEMENT_CORNER) != 0u) {
    i0 = prim * 3 + 0;
    i1 = prim * 3 + 1;
    i2 = prim * 3 + 2;
    is_tri_interp = true;
  }
  else if ((elem & ATTR_ELEMENT_FACE) != 0u) {
    i0 = prim;
  }
  else {
    return false;
  }

  float w = 1.0 - su - sv;
  if (atype == NODE_ATTR_FLOAT4 || atype == NODE_ATTR_RGBA) {
    if ((elem & ATTR_ELEMENT_IS_BYTE) != 0u) {
      if (params.arrays.attributes_uchar4 != 0ul) {
        val = is_tri_interp ?
                  (w * vk_fetch_attr_uchar4(base + i0) + su * vk_fetch_attr_uchar4(base + i1) +
                   sv * vk_fetch_attr_uchar4(base + i2)) :
                  vk_fetch_attr_uchar4(base + i0);
        return true;
      }
    }
    else if (params.arrays.attributes_float4 != 0ul) {
      Vec4Buf buf = Vec4Buf(params.arrays.attributes_float4);
      val = is_tri_interp ? (w * buf.v[base + i0] + su * buf.v[base + i1] + sv * buf.v[base + i2]) :
                            buf.v[base + i0];
      return true;
    }
  }
  else if (atype == NODE_ATTR_FLOAT3) {
    if ((elem & ATTR_ELEMENT_IS_NORMAL) != 0u) {
      if (params.arrays.attributes_normal != 0ul) {
        U32Buf buf = U32Buf(params.arrays.attributes_normal);
        vec3 v3 = is_tri_interp ? (w * decode_packed_normal(buf.v[base + i0]) +
                                   su * decode_packed_normal(buf.v[base + i1]) +
                                   sv * decode_packed_normal(buf.v[base + i2])) :
                                  decode_packed_normal(buf.v[base + i0]);
        val = vec4(v3, 1.0);
        return true;
      }
    }
    else if (params.arrays.attributes_float3 != 0ul) {
      Vec3Buf buf = Vec3Buf(params.arrays.attributes_float3);
      vec3 v3 = is_tri_interp ?
                    (w * buf.v[base + i0] + su * buf.v[base + i1] + sv * buf.v[base + i2]) :
                    buf.v[base + i0];
      val = vec4(v3, 1.0);
      return true;
    }
  }
  else if (atype == NODE_ATTR_FLOAT2 && params.arrays.attributes_float2 != 0ul) {
    Vec2Buf buf = Vec2Buf(params.arrays.attributes_float2);
    vec2 v2 = is_tri_interp ?
                  (w * buf.v[base + i0] + su * buf.v[base + i1] + sv * buf.v[base + i2]) :
                  buf.v[base + i0];
    val = vec4(v2, 0.0, 1.0);
    return true;
  }
  else if (atype == NODE_ATTR_FLOAT && params.arrays.attributes_float != 0ul) {
    F32Buf buf = F32Buf(params.arrays.attributes_float);
    float f = is_tri_interp ?
                  (w * buf.v[base + i0] + su * buf.v[base + i1] + sv * buf.v[base + i2]) :
                  buf.v[base + i0];
    val = vec4(f, f, f, 1.0);
    return true;
  }
  else if (atype == NODE_ATTR_QUATERNION && params.arrays.attributes_quaternion != 0ul) {
    Vec4Buf buf = Vec4Buf(params.arrays.attributes_quaternion);
    val = is_tri_interp ? (w * buf.v[base + i0] + su * buf.v[base + i1] + sv * buf.v[base + i2]) :
                          buf.v[base + i0];
    return true;
  }
  return false;
}

bool find_triangle_attribute(int obj, int prim, float su, float sv, int attr_id, out vec3 val)
{
  vec4 v4;
  uint atype;
  bool found = find_triangle_attribute_ex(obj, prim, su, sv, attr_id, v4, atype);
  val = v4.xyz;
  return found;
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
 * Transposed Shared-Memory SVM Stack Accessors (conflict-free [slot][lane])
 */

float svm_stack_get(uint off)
{
  return (off < SPEC_SVM_STACK_SIZE) ? s_svm_stack[off][gl_LocalInvocationID.x] : 0.0;
}

vec3 svm_stack_get3(uint off)
{
  if (off + 2u < SPEC_SVM_STACK_SIZE) {
    uint lid = gl_LocalInvocationID.x;
    return vec3(s_svm_stack[off + 0u][lid],
                s_svm_stack[off + 1u][lid],
                s_svm_stack[off + 2u][lid]);
  }
  return vec3(0.0);
}

void svm_stack_set(uint off, float val)
{
  if (off < SPEC_SVM_STACK_SIZE) {
    s_svm_stack[off][gl_LocalInvocationID.x] = val;
  }
}

void svm_stack_set3(uint off, vec3 val)
{
  if (off + 2u < SPEC_SVM_STACK_SIZE) {
    uint lid = gl_LocalInvocationID.x;
    s_svm_stack[off + 0u][lid] = val.x;
    s_svm_stack[off + 1u][lid] = val.y;
    s_svm_stack[off + 2u][lid] = val.z;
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
/* --------------------------------------------------------------------
 * Lookup Table & Multi-Scatter GGX / Sheen LTC Helpers
 * (matches src/kernel/util/lookup_table.h, bsdf_microfacet.h, bsdf_sheen.h)
 */

/* Compact trilinear/bilinear/linear LUT lookup (1 single loop -> tiny SPIR-V) */
float vk_lut_read(int offset, int nx, int ny, int nz, float x, float y, float z)
{
  if (params.arrays.lookup_table == 0ul || offset < 0 || nx <= 0) {
    return 1.0;
  }
  F32Buf lut = F32Buf(params.arrays.lookup_table);
  float fx = saturatef(x) * float(nx - 1);
  int ix0 = clamp(int(fx), 0, nx - 1);
  int ix1 = min(ix0 + 1, nx - 1);
  float tx = fx - float(ix0);

  int iy0 = 0, iy1 = 0;
  float ty = 0.0;
  if (ny > 1) {
    float fy = saturatef(y) * float(ny - 1);
    iy0 = clamp(int(fy), 0, ny - 1);
    iy1 = min(iy0 + 1, ny - 1);
    ty = fy - float(iy0);
  }

  int iz0 = 0, iz1 = 0;
  float tz = 0.0;
  if (nz > 1) {
    float fz = saturatef(z) * float(nz - 1);
    iz0 = clamp(int(fz), 0, nz - 1);
    iz1 = min(iz0 + 1, nz - 1);
    tz = fz - float(iz0);
  }

  int slice = nx * max(ny, 1);
  int n_taps = (nz > 1) ? 8 : ((ny > 1) ? 4 : 2);
  float sum = 0.0;
  for (int c = 0; c < n_taps; ++c) {
    int bx = c & 1;
    int by = (c >> 1) & 1;
    int bz = (c >> 2) & 1;
    int idx = offset + (bx != 0 ? ix1 : ix0) + nx * (by != 0 ? iy1 : iy0) +
              slice * (bz != 0 ? iz1 : iz0);
    float wx = (bx != 0) ? tx : (1.0 - tx);
    float wy = (ny > 1) ? ((by != 0) ? ty : (1.0 - ty)) : 1.0;
    float wz = (nz > 1) ? ((bz != 0) ? tz : (1.0 - tz)) : 1.0;
    sum += lut.v[idx] * (wx * wy * wz);
  }
  return sum;
}

float vk_lut_read_1D(float x, int offset, int size)
{
  return vk_lut_read(offset, size, 1, 1, x, 0.0, 0.0);
}

float vk_lut_read_2D(float x, float y, int offset, int xsize, int ysize)
{
  return vk_lut_read(offset, xsize, ysize, 1, x, y, 0.0);
}

float vk_lut_read_3D(float x, float y, float z, int offset, int xsize, int ysize, int zsize)
{
  return vk_lut_read(offset, xsize, ysize, zsize, x, y, z);
}

/* Compute multiscatter GGX energy-preservation multiplier (baked into weight).
 * Matches microfacet_ggx_preserve_energy() in src/kernel/closure/bsdf_microfacet.h. */
vec3 vk_ggx_multiscatter_scale(bool is_glass,
                               float alpha_x,
                               float alpha_y,
                               float ior,
                               float cos_NI,
                               vec3 Fss)
{
  if (params.arrays.lookup_table == 0ul) {
    return vec3(1.0);
  }
  float rough = sqrt(sqrt(max(alpha_x * alpha_y, 0.0)));
  float y = safe_sqrtf(max(cos_NI, 0.0));
  float E = 1.0;
  float E_avg = 1.0;
  if (!is_glass) {
    E = vk_lut_read_2D(rough, y, params.data_ext.tables.ggx_E, 32, 32);
    E_avg = vk_lut_read_1D(rough, params.data_ext.tables.ggx_Eavg, 32);
  }
  else {
    int ofs = params.data_ext.tables.ggx_glass_E;
    int avg_ofs = params.data_ext.tables.ggx_glass_Eavg;
    float ior_l = ior;
    if (ior_l < 1.0) {
      ior_l = 1.0 / max(ior_l, 1e-5);
      ofs = params.data_ext.tables.ggx_glass_inv_E;
      avg_ofs = params.data_ext.tables.ggx_glass_inv_Eavg;
    }
    float z = sqrt(abs((ior_l - 1.0) / (ior_l + 1.0)));
    E = vk_lut_read_3D(rough, y, z, ofs, 32, 32, 32);
    E_avg = vk_lut_read_2D(rough, z, avg_ofs, 32, 32);
  }
  E = max(E, 1e-4);
  float missing = (1.0 - E) / E;
  vec3 Fms = Fss * E_avg / max(vec3(1.0) - Fss * (1.0 - E_avg), vec3(1e-5));
  return vec3(1.0) + Fms * missing;
}

float vk_ggx_gen_schlick_s(float alpha_x, float alpha_y, float cos_NI, float ior, bool use_ior)
{
  float rough = sqrt(sqrt(max(alpha_x * alpha_y, 0.0)));
  float y = safe_sqrtf(max(cos_NI, 0.0));
  if (use_ior) {
    float z = sqrt(abs((ior - 1.0) / (ior + 1.0)));
    return vk_lut_read_3D(rough, y, z, params.data_ext.tables.ggx_gen_schlick_ior_s, 32, 32, 32);
  }
  return vk_lut_read_3D(rough, y, 0.5, params.data_ext.tables.ggx_gen_schlick_s, 32, 32, 32);
}

void svm_add_closure_ext(uint type,
                         uint fresnel_type,
                         vec3 weight,
                         vec3 color,
                         vec3 f90_or_b,
                         vec3 N,
                         vec3 T,
                         float roughness,
                         float alpha_y,
                         float ior,
                         float sample_weight)
{
  if (reduce_max_v3(weight) <= 1e-5 || sample_weight <= 1e-6) {
    return;
  }
  if (g_svm_num_closures < int(SPEC_MAX_CLOSURES)) {
    int idx = g_svm_num_closures++;
    g_svm_closures[idx].type_fresnel_ior = (type & 0xFFu) | ((fresnel_type & 0xFFu) << 8u) |
                                           (uint(float_to_half_u16(ior)) << 16u);
    g_svm_closures[idx].weight = weight;
    g_svm_closures[idx].N = N;
    g_svm_closures[idx].sample_weight = sample_weight;
    g_svm_closures[idx].packed_cf = uvec4(packHalf2x16(color.xy),
                                          packHalf2x16(vec2(color.z, f90_or_b.x)),
                                          packHalf2x16(f90_or_b.yz),
                                          packHalf2x16(vec2(roughness, alpha_y)));
    g_svm_closures[idx].packed_T = vk_oct_pack_unit(T);
  }
}

void svm_add_closure(uint type, vec3 weight, vec3 color, vec3 N, float roughness, float ior)
{
  svm_add_closure_ext(type,
                      VK_FRESNEL_NONE,
                      weight,
                      color,
                      vec3(1.0),
                      N,
                      vec3(0.0),
                      roughness,
                      roughness,
                      ior,
                      max(average_v3(weight), 0.0));
}

/* Setup sheen LTC closure and return layering albedo (matches bsdf_sheen.h) */
vec3 svm_setup_sheen(VkShaderData sd, vec3 weight, vec3 N, float roughness)
{
  if (reduce_max_v3(weight) <= 1e-5) {
    return vec3(0.0);
  }
  float r = clamp(roughness, 1e-3, 1.0);
  float cos_NI = dot(N, sd.wi);
  if (cos_NI <= 0.0 || params.arrays.lookup_table == 0ul || params.data_ext.tables.sheen_ltc < 0) {
    return vec3(0.0);
  }
  int off = params.data_ext.tables.sheen_ltc;
  float a = vk_lut_read_2D(cos_NI, r, off, 32, 32);
  float b = vk_lut_read_2D(cos_NI, r, off + 32 * 32, 32, 32);
  float albedo = vk_lut_read_2D(cos_NI, r, off + 2 * 32 * 32, 32, 32);
  if (abs(a) < 1e-5 || albedo < 1e-5) {
    return vec3(0.0);
  }
  vec3 T, B;
  make_orthonormals_safe_tangent(N, sd.wi, T, B);
  vec3 w_eff = weight * albedo;
  svm_add_closure_ext(
      VK_BSDF_SHEEN, VK_FRESNEL_NONE, w_eff, vec3(1.0), vec3(1.0), N, T, a, b, 1.0, average_v3(w_eff));
  return vec3(albedo);
}
#endif

/* --------------------------------------------------------------------
 * Exact Procedural Hash & Texture Helpers (Voronoi, Brick, Gradient, Magic, Math)
 */

float vk_hash_f4_to_f(vec4 k)
{
  return float(hash_uint4(floatBitsToUint(k.x),
                          floatBitsToUint(k.y),
                          floatBitsToUint(k.z),
                          floatBitsToUint(k.w))) *
         (1.0 / 4294967295.0);
}

/* Compact exact Cycles Jenkins lookup3 float[1..4] -> vec4 hash (1 loop -> tiny SPIR-V) */
vec4 vk_hash_dim_to_v4(uint dims, vec4 k)
{
  uvec4 ku = floatBitsToUint(k);
  const uint u1 = floatBitsToUint(1.0);
  const uint u2 = floatBitsToUint(2.0);
  int n = (dims == 4u) ? 4 : 3;
  vec4 out_v = vec4(0.0);
  for (int c = 0; c < n; ++c) {
    uint h = 0u;
    if (dims == 1u) {
      h = (c == 0) ? hash_uint(ku.x) : hash_uint2(ku.x, (c == 1) ? u1 : u2);
    }
    else if (dims == 2u) {
      h = (c == 0) ? hash_uint2(ku.x, ku.y) : hash_uint3(ku.x, ku.y, (c == 1) ? u1 : u2);
    }
    else if (dims == 3u) {
      h = (c == 0) ? hash_uint3(ku.x, ku.y, ku.z) :
                     hash_uint4(ku.x, ku.y, ku.z, (c == 1) ? u1 : u2);
    }
    else {
      if (c == 0) h = hash_uint4(ku.x, ku.y, ku.z, ku.w);
      else if (c == 1) h = hash_uint4(ku.w, ku.x, ku.y, ku.z);
      else if (c == 2) h = hash_uint4(ku.z, ku.w, ku.x, ku.y);
      else h = hash_uint4(ku.y, ku.z, ku.w, ku.x);
    }
    float f = float(h) * (1.0 / 4294967295.0);
    if (c == 0) out_v.x = f;
    else if (c == 1) out_v.y = f;
    else if (c == 2) out_v.z = f;
    else out_v.w = f;
  }
  return out_v;
}

/* Exact Cycles 5.0 PCG integer hashes for 2D/3D/4D Voronoi (src/util/hash.h:40-85) */
ivec2 vk_hash_pcg2d_i(ivec2 v)
{
  v = v * 1664525 + 1013904223;
  v.x += v.y * 1664525;
  v.y += v.x * 1664525;
  v = v ^ (v >> 16);
  v.x += v.y * 1664525;
  v.y += v.x * 1664525;
  return v & ivec2(0x7FFFFFFF);
}

ivec3 vk_hash_pcg3d_i(ivec3 v)
{
  v = v * 1664525 + 1013904223;
  v.x += v.y * v.z;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  v = v ^ (v >> 16);
  v.x += v.y * v.z;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  return v & ivec3(0x7FFFFFFF);
}

ivec4 vk_hash_pcg4d_i(ivec4 v)
{
  v = v * 1664525 + 1013904223;
  v.x += v.y * v.w;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  v.w += v.y * v.z;
  v = v ^ (v >> 16);
  v.x += v.y * v.w;
  v.y += v.z * v.x;
  v.z += v.x * v.y;
  v.w += v.y * v.z;
  return v & ivec4(0x7FFFFFFF);
}

void vk_voronoi_hash(uint dims, vec4 cell, out vec4 pos_h, out vec3 col_h)
{
  const float inv_pcg = 1.0 / 2147483647.0;
  pos_h = vec4(0.0);
  if (dims == 1u) {
    vec4 h = vk_hash_dim_to_v4(1u, cell);
    pos_h.x = h.x;
    col_h = h.xyz;
  }
  else if (dims == 2u) {
    ivec2 p = ivec2(cell.xy);
    pos_h.xy = vec2(vk_hash_pcg2d_i(p)) * inv_pcg;
    col_h = vec3(vk_hash_pcg3d_i(ivec3(p, 0))) * inv_pcg;
  }
  else if (dims == 3u) {
    ivec3 p = ivec3(cell.xyz);
    col_h = vec3(vk_hash_pcg3d_i(p)) * inv_pcg;
    pos_h.xyz = col_h;
  }
  else {
    ivec4 p = ivec4(cell);
    pos_h = vec4(vk_hash_pcg4d_i(p)) * inv_pcg;
    col_h = pos_h.xyz;
  }
}

float vk_voronoi_dist(vec4 a, vec4 b, uint dims, uint metric, float exponent)
{
  vec4 d = abs(a - b);
  if (dims < 4u) d.w = 0.0;
  if (dims < 3u) d.z = 0.0;
  if (dims < 2u) d.y = 0.0;
  if (metric == 0u) return length(d);
  if (metric == 1u) return d.x + d.y + d.z + d.w;
  if (metric == 2u) return max(max(d.x, d.y), max(d.z, d.w));
  float s = pow(d.x, exponent) + ((dims >= 2u) ? pow(d.y, exponent) : 0.0) +
            ((dims >= 3u) ? pow(d.z, exponent) : 0.0) + ((dims >= 4u) ? pow(d.w, exponent) : 0.0);
  return (exponent != 0.0) ? pow(s, 1.0 / exponent) : 0.0;
}

/* Compact 1D-4D Voronoi evaluation (single flattened neighbor loop -> tiny SPIR-V) */
void vk_voronoi_single(uint dims,
                       uint feature,
                       uint metric,
                       float smoothness,
                       float exponent,
                       float randomness,
                       vec4 coord,
                       out float out_dist,
                       out vec3 out_col,
                       out vec4 out_pos)
{
  vec4 cell = floor(coord);
  vec4 local = coord - cell;
  int sy = (dims >= 2u) ? 3 : 1;
  int sz = (dims >= 3u) ? 3 : 1;
  int sw = (dims >= 4u) ? 3 : 1;
  int total = 3 * sy * sz * sw;

  float d1 = 8.0;
  float d2 = 8.0;
  vec4 off1 = vec4(0.0);
  vec4 off2 = vec4(0.0);
  vec4 pos1 = vec4(0.0);
  vec4 pos2 = vec4(0.0);
  float sm_d = 0.0;
  vec3 sm_c = vec3(0.0);
  vec4 sm_p = vec4(0.0);
  bool sm_init = false;
  uint eff_metric = (feature == 3u) ? 0u : metric;

  int n_passes = (feature == 3u || feature == 4u) ? 2 : 1;
  float pass2_min = 8.0;

  for (int pass = 0; pass < n_passes; ++pass) {
    for (int idx = 0; idx < total; ++idx) {
      int t = idx;
      int kx = (t % 3) - 1; t /= 3;
      int ky = (sy > 1) ? ((t % 3) - 1) : 0; t /= sy;
      int kz = (sz > 1) ? ((t % 3) - 1) : 0; t /= sz;
      int kw = (sw > 1) ? ((t % 3) - 1) : 0;
      vec4 co = vec4(float(kx), float(ky), float(kz), float(kw));
      if (pass == 1) {
        co += off1;
        if (co == off1) continue;
      }
      vec4 hp;
      vec3 hc;
      vk_voronoi_hash(dims, cell + co, hp, hc);
      vec4 pp = co + hp * randomness;

      if (pass == 0) {
        float d = vk_voronoi_dist(pp, local, dims, eff_metric, exponent);
        if (feature == 2u) {
          vec3 pc = hc;
          if (!sm_init) {
            sm_d = d; sm_c = pc; sm_p = pp; sm_init = true;
          }
          else {
            float sm = max(smoothness, 1e-5);
            float hf = saturatef(0.5 + 0.5 * (sm_d - d) / sm);
            sm_d = mix(sm_d, d, hf) - sm * hf * (1.0 - hf);
            sm_c = mix(sm_c, pc, hf);
            sm_p = mix(sm_p, pp, hf);
          }
        }
        else if (d < d1) {
          d2 = d1; off2 = off1; pos2 = pos1;
          d1 = d; off1 = co; pos1 = pp;
        }
        else if (d < d2) {
          d2 = d; off2 = co; pos2 = pp;
        }
      }
      else if (feature == 3u) {
        vec4 to_c = pos1 - local;
        vec4 to_o = pp - local;
        vec4 diff = to_o - to_c;
        if (dims < 4u) diff.w = 0.0;
        if (dims < 3u) diff.z = 0.0;
        if (dims < 2u) diff.y = 0.0;
        float l = length(diff);
        if (l > 1e-6) {
          pass2_min = min(pass2_min, dot(0.5 * (to_c + to_o), diff / l));
        }
      }
      else {
        pass2_min = min(pass2_min, vk_voronoi_dist(pos1, pp, dims, 0u, 2.0));
      }
    }
  }

  if (feature == 2u) {
    out_dist = sm_d;
    out_col = sm_c;
    out_pos = cell + sm_p;
    return;
  }
  if (feature == 3u) {
    out_dist = pass2_min;
    out_col = vec3(0.0);
    out_pos = vec4(0.0);
    return;
  }
  vec4 best_off = (feature == 1u) ? off2 : off1;
  vec4 best_pos = (feature == 1u) ? pos2 : pos1;
  out_dist = (feature == 4u) ? (0.5 * pass2_min) : ((feature == 1u) ? d2 : d1);
  vec4 unused_hp;
  vk_voronoi_hash(dims, cell + best_off, unused_hp, out_col);
  out_pos = cell + best_pos;
}

float vk_brick_noise(uint n)
{
  n = (n + 1013u) & 0x7FFFFFFFu;
  n = (n >> 13u) ^ n;
  uint nn = (n * (n * n * 60493u + 19990303u) + 1376312589u) & 0x7FFFFFFFu;
  return 0.5 * (float(nn) / 1073741824.0);
}

vec2 vk_brick_eval(vec3 p,
                   float mortar_size,
                   float mortar_smooth,
                   float bias,
                   float brick_width,
                   float row_height,
                   float offset_amount,
                   int offset_freq,
                   float squash_amount,
                   int squash_freq)
{
  int rownum = int(floor(p.y / row_height));
  float offset = 0.0;
  if (offset_freq != 0 && squash_freq != 0) {
    brick_width *= ((rownum % squash_freq) != 0) ? 1.0 : squash_amount;
    offset = ((rownum % offset_freq) != 0) ? 0.0 : (brick_width * offset_amount);
  }
  int bricknum = int(floor((p.x + offset) / brick_width));
  float x = (p.x + offset) - brick_width * float(bricknum);
  float y = p.y - row_height * float(rownum);
  float tint = saturatef(vk_brick_noise(uint((rownum << 16) + (bricknum & 0xFFFF))) + bias);
  float min_dist = min(min(x, y), min(brick_width - x, row_height - y));
  float mortar;
  if (min_dist >= mortar_size) {
    mortar = 0.0;
  }
  else if (mortar_smooth == 0.0) {
    mortar = 1.0;
  }
  else {
    mortar = smoothstepf((1.0 - min_dist / mortar_size) / mortar_smooth);
  }
  return vec2(tint, mortar);
}

vec3 vk_magic_eval(vec3 p, float scale, int n, float distortion)
{
  float px = safe_fmod_f(p.x * scale, M_2PI_F);
  float py = safe_fmod_f(p.y * scale, M_2PI_F);
  float pz = safe_fmod_f(p.z * scale, M_2PI_F);
  float x = sin((px + py + pz) * 5.0);
  float y = cos((-px + py - pz) * 5.0);
  float z = -cos((-px - py + pz) * 5.0);
  if (n > 0) {
    x *= distortion; y *= distortion; z *= distortion;
    y = -cos(x - y + z) * distortion;
    if (n > 1) { x = cos(x - y - z) * distortion;
    if (n > 2) { z = sin(-x - y - z) * distortion;
    if (n > 3) { x = -cos(-x + y - z) * distortion;
    if (n > 4) { y = -sin(-x + y + z) * distortion;
    if (n > 5) { y = -cos(-x + y + z) * distortion;
    if (n > 6) { x = cos(x + y + z) * distortion;
    if (n > 7) { z = sin(x + y - z) * distortion;
    if (n > 8) { x = -cos(-x - y + z) * distortion;
    if (n > 9) { y = -sin(x - y + z) * distortion; }}}}}}}}}
  }
  if (distortion != 0.0) {
    float inv_d = 0.5 / distortion;
    x *= inv_d; y *= inv_d; z *= inv_d;
  }
  return vec3(0.5 - x, 0.5 - y, 0.5 - z);
}

float vk_svm_math(uint mtype, float a, float b, float c)
{
  switch (mtype) {
    case 0u: return a + b;
    case 1u: return a - b;
    case 2u: return a * b;
    case 3u: return safe_divide(a, b);
    case 4u: return sin(a);
    case 5u: return cos(a);
    case 6u: return tan(a);
    case 7u: return safe_asinf(a);
    case 8u: return safe_acosf(a);
    case 9u: return atan(a);
    case 10u: return (a < 0.0 && floor(b) != b) ? 0.0 : safe_powf(abs(a), b) * ((a < 0.0 && (int(b) & 1) != 0) ? -1.0 : 1.0);
    case 11u: return (a > 0.0 && b > 0.0 && b != 1.0) ? (log(a) / log(b)) : 0.0;
    case 12u: return min(a, b);
    case 13u: return max(a, b);
    case 14u: return floor(a + 0.5);
    case 15u: return (a < b) ? 1.0 : 0.0;
    case 16u: return (a > b) ? 1.0 : 0.0;
    case 17u: return safe_fmod_f(a, b);
    case 18u: return abs(a);
    case 19u: return atan(a, b);
    case 20u: return floor(a);
    case 21u: return ceil(a);
    case 22u: return a - floor(a);
    case 23u: return safe_sqrtf(a);
    case 24u: return (a > 0.0) ? inversesqrt(a) : 0.0;
    case 25u: return (a == 0.0) ? 0.0 : sign(a);
    case 26u: return exp(a);
    case 27u: return a * (M_PI_F / 180.0);
    case 28u: return a * (180.0 / M_PI_F);
    case 29u: return sinh(a);
    case 30u: return cosh(a);
    case 31u: return tanh(a);
    case 32u: return trunc(a);
    case 33u: return floor(safe_divide(a, b)) * b;
    case 34u: return wrap_f(a, b, c);
    case 35u: return (abs(a - b) <= max(c, 1e-5)) ? 1.0 : 0.0;
    case 36u: return a * b + c;
    case 37u: return pingpong_f(a, b);
    case 38u: {
      if (c != 0.0) {
        float h = max(c - abs(a - b), 0.0) / c;
        return min(a, b) - h * h * h * c * (1.0 / 6.0);
      }
      return min(a, b);
    }
    case 39u: {
      if (c != 0.0) {
        float h = max(c - abs(a - b), 0.0) / c;
        return max(a, b) + h * h * h * c * (1.0 / 6.0);
      }
      return max(a, b);
    }
    case 40u: return (b != 0.0) ? (a - floor(a / b) * b) : 0.0;
    default: return 0.0;
  }
}

vec3 vk_svm_mix_color(uint mtype, vec3 col1, vec3 col2, float t)
{
  float tm = 1.0 - t;
  switch (mtype) {
    case 0u: return mix(col1, col2, t);
    case 1u: return col1 + col2 * t;
    case 2u: return mix(col1, col1 * col2, t);
    case 3u: return col1 - col2 * t;
    case 4u: return vec3(1.0) - (vec3(tm) + t * (vec3(1.0) - col2)) * (vec3(1.0) - col1);
    case 5u: return vec3(
        (col2.x != 0.0) ? mix(col1.x, col1.x / col2.x, t) : col1.x,
        (col2.y != 0.0) ? mix(col1.y, col1.y / col2.y, t) : col1.y,
        (col2.z != 0.0) ? mix(col1.z, col1.z / col2.z, t) : col1.z);
    case 6u: return mix(col1, abs(col1 - col2), t);
    case 7u: return min(col1, col2 * t + col1 * tm);
    case 8u: return max(col1, col2 * t + col1 * tm);
    case 9u: {
      vec3 o;
      o.x = (col1.x < 0.5) ? (col1.x * (tm + 2.0 * t * col2.x)) : (1.0 - (tm + 2.0 * t * (1.0 - col2.x)) * (1.0 - col1.x));
      o.y = (col1.y < 0.5) ? (col1.y * (tm + 2.0 * t * col2.y)) : (1.0 - (tm + 2.0 * t * (1.0 - col2.y)) * (1.0 - col1.y));
      o.z = (col1.z < 0.5) ? (col1.z * (tm + 2.0 * t * col2.z)) : (1.0 - (tm + 2.0 * t * (1.0 - col2.z)) * (1.0 - col1.z));
      return o;
    }
    case 10u: {
      vec3 o = col1;
      vec3 d = vec3(1.0) - col2 * t;
      o.x = (col1.x != 0.0) ? ((d.x <= 0.0) ? 1.0 : min(col1.x / d.x, 1.0)) : 0.0;
      o.y = (col1.y != 0.0) ? ((d.y <= 0.0) ? 1.0 : min(col1.y / d.y, 1.0)) : 0.0;
      o.z = (col1.z != 0.0) ? ((d.z <= 0.0) ? 1.0 : min(col1.z / d.z, 1.0)) : 0.0;
      return o;
    }
    case 11u: {
      vec3 d = vec3(tm) + t * col2;
      return vec3(
          (d.x <= 0.0) ? 0.0 : max(1.0 - (1.0 - col1.x) / d.x, 0.0),
          (d.y <= 0.0) ? 0.0 : max(1.0 - (1.0 - col1.y) / d.y, 0.0),
          (d.z <= 0.0) ? 0.0 : max(1.0 - (1.0 - col1.z) / d.z, 0.0));
    }
    case 12u: {
      vec3 h1 = rgb_to_hsv(col1), h2 = rgb_to_hsv(col2);
      if (h2.y != 0.0) { h1.x = h2.x; return mix(col1, hsv_to_rgb(h1), t); }
      return col1;
    }
    case 13u: {
      vec3 h1 = rgb_to_hsv(col1), h2 = rgb_to_hsv(col2);
      if (h1.y != 0.0) { h1.y = mix(h1.y, h2.y, t); return hsv_to_rgb(h1); }
      return col1;
    }
    case 14u: {
      vec3 h1 = rgb_to_hsv(col1), h2 = rgb_to_hsv(col2);
      h1.z = mix(h1.z, h2.z, t);
      return hsv_to_rgb(h1);
    }
    case 15u: {
      vec3 h1 = rgb_to_hsv(col1), h2 = rgb_to_hsv(col2);
      if (h2.y != 0.0) { h2.z = h1.z; return mix(col1, hsv_to_rgb(h2), t); }
      return col1;
    }
    case 16u: {
      vec3 scr = vec3(1.0) - (vec3(1.0) - col1) * (vec3(1.0) - col2);
      return tm * col1 + t * ((vec3(1.0) - col1) * col2 * col1 + col1 * scr);
    }
    case 17u: return col1 + t * (2.0 * col2 - vec3(1.0));
    case 18u: return max(mix(col1, col1 + col2 - 2.0 * col1 * col2, t), vec3(0.0));
    default: return mix(col1, col2, t);
  }
}

vec4 vk_ramp_lookup_rgba(U32Buf nodes, int table_off, int table_size, float f, bool interp, bool extrap)
{
  if (table_size <= 0) return vec4(0.0);
  if ((f < 0.0 || f > 1.0) && extrap && table_size >= 2) {
    int i0 = (f < 0.0) ? 0 : (table_size - 1);
    int i1 = (f < 0.0) ? 1 : (table_size - 2);
    float df = (f < 0.0) ? -f : (f - 1.0);
    vec4 t0 = vec4(uintBitsToFloat(nodes.v[table_off + i0 * 4 + 0]),
                   uintBitsToFloat(nodes.v[table_off + i0 * 4 + 1]),
                   uintBitsToFloat(nodes.v[table_off + i0 * 4 + 2]),
                   uintBitsToFloat(nodes.v[table_off + i0 * 4 + 3]));
    vec4 t1 = vec4(uintBitsToFloat(nodes.v[table_off + i1 * 4 + 0]),
                   uintBitsToFloat(nodes.v[table_off + i1 * 4 + 1]),
                   uintBitsToFloat(nodes.v[table_off + i1 * 4 + 2]),
                   uintBitsToFloat(nodes.v[table_off + i1 * 4 + 3]));
    return t0 + (t0 - t1) * (df * float(table_size - 1));
  }
  float ff = saturatef(f) * float(table_size - 1);
  int i = clamp(int(ff), 0, table_size - 1);
  float t = ff - float(i);
  vec4 r = vec4(uintBitsToFloat(nodes.v[table_off + i * 4 + 0]),
                uintBitsToFloat(nodes.v[table_off + i * 4 + 1]),
                uintBitsToFloat(nodes.v[table_off + i * 4 + 2]),
                uintBitsToFloat(nodes.v[table_off + i * 4 + 3]));
  if (interp && t > 0.0 && i + 1 < table_size) {
    int ni = i + 1;
    vec4 rn = vec4(uintBitsToFloat(nodes.v[table_off + ni * 4 + 0]),
                   uintBitsToFloat(nodes.v[table_off + ni * 4 + 1]),
                   uintBitsToFloat(nodes.v[table_off + ni * 4 + 2]),
                   uintBitsToFloat(nodes.v[table_off + ni * 4 + 3]));
    r = mix(r, rn, t);
  }
  return r;
}

float vk_ramp_lookup_f(U32Buf nodes, int table_off, int table_size, float f, bool extrap)
{
  if (table_size <= 0) return 0.0;
  if ((f < 0.0 || f > 1.0) && extrap && table_size >= 2) {
    int i0 = (f < 0.0) ? 0 : (table_size - 1);
    int i1 = (f < 0.0) ? 1 : (table_size - 2);
    float df = (f < 0.0) ? -f : (f - 1.0);
    float t0 = uintBitsToFloat(nodes.v[table_off + i0]);
    float t1 = uintBitsToFloat(nodes.v[table_off + i1]);
    return t0 + (t0 - t1) * (df * float(table_size - 1));
  }
  float ff = saturatef(f) * float(table_size - 1);
  int i = clamp(int(ff), 0, table_size - 1);
  float t = ff - float(i);
  float r = uintBitsToFloat(nodes.v[table_off + i]);
  if (t > 0.0 && i + 1 < table_size) {
    r = mix(r, uintBitsToFloat(nodes.v[table_off + i + 1]), t);
  }
  return r;
}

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

  for (int iter = 0; iter < 4096; ++iter) {
    uint node_type = nodes.v[offset++];

    switch (node_type) {
    case NODE_END:
      return;
    case NODE_AOV_START: {
      if (g_svm_aov_pixel_base == 0ul ||
          (path_flag & PATH_RAY_TRANSPARENT_BACKGROUND) == 0u ||
          (path_flag & PATH_RAY_SINGLE_PASS_DONE) != 0u)
      {
        return;
      }
      break;
    }
    case NODE_AOV_COLOR: {
      int aov_offset = int(nodes.v[offset + 0]);
      vec3 val = svm_load_in_v3(nodes, offset + 1);
      offset += 4;
      int pass_aov = params.data_ext.film.pass_aov_color;
      if (g_svm_aov_pixel_base != 0ul && pass_aov != PASS_UNUSED) {
        F32Buf buf = F32Buf(g_svm_aov_pixel_base + uint64_t(pass_aov + aov_offset) * 4ul);
        if (val.x != 0.0) atomicAdd(buf.v[0], val.x);
        if (val.y != 0.0) atomicAdd(buf.v[1], val.y);
        if (val.z != 0.0) atomicAdd(buf.v[2], val.z);
        atomicAdd(buf.v[3], 1.0);
      }
      break;
    }
    case NODE_AOV_VALUE: {
      int aov_offset = int(nodes.v[offset + 0]);
      float val = svm_load_in_f(nodes.v[offset + 1]);
      offset += 2;
      int pass_aov = params.data_ext.film.pass_aov_value;
      if (g_svm_aov_pixel_base != 0ul && pass_aov != PASS_UNUSED && val != 0.0) {
        atomicAdd(F32Buf(g_svm_aov_pixel_base + uint64_t(pass_aov + aov_offset) * 4ul).v[0], val);
      }
      break;
    }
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
      if ((SPEC_SVM_FEATURES & SVM_FEAT_TRANSPARENT) != 0u) {
        float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
        if (mw > 0.0) {
          g_svm_has_holdout = true;
        }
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
      if (ctype == CLOSURE_BSDF_TRANSPARENT_ID && (SPEC_SVM_FEATURES & SVM_FEAT_TRANSPARENT) != 0u) {
        float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
        if (mw > 0.0) {
          g_svm_transparent_weight += max(closure_weight * mw, vec3(0.0));
        }
      }
      else if (ctype == CLOSURE_BSDF_PRINCIPLED_ID && (SPEC_SVM_FEATURES & SVM_FEAT_PRINCIPLED) != 0u) {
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
#elif defined(SVM_ONLY_REFRACTIVE_BSDF)
      float mw = (mw_off == SVM_STACK_INVALID) ? 1.0 : svm_stack_get(mw_off);
      if (ctype == CLOSURE_BSDF_MICROFACET_GGX_GLASS_ID ||
          ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID ||
          ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID)
      {
        vec3 col = max(svm_load_in_v3(nodes, offset + 0), vec3(0.0));
        float rough = sqr(saturatef(svm_load_in_f(nodes.v[offset + 3])));
        float aniso = clamp(svm_load_in_f(nodes.v[offset + 4]), -0.99, 0.99);
        float rot = svm_load_in_f(nodes.v[offset + 5]);
        float ior_in = max(svm_load_in_f(nodes.v[offset + 6]), 1e-5);
        uint u9 = nodes.v[offset + 9];
        uint n_off = u9 & 0xFFu;
        uint t_off = (u9 >> 8u) & 0xFFu;
        offset += 10;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          N = maybe_ensure_valid_specular_reflection(sd, N);
          vec3 T = vec3(0.0);
          float ax = rough;
          float ay = rough;
          if (t_off != SVM_STACK_INVALID && abs(aniso) > 1e-4) {
            T = svm_stack_get3(t_off);
            if (rot != 0.0) {
              T = rotate_around_axis(T, N, rot * M_2PI_F);
            }
            if (aniso < 0.0) {
              ax = rough / (1.0 + aniso);
              ay = rough * (1.0 + aniso);
            }
            else {
              ax = rough * (1.0 - aniso);
              ay = rough / (1.0 - aniso);
            }
          }
          float eta = sd.backfacing ? (1.0 / ior_in) : ior_in;
          uint btype = (ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID) ?
                           VK_BSDF_GLASS_BECKMANN :
                           VK_BSDF_GLASS_GGX;
          vec3 w_eff = max(closure_weight * mw, vec3(0.0));
          if (ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID) {
            w_eff *= vk_ggx_multiscatter_scale(true, ax, ay, eta, dot(sd.wi, N), col);
          }
          svm_add_closure_ext(btype,
                              VK_FRESNEL_DIELECTRIC,
                              w_eff,
                              col,
                              vec3(1.0),
                              N,
                              T,
                              ax,
                              ay,
                              eta,
                              average_v3(w_eff));
        }
      }
      else if (ctype == CLOSURE_BSDF_MICROFACET_GGX_REFRACTION_ID ||
               ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_REFRACTION_ID)
      {
        float alpha = sqr(saturatef(svm_load_in_f(nodes.v[offset + 0])));
        float ior_in = max(svm_load_in_f(nodes.v[offset + 1]), 1e-5);
        uint n_off = nodes.v[offset + 2] & 0xFFu;
        offset += 3;
        if (mw > 0.0) {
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
      else if (ctype == CLOSURE_BSDF_PRINCIPLED_ID && (SPEC_SVM_FEATURES & SVM_FEAT_PRINCIPLED) != 0u)
      {
        uint dist = nodes.v[offset + 0];
        float ior_in = max(svm_load_in_f(nodes.v[offset + 1]), 1e-5);
        float rough = saturatef(svm_load_in_f(nodes.v[offset + 2]));
        float metallic = saturatef(svm_load_in_f(nodes.v[offset + 5]));
        float trans_w = saturatef(svm_load_in_f(nodes.v[offset + 6]));
        vec3 base_col = max(svm_load_in_v3(nodes, offset + 8), vec3(0.0));
        vec3 clamped_base = min(base_col, vec3(1.0));
        float opacity = saturatef(svm_load_in_f(nodes.v[offset + 11]));
        uint u13 = nodes.v[offset + 13];
        uint n_off = u13 & 0xFFu;
        uint t_off = (u13 >> 8u) & 0xFFu;
        vec3 spec_tint = max(svm_load_in_v3(nodes, offset + 14), vec3(0.0));
        float aniso = saturatef(svm_load_in_f(nodes.v[offset + 18]));
        float aniso_rot = svm_load_in_f(nodes.v[offset + 19]);
        offset += 46;
        if (mw > 0.0 && trans_w > 1e-5) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          vec3 N_spec = maybe_ensure_valid_specular_reflection(sd, N);
          bool is_multiggx = (dist == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID);
          float ax = sqr(rough);
          float ay = sqr(rough);
          vec3 T = vec3(0.0);
          if (aniso > 0.0 && t_off != SVM_STACK_INVALID) {
            T = svm_stack_get3(t_off);
            float aspect = sqrt(1.0 - aniso * 0.9);
            ax /= aspect;
            ay *= aspect;
            if (aniso_rot != 0.0) {
              T = rotate_around_axis(T, N, aniso_rot * M_2PI_F);
            }
          }
          float eta = sd.backfacing ? (1.0 / ior_in) : ior_in;
          vec3 tw_eff = vec3(mw * opacity * (1.0 - metallic) * trans_w);
          vec3 trans_tint = sqrt(clamped_base);
          vec3 f0_t = clamp(vec3(F0_from_ior(ior_in)) * spec_tint, vec3(0.0), vec3(1.0));
          if (is_multiggx) {
            tw_eff *= vk_ggx_multiscatter_scale(
                true, ax, ay, eta, max(dot(sd.wi, N_spec), 0.0), trans_tint);
          }
          svm_add_closure_ext(VK_BSDF_GLASS_GGX,
                              VK_FRESNEL_GEN_SCHLICK,
                              tw_eff,
                              f0_t,
                              trans_tint,
                              N_spec,
                              T,
                              ax,
                              ay,
                              eta,
                              average_v3(tw_eff) * max(average_v3(trans_tint), 0.1));
        }
      }
      else {
        offset += svm_bsdf_payload_uints(ctype);
      }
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
      else if ((SPEC_SVM_FEATURES & SVM_FEAT_GLOSSY_GLASS) != 0u &&
               (ctype == CLOSURE_BSDF_MICROFACET_GGX_ID ||
                ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_ID ||
                ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_ID ||
                ctype == CLOSURE_BSDF_ASHIKHMIN_SHIRLEY_ID))
      {
        vec3 col = max(svm_load_in_v3(nodes, offset + 0), vec3(0.0));
        float rough = sqr(saturatef(svm_load_in_f(nodes.v[offset + 3])));
        float aniso = clamp(svm_load_in_f(nodes.v[offset + 4]), -0.99, 0.99);
        float rot = svm_load_in_f(nodes.v[offset + 5]);
        uint u6 = nodes.v[offset + 6];
        uint n_off = u6 & 0xFFu;
        uint t_off = (u6 >> 8u) & 0xFFu;
        offset += 7;
        if (mw > 0.0 && reflective_caustics) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          N = maybe_ensure_valid_specular_reflection(sd, N);
          vec3 T = vec3(0.0);
          float ax = rough;
          float ay = rough;
          if (t_off != SVM_STACK_INVALID && abs(aniso) > 1e-4) {
            T = svm_stack_get3(t_off);
            if (rot != 0.0) {
              T = rotate_around_axis(T, N, rot * M_2PI_F);
            }
            if (aniso < 0.0) {
              ax = rough / (1.0 + aniso);
              ay = rough * (1.0 + aniso);
            }
            else {
              ax = rough * (1.0 - aniso);
              ay = rough / (1.0 - aniso);
            }
          }
          uint btype = (ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_ID) ? VK_BSDF_GLOSSY_BECKMANN :
                                                                        VK_BSDF_GLOSSY_GGX;
          vec3 w_eff = max(closure_weight * mw, vec3(0.0));
          if (ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_ID) {
            w_eff *= vk_ggx_multiscatter_scale(false, ax, ay, 1.0, dot(sd.wi, N), col);
          }
          svm_add_closure_ext(
              btype, VK_FRESNEL_NONE, w_eff, col, vec3(1.0), N, T, ax, ay, 1.0, average_v3(w_eff));
        }
      }
      else if ((SPEC_SVM_FEATURES & SVM_FEAT_GLOSSY_GLASS) != 0u &&
               (ctype == CLOSURE_BSDF_MICROFACET_GGX_GLASS_ID ||
                ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID ||
                ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID))
      {
        vec3 col = max(svm_load_in_v3(nodes, offset + 0), vec3(0.0));
        float rough = sqr(saturatef(svm_load_in_f(nodes.v[offset + 3])));
        float aniso = clamp(svm_load_in_f(nodes.v[offset + 4]), -0.99, 0.99);
        float rot = svm_load_in_f(nodes.v[offset + 5]);
        float ior_in = max(svm_load_in_f(nodes.v[offset + 6]), 1e-5);
        uint u9 = nodes.v[offset + 9];
        uint n_off = u9 & 0xFFu;
        uint t_off = (u9 >> 8u) & 0xFFu;
        offset += 10;
        if (mw > 0.0 && (reflective_caustics || refractive_caustics)) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          N = maybe_ensure_valid_specular_reflection(sd, N);
          vec3 T = vec3(0.0);
          float ax = rough;
          float ay = rough;
          if (t_off != SVM_STACK_INVALID && abs(aniso) > 1e-4) {
            T = svm_stack_get3(t_off);
            if (rot != 0.0) {
              T = rotate_around_axis(T, N, rot * M_2PI_F);
            }
            if (aniso < 0.0) {
              ax = rough / (1.0 + aniso);
              ay = rough * (1.0 + aniso);
            }
            else {
              ax = rough * (1.0 - aniso);
              ay = rough / (1.0 - aniso);
            }
          }
          float eta = sd.backfacing ? (1.0 / ior_in) : ior_in;
          uint btype = (ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID) ?
                           VK_BSDF_GLASS_BECKMANN :
                           VK_BSDF_GLASS_GGX;
          vec3 w_eff = max(closure_weight * mw, vec3(0.0));
          if (ctype == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID) {
            w_eff *= vk_ggx_multiscatter_scale(true, ax, ay, eta, dot(sd.wi, N), col);
          }
          svm_add_closure_ext(btype,
                              VK_FRESNEL_DIELECTRIC,
                              w_eff,
                              col,
                              vec3(1.0),
                              N,
                              T,
                              ax,
                              ay,
                              eta,
                              average_v3(w_eff));
        }
      }
      else if ((SPEC_SVM_FEATURES & SVM_FEAT_GLOSSY_GLASS) != 0u &&
               (ctype == CLOSURE_BSDF_MICROFACET_GGX_REFRACTION_ID ||
                ctype == CLOSURE_BSDF_MICROFACET_BECKMANN_REFRACTION_ID))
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
      else if ((SPEC_SVM_FEATURES & SVM_FEAT_TRANSPARENT) != 0u &&
               ctype == CLOSURE_BSDF_TRANSPARENT_ID) {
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
      else if ((SPEC_SVM_FEATURES & SVM_FEAT_GLOSSY_GLASS) != 0u &&
               (ctype == CLOSURE_BSDF_SHEEN_ID || ctype == CLOSURE_BSDF_ASHIKHMIN_VELVET_ID)) {
        float rough = saturatef(svm_load_in_f(nodes.v[offset + 0]));
        uint n_off = nodes.v[offset + 1] & 0xFFu;
        offset += 2;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          svm_setup_sheen(sd, max(closure_weight * mw, vec3(0.0)), N, rough);
        }
      }
      else if ((SPEC_SVM_FEATURES & SVM_FEAT_SSS) != 0u &&
               (ctype == CLOSURE_BSSRDF_BURLEY_ID || ctype == CLOSURE_BSSRDF_RANDOM_WALK_ID ||
                ctype == CLOSURE_BSSRDF_RANDOM_WALK_LEGACY_ID ||
                ctype == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID))
      {
        vec3 rad = max(svm_load_in_v3(nodes, offset + 0), vec3(0.0));
        float scale = max(svm_load_in_f(nodes.v[offset + 3]), 0.0);
        float ior_in = clamp(svm_load_in_f(nodes.v[offset + 4]), 1.01, 3.8);
        float aniso = clamp(svm_load_in_f(nodes.v[offset + 5]), -0.9, 0.9);
        float rough = saturatef(svm_load_in_f(nodes.v[offset + 6]));
        uint n_off = nodes.v[offset + 7] & 0xFFu;
        offset += 8;
        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          vec3 w_sss = max(closure_weight * mw, vec3(0.0));
          vec3 eff_rad = rad * scale;
          if (reduce_max_v3(eff_rad) <= 1e-6 || (path_flag & PATH_RAY_DIFFUSE_ANCESTOR) != 0u) {
            svm_add_closure(VK_BSDF_DIFFUSE, w_sss, clamp(w_sss, vec3(0.0), vec3(1.0)), N, 0.0, 1.0);
          }
          else {
            vec3 alb = clamp(closure_weight, vec3(1e-4), vec3(1.0));
            float enc_aniso = (ctype == CLOSURE_BSSRDF_RANDOM_WALK_ID ||
                               ctype == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID) ?
                                  aniso :
                                  (aniso + 2.0);
            svm_add_closure_ext(VK_BSDF_BSSRDF,
                                ctype,
                                w_sss,
                                alb,
                                eff_rad,
                                maybe_ensure_valid_specular_reflection(sd, N),
                                vec3(0.0),
                                sqr(rough),
                                enc_aniso,
                                ior_in,
                                average_v3(w_sss));
          }
        }
      }
      else if ((SPEC_SVM_FEATURES & SVM_FEAT_PRINCIPLED) != 0u &&
               ctype == CLOSURE_BSDF_PRINCIPLED_ID)
      {
        /* Exact Principled BSDF v2 layering (matches src/kernel/svm/closure.h:100-460) */
        uint dist = nodes.v[offset + 0];
        float ior_in = max(svm_load_in_f(nodes.v[offset + 1]), 1e-5);
        float rough = saturatef(svm_load_in_f(nodes.v[offset + 2]));
        float sheen_w = max(svm_load_in_f(nodes.v[offset + 3]), 0.0);
        float coat_w = max(svm_load_in_f(nodes.v[offset + 4]), 0.0);
        float metallic = saturatef(svm_load_in_f(nodes.v[offset + 5]));
        float trans_w = saturatef(svm_load_in_f(nodes.v[offset + 6]));
        float sss_w = saturatef(svm_load_in_f(nodes.v[offset + 7]));
        vec3 base_col = max(svm_load_in_v3(nodes, offset + 8), vec3(0.0));
        vec3 clamped_base = min(base_col, vec3(1.0));
        float opacity = saturatef(svm_load_in_f(nodes.v[offset + 11]));
        float diff_rough = saturatef(svm_load_in_f(nodes.v[offset + 12]));
        uint u13 = nodes.v[offset + 13];
        uint n_off = u13 & 0xFFu;
        uint t_off = (u13 >> 8u) & 0xFFu;
        uint cn_off = (u13 >> 16u) & 0xFFu;
        vec3 spec_tint = max(svm_load_in_v3(nodes, offset + 14), vec3(0.0));
        float spec_ior_lvl = max(svm_load_in_f(nodes.v[offset + 17]), 0.0);
        float aniso = saturatef(svm_load_in_f(nodes.v[offset + 18]));
        float aniso_rot = svm_load_in_f(nodes.v[offset + 19]);
        vec3 emit_col = svm_load_in_v3(nodes, offset + 22);
        float emit_str = svm_load_in_f(nodes.v[offset + 25]);
        vec3 sheen_tint = max(svm_load_in_v3(nodes, offset + 26), vec3(0.0));
        float sheen_rough = saturatef(svm_load_in_f(nodes.v[offset + 29]));
        vec3 coat_tint = max(svm_load_in_v3(nodes, offset + 30), vec3(0.0));
        float coat_rough = saturatef(svm_load_in_f(nodes.v[offset + 33]));
        float coat_ior = max(svm_load_in_f(nodes.v[offset + 34]), 1.0);
        uint sss_method = nodes.v[offset + 35];
        vec3 sss_rad = max(svm_load_in_v3(nodes, offset + 36), vec3(0.0));
        float sss_scale = max(svm_load_in_f(nodes.v[offset + 39]), 0.0);
        float sss_ior = svm_load_in_f(nodes.v[offset + 40]);
        float sss_aniso = clamp(svm_load_in_f(nodes.v[offset + 41]), -0.9, 0.9);
        offset += 46;

        if (mw > 0.0) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          vec3 N_spec = maybe_ensure_valid_specular_reflection(sd, N);
          bool is_multiggx = (dist == CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID);

          vec3 weight = vec3(mw);

          /* 1. Transparency */
          if (opacity < 1.0) {
            vec3 tw = weight * (1.0 - opacity);
            g_svm_transparent_weight += tw;
            svm_add_closure(VK_BSDF_TRANSPARENT, tw, tw, N, 0.0, 1.0);
            weight *= opacity;
          }

          /* 2. Sheen (Zeltner LTC) */
          vec3 coat_N = (cn_off == SVM_STACK_INVALID) ? N : safe_normalize(svm_stack_get3(cn_off));
          if (is_zero_v3(coat_N)) coat_N = sd.N;
          if (sheen_w > 1e-5) {
            vec3 sheen_N = safe_normalize(mix(N, coat_N, saturatef(coat_w)));
            vec3 sheen_color_w = sheen_w * sheen_tint;
            vec3 sheen_alb = svm_setup_sheen(sd, sheen_color_w * weight, sheen_N, sheen_rough);
            float sheen_layer = min(reduce_max_v3(sheen_color_w * sheen_alb), 1.0);
            weight *= max(1.0 - sheen_layer, 0.0);
          }

          /* 3. Clearcoat */
          if (coat_w > 1e-5) {
            vec3 coat_Ns = maybe_ensure_valid_specular_reflection(sd, coat_N);
            float coat_a = sqr(coat_rough);
            float cos_NI_c = max(dot(sd.wi, coat_Ns), 0.0);
            float coat_s = vk_ggx_gen_schlick_s(coat_a, coat_a, cos_NI_c, coat_ior, true);
            float coat_F = mix(F0_from_ior(coat_ior), 1.0, coat_s);
            vec3 coat_cw = coat_w * weight;
            if (reflective_caustics && coat_ior > 1.0) {
              vec3 c_scale = vk_ggx_multiscatter_scale(
                  false, coat_a, coat_a, coat_ior, cos_NI_c, vec3(fresnel_dielectric_Fss(coat_ior)));
              vec3 cw_eff = coat_cw * c_scale;
              svm_add_closure_ext(VK_BSDF_GLOSSY_GGX,
                                  VK_FRESNEL_DIELECTRIC,
                                  cw_eff,
                                  vec3(1.0),
                                  vec3(1.0),
                                  coat_Ns,
                                  vec3(0.0),
                                  coat_a,
                                  coat_a,
                                  coat_ior,
                                  average_v3(cw_eff) * coat_F);
            }
            float coat_alb = min(coat_w * coat_F, 1.0);
            weight *= max(1.0 - coat_alb, 0.0);
            if (coat_tint != vec3(1.0)) {
              float c_cos = max(dot(sd.wi, coat_Ns), 1e-4);
              float coat_neta = 1.0 / coat_ior;
              float cos_t = safe_sqrtf(1.0 - coat_neta * coat_neta * (1.0 - c_cos * c_cos));
              vec3 tint_att = pow(max(coat_tint, vec3(1e-5)), vec3(1.0 / max(cos_t, 1e-4)));
              weight *= mix(vec3(1.0), tint_att, saturatef(coat_w));
            }
          }

          /* 4. Emission (attenuated by sheen & coat) */
          if (emit_str > 0.0) {
            g_svm_emission += emit_col * emit_str * weight;
          }

          /* Anisotropic roughness & tangent */
          float ax = sqr(rough);
          float ay = sqr(rough);
          vec3 T = vec3(0.0);
          if (aniso > 0.0 && t_off != SVM_STACK_INVALID) {
            T = svm_stack_get3(t_off);
            float aspect = sqrt(1.0 - aniso * 0.9);
            ax /= aspect;
            ay *= aspect;
            if (aniso_rot != 0.0) {
              T = rotate_around_axis(T, N, aniso_rot * M_2PI_F);
            }
          }

          /* 5. Metallic (F82-Tint + Multi-GGX) */
          if (metallic > 1e-5) {
            if (reflective_caustics) {
              vec3 f0_m = clamped_base;
              vec3 f82_m = min(spec_tint, vec3(1.0));
              vec3 b_m = (f82_m == vec3(1.0)) ? vec3(0.0) : fresnel_f82tint_B(f0_m, f82_m);
              float cos_NI = max(dot(sd.wi, N_spec), 0.0);
              vec3 mw_eff = metallic * weight;
              if (is_multiggx) {
                mw_eff *= vk_ggx_multiscatter_scale(
                    false, ax, ay, 1.0, cos_NI, fresnel_f82_Fss(f0_m, b_m));
              }
              float s_m = vk_ggx_gen_schlick_s(ax, ay, cos_NI, 1.0, false);
              float alb_m = average_v3(mix(f0_m, vec3(1.0), s_m));
              svm_add_closure_ext(VK_BSDF_GLOSSY_GGX,
                                  VK_FRESNEL_F82,
                                  mw_eff,
                                  f0_m,
                                  b_m,
                                  N_spec,
                                  T,
                                  ax,
                                  ay,
                                  1.0,
                                  average_v3(mw_eff) * alb_m);
            }
            weight *= (1.0 - metallic);
          }

          /* 6. Transmission (Generalized Schlick Glass + Multi-GGX) */
          if (trans_w > 1e-5) {
            if (reflective_caustics || refractive_caustics) {
              float eta = sd.backfacing ? (1.0 / ior_in) : ior_in;
              vec3 tw_eff = trans_w * weight;
              vec3 trans_tint = sqrt(clamped_base);
              vec3 f0_t = clamp(vec3(F0_from_ior(ior_in)) * spec_tint, vec3(0.0), vec3(1.0));
              if (is_multiggx) {
                tw_eff *= vk_ggx_multiscatter_scale(
                    true, ax, ay, eta, max(dot(sd.wi, N_spec), 0.0), trans_tint);
              }
              svm_add_closure_ext(VK_BSDF_GLASS_GGX,
                                  VK_FRESNEL_GEN_SCHLICK,
                                  tw_eff,
                                  f0_t,
                                  trans_tint,
                                  N_spec,
                                  T,
                                  ax,
                                  ay,
                                  eta,
                                  average_v3(tw_eff) * max(average_v3(trans_tint), 0.1));
            }
            weight *= (1.0 - trans_w);
          }

          /* 7. Dielectric Specular (Generalized Schlick + specular_ior_level + Multi-GGX) */
          float eta_s = ior_in;
          float f0_s = F0_from_ior(eta_s);
          if (spec_ior_lvl != 0.5) {
            f0_s *= 2.0 * spec_ior_lvl;
            eta_s = ior_from_F0(f0_s);
            if (ior_in < 1.0) {
              eta_s = 1.0 / eta_s;
            }
          }
          if (reflective_caustics && abs(eta_s - 1.0) > 1e-5) {
            vec3 f0_col = clamp(f0_s * spec_tint, vec3(0.0), vec3(1.0));
            float cos_NI = max(dot(sd.wi, N_spec), 0.0);
            float s_lut = vk_ggx_gen_schlick_s(ax, ay, cos_NI, eta_s, true);
            vec3 spec_alb = mix(f0_col, vec3(1.0), s_lut);
            vec3 sw_eff = weight;
            if (is_multiggx) {
              float F0_e = F0_from_ior(eta_s);
              float s_fss = saturatef(inverse_lerp(F0_e, 1.0, fresnel_dielectric_Fss(eta_s)));
              vec3 Fss = mix(f0_col, vec3(1.0), s_fss);
              sw_eff *= vk_ggx_multiscatter_scale(false, ax, ay, eta_s, cos_NI, Fss);
            }
            svm_add_closure_ext(VK_BSDF_GLOSSY_GGX,
                                VK_FRESNEL_GEN_SCHLICK,
                                sw_eff,
                                f0_col,
                                vec3(1.0),
                                N_spec,
                                T,
                                ax,
                                ay,
                                eta_s,
                                average_v3(sw_eff) * average_v3(spec_alb));
            float layer_alb = reduce_max_v3(spec_alb);
            weight *= max(1.0 - layer_alb, 0.0);
          }

          /* 8. Subsurface / Diffuse / Oren-Nayar base */
          if (sss_w > 1e-5 && reduce_max_v3(weight) > 1e-5) {
            vec3 eff_rad = sss_rad * sss_scale;
            vec3 sss_cw = clamped_base * (sss_w * weight);
            if (reduce_max_v3(eff_rad) > 1e-6 && (path_flag & PATH_RAY_DIFFUSE_ANCESTOR) == 0u) {
              float use_ior = clamp(
                  (sss_method == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID) ? sss_ior : eta_s, 1.01, 3.8);
              float enc_aniso = (sss_method == CLOSURE_BSSRDF_RANDOM_WALK_ID ||
                                 sss_method == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID) ?
                                    sss_aniso :
                                    (sss_aniso + 2.0);
              svm_add_closure_ext(VK_BSDF_BSSRDF,
                                  sss_method,
                                  sss_cw,
                                  clamped_base,
                                  eff_rad,
                                  N_spec,
                                  vec3(0.0),
                                  sqr(rough),
                                  enc_aniso,
                                  use_ior,
                                  average_v3(sss_cw));
            }
            else {
              uint dbtype = (diff_rough < 1e-5) ? VK_BSDF_DIFFUSE : VK_BSDF_OREN_NAYAR;
              svm_add_closure(dbtype, sss_cw, clamped_base, N, diff_rough, 1.0);
            }
            weight *= (1.0 - sss_w);
          }
          if (reduce_max_v3(weight) > 1e-5) {
            uint dbtype = (diff_rough < 1e-5) ? VK_BSDF_DIFFUSE : VK_BSDF_OREN_NAYAR;
            svm_add_closure(dbtype, clamped_base * weight, clamped_base, N, diff_rough, 1.0);
          }
        }
      }
      else if ((SPEC_SVM_FEATURES & SVM_FEAT_GLOSSY_GLASS) != 0u &&
               (ctype == CLOSURE_BSDF_PHYSICAL_CONDUCTOR || ctype == CLOSURE_BSDF_F82_CONDUCTOR)) {
        vec3 base_or_ior = clamp(svm_load_in_v3(nodes, offset + 1), vec3(0.0), vec3(1.0));
        vec3 edge_or_k = clamp(svm_load_in_v3(nodes, offset + 4), vec3(0.0), vec3(1.0));
        float rough = sqr(saturatef(svm_load_in_f(nodes.v[offset + 7])));
        uint u12 = nodes.v[offset + 12];
        uint n_off = u12 & 0xFFu;
        offset += 13;
        if (mw > 0.0 && reflective_caustics) {
          vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
          if (is_zero_v3(N)) N = sd.N;
          vec3 N_spec = maybe_ensure_valid_specular_reflection(sd, N);
          vec3 b_m = (ctype == CLOSURE_BSDF_F82_CONDUCTOR) ?
                         fresnel_f82tint_B(base_or_ior, edge_or_k) :
                         vec3(0.0);
          vec3 mw_eff = vec3(mw) * vk_ggx_multiscatter_scale(
                                       false,
                                       rough,
                                       rough,
                                       1.0,
                                       max(dot(sd.wi, N_spec), 0.0),
                                       fresnel_f82_Fss(base_or_ior, b_m));
          svm_add_closure_ext(VK_BSDF_GLOSSY_GGX,
                              VK_FRESNEL_F82,
                              mw_eff,
                              base_or_ior,
                              b_m,
                              N_spec,
                              vec3(0.0),
                              rough,
                              rough,
                              1.0,
                              average_v3(mw_eff));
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
      else if (gtype == 2u) {
        /* Exact primitive_tangent (src/kernel/geom/primitive.h:163-177) */
        vec3 gen = vec3(0.0);
        if (!find_triangle_attribute(sd.object, sd.prim, sd.u, sd.v, ATTR_STD_GENERATED, gen)) {
          gen = object_inverse_pos(sd.object, sd.P);
        }
        vec3 tang = vec3(-(gen.y - 0.5), gen.x - 0.5, 0.0);
        tang = object_forward_norm(sd.object, tang);
        vec3 c = cross(tang, sd.N);
        if (dot(c, c) > 1e-12) {
          data = cross(sd.N, normalize(c));
        }
        else {
          vec3 T, B;
          make_orthonormals(sd.N, T, B);
          data = T;
        }
      }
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

      vec4 aval;
      uint atype;
      bool found = find_triangle_attribute_ex(sd.object, sd.prim, su, sv, attr_id, aval, atype);
      if (!found) {
        if (attr_id == ATTR_STD_GENERATED) {
          aval = vec4(object_inverse_pos(sd.object, P_eval), 1.0);
        }
        else {
          aval = vec4(missing, missing_a);
        }
        atype = NODE_ATTR_FLOAT3;
      }
      if (out_type == NODE_ATTR_OUTPUT_FLOAT3) {
        svm_stack_set3(out_off, aval.xyz);
      }
      else if (out_type == NODE_ATTR_OUTPUT_FLOAT_ALPHA) {
        svm_stack_set(out_off, aval.w);
      }
      else if (atype == NODE_ATTR_FLOAT2) {
        svm_stack_set(out_off, aval.x);
      }
      else {
        svm_stack_set(out_off, average_v3(aval.xyz));
      }
      break;
    }
    case NODE_TEX_CHECKER: {
      if ((SPEC_SVM_FEATURES & SVM_FEAT_NOISE_PROCEDURAL) == 0u) {
        offset += 8;
        break;
      }
      vec3 col1 = svm_load_in_v3(nodes, offset + 0);
      vec3 col2 = svm_load_in_v3(nodes, offset + 3);
      float scale = svm_load_in_f(nodes.v[offset + 6]);
      uint u7 = nodes.v[offset + 7];
      uint co_off = u7 & 0xFFu;
      uint col_off = (u7 >> 8u) & 0xFFu;
      uint fac_off = (u7 >> 16u) & 0xFFu;
      offset += 8;

      vec3 co = (co_off < SPEC_SVM_STACK_SIZE) ? svm_stack_get3(co_off) : sd.P;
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
      if ((SPEC_SVM_FEATURES & SVM_FEAT_NOISE_PROCEDURAL) == 0u) {
        offset += 12;
        break;
      }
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

      vec3 v_in = (vec_off < SPEC_SVM_STACK_SIZE) ? svm_stack_get3(vec_off) : sd.P;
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
      if ((SPEC_SVM_FEATURES & SVM_FEAT_NOISE_PROCEDURAL) == 0u) {
        offset += 11;
        break;
      }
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

      vec3 co = (co_off < SPEC_SVM_STACK_SIZE) ? svm_stack_get3(co_off) : sd.P;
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
      if ((SPEC_SVM_FEATURES & SVM_FEAT_IMAGE_TEX) == 0u) {
        offset += 7;
        break;
      }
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
      vec3 co = (co_off < SPEC_SVM_STACK_SIZE) ?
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
#ifdef SVM_NO_SKY
      offset += (sky_type == 0u || sky_type == 1u) ? 32 : 12;
      break;
#else
      if ((SPEC_SVM_FEATURES & SVM_FEAT_SKY) == 0u) {
        offset += (sky_type == 0u || sky_type == 1u) ? 32 : 12;
        break;
      }

      vec3 dir = (dir_off < SPEC_SVM_STACK_SIZE) ? safe_normalize(svm_stack_get3(dir_off)) : sd.P;
      if (sky_type == 0u || sky_type == 1u) {
        float sunphi = uintBitsToFloat(nodes.v[offset + 0]);
        float suntheta = uintBitsToFloat(nodes.v[offset + 1]);
        float rad_x = uintBitsToFloat(nodes.v[offset + 2]);
        float rad_y = uintBitsToFloat(nodes.v[offset + 3]);
        float rad_z = uintBitsToFloat(nodes.v[offset + 4]);
        vec2 sph = direction_to_spherical(dir);
        float theta = sph.x;
        float phi = -sph.y + M_PI_2_F;
        float gamma = sky_angle_between(theta, phi, suntheta, sunphi);
        theta = min(theta, M_PI_2_F - 0.001);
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
#endif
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
      bool is_mc = (node_type == NODE_MIX_COLOR);
      uint out_off = is_mc ? ((u8 >> 16u) & 0xFFu) : (u8 & 0xFFu);
      bool clamp_fac = is_mc ? ((u8 & 0xFFu) != 0u) : true;
      bool clamp_res = is_mc ? (((u8 >> 8u) & 0xFFu) != 0u) : (mtype == 19u);
      float t = clamp_fac ? saturatef(fac) : fac;
      vec3 out_c = vk_svm_mix_color(mtype, c1, c2, t);
      if (clamp_res) {
        out_c = clamp(out_c, vec3(0.0), vec3(1.0));
      }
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
      float t = (use_clamp != 0u) ? saturatef(fac) : fac;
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
      float t = (use_clamp != 0u) ? saturatef(fac) : fac;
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
      svm_stack_set(out_off, vk_svm_math(mtype, a, b, c));
      break;
    }
    case NODE_VECTOR_MATH:
    case NODE_VECTOR_MATH_DERIVATIVE: {
      uint mtype = nodes.v[offset + 0];
      vec3 a = svm_load_in_v3(nodes, offset + 1);
      vec3 b = svm_load_in_v3(nodes, offset + 4);
      vec3 c = svm_load_in_v3(nodes, offset + 7);
      float p1 = svm_load_in_f(nodes.v[offset + 10]);
      uint u11 = nodes.v[offset + 11];
      uint val_off = u11 & 0xFFu;
      uint vec_off = (u11 >> 8u) & 0xFFu;
      offset += 12;

      float val_out = 0.0;
      vec3 vec_out = vec3(0.0);
      switch (mtype) {
        case 0u: vec_out = a + b; break;
        case 1u: vec_out = a - b; break;
        case 2u: vec_out = a * b; break;
        case 3u: vec_out = vec3(safe_divide(a.x, b.x), safe_divide(a.y, b.y), safe_divide(a.z, b.z)); break;
        case 4u: vec_out = cross(a, b); break;
        case 5u: { float bd = dot(b, b); vec_out = (bd != 0.0) ? ((dot(a, b) / bd) * b) : vec3(0.0); break; }
        case 6u: vec_out = reflect(a, safe_normalize(b)); break;
        case 7u: val_out = dot(a, b); break;
        case 8u: val_out = distance(a, b); break;
        case 9u: val_out = length(a); break;
        case 10u: vec_out = a * p1; break;
        case 11u: vec_out = safe_normalize(a); break;
        case 12u: vec_out = floor(vec3(safe_divide(a.x, b.x), safe_divide(a.y, b.y), safe_divide(a.z, b.z))) * b; break;
        case 13u: vec_out = floor(a); break;
        case 14u: vec_out = ceil(a); break;
        case 15u: vec_out = vec3(safe_fmod_f(a.x, b.x), safe_fmod_f(a.y, b.y), safe_fmod_f(a.z, b.z)); break;
        case 16u: vec_out = a - floor(a); break;
        case 17u: vec_out = abs(a); break;
        case 18u: vec_out = min(a, b); break;
        case 19u: vec_out = max(a, b); break;
        case 20u: vec_out = vec3(wrap_f(a.x, b.x, c.x), wrap_f(a.y, b.y, c.y), wrap_f(a.z, b.z, c.z)); break;
        case 21u: vec_out = sin(a); break;
        case 22u: vec_out = cos(a); break;
        case 23u: vec_out = tan(a); break;
        case 24u: vec_out = refract(a, safe_normalize(b), p1); break;
        case 25u: vec_out = (dot(c, b) < 0.0) ? a : -a; break;
        case 26u: vec_out = a * b + c; break;
        case 27u: vec_out = vec3(safe_powf(a.x, b.x), safe_powf(a.y, b.y), safe_powf(a.z, b.z)); break;
        case 28u: vec_out = sign(a); break;
        case 29u: vec_out = floor(a + vec3(0.5)); break;
        default: break;
      }
      if (val_off != SVM_STACK_INVALID) svm_stack_set(val_off, val_out);
      if (vec_off != SVM_STACK_INVALID) svm_stack_set3(vec_off, vec_out);
      break;
    }
    case NODE_CLAMP: {
      uint ctype = nodes.v[offset + 0];
      float mn = svm_load_in_f(nodes.v[offset + 1]);
      float mx = svm_load_in_f(nodes.v[offset + 2]);
      float val = svm_load_in_f(nodes.v[offset + 3]);
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      float r = (ctype == 1u && mn > mx) ? clamp(val, mx, mn) : clamp(val, mn, mx);
      svm_stack_set(out_off, r);
      break;
    }
    case NODE_MAP_RANGE: {
      uint rtype = nodes.v[offset + 0];
      float val = svm_load_in_f(nodes.v[offset + 1]);
      float fmin = svm_load_in_f(nodes.v[offset + 2]);
      float fmax = svm_load_in_f(nodes.v[offset + 3]);
      float tmin = svm_load_in_f(nodes.v[offset + 4]);
      float tmax = svm_load_in_f(nodes.v[offset + 5]);
      float steps = svm_load_in_f(nodes.v[offset + 6]);
      uint out_off = nodes.v[offset + 7] & 0xFFu;
      offset += 8;
      float res = 0.0;
      if (fmax != fmin) {
        float fac = (val - fmin) / (fmax - fmin);
        if (rtype == 1u) {
          fac = (steps > 0.0) ? (floor(fac * (steps + 1.0)) / steps) : 0.0;
        }
        else if (rtype == 2u) {
          float t = saturatef((fmin > fmax) ? (1.0 - (val - fmax) / (fmin - fmax)) : fac);
          fac = t * t * (3.0 - 2.0 * t);
        }
        else if (rtype == 3u) {
          fac = (fmin > fmax) ? (1.0 - smootherstep_f(fmax, fmin, val)) : smootherstep_f(fmin, fmax, val);
        }
        res = tmin + fac * (tmax - tmin);
      }
      svm_stack_set(out_off, res);
      break;
    }
    case NODE_VECTOR_MAP_RANGE: {
      uint rtype = nodes.v[offset + 0];
      uint use_clamp = nodes.v[offset + 1] & 0xFFu;
      vec3 val = svm_load_in_v3(nodes, offset + 2);
      vec3 fmin = svm_load_in_v3(nodes, offset + 5);
      vec3 fmax = svm_load_in_v3(nodes, offset + 8);
      vec3 tmin = svm_load_in_v3(nodes, offset + 11);
      vec3 tmax = svm_load_in_v3(nodes, offset + 14);
      vec3 steps = svm_load_in_v3(nodes, offset + 17);
      uint out_off = nodes.v[offset + 20] & 0xFFu;
      offset += 21;
      vec3 d = fmax - fmin;
      vec3 fac = vec3(safe_divide(val.x - fmin.x, d.x),
                      safe_divide(val.y - fmin.y, d.y),
                      safe_divide(val.z - fmin.z, d.z));
      if (rtype == 1u) {
        fac = vec3((steps.x > 0.0) ? (floor(fac.x * (steps.x + 1.0)) / steps.x) : 0.0,
                   (steps.y > 0.0) ? (floor(fac.y * (steps.y + 1.0)) / steps.y) : 0.0,
                   (steps.z > 0.0) ? (floor(fac.z * (steps.z + 1.0)) / steps.z) : 0.0);
      }
      else if (rtype == 2u) {
        fac = clamp(fac, vec3(0.0), vec3(1.0));
        fac = (vec3(3.0) - 2.0 * fac) * fac * fac;
      }
      else if (rtype == 3u) {
        fac = clamp(fac, vec3(0.0), vec3(1.0));
        fac = fac * fac * fac * (fac * (fac * 6.0 - vec3(15.0)) + vec3(10.0));
      }
      vec3 res = tmin + fac * (tmax - tmin);
      if (use_clamp != 0u && rtype != 2u && rtype != 3u) {
        res = clamp(res, min(tmin, tmax), max(tmin, tmax));
      }
      svm_stack_set3(out_off, res);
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
      svm_stack_set3(out_off, vec3(safe_powf(col.x, g), safe_powf(col.y, g), safe_powf(col.z, g)));
      break;
    }
    case NODE_BRIGHTCONTRAST: {
      vec3 col = svm_load_in_v3(nodes, offset + 0);
      float bright = svm_load_in_f(nodes.v[offset + 3]);
      float contrast = svm_load_in_f(nodes.v[offset + 4]);
      uint out_off = nodes.v[offset + 5] & 0xFFu;
      offset += 6;
      float a = 1.0 + contrast;
      float b = bright - contrast * 0.5;
      svm_stack_set3(out_off, max(a * col + vec3(b), vec3(0.0)));
      break;
    }
    case NODE_HSV: {
      vec3 in_col = svm_load_in_v3(nodes, offset + 0);
      float hue = svm_load_in_f(nodes.v[offset + 3]);
      float sat = svm_load_in_f(nodes.v[offset + 4]);
      float val = svm_load_in_f(nodes.v[offset + 5]);
      float fac = svm_load_in_f(nodes.v[offset + 6]);
      uint out_off = nodes.v[offset + 7] & 0xFFu;
      offset += 8;
      vec3 hsv = rgb_to_hsv(in_col);
      hsv.x = fract(hsv.x + hue + 0.5);
      hsv.y = saturatef(hsv.y * sat);
      hsv.z *= val;
      vec3 col = max(mix(in_col, hsv_to_rgb(hsv), fac), vec3(0.0));
      if (out_off != SVM_STACK_INVALID) svm_stack_set3(out_off, col);
      break;
    }
    case NODE_BLACKBODY: {
      float temp = svm_load_in_f(nodes.v[offset + 0]);
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      vec3 rec = svm_blackbody_rec709(temp);
      vec3 rgb = (params.data.film.is_rec709 != 0) ?
                     rec :
                     max(vec3(dot(params.data_ext.film.rec709_to_r.xyz, rec),
                              dot(params.data_ext.film.rec709_to_g.xyz, rec),
                              dot(params.data_ext.film.rec709_to_b.xyz, rec)),
                         vec3(0.0));
      svm_stack_set3(out_off, rgb);
      break;
    }
    case NODE_WAVELENGTH: {
      float lam = clamp(svm_load_in_f(nodes.v[offset + 0]), 380.0, 780.0);
      uint out_off = nodes.v[offset + 1] & 0xFFu;
      offset += 2;
      /* Analytic Wyman/Sloan CIE 1931 XYZ Gaussian fit (380..780nm) */
      float t1 = (lam - 442.0) * ((lam < 442.0) ? 0.0624 : 0.0374);
      float t2 = (lam - 599.8) * ((lam < 599.8) ? 0.0264 : 0.0323);
      float t3 = (lam - 501.1) * ((lam < 501.1) ? 0.0490 : 0.0382);
      float x = 0.362 * exp(-0.5 * t1 * t1) + 1.056 * exp(-0.5 * t2 * t2) - 0.065 * exp(-0.5 * t3 * t3);
      float u1 = (lam - 568.8) * ((lam < 568.8) ? 0.0213 : 0.0247);
      float u2 = (lam - 530.9) * ((lam < 530.9) ? 0.0613 : 0.0322);
      float y = 0.821 * exp(-0.5 * u1 * u1) + 0.286 * exp(-0.5 * u2 * u2);
      float v1 = (lam - 437.0) * ((lam < 437.0) ? 0.0845 : 0.0278);
      float v2 = (lam - 459.0) * ((lam < 459.0) ? 0.0385 : 0.0725);
      float z = 1.217 * exp(-0.5 * v1 * v1) + 0.681 * exp(-0.5 * v2 * v2);
      svm_stack_set3(out_off, xyz_to_rgb_clamped(vec3(x, y, z)));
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
      svm_stack_set(out_off, fresnel_dielectric_cos(dot(sd.wi, N), eta));
      break;
    }
    case NODE_LAYER_WEIGHT: {
      uint wtype = nodes.v[offset + 0];
      float blend = svm_load_in_f(nodes.v[offset + 1]);
      uint u2 = nodes.v[offset + 2];
      uint n_off = u2 & 0xFFu;
      uint out_off = (u2 >> 8u) & 0xFFu;
      offset += 3;
      vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
      float f = 0.0;
      if (wtype == 0u) {
        float eta = max(1.0 - blend, 1e-5);
        eta = sd.backfacing ? eta : (1.0 / eta);
        f = fresnel_dielectric_cos(dot(sd.wi, N), eta);
      }
      else {
        f = abs(dot(sd.wi, N));
        if (blend != 0.5) {
          float b = clamp(blend, 0.0, 1.0 - 1e-5);
          b = (b < 0.5) ? (2.0 * b) : (0.5 / (1.0 - b));
          f = safe_powf(f, b);
        }
        f = 1.0 - f;
      }
      svm_stack_set(out_off, f);
      break;
    }
    case NODE_RGB_RAMP: {
      int table_size = int(nodes.v[offset + 0]);
      float fac = svm_load_in_f(nodes.v[offset + 1]);
      uint u2 = nodes.v[offset + 2];
      bool interp = (u2 & 0xFFu) != 0u;
      uint col_off = (u2 >> 8u) & 0xFFu;
      uint alpha_off = (u2 >> 16u) & 0xFFu;
      offset += 3;
      vec4 r = vk_ramp_lookup_rgba(nodes, offset, table_size, fac, interp, false);
      offset += table_size * 4;
      if (col_off != SVM_STACK_INVALID) svm_stack_set3(col_off, r.xyz);
      if (alpha_off != SVM_STACK_INVALID) svm_stack_set(alpha_off, r.w);
      break;
    }
    case NODE_CURVES: {
      vec3 col = svm_load_in_v3(nodes, offset + 0);
      float fac = svm_load_in_f(nodes.v[offset + 3]);
      float min_x = uintBitsToFloat(nodes.v[offset + 4]);
      float max_x = uintBitsToFloat(nodes.v[offset + 5]);
      int table_size = int(nodes.v[offset + 6]);
      uint u7 = nodes.v[offset + 7];
      bool extrap = (u7 & 0xFFu) != 0u;
      uint out_off = (u7 >> 8u) & 0xFFu;
      offset += 8;
      float inv_r = safe_divide(1.0, max_x - min_x);
      vec3 f = (col - vec3(min_x)) * inv_r;
      vec3 r = vec3(0.0);
      for (int ch = 0; ch < 3; ++ch) {
        float fc = (ch == 0) ? f.x : ((ch == 1) ? f.y : f.z);
        vec4 lu = vk_ramp_lookup_rgba(nodes, offset, table_size, fc, true, extrap);
        if (ch == 0) r.x = lu.x;
        else if (ch == 1) r.y = lu.y;
        else r.z = lu.z;
      }
      offset += table_size * 4;
      svm_stack_set3(out_off, mix(col, r, fac));
      break;
    }
    case NODE_FLOAT_CURVE: {
      float fac = svm_load_in_f(nodes.v[offset + 0]);
      float vin = svm_load_in_f(nodes.v[offset + 1]);
      float min_x = uintBitsToFloat(nodes.v[offset + 2]);
      float max_x = uintBitsToFloat(nodes.v[offset + 3]);
      int table_size = int(nodes.v[offset + 4]);
      uint u5 = nodes.v[offset + 5];
      bool extrap = (u5 & 0xFFu) != 0u;
      uint out_off = (u5 >> 8u) & 0xFFu;
      offset += 6;
      float f = (vin - min_x) * safe_divide(1.0, max_x - min_x);
      float r = vk_ramp_lookup_f(nodes, offset, table_size, f, extrap);
      offset += table_size;
      svm_stack_set(out_off, mix(vin, r, fac));
      break;
    }
    case NODE_MAPPING:
    case NODE_MAPPING_DERIVATIVE: {
      uint mtype = nodes.v[offset + 0];
      vec3 v = svm_load_in_v3(nodes, offset + 1);
      vec3 loc = svm_load_in_v3(nodes, offset + 4);
      vec3 rot = svm_load_in_v3(nodes, offset + 7);
      vec3 scl = svm_load_in_v3(nodes, offset + 10);
      uint out_off = nodes.v[offset + 13] & 0xFFu;
      offset += 14;
      vec4 rx, ry, rz;
      euler_to_transform(rot, rx, ry, rz);
      vec3 res = vec3(0.0);
      if (mtype == 0u) {
        res = transform_direction(rx, ry, rz, v * scl) + loc;
      }
      else if (mtype == 1u) {
        vec3 tv = transform_direction_transposed(rx, ry, rz, v - loc);
        res = vec3(safe_divide(tv.x, scl.x), safe_divide(tv.y, scl.y), safe_divide(tv.z, scl.z));
      }
      else if (mtype == 2u) {
        res = transform_direction(rx, ry, rz, v * scl);
      }
      else if (mtype == 3u) {
        vec3 dv = vec3(safe_divide(v.x, scl.x), safe_divide(v.y, scl.y), safe_divide(v.z, scl.z));
        res = safe_normalize(transform_direction(rx, ry, rz, dv));
      }
      svm_stack_set3(out_off, res);
      break;
    }
    case NODE_TEXTURE_MAPPING:
    case NODE_TEXTURE_MAPPING_DERIVATIVE: {
      uint u0 = nodes.v[offset + 0];
      uint v_off = u0 & 0xFFu;
      uint out_off = (u0 >> 8u) & 0xFFu;
      vec4 r0 = vec4(uintBitsToFloat(nodes.v[offset + 1]), uintBitsToFloat(nodes.v[offset + 2]),
                     uintBitsToFloat(nodes.v[offset + 3]), uintBitsToFloat(nodes.v[offset + 4]));
      vec4 r1 = vec4(uintBitsToFloat(nodes.v[offset + 5]), uintBitsToFloat(nodes.v[offset + 6]),
                     uintBitsToFloat(nodes.v[offset + 7]), uintBitsToFloat(nodes.v[offset + 8]));
      vec4 r2 = vec4(uintBitsToFloat(nodes.v[offset + 9]), uintBitsToFloat(nodes.v[offset + 10]),
                     uintBitsToFloat(nodes.v[offset + 11]), uintBitsToFloat(nodes.v[offset + 12]));
      offset += 13;
      svm_stack_set3(out_off, transform_point(r0, r1, r2, svm_stack_get3(v_off)));
      break;
    }
    case NODE_MIN_MAX: {
      uint u0 = nodes.v[offset + 0];
      uint v_off = u0 & 0xFFu;
      uint out_off = (u0 >> 8u) & 0xFFu;
      vec3 mn = vec3(uintBitsToFloat(nodes.v[offset + 1]),
                     uintBitsToFloat(nodes.v[offset + 2]),
                     uintBitsToFloat(nodes.v[offset + 3]));
      vec3 mx = vec3(uintBitsToFloat(nodes.v[offset + 4]),
                     uintBitsToFloat(nodes.v[offset + 5]),
                     uintBitsToFloat(nodes.v[offset + 6]));
      offset += 7;
      svm_stack_set3(out_off, clamp(svm_stack_get3(v_off), mn, mx));
      break;
    }
    case NODE_TEX_GRADIENT: {
      if ((SPEC_SVM_FEATURES & SVM_FEAT_NOISE_PROCEDURAL) == 0u) {
        offset += 2;
        break;
      }
      uint gtype = nodes.v[offset + 0];
      uint u1 = nodes.v[offset + 1];
      uint co_off = u1 & 0xFFu;
      uint fac_off = (u1 >> 8u) & 0xFFu;
      uint col_off = (u1 >> 16u) & 0xFFu;
      offset += 2;
      vec3 p = (co_off < SPEC_SVM_STACK_SIZE) ? svm_stack_get3(co_off) : sd.P;
      float f = 0.0;
      if (gtype == 0u) f = p.x;
      else if (gtype == 1u) { float r = max(p.x, 0.0); f = r * r; }
      else if (gtype == 2u) { float r = saturatef(p.x); f = r * r * (3.0 - 2.0 * r); }
      else if (gtype == 3u) f = (p.x + p.y) * 0.5;
      else if (gtype == 4u) f = atan(p.y, p.x) * M_1_2PI_F + 0.5;
      else {
        float r = max(0.999999 - length(p), 0.0);
        f = (gtype == 5u) ? (r * r) : r;
      }
      f = saturatef(f);
      if (fac_off != SVM_STACK_INVALID) svm_stack_set(fac_off, f);
      if (col_off != SVM_STACK_INVALID) svm_stack_set3(col_off, vec3(f));
      break;
    }
    case NODE_TEX_WHITE_NOISE: {
      if ((SPEC_SVM_FEATURES & SVM_FEAT_NOISE_PROCEDURAL) == 0u) {
        offset += 6;
        break;
      }
      uint dims = nodes.v[offset + 0];
      vec3 v = svm_load_in_v3(nodes, offset + 1);
      float w = svm_load_in_f(nodes.v[offset + 4]);
      uint u5 = nodes.v[offset + 5];
      uint val_off = u5 & 0xFFu;
      uint col_off = (u5 >> 8u) & 0xFFu;
      offset += 6;
      vec4 k = (dims == 1u) ? vec4(w, 0.0, 0.0, 0.0) : vec4(v, w);
      vec4 h = vk_hash_dim_to_v4(dims, k);
      if (val_off != SVM_STACK_INVALID) svm_stack_set(val_off, h.x);
      if (col_off != SVM_STACK_INVALID) {
        vec3 col = h.xyz;
        if (dims == 4u) {
          col = vec3(h.x,
                     vk_hash_f4_to_f(vec4(k.z, k.x, k.w, k.y)),
                     vk_hash_f4_to_f(vec4(k.w, k.z, k.y, k.x)));
        }
        svm_stack_set3(col_off, col);
      }
      break;
    }
    case NODE_TEX_MAGIC: {
      if ((SPEC_SVM_FEATURES & SVM_FEAT_NOISE_PROCEDURAL) == 0u) {
        offset += 3;
        break;
      }
      float scale = svm_load_in_f(nodes.v[offset + 0]);
      float dist = svm_load_in_f(nodes.v[offset + 1]);
      uint u2 = nodes.v[offset + 2];
      int depth = int(u2 & 0xFFu);
      uint co_off = (u2 >> 8u) & 0xFFu;
      uint col_off = (u2 >> 16u) & 0xFFu;
      uint fac_off = (u2 >> 24u) & 0xFFu;
      offset += 3;
      vec3 co = (co_off < SPEC_SVM_STACK_SIZE) ? svm_stack_get3(co_off) : sd.P;
      vec3 col = vk_magic_eval(co, scale, depth, dist);
      if (fac_off != SVM_STACK_INVALID) svm_stack_set(fac_off, average_v3(col));
      if (col_off != SVM_STACK_INVALID) svm_stack_set3(col_off, col);
      break;
    }
    case NODE_TEX_BRICK: {
      if ((SPEC_SVM_FEATURES & SVM_FEAT_NOISE_PROCEDURAL) == 0u) {
        offset += 19;
        break;
      }
      vec3 col1 = svm_load_in_v3(nodes, offset + 0);
      vec3 col2 = svm_load_in_v3(nodes, offset + 3);
      vec3 mortar = svm_load_in_v3(nodes, offset + 6);
      float scale = svm_load_in_f(nodes.v[offset + 9]);
      float m_size = svm_load_in_f(nodes.v[offset + 10]);
      float bias = svm_load_in_f(nodes.v[offset + 11]);
      float b_width = svm_load_in_f(nodes.v[offset + 12]);
      float r_height = svm_load_in_f(nodes.v[offset + 13]);
      float m_smooth = svm_load_in_f(nodes.v[offset + 14]);
      float off_amt = uintBitsToFloat(nodes.v[offset + 15]);
      float sq_amt = uintBitsToFloat(nodes.v[offset + 16]);
      uint u17 = nodes.v[offset + 17];
      uint u18 = nodes.v[offset + 18];
      int off_freq = int(u17 & 0xFFu);
      int sq_freq = int((u17 >> 8u) & 0xFFu);
      uint co_off = (u17 >> 16u) & 0xFFu;
      uint col_off = (u17 >> 24u) & 0xFFu;
      uint fac_off = u18 & 0xFFu;
      offset += 19;
      vec3 co = (co_off < SPEC_SVM_STACK_SIZE) ? svm_stack_get3(co_off) : sd.P;
      vec2 f2 = vk_brick_eval(
          co * scale, m_size, m_smooth, bias, b_width, r_height, off_amt, off_freq, sq_amt, sq_freq);
      if (f2.y != 1.0) {
        col1 = mix(col1, col2, f2.x);
      }
      if (col_off != SVM_STACK_INVALID) svm_stack_set3(col_off, mix(col1, mortar, f2.y));
      if (fac_off != SVM_STACK_INVALID) svm_stack_set(fac_off, f2.y);
      break;
    }
    case NODE_TEX_VORONOI: {
      if ((SPEC_SVM_FEATURES & SVM_FEAT_NOISE_PROCEDURAL) == 0u) {
        offset += 13;
        break;
      }
      uint dims = nodes.v[offset + 0];
      uint feature = nodes.v[offset + 1];
      uint metric = nodes.v[offset + 2];
      float w_in = svm_load_in_f(nodes.v[offset + 3]);
      float scale = svm_load_in_f(nodes.v[offset + 4]);
      float detail = clamp(svm_load_in_f(nodes.v[offset + 5]), 0.0, 15.0);
      float rough = saturatef(svm_load_in_f(nodes.v[offset + 6]));
      float lac = max(svm_load_in_f(nodes.v[offset + 7]), 0.0);
      float smooth_f = saturatef(svm_load_in_f(nodes.v[offset + 8]));
      float exp_f = svm_load_in_f(nodes.v[offset + 9]);
      float rand_f = saturatef(svm_load_in_f(nodes.v[offset + 10]));
      uint u11 = nodes.v[offset + 11];
      uint u12 = nodes.v[offset + 12];
      bool norm_f = (u11 & 0xFFu) != 0u;
      uint co_off = (u11 >> 8u) & 0xFFu;
      uint dist_off = (u11 >> 16u) & 0xFFu;
      uint col_off = (u11 >> 24u) & 0xFFu;
      uint pos_off = u12 & 0xFFu;
      uint w_out_off = (u12 >> 8u) & 0xFFu;
      uint rad_off = (u12 >> 16u) & 0xFFu;
      offset += 13;

      vec3 co3 = (co_off < SPEC_SVM_STACK_SIZE) ? svm_stack_get3(co_off) : sd.P;
      vec4 coord = (dims == 1u) ? vec4(w_in, 0.0, 0.0, 0.0) : vec4(co3, w_in);
      coord *= scale;

      float dist_out = 0.0;
      vec3 col_out = vec3(0.0);
      vec4 pos_out = vec4(0.0);
      bool is_single = (detail <= 0.0 || feature == 4u);
      float amp = 1.0;
      float max_amp = 0.0;
      float freq = 1.0;
      int n_oct = is_single ? 0 : int(ceil(detail));
      for (int i = 0; i <= n_oct; ++i) {
        float w_oct = (is_single || i < n_oct || detail == floor(detail)) ? 1.0 :
                                                                            (detail - floor(detail));
        if (w_oct <= 0.0) {
          break;
        }
        float od;
        vec3 oc;
        vec4 op;
        vk_voronoi_single(
            dims, feature, metric, smooth_f, exp_f, rand_f, coord * freq, od, oc, op);
        dist_out += od * amp * w_oct;
        col_out += oc * amp * w_oct;
        pos_out += (op / max(freq, 1e-6)) * amp * w_oct;
        max_amp += amp * w_oct;
        amp *= rough;
        freq *= lac;
      }
      if (!is_single && norm_f && max_amp > 0.0) {
        dist_out /= max_amp;
        col_out /= max_amp;
        pos_out /= max_amp;
      }
      if (scale != 0.0) {
        pos_out /= scale;
      }

      if (feature == 4u) {
        if (rad_off != SVM_STACK_INVALID) svm_stack_set(rad_off, dist_out);
      }
      else {
        if (dist_off != SVM_STACK_INVALID) svm_stack_set(dist_off, dist_out);
        if (col_off != SVM_STACK_INVALID) svm_stack_set3(col_off, col_out);
        if (pos_off != SVM_STACK_INVALID) svm_stack_set3(pos_off, pos_out.xyz);
        if (w_out_off != SVM_STACK_INVALID) svm_stack_set(w_out_off, (dims == 1u) ? pos_out.x : pos_out.w);
      }
      break;
    }
    case NODE_TANGENT:
    case NODE_TANGENT_DERIVATIVE: {
#ifdef SVM_NO_BUMP_NORMALS
      offset += 4;
      break;
#else
      if ((SPEC_SVM_FEATURES & SVM_FEAT_BUMP) == 0u) {
        offset += 4;
        break;
      }
      uint dtype = nodes.v[offset + 0];
      uint axis = nodes.v[offset + 1];
      int attr_id = int(nodes.v[offset + 2]);
      uint out_off = nodes.v[offset + 3] & 0xFFu;
      offset += 4;
      vec3 tang = vec3(0.0);
      vec3 aval = vec3(0.0);
      bool found = find_triangle_attribute(sd.object, sd.prim, sd.u, sd.v, attr_id, aval);
      if (dtype == 1u) {
        /* UV map tangent */
        if (found) {
          tang = aval;
        }
      }
      else {
        /* Radial tangent */
        vec3 gen = found ? aval : sd.P;
        if (axis == 0u) tang = vec3(0.0, -(gen.z - 0.5), gen.y - 0.5);
        else if (axis == 1u) tang = vec3(-(gen.z - 0.5), 0.0, gen.x - 0.5);
        else tang = vec3(-(gen.y - 0.5), gen.x - 0.5, 0.0);
      }
      if (!is_zero_v3(tang)) {
        tang = object_forward_norm(sd.object, tang);
        tang = cross(sd.N, safe_normalize(cross(tang, sd.N)));
      }
      svm_stack_set3(out_off, tang);
#endif
      break;
    }
    case NODE_NORMAL_MAP: {
#ifdef SVM_NO_BUMP_NORMALS
      offset += 10;
      break;
#else
      if ((SPEC_SVM_FEATURES & SVM_FEAT_BUMP) == 0u) {
        offset += 10;
        break;
      }
      uint space = nodes.v[offset + 0];
      int invert_green = int(nodes.v[offset + 1]);
      /* int use_orig = int(nodes.v[offset + 2]); */
      int attr_id = int(nodes.v[offset + 3]);
      int attr_sign_id = int(nodes.v[offset + 4]);
      vec3 col = svm_load_in_v3(nodes, offset + 5);
      float strength = max(svm_load_in_f(nodes.v[offset + 8]), 0.0);
      uint out_off = nodes.v[offset + 9] & 0xFFu;
      offset += 10;

      col = 2.0 * (col - vec3(0.5));
      if (invert_green != 0) col.y = -col.y;

      vec3 N = sd.N;
      bool linear_interp = false;
      if (space == 0u) {
        /* Tangent space */
        vec3 T_val = vec3(0.0);
        vec3 S_val = vec3(0.0);
        bool has_t = find_triangle_attribute(sd.object, sd.prim, sd.u, sd.v, attr_id, T_val);
        bool has_s = find_triangle_attribute(sd.object, sd.prim, sd.u, sd.v, attr_sign_id, S_val);
        if (has_t && has_s) {
          vec3 T = T_val;
          float sgn = S_val.x;
          vec3 base_N = sd.backfacing ? -sd.N : sd.N;
          base_N = object_inverse_norm(sd.object, base_N);
          col.x *= strength;
          col.y *= strength;
          col.z = mix(1.0, col.z, saturatef(strength));
          vec3 B = sgn * cross(base_N, T);
          N = safe_normalize(col.x * T + col.y * B + col.z * base_N);
          N = object_forward_norm(sd.object, N);
          if (sd.backfacing) N = -N;
        }
      }
      else {
        linear_interp = true;
        if (space == 3u || space == 4u) {
          col.y = -col.y;
          col.z = -col.z;
        }
        N = col;
        if (space == 1u || space == 3u) {
          N = object_forward_norm(sd.object, N);
        }
        else {
          N = safe_normalize(N);
        }
        if (sd.backfacing && (space == 1u || space == 3u)) {
          N = -N;
        }
      }
      if (linear_interp && strength != 1.0) {
        N = safe_normalize(sd.N + (N - sd.N) * strength);
      }
      if (is_zero_v3(N)) N = sd.N;
      svm_stack_set3(out_off, N);
#endif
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
      uint ctype = nodes.v[offset + 0];
      vec3 col = svm_load_in_v3(nodes, offset + 1);
      uint u4 = nodes.v[offset + 4];
      offset += 5;
      if (ctype == 1u) col = rgb_to_hsv(col);
      else if (ctype == 2u) col = rgb_to_hsl(col);
      if ((u4 & 0xFFu) != SVM_STACK_INVALID) svm_stack_set(u4 & 0xFFu, col.r);
      if (((u4 >> 8u) & 0xFFu) != SVM_STACK_INVALID) svm_stack_set((u4 >> 8u) & 0xFFu, col.g);
      if (((u4 >> 16u) & 0xFFu) != SVM_STACK_INVALID) svm_stack_set((u4 >> 16u) & 0xFFu, col.b);
      break;
    }
    case NODE_COMBINE_COLOR: {
      uint ctype = nodes.v[offset + 0];
      vec3 c = vec3(svm_load_in_f(nodes.v[offset + 1]),
                    svm_load_in_f(nodes.v[offset + 2]),
                    svm_load_in_f(nodes.v[offset + 3]));
      uint out_off = nodes.v[offset + 4] & 0xFFu;
      offset += 5;
      if (ctype == 1u) c = hsv_to_rgb(c);
      else if (ctype == 2u) c = hsl_to_rgb(c);
      svm_stack_set3(out_off, c);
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
      else if (ptype == 4u) val = ((path_flag & PATH_RAY_SINGULAR) != 0u) ? 1.0 : 0.0;
      else if (ptype == 5u) val = ((path_flag & PATH_RAY_REFLECT) != 0u) ? 1.0 : 0.0;
      else if (ptype == 6u) val = ((path_visibility & PATH_RAY_VISIBILITY_TRANSMIT) != 0u) ? 1.0 : 0.0;
      else if (ptype == 7u) val = ((path_visibility & PATH_RAY_VISIBILITY_VOLUME_SCATTER) != 0u) ? 1.0 : 0.0;
      else if (ptype == 8u) val = sd.backfacing ? 1.0 : 0.0;
      else if (ptype == 9u) val = sd.ray_length;
      else if (ptype == 10u) {
        val = float(sd.ray_bounces.x);
        if (((path_visibility & PATH_RAY_VISIBILITY_SHADOW) != 0u) ||
            ((path_flag & PATH_RAY_EMISSION) != 0u))
        {
          val += 1.0;
        }
      }
      else if (ptype == 11u) val = float(sd.ray_bounces.y);
      else if (ptype == 12u) val = float(sd.ray_bounces.z);
      else if (ptype == 13u) val = float(sd.ray_bounces.w & 0xFFFFu);
      else if (ptype == 14u) val = float(sd.ray_bounces.w >> 16u);
      svm_stack_set(out_off, val);
      break;
    }
    case NODE_LIGHT_FALLOFF: {
      uint ftype = nodes.v[offset + 0];
      float strength = svm_load_in_f(nodes.v[offset + 1]);
      float smooth_f = svm_load_in_f(nodes.v[offset + 2]);
      uint out_off = nodes.v[offset + 3] & 0xFFu;
      offset += 4;
      if (sd.ray_length < FLT_MAX * 0.5) {
        if (ftype == 1u) strength *= sd.ray_length;
        else if (ftype == 2u) strength *= (sd.ray_length * sd.ray_length);
        if (smooth_f > 0.0) {
          float sq = sd.ray_length * sd.ray_length;
          strength *= sq / (smooth_f + sq);
        }
      }
      svm_stack_set(out_off, strength);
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
        else if (itype == 4u) svm_stack_set(out_off, float(ShaderBuf(params.arrays.shaders).v[sd.shader & int(SHADER_MASK)].pass_id));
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
#if defined(SVM_NO_SURFACE_BSDF) || defined(SVM_NO_BUMP_NORMALS)
      offset += 5;
#else
      if ((SPEC_SVM_FEATURES & SVM_FEAT_BUMP) == 0u) {
        offset += 5;
        break;
      }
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
    case NODE_AMBIENT_OCCLUSION: {
      vec3 ao_col = svm_load_in_v3(nodes, offset + 0);
      float ao_dist = svm_load_in_f(nodes.v[offset + 3]);
      uint u4 = nodes.v[offset + 4];
      uint u5 = nodes.v[offset + 5];
      uint ao_flags = u4 & 0xFFu;
      int ao_samples = int((u4 >> 8u) & 0xFFu);
      uint n_off = (u4 >> 16u) & 0xFFu;
      uint out_ao_off = (u4 >> 24u) & 0xFFu;
      uint out_col_off = u5 & 0xFFu;
      offset += 6;

      float ao = 1.0;
#ifdef SVM_SHADER_RAYTRACE
      if ((ao_flags & NODE_AO_GLOBAL_RADIUS) != 0u) {
        ao_dist = params.data_ext.integrator.ao_bounces_distance;
      }
      if (ao_dist > 0.0 && ao_samples >= 1 && sd.object != OBJECT_NONE) {
        vec3 N = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
        if (is_zero_v3(N)) N = sd.N;
        if ((ao_flags & NODE_AO_INSIDE) != 0u) {
          N = -N;
        }
        vec3 T, B;
        make_orthonormals(N, T, B);
        bool only_local = (ao_flags & NODE_AO_ONLY_LOCAL) != 0u;
        int self_local_prim = (SPEC_USE_HWRT != 0u && only_local && sd.prim != PRIM_NONE) ?
                                  (sd.prim - int(U32Buf(params.arrays.object_prim_offset).v[sd.object])) :
                                  PRIM_NONE;
        int unoccluded = 0;

        for (int s = 0; s < ao_samples; ++s) {
          vec2 rand_disk = path_rng_2D(
              sd.rng_info.x,
              sd.rng_info.y * uint(ao_samples) + uint(s),
              sd.rng_info.z + PRNG_SURFACE_AO);
          vec2 d = sample_uniform_disk(rand_disk);
          vec3 D = normalize(d.x * T + d.y * B + safe_sqrtf(1.0 - dot(d, d)) * N);
          vec3 ao_P = ray_offset(sd.P, (dot(D, sd.Ng) >= 0.0) ? sd.Ng : -sd.Ng);
          bool occluded = false;

          if (SPEC_USE_HWRT != 0u) {
            if (bvh_ray_valid(ao_P, D, 0.0)) {
              if (!only_local) {
                /* Opaque visibility-only fast path (ao_P is already ray_offset away from sd.P) */
                rayQueryEXT rq;
                rayQueryInitializeEXT(rq,
                                      vk_tlas,
                                      gl_RayFlagsOpaqueEXT | gl_RayFlagsTerminateOnFirstHitEXT,
                                      PATH_RAY_VISIBILITY_SHADOW_OPAQUE & 0xFFu,
                                      ao_P,
                                      0.0,
                                      D,
                                      ao_dist);
                while (rayQueryProceedEXT(rq)) {
                }
                occluded = (rayQueryGetIntersectionTypeEXT(rq, true) !=
                            gl_RayQueryCommittedIntersectionNoneEXT);
              }
              else {
                rayQueryEXT rq;
                rayQueryInitializeEXT(rq,
                                      vk_tlas,
                                      gl_RayFlagsNoOpaqueEXT | gl_RayFlagsTerminateOnFirstHitEXT,
                                      0xFFu,
                                      ao_P,
                                      0.0,
                                      D,
                                      ao_dist);
                while (rayQueryProceedEXT(rq)) {
                  if (rayQueryGetIntersectionTypeEXT(rq, false) ==
                      gl_RayQueryCandidateIntersectionTriangleEXT)
                  {
                    if (rayQueryGetIntersectionInstanceIdEXT(rq, false) != sd.object ||
                        rayQueryGetIntersectionPrimitiveIndexEXT(rq, false) == self_local_prim)
                    {
                      continue;
                    }
                    rayQueryConfirmIntersectionEXT(rq);
                  }
                }
                occluded = (rayQueryGetIntersectionTypeEXT(rq, true) !=
                            gl_RayQueryCommittedIntersectionNoneEXT);
              }
            }
          }
          else {
            BvhIntersection ao_isect;
            if (only_local) {
              occluded = bvh2_intersect_local(ao_P, D, 0.0, ao_dist, sd.object, sd.prim, ao_isect);
            }
            else {
              occluded = bvh2_intersect(ao_P,
                                        D,
                                        0.0,
                                        ao_dist,
                                        PATH_RAY_VISIBILITY_SHADOW_OPAQUE,
                                        sd.object,
                                        sd.prim,
                                        OBJECT_NONE,
                                        PRIM_NONE,
                                        true,
                                        ao_isect);
            }
          }
          if (!occluded) {
            ++unoccluded;
          }
        }
        ao = float(unoccluded) / float(ao_samples);
      }
#endif
      if (out_ao_off != SVM_STACK_INVALID) svm_stack_set(out_ao_off, ao);
      if (out_col_off != SVM_STACK_INVALID) svm_stack_set3(out_col_off, ao * ao_col);
      break;
    }
    case NODE_BEVEL: {
      float radius = svm_load_in_f(nodes.v[offset + 0]);
      uint u1 = nodes.v[offset + 1];
      int num_samples = int(u1 & 0xFFu);
      uint n_off = (u1 >> 8u) & 0xFFu;
      uint out_off = (u1 >> 16u) & 0xFFu;
      offset += 2;

      vec3 N_in = (n_off == SVM_STACK_INVALID) ? sd.N : safe_normalize(svm_stack_get3(n_off));
      if (is_zero_v3(N_in)) N_in = sd.N;
      vec3 N_out = N_in;
#ifdef SVM_SHADER_RAYTRACE
      if ((SPEC_SVM_FEATURES & SVM_FEAT_BUMP) != 0u && radius > 0.0 && num_samples >= 1 &&
          sd.object != OBJECT_NONE)
      {
        vec3 sum_N = vec3(0.0);
        for (int s = 0; s < num_samples; ++s) {
          vec3 rnd = path_rng_3D(
              sd.rng_info.x,
              sd.rng_info.y * uint(num_samples) + uint(s),
              sd.rng_info.z + PRNG_SURFACE_BEVEL);
          /* Pick projection axis (50% N, 25% T, 25% B) */
          vec3 T, B;
          make_orthonormals(sd.Ng, T, B);
          vec3 d_axis, u_ax, v_ax;
          if (rnd.x < 0.5) {
            d_axis = sd.Ng; u_ax = T; v_ax = B; rnd.x *= 2.0;
          }
          else if (rnd.x < 0.75) {
            d_axis = T; u_ax = B; v_ax = sd.Ng; rnd.x = (rnd.x - 0.5) * 4.0;
          }
          else {
            d_axis = B; u_ax = sd.Ng; v_ax = T; rnd.x = (rnd.x - 0.75) * 4.0;
          }
          /* Cubic sample r = radius * (1 - cbrt(1 - xi)) approximation */
          float r = radius * (1.0 - pow(max(1.0 - rnd.x, 1e-6), 0.25));
          float h = safe_sqrtf(radius * radius - r * r);
          float phi = M_2PI_F * rnd.y;
          vec3 disk_off = r * (cos(phi) * u_ax + sin(phi) * v_ax);
          vec3 ray_P = sd.P + disk_off + h * d_axis;
          vec3 ray_D = -d_axis;
          float ray_tmax = 2.0 * h;

          BvhIntersection hit_i;
          bool got_hit = false;
          if (SPEC_USE_HWRT != 0u) {
            if (bvh_ray_valid(ray_P, ray_D, 0.0) && ray_tmax > 0.0) {
              U32Buf prim_off_buf = U32Buf(params.arrays.object_prim_offset);
              rayQueryEXT rq;
              rayQueryInitializeEXT(
                  rq, vk_tlas, gl_RayFlagsNoOpaqueEXT, 0xFFu, ray_P, 0.0, ray_D, ray_tmax);
              while (rayQueryProceedEXT(rq)) {
                if (rayQueryGetIntersectionTypeEXT(rq, false) ==
                    gl_RayQueryCandidateIntersectionTriangleEXT)
                {
                  int c_obj = rayQueryGetIntersectionInstanceIdEXT(rq, false);
                  if (c_obj == sd.object) {
                    rayQueryConfirmIntersectionEXT(rq);
                  }
                }
              }
              if (rayQueryGetIntersectionTypeEXT(rq, true) ==
                  gl_RayQueryCommittedIntersectionTriangleEXT)
              {
                int h_obj = rayQueryGetIntersectionInstanceIdEXT(rq, true);
                hit_i.object = h_obj;
                hit_i.prim = int(prim_off_buf.v[h_obj]) +
                             rayQueryGetIntersectionPrimitiveIndexEXT(rq, true);
                vec2 bary = rayQueryGetIntersectionBarycentricsEXT(rq, true);
                hit_i.u = bary.x;
                hit_i.v = bary.y;
                hit_i.t = rayQueryGetIntersectionTEXT(rq, true);
                got_hit = true;
              }
            }
          }
          else {
            got_hit = bvh2_intersect_local(ray_P, ray_D, 0.0, ray_tmax, sd.object, PRIM_NONE, hit_i);
          }

          if (got_hit) {
            VkShaderData hsd;
            shader_setup_from_triangle_diff(
                hit_i.object, hit_i.prim, hit_i.u, hit_i.v, hit_i.t, ray_D, 0.0, 0.0, hsd);
            float dist_p = length(hsd.P - sd.P);
            if (dist_p < radius) {
              float w = pow(1.0 - dist_p / radius, 3.0);
              vec3 hN = hsd.N;
              if (dot(hN, sd.Ng) < 0.0) hN = -hN;
              sum_N += hN * w;
            }
          }
        }
        vec3 avg_N = safe_normalize(sum_N);
        if (!is_zero_v3(avg_N)) {
          N_out = safe_normalize(N_in + (avg_N - sd.N));
          if (is_zero_v3(N_out)) N_out = N_in;
        }
      }
#endif
      svm_stack_set3(out_off, N_out);
      break;
    }
    case NODE_SET_DISPLACEMENT:
      offset += 1;
      break;
    case NODE_DISPLACEMENT:
      offset += 5;
      break;
    case NODE_VECTOR_DISPLACEMENT:
      offset += 9;
      break;
    default:
      return;
    }
  }
}

#endif /* VULKAN_SHADERS_SVM_GLSL */
