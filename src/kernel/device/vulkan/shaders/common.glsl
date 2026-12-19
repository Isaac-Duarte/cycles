/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_COMMON_GLSL
#define VULKAN_SHADERS_COMMON_GLSL

#extension GL_EXT_buffer_reference : require
#extension GL_EXT_buffer_reference2 : require
#extension GL_EXT_scalar_block_layout : require
#extension GL_EXT_shader_explicit_arithmetic_types : require
#extension GL_EXT_shader_explicit_arithmetic_types_int8 : require
#extension GL_EXT_shader_explicit_arithmetic_types_int16 : require
#extension GL_EXT_shader_explicit_arithmetic_types_int64 : require
#extension GL_EXT_shader_atomic_float : require
#extension GL_KHR_shader_subgroup_ballot : require
#extension GL_KHR_shader_subgroup_arithmetic : require
#extension GL_EXT_nonuniform_qualifier : require

/* --------------------------------------------------------------------
 * Mathematical & Sentinel Constants
 */

const float M_PI_F = 3.14159265358979323846;
const float M_2PI_F = 6.28318530717958647692;
const float M_4PI_F = 12.56637061435917295385;
const float M_PI_2_F = 1.57079632679489661923;
const float M_PI_4_F = 0.78539816339744830962;
const float M_1_PI_F = 0.31830988618379067154;
const float M_2_PI_F = 0.63661977236758134308;
const float M_1_2PI_F = 0.15915494309189533577;
const float M_SQRT2_F = 1.41421356237309504880;
const float FLT_MAX = 3.402823466e+38;
const float FLT_MIN = 1.175494351e-38;
const float FLT_EPSILON = 1.192092896e-07;

const int SHADER_NONE = -1;
const int OBJECT_NONE = -1;
const int PRIM_NONE = -1;
const int LAMP_NONE = -1;
const int PASS_UNUSED = -1;
const int LIGHTGROUP_NONE = -1;

const int FILTER_TABLE_SIZE = 1024;
const int ENTRYPOINT_SENTINEL = 0x76543210;
const int BVH_STACK_SIZE = 192;

const uint VULKAN_INTEGRATOR_KERNEL_NUM = 18u;
const uint VULKAN_SHADOW_ISECT_SIZE = 4u;

/* --------------------------------------------------------------------
 * DeviceKernel enum (must match src/kernel/types.h)
 */

const uint DEVICE_KERNEL_INTEGRATOR_INIT_FROM_CAMERA = 0u;
const uint DEVICE_KERNEL_INTEGRATOR_INIT_FROM_BAKE = 1u;
const uint DEVICE_KERNEL_INTEGRATOR_INTERSECT_CLOSEST = 2u;
const uint DEVICE_KERNEL_INTEGRATOR_INTERSECT_SHADOW = 3u;
const uint DEVICE_KERNEL_INTEGRATOR_INTERSECT_SUBSURFACE = 4u;
const uint DEVICE_KERNEL_INTEGRATOR_INTERSECT_VOLUME_STACK = 5u;
const uint DEVICE_KERNEL_INTEGRATOR_INTERSECT_DEDICATED_LIGHT = 6u;
const uint DEVICE_KERNEL_INTEGRATOR_INTERSECT_MNEE = 7u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_BACKGROUND = 8u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_NEE = 9u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_FORWARD = 10u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE = 11u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE_RAYTRACE = 12u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_VOLUME = 13u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_VOLUME_RAY_MARCHING = 14u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_SHADOW = 15u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADE_DEDICATED_LIGHT = 16u;
const uint DEVICE_KERNEL_INTEGRATOR_SHADOW_PATH_MNEE_PENDING = 17u;

/* --------------------------------------------------------------------
 * Path & Ray Visibility / Flags (must match src/kernel/types.h)
 */

const uint PATH_RAY_VISIBILITY_NONE = 0u;
const uint PATH_RAY_VISIBILITY_CAMERA = (1u << 0u);
const uint PATH_RAY_VISIBILITY_TRANSMIT = (1u << 1u);
const uint PATH_RAY_VISIBILITY_DIFFUSE = (1u << 2u);
const uint PATH_RAY_VISIBILITY_GLOSSY = (1u << 3u);
const uint PATH_RAY_VISIBILITY_VOLUME_SCATTER = (1u << 4u);
const uint PATH_RAY_VISIBILITY_SHADOW_OPAQUE = (1u << 5u);
const uint PATH_RAY_VISIBILITY_SHADOW_TRANSPARENT = (1u << 6u);
const uint PATH_RAY_VISIBILITY_SHADOW = (PATH_RAY_VISIBILITY_SHADOW_OPAQUE |
                                         PATH_RAY_VISIBILITY_SHADOW_TRANSPARENT);
const uint PATH_RAY_VISIBILITY_NODE_UNALIGNED = (1u << 15u);

const uint PATH_RAY_FLAG_NONE = 0u;
const uint PATH_RAY_REFLECT = (1u << 0u);
const uint PATH_RAY_SINGULAR = (1u << 1u);
const uint PATH_RAY_TRANSPARENT = (1u << 2u);
const uint PATH_RAY_IMPORTANCE_BAKE = (1u << 3u);
const uint PATH_RAY_DIFFUSE_ANCESTOR = (1u << 4u);
const uint PATH_RAY_EMISSION = (1u << 5u);
const uint PATH_RAY_MIS_HAD_TRANSMISSION = (1u << 6u);
const uint PATH_RAY_MIS_SKIP = (1u << 7u);
const uint PATH_RAY_SINGLE_PASS_DONE = (1u << 8u);
const uint PATH_RAY_TRANSPARENT_BACKGROUND = (1u << 9u);
const uint PATH_RAY_TERMINATE_ON_NEXT_SURFACE = (1u << 10u);
const uint PATH_RAY_TERMINATE_IN_NEXT_VOLUME = (1u << 11u);
const uint PATH_RAY_TERMINATE_AFTER_TRANSPARENT = (1u << 12u);
const uint PATH_RAY_TERMINATE_AFTER_VOLUME = (1u << 13u);
const uint PATH_RAY_SUBSURFACE_RANDOM_WALK = (1u << 14u);
const uint PATH_RAY_SUBSURFACE_DISK = (1u << 15u);
const uint PATH_RAY_SUBSURFACE_BACKFACING = (1u << 16u);
const uint PATH_RAY_SUBSURFACE = (PATH_RAY_SUBSURFACE_RANDOM_WALK | PATH_RAY_SUBSURFACE_DISK |
                                  PATH_RAY_SUBSURFACE_BACKFACING);
const uint PATH_RAY_SURFACE_PASS = (1u << 18u);
const uint PATH_RAY_VOLUME_PASS = (1u << 19u);
const uint PATH_RAY_ANY_PASS = (PATH_RAY_SURFACE_PASS | PATH_RAY_VOLUME_PASS);
const uint PATH_RAY_SHADOW_FOR_AO = (1u << 20u);
const uint PATH_RAY_SHADOW_CATCHER_PASS = (1u << 22u);

const uint PATH_MNEE_NONE = 0u;
const uint PATH_MNEE_VALID = (1u << 0u);
const uint PATH_MNEE_RECEIVER_ANCESTOR = (1u << 1u);
const uint PATH_MNEE_CULL_LIGHT_CONNECTION = (1u << 2u);
const uint PATH_MNEE_SAMPLED = (1u << 3u);

/* --------------------------------------------------------------------
 * Primitive, Shader, Object, Pass, Light, Camera Constants
 */

const int PRIMITIVE_NONE = 0;
const int PRIMITIVE_TRIANGLE = (1 << 0);
const int PRIMITIVE_LAMP = (1 << 5);
const int PRIMITIVE_MOTION = (1 << 7);
const int PRIMITIVE_ALL = 0xFF;

const uint SHADER_SMOOTH_NORMAL = (1u << 31u);
const uint SHADER_CAST_SHADOW = (1u << 30u);
const uint SHADER_USE_MIS = (1u << 28u);
const uint SHADER_EXCLUDE_DIFFUSE = (1u << 27u);
const uint SHADER_EXCLUDE_GLOSSY = (1u << 26u);
const uint SHADER_EXCLUDE_TRANSMIT = (1u << 25u);
const uint SHADER_EXCLUDE_CAMERA = (1u << 24u);
const uint SHADER_EXCLUDE_SCATTER = (1u << 23u);
const uint SHADER_EXCLUDE_SHADOW_CATCHER = (1u << 22u);
const uint SHADER_EXCLUDE_ANY = (SHADER_EXCLUDE_DIFFUSE | SHADER_EXCLUDE_GLOSSY |
                                 SHADER_EXCLUDE_TRANSMIT | SHADER_EXCLUDE_CAMERA |
                                 SHADER_EXCLUDE_SCATTER | SHADER_EXCLUDE_SHADOW_CATCHER);
const uint SHADER_MASK = ~(SHADER_SMOOTH_NORMAL | SHADER_CAST_SHADOW | SHADER_USE_MIS |
                           SHADER_EXCLUDE_ANY);

const int SD_USE_BUMP_MAP_CORRECTION = (1 << 15);
const int SD_MIS_FRONT = (1 << 16);
const int SD_HAS_TRANSPARENT_SHADOW = (1 << 17);
const int SD_HAS_ONLY_VOLUME = (1 << 19);
const int SD_HAS_CONSTANT_EMISSION = (1 << 27);
const int SD_HAS_EMISSION = (1 << 29);
const int SD_HAS_BSSRDF_BUMP = (1 << 21);
const int SD_HAS_RAYTRACE = (1 << 30);
const int SD_MIS_BACK = (1 << 31);

const uint SD_OBJECT_HOLDOUT_MASK = (1u << 0u);
const uint SD_OBJECT_MOTION = (1u << 1u);
const uint SD_OBJECT_TRANSFORM_APPLIED = (1u << 2u);
const uint SD_OBJECT_NEGATIVE_SCALE = (1u << 3u);
const uint SD_OBJECT_CAUSTICS_CASTER = (1u << 9u);
const uint SD_OBJECT_CAUSTICS_RECEIVER = (1u << 10u);
const uint SD_OBJECT_HAS_CORNER_NORMALS = (1u << 12u);

const uint NODE_AO_ONLY_LOCAL = (1u << 0u);
const uint NODE_AO_INSIDE = (1u << 1u);
const uint NODE_AO_GLOBAL_RADIUS = (1u << 2u);

const uint PRNG_SURFACE_AO = 4u;
const uint PRNG_SURFACE_BEVEL = 5u;
const uint PRNG_SUBSURFACE_BSDF = 0u;
const uint PRNG_SUBSURFACE_COLOR_CHANNEL = 1u;
const uint PRNG_SUBSURFACE_SCATTER_DISTANCE = 2u;
const uint PRNG_SUBSURFACE_GUIDE_STRATEGY = 3u;
const uint PRNG_SUBSURFACE_GUIDE_DIRECTION = 4u;

const int PASSMASK_COMBINED = (1 << 1);
const int PASSMASK_EMISSION = (1 << 2);
const int PASSMASK_BACKGROUND = (1 << 3);

const int FILTER_CLOSURE_EMISSION = (1 << 0);
const int FILTER_CLOSURE_DIFFUSE = (1 << 1);
const int FILTER_CLOSURE_GLOSSY = (1 << 2);
const int FILTER_CLOSURE_TRANSMISSION = (1 << 3);
const int FILTER_CLOSURE_TRANSPARENT = (1 << 4);
const int FILTER_CLOSURE_DIRECT_LIGHT = (1 << 5);

const int CAMERA_PERSPECTIVE = 0;
const int CAMERA_ORTHOGRAPHIC = 1;
const int CAMERA_PANORAMA = 2;
const int CAMERA_CUSTOM = 3;

const int LIGHT_POINT = 0;
const int LIGHT_SUN = 1;
const int LIGHT_BACKGROUND = 2;
const int LIGHT_AREA = 3;
const int LIGHT_SPOT = 4;
const int LIGHT_TRIANGLE = 5;

const uint LIGHT_TREE_INSTANCE = (1u << 0u);
const uint LIGHT_TREE_INNER = (1u << 1u);
const uint LIGHT_TREE_LEAF = (1u << 2u);
const uint LIGHT_TREE_DISTANT = (1u << 3u);

const int EMISSION_SAMPLING_FRONT = 2;
const int EMISSION_SAMPLING_BACK = 3;

const int SAMPLING_PATTERN_SOBOL_BURLEY = 0;
const int SAMPLING_PATTERN_TABULATED_SOBOL = 1;
const uint NUM_TAB_SOBOL_DIMENSIONS = 4u;
const uint NUM_TAB_SOBOL_PATTERNS = 256u;

/* PRNG Dimensions (src/kernel/types.h) */
const int PRNG_FILTER = 0;
const int PRNG_LENS_TIME = 1;
const int PRNG_TERMINATE = 0;
const int PRNG_LIGHT = 1;
const int PRNG_LIGHT_TERMINATE = 2;
const int PRNG_SURFACE_BSDF = 3;
const int PRNG_BOUNCE_NUM = 16;

/* Kernel features (src/kernel/features.h) */
const uint64_t KERNEL_FEATURE_SUBSURFACE = (uint64_t(1) << 17);
const uint64_t KERNEL_FEATURE_VOLUME = (uint64_t(1) << 18);
const uint64_t KERNEL_FEATURE_TRANSPARENT = (uint64_t(1) << 19);
const uint64_t KERNEL_FEATURE_SHADOW_CATCHER = (uint64_t(1) << 20);
const uint64_t KERNEL_FEATURE_LIGHT_PASSES = (uint64_t(1) << 21);
const uint64_t KERNEL_FEATURE_MNEE = (uint64_t(1) << 24);
const uint64_t KERNEL_FEATURE_SHADOW_LINKING = (uint64_t(1) << 29);
const uint64_t KERNEL_FEATURE_DENOISING = (uint64_t(1) << 30);
const uint64_t KERNEL_FEATURE_LIGHT_TREE = (uint64_t(1) << 31);

/* --------------------------------------------------------------------
 * Pipeline Specialization Constants (must match src/device/vulkan/kernel.cpp)
 */

layout(constant_id = 0) const uint SPEC_USE_HWRT = 1u;
layout(constant_id = 1) const uint SPEC_SVM_STACK_SIZE = 32u;
layout(constant_id = 2) const uint SPEC_SVM_FEATURES = 0xFFFFFFFFu;
layout(constant_id = 3) const uint SPEC_MAX_CLOSURES = 4u;

const uint SVM_FEAT_PRINCIPLED = (1u << 0u);
const uint SVM_FEAT_NOISE_PROCEDURAL = (1u << 1u);
const uint SVM_FEAT_SKY = (1u << 2u);
const uint SVM_FEAT_IMAGE_TEX = (1u << 3u);
const uint SVM_FEAT_VOLUME = (1u << 4u);
const uint SVM_FEAT_BUMP = (1u << 5u);
const uint SVM_FEAT_SSS = (1u << 6u);
const uint SVM_FEAT_TRANSPARENT = (1u << 7u);
const uint SVM_FEAT_GLOSSY_GLASS = (1u << 8u);

/* --------------------------------------------------------------------
 * Half-Float Helpers (IEEE-754 fp16 stored in uint16_t)
 */

uint16_t float_to_half_u16(float x)
{
  return uint16_t(packHalf2x16(vec2(x, 0.0)) & 0xFFFFu);
}

float half_u16_to_float(uint16_t h)
{
  return unpackHalf2x16(uint(h)).x;
}

/* --------------------------------------------------------------------
 * Basic Math & Transform Helpers
 */

float sqr(float x)
{
  return x * x;
}

float saturatef(float x)
{
  return clamp(x, 0.0, 1.0);
}

float safe_sqrtf(float x)
{
  return sqrt(max(x, 0.0));
}

float safe_acosf(float x)
{
  return acos(clamp(x, -1.0, 1.0));
}

float safe_asinf(float x)
{
  return asin(clamp(x, -1.0, 1.0));
}

float smoothstepf(float f)
{
  float x = saturatef(f);
  return x * x * (3.0 - 2.0 * x);
}

float sin_from_cos(float c)
{
  return safe_sqrtf(1.0 - c * c);
}

float safe_divide(float a, float b)
{
  return (b != 0.0) ? (a / b) : 0.0;
}

float inverse_lerp(float a, float b, float x)
{
  float d = b - a;
  return (d != 0.0) ? ((x - a) / d) : 0.0;
}

float safe_powf(float a, float b)
{
  if (b == 0.0) {
    return 1.0;
  }
  if (a <= 0.0) {
    return 0.0;
  }
  return pow(a, b);
}

float copysignf(float mag, float sgn)
{
  return (sgn < 0.0) ? -abs(mag) : abs(mag);
}

float c_fmod(float x, float y)
{
  return x - y * trunc(x / y);
}

vec2 c_fmod2(vec2 x, float y)
{
  return x - y * trunc(x / y);
}

vec3 c_fmod3(vec3 x, float y)
{
  return x - y * trunc(x / y);
}

vec4 c_fmod4(vec4 x, float y)
{
  return x - y * trunc(x / y);
}

float fast_erff(float x)
{
  const float a1 = 0.0705230784;
  const float a2 = 0.0422820123;
  const float a3 = 0.0092705272;
  const float a4 = 0.0001520143;
  const float a5 = 0.0002765672;
  const float a6 = 0.0000430638;
  float a = abs(x);
  if (a >= 12.3) {
    return copysignf(1.0, x);
  }
  float b = a;
  float r = (((((a6 * b + a5) * b + a4) * b + a3) * b + a2) * b + a1) * b + 1.0;
  float s = r * r;
  float t = s * s;
  float u = t * t;
  float v = u * u;
  return copysignf(1.0 - 1.0 / v, x);
}

float fast_ierff(float x)
{
  float a = min(abs(x), 0.99999994);
  float w = -log((1.0 - a) * (1.0 + a));
  float p;
  if (w < 5.0) {
    w = w - 2.5;
    p = 2.81022636e-08;
    p = p * w + 3.43273939e-07;
    p = p * w - 3.5233877e-06;
    p = p * w - 4.39150654e-06;
    p = p * w + 0.00021858087;
    p = p * w - 0.00125372503;
    p = p * w - 0.00417768164;
    p = p * w + 0.246640727;
    p = p * w + 1.50140941;
  }
  else {
    w = sqrt(w) - 3.0;
    p = -0.000200214257;
    p = p * w + 0.000100950558;
    p = p * w + 0.00134934322;
    p = p * w - 0.00367342844;
    p = p * w + 0.00573950773;
    p = p * w - 0.0076224613;
    p = p * w + 0.00943887047;
    p = p * w + 1.00167406;
    p = p * w + 2.83297682;
  }
  return p * x;
}

float one_minus_cos(float angle)
{
  return (angle > 0.2) ? (1.0 - cos(angle)) : (2.0 * sqr(sin(0.5 * angle)));
}

float sin_sqr_to_one_minus_cos(float s_sq)
{
  return (s_sq < 0.00068523) ? (0.5 * s_sq) : (1.0 - safe_sqrtf(1.0 - s_sq));
}

float vector_angle(vec3 a, vec3 b)
{
  return 2.0 * atan(length(a - b), length(a + b));
}

float tan_angle(vec3 a, vec3 b)
{
  float c = dot(a, b);
  if (c <= 0.0) {
    return FLT_MAX;
  }
  return safe_sqrtf(max(1.0 - c * c, 0.0)) / c;
}

vec3 rotate_around_axis(vec3 p, vec3 axis, float angle)
{
  float costheta = cos(angle);
  float sintheta = sin(angle);
  return p * costheta + cross(axis, p) * sintheta + axis * dot(axis, p) * (1.0 - costheta);
}

float light_pdf_area_to_solid_angle(vec3 Ng, vec3 I, float t)
{
  float cos_pi = abs(dot(Ng, I));
  return (cos_pi > 0.0) ? ((t * t) / cos_pi) : 0.0;
}

float shift_cos_in(float cos_in, float frequency_multiplier)
{
  cos_in = min(cos_in, 1.0);
  if (cos_in <= 0.0) {
    return 0.0;
  }
  float angle = safe_acosf(cos_in);
  return max(cos(angle * frequency_multiplier), 0.0) / cos_in;
}

bool ray_sphere_intersect(vec3 ray_P,
                          vec3 ray_D,
                          float ray_tmin,
                          float ray_tmax,
                          vec3 sphere_P,
                          float sphere_radius,
                          out vec3 hit_P,
                          out float hit_t)
{
  vec3 d = sphere_P - ray_P;
  float b = dot(d, ray_D);
  float r2 = sphere_radius * sphere_radius;
  float disc = r2 - (dot(d, d) - b * b);
  if (disc <= 0.0) {
    return false;
  }
  float sqrt_disc = sqrt(disc);
  float t = b - sqrt_disc;
  if (t < ray_tmin || t > ray_tmax) {
    t = b + sqrt_disc;
    if (t < ray_tmin || t > ray_tmax) {
      return false;
    }
  }
  hit_t = t;
  hit_P = ray_P + ray_D * t;
  return true;
}

bool ray_disk_intersect(vec3 ray_P,
                        vec3 ray_D,
                        float ray_tmin,
                        float ray_tmax,
                        vec3 disk_P,
                        vec3 disk_N,
                        float disk_radius,
                        out float hit_t)
{
  float denom = dot(ray_D, disk_N);
  if (abs(denom) <= 1e-8) {
    return false;
  }
  float t = dot(disk_P - ray_P, disk_N) / denom;
  if (t < ray_tmin || t > ray_tmax) {
    return false;
  }
  vec3 d = (ray_P + ray_D * t) - disk_P;
  if (dot(d, d) > disk_radius * disk_radius) {
    return false;
  }
  hit_t = t;
  return true;
}

bool ray_quad_intersect(vec3 ray_P,
                        vec3 ray_D,
                        float ray_tmin,
                        float ray_tmax,
                        vec3 quad_P,
                        vec3 inv_extent_u,
                        vec3 inv_extent_v,
                        vec3 quad_N,
                        bool is_ellipse,
                        out float hit_t)
{
  float denom = dot(ray_D, quad_N);
  if (abs(denom) <= 1e-8) {
    return false;
  }
  float t = dot(quad_P - ray_P, quad_N) / denom;
  if (t < ray_tmin || t > ray_tmax) {
    return false;
  }
  vec3 inplane = (ray_P + ray_D * t) - quad_P;
  float u = dot(inplane, inv_extent_u);
  float v = dot(inplane, inv_extent_v);
  if (is_ellipse) {
    if (u * u + v * v > 0.25) {
      return false;
    }
  }
  else {
    if (abs(u) > 0.5 || abs(v) > 0.5) {
      return false;
    }
  }
  hit_t = t;
  return true;
}

vec3 safe_normalize(vec3 v)
{
  float len2 = dot(v, v);
  return (len2 > 0.0) ? (v * inversesqrt(len2)) : vec3(0.0);
}

vec3 safe_normalize_len(vec3 v, out float len_out)
{
  float len2 = dot(v, v);
  if (len2 > 0.0) {
    len_out = sqrt(len2);
    return v / len_out;
  }
  len_out = 0.0;
  return vec3(0.0);
}

bool is_zero_v3(vec3 v)
{
  return v.x == 0.0 && v.y == 0.0 && v.z == 0.0;
}

float average_v3(vec3 v)
{
  return (v.x + v.y + v.z) * (1.0 / 3.0);
}

float reduce_max_v3(vec3 v)
{
  return max(v.x, max(v.y, v.z));
}

float reduce_add_v3(vec3 v)
{
  return v.x + v.y + v.z;
}

bool isfinite_f(float x)
{
  return !isnan(x) && !isinf(x);
}

vec3 ensure_finite_v3(vec3 v)
{
  return vec3(
      isfinite_f(v.x) ? v.x : 0.0,
      isfinite_f(v.y) ? v.y : 0.0,
      isfinite_f(v.z) ? v.z : 0.0);
}

float power_heuristic(float a, float b)
{
  float m = max(abs(a), abs(b));
  if (m <= 0.0 || !isfinite_f(m)) {
    return 0.0;
  }
  float ra = a / m;
  float rb = b / m;
  float ra2 = ra * ra;
  return ra2 / (ra2 + rb * rb);
}

/* Affine 4x3 Transform (3 rows of vec4, matching ccl::Transform) */
vec3 transform_point(vec4 row0, vec4 row1, vec4 row2, vec3 a)
{
  vec4 p = vec4(a, 1.0);
  return vec3(dot(row0, p), dot(row1, p), dot(row2, p));
}

vec3 transform_direction(vec4 row0, vec4 row1, vec4 row2, vec3 a)
{
  return vec3(dot(row0.xyz, a), dot(row1.xyz, a), dot(row2.xyz, a));
}

vec3 transform_direction_transposed(vec4 row0, vec4 row1, vec4 row2, vec3 a)
{
  return vec3(row0.x * a.x + row1.x * a.y + row2.x * a.z,
              row0.y * a.x + row1.y * a.y + row2.y * a.z,
              row0.z * a.x + row1.z * a.y + row2.z * a.z);
}

/* 4x4 ProjectionTransform (4 rows of vec4, matching ccl::ProjectionTransform) */
vec3 transform_perspective(vec4 r0, vec4 r1, vec4 r2, vec4 r3, vec3 a)
{
  vec4 b = vec4(a, 1.0);
  vec3 c = vec3(dot(r0, b), dot(r1, b), dot(r2, b));
  float w = dot(r3, b);
  return (w != 0.0) ? (c / w) : vec3(0.0);
}

/* Orthonormal basis construction (Duff et al. 2017, matching Cycles make_orthonormals) */
void make_orthonormals(vec3 N, out vec3 T, out vec3 B)
{
  if (N.z < -0.9999999) {
    T = vec3(0.0, -1.0, 0.0);
    B = vec3(-1.0, 0.0, 0.0);
    return;
  }
  float a = 1.0 / (1.0 + N.z);
  float b = -N.x * N.y * a;
  T = vec3(1.0 - N.x * N.x * a, b, -N.x);
  B = vec3(b, 1.0 - N.y * N.y * a, -N.y);
}

/* Concentric disk mapping + cosine-weighted hemisphere sampling */
vec2 sample_uniform_disk(vec2 rand)
{
  float phi, r;
  float a = 2.0 * rand.x - 1.0;
  float b = 2.0 * rand.y - 1.0;

  if (a == 0.0 && b == 0.0) {
    return vec2(0.0);
  }
  if (a * a > b * b) {
    r = a;
    phi = (M_PI_F * 0.25) * (b / a);
  }
  else {
    r = b;
    phi = M_PI_2_F - (M_PI_F * 0.25) * (a / b);
  }
  return vec2(r * cos(phi), r * sin(phi));
}

void sample_cos_hemisphere(vec3 N, vec2 rand, out vec3 wo, out float pdf)
{
  vec2 disk = sample_uniform_disk(rand);
  float z = safe_sqrtf(1.0 - dot(disk, disk));
  vec3 T, B;
  make_orthonormals(N, T, B);
  wo = normalize(disk.x * T + disk.y * B + z * N);
  pdf = z * M_1_PI_F;
}

vec3 sample_uniform_sphere(vec2 rand)
{
  float z = 1.0 - 2.0 * rand.x;
  float r = safe_sqrtf(1.0 - z * z);
  float phi = M_2PI_F * rand.y;
  return vec3(r * cos(phi), r * sin(phi), z);
}

vec3 sample_uniform_cone(vec3 N, float one_minus_cos_angle, vec2 rand, out float cos_theta, out float pdf)
{
  if (one_minus_cos_angle > 0.0) {
    cos_theta = 1.0 - rand.x * one_minus_cos_angle;
    float sin_theta = sin_from_cos(cos_theta);
    float phi = M_2PI_F * rand.y;
    vec3 T, B;
    make_orthonormals(N, T, B);
    pdf = M_1_2PI_F / one_minus_cos_angle;
    return normalize(T * (sin_theta * cos(phi)) + B * (sin_theta * sin(phi)) + N * cos_theta);
  }
  cos_theta = 1.0;
  pdf = 1.0;
  return N;
}

float pdf_uniform_cone(vec3 N, vec3 D, float angle)
{
  float z = one_minus_cos(angle);
  if (z <= 0.0) {
    return 0.0;
  }
  return (dot(N, D) >= 1.0 - z) ? (M_1_2PI_F / z) : 0.0;
}

vec3 ensure_valid_specular_reflection(vec3 Ng, vec3 I, vec3 N)
{
  vec3 R = 2.0 * dot(N, I) * N - I;
  float Iz = dot(I, Ng);
  float threshold = min(0.9 * Iz, 0.01);
  if (dot(Ng, R) >= threshold) {
    return N;
  }
  vec3 X = N - dot(N, Ng) * Ng;
  float x_len2 = dot(X, X);
  X = (x_len2 > 0.0) ? (X * inversesqrt(x_len2)) : N;
  float Ix = dot(I, X);
  float a = Ix * Ix + Iz * Iz;
  if (a <= 0.0) {
    return Ng;
  }
  float b = 2.0 * (a + Iz * threshold);
  float c = sqr(threshold + Iz);
  float disc = safe_sqrtf(b * b - 4.0 * a * c);
  float Nz2 = (Ix < 0.0) ? (0.25 * (b + disc) / a) : (0.25 * (b - disc) / a);
  float Nx = safe_sqrtf(1.0 - Nz2);
  float Nz = safe_sqrtf(Nz2);
  return normalize(Nx * X + Nz * Ng);
}

/* Ray origin offset (Ray Tracing Gems Ch. 6, matching src/kernel/bvh/util.h) */
vec3 ray_offset(vec3 P, vec3 Ng)
{
  const float int_scale = 256.0;
  ivec3 of_i = ivec3(int(int_scale * Ng.x), int(int_scale * Ng.y), int(int_scale * Ng.z));
  vec3 p_i = vec3(
      intBitsToFloat(floatBitsToInt(P.x) + ((P.x < 0.0) ? -of_i.x : of_i.x)),
      intBitsToFloat(floatBitsToInt(P.y) + ((P.y < 0.0) ? -of_i.y : of_i.y)),
      intBitsToFloat(floatBitsToInt(P.z) + ((P.z < 0.0) ? -of_i.z : of_i.z)));
  const float origin = 1.0 / 32.0;
  const float float_scale = 1.0 / 65536.0;
  return vec3(abs(P.x) < origin ? P.x + float_scale * Ng.x : p_i.x,
              abs(P.y) < origin ? P.y + float_scale * Ng.y : p_i.y,
              abs(P.z) < origin ? P.z + float_scale * Ng.z : p_i.z);
}

float intersection_t_offset(float t)
{
  if (t == 0.0) {
    return FLT_MIN;
  }
  return uintBitsToFloat(floatBitsToUint(t) + 1u);
}

/* Color & texture coordinate helpers (matching src/util/color.h & src/kernel/camera/projection.h) */
float color_srgb_to_linear(float c)
{
  if (c < 0.04045) {
    return (c < 0.0) ? 0.0 : c * (1.0 / 12.92);
  }
  return pow((c + 0.055) * (1.0 / 1.055), 2.4);
}

vec4 color_srgb_to_linear_v4(vec4 c)
{
  return vec4(color_srgb_to_linear(c.x),
              color_srgb_to_linear(c.y),
              color_srgb_to_linear(c.z),
              c.w);
}

vec2 direction_to_spherical(vec3 dir)
{
  float theta = safe_acosf(dir.z);
  float phi = atan(dir.y, dir.x);
  return vec2(theta, phi);
}

vec3 spherical_to_direction(float theta, float phi)
{
  float sin_theta = sin(theta);
  return vec3(sin_theta * cos(phi), sin_theta * sin(phi), cos(theta));
}

float precise_angle(vec3 a, vec3 b)
{
  return 2.0 * atan(length(a - b), length(a + b));
}

vec2 direction_to_equirectangular(vec3 dir)
{
  if (is_zero_v3(dir)) {
    return vec2(0.0);
  }
  float phi = (dir.x == 0.0 && dir.y == 0.0) ? 0.0 : atan(dir.y, dir.x);
  float u = (phi - M_PI_F) / (-M_2PI_F);
  float v = (safe_acosf(dir.z / length(dir)) - M_PI_F) / (-M_PI_F);
  return vec2(u, v);
}

vec2 direction_to_mirrorball(vec3 dir)
{
  dir.y -= 1.0;
  float div = 2.0 * safe_sqrtf(max(-0.5 * dir.y, 0.0));
  if (div > 0.0) {
    dir /= div;
  }
  float u = 0.5 * (dir.x + 1.0);
  float v = 0.5 * (dir.z + 1.0);
  return vec2(u, v);
}

vec2 map_to_tube(vec3 dir)
{
  float u, v;
  v = (dir.z + 1.0) * 0.5;
  float len = sqrt(dir.x * dir.x + dir.y * dir.y);
  if (len > 0.0) {
    u = (1.0 - (atan(dir.x / len, dir.y / len) / M_PI_F)) * 0.5;
  }
  else {
    u = 0.0;
  }
  return vec2(u, v);
}

vec2 map_to_sphere(vec3 dir)
{
  float l = length(dir);
  float u, v;
  if (l > 0.0) {
    if (dir.x != 0.0 || dir.y != 0.0) {
      u = (1.0 - atan(dir.x, dir.y) / M_PI_F) * 0.5;
    }
    else {
      u = 0.0;
    }
    v = 1.0 - safe_acosf(dir.z / l) / M_PI_F;
  }
  else {
    u = 0.0;
    v = 0.0;
  }
  return vec2(u, v);
}

/* Anisotropic tangent frames, Euler transform, HSV/HSL, Fresnel & Blackbody helpers */
void make_orthonormals_tangent(vec3 N, vec3 T, out vec3 X, out vec3 Y)
{
  Y = safe_normalize(cross(N, T));
  if (is_zero_v3(Y)) {
    make_orthonormals(N, X, Y);
  }
  else {
    X = cross(Y, N);
  }
}

void make_orthonormals_safe_tangent(vec3 N, vec3 I, out vec3 T, out vec3 B)
{
  vec3 proj = I - dot(I, N) * N;
  float len2 = dot(proj, proj);
  if (len2 > 1e-10) {
    T = proj * inversesqrt(len2);
    B = cross(N, T);
  }
  else {
    make_orthonormals(N, T, B);
  }
}

void euler_to_transform(vec3 euler, out vec4 rx, out vec4 ry, out vec4 rz)
{
  float cx = cos(euler.x), cy = cos(euler.y), cz = cos(euler.z);
  float sx = sin(euler.x), sy = sin(euler.y), sz = sin(euler.z);
  rx = vec4(cy * cz, sy * sx * cz - cx * sz, sy * cx * cz + sx * sz, 0.0);
  ry = vec4(cy * sz, sy * sx * sz + cx * cz, sy * cx * sz - sx * cz, 0.0);
  rz = vec4(-sy, cy * sx, cy * cx, 0.0);
}

float safe_fmod_f(float a, float b)
{
  return (b != 0.0) ? (a - b * trunc(a / b)) : 0.0;
}

float wrap_f(float value, float max_v, float min_v)
{
  float range = max_v - min_v;
  return (range != 0.0) ? (value - range * floor((value - min_v) / range)) : min_v;
}

float pingpong_f(float a, float b)
{
  return (b != 0.0) ? abs(fract((a - b) / (b * 2.0)) * b * 2.0 - b) : 0.0;
}

float smootherstep_f(float edge0, float edge1, float x)
{
  float t = saturatef(safe_divide(x - edge0, edge1 - edge0));
  return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

vec3 rgb_to_hsv(vec3 rgb)
{
  float cmax = max(rgb.x, max(rgb.y, rgb.z));
  float cmin = min(rgb.x, min(rgb.y, rgb.z));
  float cdelta = cmax - cmin;
  float v = cmax;
  float s = (cmax != 0.0) ? (cdelta / cmax) : 0.0;
  float h = 0.0;
  if (s != 0.0) {
    vec3 c = (vec3(cmax) - rgb) / cdelta;
    if (rgb.x == cmax) h = c.z - c.y;
    else if (rgb.y == cmax) h = 2.0 + c.x - c.z;
    else h = 4.0 + c.y - c.x;
    h /= 6.0;
    if (h < 0.0) h += 1.0;
  }
  return vec3(h, s, v);
}

vec3 hsv_to_rgb(vec3 hsv)
{
  float h = hsv.x;
  float s = hsv.y;
  float v = hsv.z;
  if (s == 0.0) {
    return vec3(v);
  }
  if (h == 1.0) h = 0.0;
  float z = floor(h * 6.0);
  int i = int(z);
  float f = h * 6.0 - z;
  float p = v * (1.0 - s);
  float q = v * (1.0 - s * f);
  float t = v * (1.0 - s * (1.0 - f));
  if (i == 0) return vec3(v, t, p);
  if (i == 1) return vec3(q, v, p);
  if (i == 2) return vec3(p, v, t);
  if (i == 3) return vec3(p, q, v);
  if (i == 4) return vec3(t, p, v);
  return vec3(v, p, q);
}

vec3 rgb_to_hsl(vec3 rgb)
{
  float cmax = max(rgb.x, max(rgb.y, rgb.z));
  float cmin = min(rgb.x, min(rgb.y, rgb.z));
  float l = 0.5 * (cmax + cmin);
  float cdelta = cmax - cmin;
  float h = 0.0;
  float s = 0.0;
  if (cdelta != 0.0) {
    s = (l <= 0.5) ? (cdelta / (cmax + cmin)) : (cdelta / (2.0 - cmax - cmin));
    if (rgb.x == cmax) h = (rgb.y - rgb.z) / cdelta;
    else if (rgb.y == cmax) h = 2.0 + (rgb.z - rgb.x) / cdelta;
    else h = 4.0 + (rgb.x - rgb.y) / cdelta;
    h /= 6.0;
    if (h < 0.0) h += 1.0;
  }
  return vec3(h, s, l);
}

float hsl_hue_to_rgb(float p, float q, float t)
{
  if (t < 0.0) t += 1.0;
  if (t > 1.0) t -= 1.0;
  if (t < 1.0 / 6.0) return p + (q - p) * 6.0 * t;
  if (t < 0.5) return q;
  if (t < 2.0 / 3.0) return p + (q - p) * (2.0 / 3.0 - t) * 6.0;
  return p;
}

vec3 hsl_to_rgb(vec3 hsl)
{
  float h = hsl.x, s = hsl.y, l = hsl.z;
  if (s == 0.0) return vec3(l);
  float q = (l < 0.5) ? (l * (1.0 + s)) : (l + s - l * s);
  float p = 2.0 * l - q;
  return vec3(hsl_hue_to_rgb(p, q, h + 1.0 / 3.0),
              hsl_hue_to_rgb(p, q, h),
              hsl_hue_to_rgb(p, q, h - 1.0 / 3.0));
}

float F0_from_ior(float ior)
{
  return sqr((ior - 1.0) / (ior + 1.0));
}

float ior_from_F0(float f0)
{
  float sf = sqrt(clamp(f0, 0.0, 0.99));
  return (1.0 + sf) / (1.0 - sf);
}

float fresnel_dielectric_cos(float cosi, float eta)
{
  float c = abs(cosi);
  float g2 = eta * eta - 1.0 + c * c;
  if (g2 > 0.0) {
    float g = sqrt(g2);
    float A = (g - c) / (g + c);
    float B = (c * (g + c) - 1.0) / (c * (g - c) + 1.0);
    return 0.5 * A * A * (1.0 + B * B);
  }
  return 1.0;
}

float fresnel_dielectric_Fss(float eta)
{
  if (eta < 1.0) {
    return 0.997118 + eta * (0.1014 - eta * (0.965241 + eta * 0.130607));
  }
  return (eta - 1.0) / (4.08567 + 1.00071 * eta);
}

vec3 fresnel_f82tint_B(vec3 F0, vec3 tint)
{
  const float f = 6.0 / 7.0;
  const float f5 = f * f * f * f * f;
  vec3 F_schlick = mix(F0, vec3(1.0), f5);
  return F_schlick * (7.0 / (f5 * f)) * (vec3(1.0) - tint);
}

vec3 fresnel_f82_Fss(vec3 F0, vec3 B)
{
  return mix(F0, vec3(1.0), 1.0 / 21.0) - B * (1.0 / 126.0);
}

vec3 fresnel_f82(float cosi, vec3 F0, vec3 B)
{
  float s = saturatef(1.0 - cosi);
  float s5 = s * s * s * s * s;
  vec3 F_schlick = mix(F0, vec3(1.0), s5);
  return clamp(F_schlick - B * (cosi * s5 * s), vec3(0.0), vec3(1.0));
}

/* Rec.709 Blackbody approximation (Tanner Helland / Cycles range) */
vec3 svm_blackbody_rec709(float temperature)
{
  float t = clamp(temperature, 800.0, 12000.0) * 0.01;
  vec3 rgb;
  if (t <= 66.0) {
    rgb.r = 1.0;
    rgb.g = clamp(0.3900815787 * log(max(t, 1.0)) - 0.6318414438, 0.0, 1.0);
    rgb.b = (t <= 19.0) ? 0.0 : clamp(0.5432067891 * log(max(t - 10.0, 1.0)) - 1.1962540891, 0.0, 1.0);
  }
  else {
    rgb.r = clamp(1.2929361861 * pow(t - 60.0, -0.1332047592), 0.0, 1.0);
    rgb.g = clamp(1.1298908609 * pow(t - 60.0, -0.0755148492), 0.0, 1.0);
    rgb.b = 1.0;
  }
  return vec3(color_srgb_to_linear(rgb.r), color_srgb_to_linear(rgb.g), color_srgb_to_linear(rgb.b));
}

/* Octahedral normal decoding (matching src/util/types_normal.h) */
vec3 decode_packed_normal(uint value)
{
  const uint mu = 0xFFFFu;
  const float inv_hmu = 2.0 / float(mu);
  float nx = float(value & mu) * inv_hmu - 1.0;
  float ny = float((value >> 16u) & mu) * inv_hmu - 1.0;
  float nz = 1.0 - abs(nx) - abs(ny);
  float t = max(-nz, 0.0);
  nx += copysignf(t, -nx);
  ny += copysignf(t, -ny);
  return normalize(vec3(nx, ny, nz));
}

#endif /* VULKAN_SHADERS_COMMON_GLSL */
