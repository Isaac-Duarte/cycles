/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#pragma once

/* Shared CPU/GPU ABI for the Cycles Vulkan compute backend.
 *
 * Every struct in this header uses explicit scalar layout with zero implicit padding
 * so GLSL 460 shaders using `GL_EXT_scalar_block_layout` and `GL_EXT_buffer_reference`
 * match C++ byte-for-byte. */

#include <cstddef>
#include <cstdint>

#include "kernel/integrator/state.h"
#include "kernel/types.h"
#include "util/types_image.h"

CCL_NAMESPACE_BEGIN

/* --------------------------------------------------------------------
 * Workgroup sizes (must match `layout(local_size_x = ...) in;` in `.comp` shaders).
 */

static constexpr uint32_t VULKAN_LOCAL_SIZE_SVM = 32;
static constexpr uint32_t VULKAN_LOCAL_SIZE_INTEGRATOR = 64;
static constexpr uint32_t VULKAN_LOCAL_SIZE_SCAN = 256;
static constexpr uint32_t VULKAN_LOCAL_SIZE_SORT = 1024;

/* Specialization constant IDs shared across C++ pipeline creation and GLSL shaders. */
static constexpr uint32_t VULKAN_SPEC_ID_USE_HWRT = 0;
static constexpr uint32_t VULKAN_SPEC_ID_SVM_STACK_SIZE = 1;
static constexpr uint32_t VULKAN_SPEC_ID_SVM_FEATURES = 2;
static constexpr uint32_t VULKAN_SPEC_ID_MAX_CLOSURES = 3;

/* Scene SVM feature bitmask for SPEC_SVM_FEATURES (constant_id = 2). */
static constexpr uint32_t VULKAN_SVM_FEATURE_PRINCIPLED = (1u << 0u);
static constexpr uint32_t VULKAN_SVM_FEATURE_NOISE_PROCEDURAL = (1u << 1u);
static constexpr uint32_t VULKAN_SVM_FEATURE_SKY = (1u << 2u);
static constexpr uint32_t VULKAN_SVM_FEATURE_IMAGE_TEX = (1u << 3u);
static constexpr uint32_t VULKAN_SVM_FEATURE_VOLUME = (1u << 4u);
static constexpr uint32_t VULKAN_SVM_FEATURE_BUMP = (1u << 5u);
static constexpr uint32_t VULKAN_SVM_FEATURE_SSS = (1u << 6u);
static constexpr uint32_t VULKAN_SVM_FEATURE_TRANSPARENT = (1u << 7u);
static constexpr uint32_t VULKAN_SVM_FEATURE_GLOSSY_GLASS = (1u << 8u);
static constexpr uint32_t VULKAN_SVM_FEATURE_ALL = 0xFFFFFFFFu;

inline uint32_t vulkan_kernel_local_size(const DeviceKernel kernel)
{
  switch (kernel) {
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE_RAYTRACE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_BACKGROUND:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SHADOW:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_NEE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_FORWARD:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_VOLUME:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_VOLUME_RAY_MARCHING:
    case DEVICE_KERNEL_SHADER_EVAL_BACKGROUND:
    case DEVICE_KERNEL_SHADER_EVAL_VOLUME_DENSITY:
    case DEVICE_KERNEL_SHADER_EVAL_DISPLACE:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_MNEE:
      return VULKAN_LOCAL_SIZE_SVM;
    case DEVICE_KERNEL_INTEGRATOR_SORT_BUCKET_PASS:
    case DEVICE_KERNEL_INTEGRATOR_SORT_WRITE_PASS:
      return VULKAN_LOCAL_SIZE_SORT;
    case DEVICE_KERNEL_INTEGRATOR_QUEUED_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_QUEUED_SHADOW_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_ACTIVE_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_TERMINATED_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_TERMINATED_SHADOW_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_COMPACT_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_COMPACT_SHADOW_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_SORTED_PATHS_ARRAY:
    case DEVICE_KERNEL_PREFIX_SUM:
      return VULKAN_LOCAL_SIZE_SCAN;
    default:
      return VULKAN_LOCAL_SIZE_INTEGRATOR;
  }
}

/* --------------------------------------------------------------------
 * Descriptor & Push Constant ABI (shared across ALL compute pipelines).
 *
 * Descriptor set 0:
 *   binding 0: VK_DESCRIPTOR_TYPE_STORAGE_BUFFER          -> VulkanKernelParams (scalar, read-only)
 *   binding 1: VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR -> scene TLAS (or empty dummy TLAS
 *              when BVH2 mode is active; bound whenever device supports VK_KHR_ray_query)
 *   binding 2: VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER[] -> bindless 2D textures (up to 4096,
 *              PARTIALLY_BOUND | UPDATE_AFTER_BIND; indexed by uint(KernelImageInfo.data))
 *   binding 3: VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER[] -> bindless 3D textures (up to 512,
 *              PARTIALLY_BOUND | UPDATE_AFTER_BIND)
 *   binding 4: VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR[] -> bindless per-object
 *              1-instance world-space TLASes (up to 4096, PARTIALLY_BOUND | UPDATE_AFTER_BIND;
 *              indexed by Cycles object index; guarded by VulkanKernelParams::has_bindless_blas)
 *
 * Push constants (VK_SHADER_STAGE_COMPUTE_BIT, offset 0, size 112 bytes):
 *   VulkanPushArgs
 *
 * Encoding of `args[i]` from `DeviceKernelArguments`:
 *   POINTER             -> uint64_t VkDeviceAddress (0 for nullptr)
 *   INT32               -> uint64_t(uint32_t(int32_val))      (GLSL: `int(uint(pc.args[i]))`)
 *   FLOAT32             -> uint64_t(float_bits_u32)           (GLSL: `uintBitsToFloat(uint(pc.args[i]))`)
 *   KERNEL_FILM_CONVERT -> uint64_t BDA of `VulkanKernelParams::film_convert`
 */

static constexpr uint32_t VULKAN_MAX_PUSH_ARGS = 12;
static constexpr uint32_t VULKAN_MAX_BINDLESS_IMAGES_2D = 4096;
static constexpr uint32_t VULKAN_MAX_BINDLESS_IMAGES_3D = 512;
static constexpr uint32_t VULKAN_MAX_BINDLESS_BLAS = 4096;

struct VulkanPushArgs {
  uint64_t params_bda;
  uint32_t work_size;
  uint32_t arg_count;
  uint64_t args[VULKAN_MAX_PUSH_ARGS];
};

static_assert(sizeof(VulkanPushArgs) == 112, "VulkanPushArgs must be 112 bytes (<= 128B min)");
static_assert(offsetof(VulkanPushArgs, params_bda) == 0);
static_assert(offsetof(VulkanPushArgs, work_size) == 8);
static_assert(offsetof(VulkanPushArgs, arg_count) == 12);
static_assert(offsetof(VulkanPushArgs, args) == 16);

/* --------------------------------------------------------------------
 * Scalar-layout subset of KernelData exposed to Vulkan shaders.
 */

struct VulkanCamera {
  int32_t type;
  float width;
  float height;
  float nearclip;

  float cliplength;
  float aperturesize;
  float focaldistance;
  float blades;

  float bladesrotation;
  float inv_aperture_ratio;
  float shuttertime;
  float differential_scale;

  float sensorwidth;
  float sensorheight;
  int32_t is_inside_volume;
  int32_t pad0;

  /* Affine 4x3 transforms (3 rows of float4, matching ccl::Transform). */
  float cameratoworld[12];
  float worldtocamera[12];

  /* 4x4 projection transforms (4 rows of float4, matching ccl::ProjectionTransform). */
  float rastertocamera[16];
  float rastertoworld[16];
  float worldtoraster[16];
  float screentoworld[16];

  float dx[4];
  float dy[4];
};
static_assert(sizeof(VulkanCamera) == 448);

struct VulkanBVH {
  int32_t root;
  int32_t have_motion;
  int32_t have_curves;
  int32_t have_points;

  int32_t have_volumes;
  int32_t bvh_layout;
  int32_t use_bvh_steps;
  int32_t pad0;
};
static_assert(sizeof(VulkanBVH) == 32);

struct VulkanBackground {
  int32_t surface_shader;
  int32_t volume_shader;
  int32_t transparent;
  float transparent_roughness_squared_threshold;

  int32_t use_mis;
  int32_t map_res_x;
  int32_t map_res_y;
  float map_weight;

  float sun_weight;
  float portal_weight;
  int32_t lightgroup;
  int32_t object_index;

  float sun[4];
};
static_assert(sizeof(VulkanBackground) == 64);

struct VulkanFilm {
  int32_t pass_flag;
  int32_t light_pass_flag;
  int32_t pass_stride;
  int32_t pass_combined;

  int32_t pass_sample_count;
  int32_t pass_adaptive_aux_buffer;
  int32_t pass_depth;
  int32_t pass_normal;

  int32_t pass_position;
  int32_t pass_uv;
  int32_t pass_diffuse_color;
  int32_t pass_emission;

  int32_t pass_background;
  float exposure;
  float pass_alpha_threshold;
  int32_t is_rec709;

  float xyz_to_r[4];
  float xyz_to_g[4];
  float xyz_to_b[4];
  float rgb_to_y[4];
};
static_assert(sizeof(VulkanFilm) == 128);

struct VulkanIntegrator {
  int32_t use_direct_light;
  int32_t use_light_mis;
  int32_t use_light_tree;
  int32_t num_lights;

  int32_t num_distant_lights;
  int32_t num_background_lights;
  int32_t num_distribution;
  float distribution_pdf_triangles;

  float distribution_pdf_lights;
  float light_inv_rr_threshold;
  int32_t min_bounce;
  int32_t max_bounce;

  int32_t max_diffuse_bounce;
  int32_t max_glossy_bounce;
  int32_t max_transmission_bounce;
  int32_t max_volume_bounce;

  int32_t transparent_min_bounce;
  int32_t transparent_max_bounce;
  int32_t transparent_shadows;
  int32_t caustics_reflective;

  int32_t caustics_refractive;
  float filter_glossy;
  int32_t seed;
  float sample_clamp_direct;

  float sample_clamp_indirect;
  int32_t sampling_pattern;
  float scrambling_distance;
  int32_t tabulated_sobol_sequence_size;

  int32_t sobol_index_mask;
  int32_t filter_closures;
  float pixel_jitter_x;
  float pixel_jitter_y;
};
static_assert(sizeof(VulkanIntegrator) == 128);

struct VulkanKernelData {
  uint64_t kernel_features;
  uint32_t max_closures;
  uint32_t max_shaders;

  int32_t filter_table_offset;
  int32_t pad0;
  int32_t pad1;
  int32_t pad2;

  VulkanCamera cam;
  VulkanBVH bvh;
  VulkanBackground background;
  VulkanFilm film;
  VulkanIntegrator integrator;
};
static_assert(sizeof(VulkanKernelData) == 832);
static_assert(offsetof(VulkanKernelData, cam) == 32);
static_assert(offsetof(VulkanKernelData, bvh) == 480);
static_assert(offsetof(VulkanKernelData, background) == 512);
static_assert(offsetof(VulkanKernelData, film) == 576);
static_assert(offsetof(VulkanKernelData, integrator) == 704);

/* --------------------------------------------------------------------
 * Scene Global Data Arrays (every entry in src/kernel/data_arrays.h as a uint64_t BDA).
 */

struct VulkanDataArrays {
  /* BVH2 */
  uint64_t bvh_nodes;
  uint64_t bvh_leaf_nodes;
  uint64_t prim_type;
  uint64_t prim_visibility;
  uint64_t prim_index;
  uint64_t prim_object;
  uint64_t object_node;
  uint64_t prim_time;

  /* Objects */
  uint64_t objects;
  uint64_t object_motion_pass;
  uint64_t object_motion;
  uint64_t object_flag;
  uint64_t object_prim_offset;

  /* Cameras */
  uint64_t camera_motion;

  /* Triangles */
  uint64_t tri_shader;
  uint64_t tri_vindex;
  uint64_t tri_verts;

  /* Curves */
  uint64_t curves;
  uint64_t curve_keys;
  uint64_t curve_segments;

  /* Pointclouds */
  uint64_t points;
  uint64_t points_shader;

  /* Attributes */
  uint64_t attributes_map;
  uint64_t attributes_float;
  uint64_t attributes_float2;
  uint64_t attributes_float3;
  uint64_t attributes_float4;
  uint64_t attributes_uchar4;
  uint64_t attributes_normal;
  uint64_t attributes_quaternion;
  uint64_t attributes_spherical_harmonics_rest;

  /* Lights */
  uint64_t light_distribution;
  uint64_t lights;
  uint64_t light_background_marginal_cdf;
  uint64_t light_background_conditional_cdf;

  /* Light tree */
  uint64_t light_tree_nodes;
  uint64_t light_tree_emitters;
  uint64_t light_to_tree;
  uint64_t object_lookup_offset;
  uint64_t triangle_to_tree;

  /* Particles */
  uint64_t particles;

  /* Shaders */
  uint64_t svm_nodes;
  uint64_t shaders;

  /* Lookup tables & sampling */
  uint64_t lookup_table;
  uint64_t sample_pattern_lut;
  uint64_t ies;

  /* Volumes */
  uint64_t volume_tree_nodes;
  uint64_t volume_tree_roots;
  uint64_t volume_tree_root_ids;
  uint64_t volume_step_size;

  /* Image textures */
  uint64_t image_textures;
  uint64_t image_texture_tile_descriptors;
  uint64_t image_texture_tile_access_state;
  uint64_t image_texture_udims;
  uint64_t image_info;
};
static_assert(sizeof(VulkanDataArrays) == 55 * 8);

/* --------------------------------------------------------------------
 * IntegratorStateGPU SoA Buffer Device Addresses.
 *
 * NOTE on element types allocated by PathTraceWorkGPU::alloc_integrator_soa():
 *   - FloatCompressedOnGPU -> uint16_t (IEEE-754 fp16 half)
 *   - SpectrumCompressedOnGPU -> uint16_t[3] (packed_half3, 6 bytes)
 *   - PackedSpectrum / packed_float3 -> float[3] (12 bytes)
 */

static constexpr uint32_t VULKAN_INTEGRATOR_KERNEL_NUM = 18;
static constexpr uint32_t VULKAN_SHADOW_ISECT_SIZE = 4;

static_assert(DEVICE_GPU_KERNEL_INTEGRATOR_NUM == VULKAN_INTEGRATOR_KERNEL_NUM,
              "Update VULKAN_INTEGRATOR_KERNEL_NUM if DeviceKernel changes");
static_assert(INTEGRATOR_SHADOW_ISECT_SIZE_GPU == VULKAN_SHADOW_ISECT_SIZE,
              "Update VULKAN_SHADOW_ISECT_SIZE if INTEGRATOR_SHADOW_ISECT_SIZE_GPU changes");

struct VulkanIntegratorState {
  /* path */
  uint64_t path_render_pixel_index;     /* uint32_t* */
  uint64_t path_sample;                 /* uint32_t* */
  uint64_t path_bounce;                 /* uint16_t* */
  uint64_t path_transparent_bounce;     /* uint16_t* */
  uint64_t path_diffuse_bounce;         /* uint16_t* */
  uint64_t path_glossy_bounce;          /* uint16_t* */
  uint64_t path_transmission_bounce;    /* uint16_t* */
  uint64_t path_volume_bounce;          /* uint16_t* */
  uint64_t path_volume_bounds_bounce;   /* uint16_t* */
  uint64_t path_queued_kernel;          /* uint16_t* */
  uint64_t path_rng_pixel;              /* uint32_t* */
  uint64_t path_rng_offset;             /* uint16_t* */
  uint64_t path_visibility;             /* uint8_t*  */
  uint64_t path_flag;                   /* uint32_t* */
  uint64_t path_mnee;                   /* uint8_t*  */
  uint64_t path_optical_depth;          /* float*    */
  uint64_t path_mis_ray_pdf;            /* float*    */
  uint64_t path_mis_origin_n;           /* float[3]* */
  uint64_t path_min_ray_pdf;            /* float*    */
  uint64_t path_continuation_prob;      /* uint16_t* (half) */
  uint64_t path_throughput;             /* float[3]* */
  uint64_t path_shader_sort_key;        /* uint32_t* */

  /* ray */
  uint64_t ray_P;                       /* float[3]* */
  uint64_t ray_D;                       /* float[3]* */
  uint64_t ray_tmin;                    /* float*    */
  uint64_t ray_tmax;                    /* float*    */
  uint64_t ray_dP;                      /* float*    */
  uint64_t ray_dD;                      /* uint16_t* (half) */
  uint64_t ray_time;                    /* uint16_t* (half) */
  uint64_t ray_previous_dt;             /* float*    */

  /* isect */
  uint64_t isect_t;                     /* float*    */
  uint64_t isect_u;                     /* float*    */
  uint64_t isect_v;                     /* float*    */
  uint64_t isect_prim;                  /* int32_t*  */
  uint64_t isect_object;                /* int32_t*  */
  uint64_t isect_type;                  /* int32_t*  */

  /* shadow_path */
  uint64_t shadow_path_render_pixel_index;   /* uint32_t* */
  uint64_t shadow_path_sample;               /* uint32_t* */
  uint64_t shadow_path_rng_pixel;            /* uint32_t* */
  uint64_t shadow_path_rng_offset;           /* uint16_t* */
  uint64_t shadow_path_bounce;               /* uint16_t* */
  uint64_t shadow_path_transparent_bounce;   /* uint16_t* */
  uint64_t shadow_path_diffuse_bounce;       /* uint16_t* */
  uint64_t shadow_path_glossy_bounce;        /* uint16_t* */
  uint64_t shadow_path_transmission_bounce;  /* uint16_t* */
  uint64_t shadow_path_volume_bounds_bounce; /* uint16_t* */
  uint64_t shadow_path_queued_kernel;        /* uint16_t* */
  uint64_t shadow_path_visibility;           /* uint8_t*  */
  uint64_t shadow_path_flag;                 /* uint32_t* */
  uint64_t shadow_path_throughput;           /* float[3]* */
  uint64_t shadow_path_packed_num_hits;      /* uint16_t* */
  uint64_t shadow_path_lightgroup;           /* uint8_t*  */
  uint64_t shadow_path_bsdf_eval_average;    /* float*    */

  /* shadow_ray */
  uint64_t shadow_ray_P;                /* float[3]* */
  uint64_t shadow_ray_D;                /* float[3]* */
  uint64_t shadow_ray_tmin;             /* float*    */
  uint64_t shadow_ray_tmax;             /* float*    */
  uint64_t shadow_ray_dP;               /* float*    */
  uint64_t shadow_ray_self_light_object;/* int32_t*  */
  uint64_t shadow_ray_self_light_prim;  /* int32_t*  */
  uint64_t shadow_ray_time;             /* uint16_t* (half) */
  uint64_t shadow_ray_dD;               /* uint16_t* (half) */

  /* shadow_isect[0..3] */
  uint64_t shadow_isect_t[VULKAN_SHADOW_ISECT_SIZE];      /* float*   */
  uint64_t shadow_isect_u[VULKAN_SHADOW_ISECT_SIZE];      /* float*   */
  uint64_t shadow_isect_v[VULKAN_SHADOW_ISECT_SIZE];      /* float*   */
  uint64_t shadow_isect_prim[VULKAN_SHADOW_ISECT_SIZE];   /* int32_t* */
  uint64_t shadow_isect_object[VULKAN_SHADOW_ISECT_SIZE]; /* int32_t* */
  uint64_t shadow_isect_type[VULKAN_SHADOW_ISECT_SIZE];   /* int32_t* */

  /* Wavefront queue & sort control */
  uint64_t queue_counter;               /* IntegratorQueueCounter* */
  uint64_t sort_key_counter[VULKAN_INTEGRATOR_KERNEL_NUM]; /* int32_t* */
  uint64_t next_shadow_path_index;      /* int32_t* */
  uint64_t next_main_path_index;        /* int32_t* */
  uint64_t sort_partition_key_offsets;  /* int32_t* */

  uint32_t sort_partition_divisor;
  uint32_t pad0;
};
static_assert(sizeof(VulkanIntegratorState) == (22 + 8 + 6 + 17 + 9 + 24 + 1 + 18 + 3) * 8 + 8);

/* --------------------------------------------------------------------
 * Append-Only Extended ABI (Wave 4+ parity: Tables, Panorama/DOF/Motion Camera,
 * Volumes, SSS, MNEE, Full Passes, Light Linking, FilmConvert).
 *
 * Appended strictly AFTER `VulkanIntegratorState` so all existing offsets
 * (`data` @ 0, `arrays` @ 832, `state` @ 1272) remain 100% backward-compatible.
 */

static constexpr uint32_t VULKAN_MAX_VOLUME_STACK_SIZE = 32;
static constexpr uint32_t VULKAN_LIGHT_LINK_SET_MAX = 64;

static_assert(MAX_VOLUME_STACK_SIZE == VULKAN_MAX_VOLUME_STACK_SIZE,
              "Update VULKAN_MAX_VOLUME_STACK_SIZE if MAX_VOLUME_STACK_SIZE changes");
static_assert(LIGHT_LINK_SET_MAX == VULKAN_LIGHT_LINK_SET_MAX,
              "Update VULKAN_LIGHT_LINK_SET_MAX if LIGHT_LINK_SET_MAX changes");

struct VulkanTables {
  int32_t filter_table_offset;
  int32_t ggx_E;
  int32_t ggx_Eavg;
  int32_t ggx_glass_E;

  int32_t ggx_glass_Eavg;
  int32_t ggx_glass_inv_E;
  int32_t ggx_glass_inv_Eavg;
  int32_t sheen_ltc;

  int32_t ggx_gen_schlick_ior_s;
  int32_t ggx_gen_schlick_s;
  int32_t thin_film_table;
  int32_t pad0;
};
static_assert(sizeof(VulkanTables) == 48);

struct VulkanCameraExt {
  int32_t use_dof_or_motion_blur;
  int32_t num_motion_steps;
  int32_t have_perspective_motion;
  int32_t shutter_table_offset;

  int32_t panorama_type;
  int32_t rolling_shutter_type;
  int32_t motion_position;
  int32_t pad0;

  float fisheye_fov;
  float fisheye_lens;
  float fisheye_lens_polynomial_bias;
  float rolling_shutter_duration;

  float equirectangular_range[4];
  float fisheye_lens_polynomial_coefficients[4];
  float central_cylindrical_range[4];

  float interocular_offset;
  float convergence_distance;
  float pole_merge_angle_from;
  float pole_merge_angle_to;

  /* Additional 4x4 projection transforms (4 rows of float4). */
  float ndctoworld[16];
  float worldtoscreen[16];
  float worldtondc[16];
  float perspective_pre[16];
  float perspective_post[16];
};
static_assert(sizeof(VulkanCameraExt) == 432);

struct VulkanIntegratorExt {
  int32_t ao_bounces;
  float ao_bounces_distance;
  float ao_bounces_factor;
  float ao_additive_factor;

  float differential_widen_scale;
  int32_t use_caustics;
  int32_t blue_noise_sequence_length;
  int32_t use_volumes;

  int32_t volume_ray_marching;
  int32_t volume_max_steps;
  int32_t has_shadow_catcher;
  int32_t direct_light_sampling_type;

  /* Additional KernelBackground / KernelBVH / KernelData scalars. */
  float background_map_dD;
  int32_t bvh_curve_subdivisions;
  uint32_t bvh_use_hwrt;
  uint32_t volume_stack_size;
};
static_assert(sizeof(VulkanIntegratorExt) == 64);

struct VulkanFilmExt {
  float rec709_to_r[4];
  float rec709_to_g[4];
  float rec709_to_b[4];
  float white_xyz[4];

  int32_t pass_roughness;
  int32_t pass_motion;
  int32_t pass_motion_weight;
  int32_t pass_object_id;

  int32_t pass_material_id;
  int32_t pass_glossy_color;
  int32_t pass_transmission_color;
  int32_t pass_diffuse_direct;

  int32_t pass_diffuse_indirect;
  int32_t pass_glossy_direct;
  int32_t pass_glossy_indirect;
  int32_t pass_transmission_direct;

  int32_t pass_transmission_indirect;
  int32_t pass_volume_direct;
  int32_t pass_volume_indirect;
  int32_t pass_volume_scatter;

  int32_t pass_volume_transmit;
  int32_t pass_volume_majorant;
  int32_t pass_volume_majorant_sample_count;
  int32_t pass_ao;

  int32_t pass_mist;
  float mist_start;
  float mist_inv_depth;
  float mist_falloff;

  int32_t pass_aov_color;
  int32_t pass_aov_value;
  int32_t pass_lightgroup;
  int32_t pass_shadow_catcher;

  int32_t pass_shadow_catcher_sample_count;
  int32_t pass_shadow_catcher_matte;
  int32_t pass_denoising_albedo;
  int32_t pass_denoising_normal;

  int32_t pass_denoising_roughness;
  int32_t pass_denoising_depth;
  int32_t pass_cryptomatte;
  int32_t cryptomatte_passes;

  int32_t cryptomatte_depth;
  int32_t denoising_pass_flag;
  int32_t use_approximate_shadow_catcher;
  int32_t pad0;
};
static_assert(sizeof(VulkanFilmExt) == 224);

struct VulkanSceneExt {
  float scene_time;
  float scene_frame;
  int32_t bake_use;
  int32_t bake_object_index;

  int32_t bake_tri_offset;
  int32_t bake_use_camera;
  float image_mip_bias;
  uint32_t pad0;

  uint32_t light_link_sets[VULKAN_LIGHT_LINK_SET_MAX];
};
static_assert(sizeof(VulkanSceneExt) == 288);

struct VulkanKernelDataExt {
  VulkanTables tables;
  VulkanCameraExt cam;
  VulkanIntegratorExt integrator;
  VulkanFilmExt film;
  VulkanSceneExt scene;
};
static_assert(sizeof(VulkanKernelDataExt) == 48 + 432 + 64 + 224 + 288);
static_assert(offsetof(VulkanKernelDataExt, tables) == 0);
static_assert(offsetof(VulkanKernelDataExt, cam) == 48);
static_assert(offsetof(VulkanKernelDataExt, integrator) == 480);
static_assert(offsetof(VulkanKernelDataExt, film) == 544);
static_assert(offsetof(VulkanKernelDataExt, scene) == 768);

struct VulkanIntegratorStateExt {
  /* Additional path SoA fields */
  uint64_t path_portal_bounce;                 /* uint16_t*     */
  uint64_t path_mnee_shadow_state;             /* int32_t*      */
  uint64_t path_mis_ray_object;                /* int32_t*      */
  uint64_t path_pass_diffuse_weight;           /* uint16_t[3]*  (packed_half3) */
  uint64_t path_pass_glossy_weight;            /* uint16_t[3]*  (packed_half3) */
  uint64_t path_denoising_feature_throughput;  /* uint16_t[3]*  (packed_half3) */

  /* subsurface SoA fields */
  uint64_t subsurface_radius;                  /* float[3]*     */
  uint64_t subsurface_N;                       /* float[3]*     */
  uint64_t subsurface_albedo;                  /* uint16_t[3]*  (packed_half3) */
  uint64_t subsurface_anisotropy;              /* uint16_t*     (half) */

  /* volume_stack[0..31] SoA fields */
  uint64_t volume_stack_object[VULKAN_MAX_VOLUME_STACK_SIZE]; /* int32_t* */
  uint64_t volume_stack_shader[VULKAN_MAX_VOLUME_STACK_SIZE]; /* int32_t* */

  /* shadow_volume_stack[0..31] SoA fields */
  uint64_t shadow_volume_stack_object[VULKAN_MAX_VOLUME_STACK_SIZE]; /* int32_t* */
  uint64_t shadow_volume_stack_shader[VULKAN_MAX_VOLUME_STACK_SIZE]; /* int32_t* */

  /* Additional shadow_path SoA fields */
  uint64_t shadow_path_portal_bounce;          /* uint16_t*     */
  uint64_t shadow_path_unshadowed_throughput;  /* float[3]*     */
  uint64_t shadow_path_pass_diffuse_weight;    /* uint16_t[3]*  (packed_half3) */
  uint64_t shadow_path_pass_glossy_weight;     /* uint16_t[3]*  (packed_half3) */

  /* shadow_link SoA fields */
  uint64_t shadow_link_dedicated_light_weight; /* uint16_t*     */
  uint64_t shadow_link_last_isect_prim;        /* int32_t*      */
  uint64_t shadow_link_last_isect_object;      /* int32_t*      */
};
static_assert(sizeof(VulkanIntegratorStateExt) == (6 + 4 + 64 + 64 + 4 + 3) * 8);

/* Exact scalar mirror of KernelFilmConvert (96 bytes). Populated in VulkanKernelParams
 * by VulkanDeviceQueue::enqueue() whenever DeviceKernelArguments::KERNEL_FILM_CONVERT is used. */
struct VulkanFilmConvert {
  int32_t pass_offset;
  int32_t pass_stride;

  int32_t pass_use_exposure;
  int32_t pass_use_filter;

  int32_t pass_divide;
  int32_t pass_indirect;

  int32_t pass_combined;
  int32_t pass_sample_count;
  int32_t pass_adaptive_aux_buffer;
  int32_t pass_motion_weight;
  int32_t pass_shadow_catcher;
  int32_t pass_shadow_catcher_sample_count;
  int32_t pass_shadow_catcher_matte;
  int32_t pass_background;

  float scale;
  float exposure;
  float scale_exposure;

  int32_t use_approximate_shadow_catcher;
  int32_t use_approximate_shadow_catcher_background;
  int32_t show_active_pixels;

  int32_t num_components;
  int32_t pixel_stride;
  int32_t is_denoised;
  int32_t pad1;
};
static_assert(sizeof(VulkanFilmConvert) == 96);
static_assert(sizeof(VulkanFilmConvert) == sizeof(KernelFilmConvert));
static_assert(offsetof(VulkanFilmConvert, pass_offset) == offsetof(KernelFilmConvert, pass_offset));
static_assert(offsetof(VulkanFilmConvert, pass_stride) == offsetof(KernelFilmConvert, pass_stride));
static_assert(offsetof(VulkanFilmConvert, pass_use_exposure) ==
              offsetof(KernelFilmConvert, pass_use_exposure));
static_assert(offsetof(VulkanFilmConvert, pass_use_filter) ==
              offsetof(KernelFilmConvert, pass_use_filter));
static_assert(offsetof(VulkanFilmConvert, pass_divide) == offsetof(KernelFilmConvert, pass_divide));
static_assert(offsetof(VulkanFilmConvert, pass_indirect) ==
              offsetof(KernelFilmConvert, pass_indirect));
static_assert(offsetof(VulkanFilmConvert, pass_combined) ==
              offsetof(KernelFilmConvert, pass_combined));
static_assert(offsetof(VulkanFilmConvert, pass_sample_count) ==
              offsetof(KernelFilmConvert, pass_sample_count));
static_assert(offsetof(VulkanFilmConvert, pass_adaptive_aux_buffer) ==
              offsetof(KernelFilmConvert, pass_adaptive_aux_buffer));
static_assert(offsetof(VulkanFilmConvert, pass_motion_weight) ==
              offsetof(KernelFilmConvert, pass_motion_weight));
static_assert(offsetof(VulkanFilmConvert, pass_shadow_catcher) ==
              offsetof(KernelFilmConvert, pass_shadow_catcher));
static_assert(offsetof(VulkanFilmConvert, pass_shadow_catcher_sample_count) ==
              offsetof(KernelFilmConvert, pass_shadow_catcher_sample_count));
static_assert(offsetof(VulkanFilmConvert, pass_shadow_catcher_matte) ==
              offsetof(KernelFilmConvert, pass_shadow_catcher_matte));
static_assert(offsetof(VulkanFilmConvert, pass_background) ==
              offsetof(KernelFilmConvert, pass_background));
static_assert(offsetof(VulkanFilmConvert, scale) == offsetof(KernelFilmConvert, scale));
static_assert(offsetof(VulkanFilmConvert, exposure) == offsetof(KernelFilmConvert, exposure));
static_assert(offsetof(VulkanFilmConvert, scale_exposure) ==
              offsetof(KernelFilmConvert, scale_exposure));
static_assert(offsetof(VulkanFilmConvert, use_approximate_shadow_catcher) ==
              offsetof(KernelFilmConvert, use_approximate_shadow_catcher));
static_assert(offsetof(VulkanFilmConvert, use_approximate_shadow_catcher_background) ==
              offsetof(KernelFilmConvert, use_approximate_shadow_catcher_background));
static_assert(offsetof(VulkanFilmConvert, show_active_pixels) ==
              offsetof(KernelFilmConvert, show_active_pixels));
static_assert(offsetof(VulkanFilmConvert, num_components) ==
              offsetof(KernelFilmConvert, num_components));
static_assert(offsetof(VulkanFilmConvert, pixel_stride) ==
              offsetof(KernelFilmConvert, pixel_stride));
static_assert(offsetof(VulkanFilmConvert, is_denoised) == offsetof(KernelFilmConvert, is_denoised));

struct VulkanKernelParams {
  VulkanKernelData data;
  VulkanDataArrays arrays;
  VulkanIntegratorState state;

  /* Wave 4+ appended extensions (backward-compatible with existing offsets). */
  VulkanKernelDataExt data_ext;
  VulkanIntegratorStateExt state_ext;
  VulkanFilmConvert film_convert;

  /* Appended volume guiding denoised pass offsets (4456 / 4460; preserves all prior offsets). */
  int32_t pass_volume_scatter_denoised;
  int32_t pass_volume_transmit_denoised;

  /* Appended bindless per-object acceleration structure array flag (offset 4464). */
  uint32_t has_bindless_blas;
  uint32_t pad_bindless_blas;
};
static_assert(offsetof(VulkanKernelParams, data) == 0);
static_assert(offsetof(VulkanKernelParams, arrays) == 832);
static_assert(offsetof(VulkanKernelParams, state) == 1272);
static_assert(offsetof(VulkanKernelParams, data_ext) == 2144);
static_assert(offsetof(VulkanKernelParams, state_ext) == 3200);
static_assert(offsetof(VulkanKernelParams, film_convert) == 4360);
static_assert(offsetof(VulkanKernelParams, pass_volume_scatter_denoised) == 4456);
static_assert(offsetof(VulkanKernelParams, pass_volume_transmit_denoised) == 4460);
static_assert(offsetof(VulkanKernelParams, has_bindless_blas) == 4464);
static_assert(offsetof(VulkanKernelParams, pad_bindless_blas) == 4468);
static_assert(sizeof(VulkanKernelParams) == 4472);

/* --------------------------------------------------------------------
 * Host Cycles Struct Layout Assertions (for GLSL scalar-layout mirrors).
 */

static_assert(sizeof(packed_float3) == 12);
static_assert(sizeof(packed_uint3) == 12);
static_assert(sizeof(Transform) == 48);
static_assert(sizeof(ProjectionTransform) == 64);

static_assert(sizeof(IntegratorQueueCounter) == (VULKAN_INTEGRATOR_KERNEL_NUM + 1) * 4);
static_assert(offsetof(IntegratorQueueCounter, num_queued) == 0);
static_assert(offsetof(IntegratorQueueCounter, cache_miss) == VULKAN_INTEGRATOR_KERNEL_NUM * 4);

static_assert(sizeof(KernelWorkTile) == 44);
static_assert(offsetof(KernelWorkTile, x) == 0);
static_assert(offsetof(KernelWorkTile, y) == 4);
static_assert(offsetof(KernelWorkTile, w) == 8);
static_assert(offsetof(KernelWorkTile, h) == 12);
static_assert(offsetof(KernelWorkTile, start_sample) == 16);
static_assert(offsetof(KernelWorkTile, num_samples) == 20);
static_assert(offsetof(KernelWorkTile, sample_offset) == 24);
static_assert(offsetof(KernelWorkTile, offset) == 28);
static_assert(offsetof(KernelWorkTile, stride) == 32);
static_assert(offsetof(KernelWorkTile, path_index_offset) == 36);
static_assert(offsetof(KernelWorkTile, work_size) == 40);

static_assert(sizeof(KernelShader) == 32);
static_assert(offsetof(KernelShader, constant_emission) == 0);
static_assert(offsetof(KernelShader, cryptomatte_id) == 12);
static_assert(offsetof(KernelShader, flags) == 16);
static_assert(offsetof(KernelShader, pass_id) == 20);

static_assert(sizeof(KernelObject) == 256);
static_assert(offsetof(KernelObject, tfm) == 0);
static_assert(offsetof(KernelObject, itfm) == 48);
static_assert(offsetof(KernelObject, pass_id) == 96);
static_assert(offsetof(KernelObject, random_number) == 100);
static_assert(offsetof(KernelObject, color) == 104);
static_assert(offsetof(KernelObject, alpha) == 116);
static_assert(offsetof(KernelObject, particle_index) == 120);
static_assert(offsetof(KernelObject, attribute_map_offset) == 152);
static_assert(offsetof(KernelObject, visibility) == 204);
static_assert(offsetof(KernelObject, primitive_type) == 208);

static_assert(sizeof(KernelLightDistribution) == 16);
static_assert(offsetof(KernelLightDistribution, totarea) == 0);
static_assert(offsetof(KernelLightDistribution, prim) == 4);
static_assert(offsetof(KernelLightDistribution, visibility_flag) == 8);
static_assert(offsetof(KernelLightDistribution, object_id) == 12);

static_assert(sizeof(KernelLight) == 112);
static_assert(offsetof(KernelLight, type) == 0);
static_assert(offsetof(KernelLight, co) == 4);
static_assert(offsetof(KernelLight, shader_id) == 16);
static_assert(offsetof(KernelLight, object_id) == 20);
static_assert(offsetof(KernelLight, max_bounces) == 24);
static_assert(offsetof(KernelLight, strength) == 28);
static_assert(offsetof(KernelLight, use_caustics) == 40);

static_assert(sizeof(AttributeMap) == 16);
static_assert(offsetof(AttributeMap, id) == 0);
static_assert(offsetof(AttributeMap, offset) == 8);
static_assert(offsetof(AttributeMap, element) == 12);
static_assert(offsetof(AttributeMap, type) == 14);

static_assert(sizeof(KernelImageInfo) == 40);
static_assert(offsetof(KernelImageInfo, data) == 0);
static_assert(offsetof(KernelImageInfo, data_type) == 8);
static_assert(offsetof(KernelImageInfo, interpolation) == 12);
static_assert(offsetof(KernelImageInfo, extension) == 16);
static_assert(offsetof(KernelImageInfo, width) == 20);
static_assert(offsetof(KernelImageInfo, height) == 24);
static_assert(offsetof(KernelImageInfo, inv_width) == 28);
static_assert(offsetof(KernelImageInfo, inv_height) == 32);

static_assert(sizeof(KernelImageTexture) == 112);
static_assert(offsetof(KernelImageTexture, image_info_id) == 0);
static_assert(offsetof(KernelImageTexture, tile_descriptor_offset) == 4);
static_assert(offsetof(KernelImageTexture, width) == 20);
static_assert(offsetof(KernelImageTexture, height) == 24);
static_assert(offsetof(KernelImageTexture, interpolation) == 28);
static_assert(offsetof(KernelImageTexture, extension) == 32);
static_assert(offsetof(KernelImageTexture, use_transform_3d) == 36);
static_assert(offsetof(KernelImageTexture, transform_3d) == 48);
static_assert(offsetof(KernelImageTexture, average_color) == 96);

static_assert(sizeof(KernelImageUDIM) == 8);
static_assert(sizeof(KernelTables) == 48);
static_assert(offsetof(KernelTables, filter_table_offset) == 0);
static_assert(offsetof(KernelTables, thin_film_table) == 40);
static_assert(sizeof(KernelLightTreeNode) == 80);
static_assert(sizeof(KernelLightTreeEmitter) == 32);
static_assert(sizeof(KernelCurve) == 16);
static_assert(offsetof(KernelCurve, shader_id) == 0);
static_assert(offsetof(KernelCurve, first_key) == 4);
static_assert(offsetof(KernelCurve, num_keys) == 8);
static_assert(offsetof(KernelCurve, type) == 12);
static_assert(sizeof(KernelCurveSegment) == 8);
static_assert(offsetof(KernelCurveSegment, prim) == 0);
static_assert(offsetof(KernelCurveSegment, type) == 4);
static_assert(sizeof(KernelOctreeNode) == 16);
static_assert(offsetof(KernelOctreeNode, parent) == 0);
static_assert(offsetof(KernelOctreeNode, first_child) == 4);
static_assert(offsetof(KernelOctreeNode, sigma) == 8);
static_assert(sizeof(KernelOctreeRoot) == 32);
static_assert(offsetof(KernelOctreeRoot, scale) == 0);
static_assert(offsetof(KernelOctreeRoot, id) == 12);
static_assert(offsetof(KernelOctreeRoot, translation) == 16);
static_assert(offsetof(KernelOctreeRoot, shader) == 28);
static_assert(sizeof(KernelShaderEvalInput) == 16);
static_assert(offsetof(KernelShaderEvalInput, object) == 0);
static_assert(offsetof(KernelShaderEvalInput, prim) == 4);
static_assert(offsetof(KernelShaderEvalInput, u) == 8);
static_assert(offsetof(KernelShaderEvalInput, v) == 12);
static_assert(sizeof(KernelParticle) == 80);
static_assert(sizeof(DecomposedTransform) == 64);
static_assert(sizeof(packed_normal) == 4);
static_assert(sizeof(Quaternion) == 16);

CCL_NAMESPACE_END
