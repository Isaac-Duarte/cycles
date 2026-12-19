/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_PARAMS_GLSL
#define VULKAN_SHADERS_PARAMS_GLSL

#include "common.glsl"

/* --------------------------------------------------------------------
 * Exact GLSL scalar-layout mirror of src/kernel/device/vulkan/params.h.
 * Every offset and size matches the C++ static_asserts byte-for-byte.
 */

struct VulkanCamera {
  int type;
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
  int is_inside_volume;
  int pad0;

  /* Affine 4x3 transforms (3 rows of vec4). */
  vec4 cameratoworld[3];
  vec4 worldtocamera[3];

  /* 4x4 projection transforms (4 rows of vec4). */
  vec4 rastertocamera[4];
  vec4 rastertoworld[4];
  vec4 worldtoraster[4];
  vec4 screentoworld[4];

  vec4 dx;
  vec4 dy;
};

struct VulkanBVH {
  int root;
  int have_motion;
  int have_curves;
  int have_points;

  int have_volumes;
  int bvh_layout;
  int use_bvh_steps;
  int pad0;
};

struct VulkanBackground {
  int surface_shader;
  int volume_shader;
  int transparent;
  float transparent_roughness_squared_threshold;

  int use_mis;
  int map_res_x;
  int map_res_y;
  float map_weight;

  float sun_weight;
  float portal_weight;
  int lightgroup;
  int object_index;

  vec4 sun;
};

struct VulkanFilm {
  int pass_flag;
  int light_pass_flag;
  int pass_stride;
  int pass_combined;

  int pass_sample_count;
  int pass_adaptive_aux_buffer;
  int pass_depth;
  int pass_normal;

  int pass_position;
  int pass_uv;
  int pass_diffuse_color;
  int pass_emission;

  int pass_background;
  float exposure;
  float pass_alpha_threshold;
  int is_rec709;

  vec4 xyz_to_r;
  vec4 xyz_to_g;
  vec4 xyz_to_b;
  vec4 rgb_to_y;
};

struct VulkanIntegrator {
  int use_direct_light;
  int use_light_mis;
  int use_light_tree;
  int num_lights;

  int num_distant_lights;
  int num_background_lights;
  int num_distribution;
  float distribution_pdf_triangles;

  float distribution_pdf_lights;
  float light_inv_rr_threshold;
  int min_bounce;
  int max_bounce;

  int max_diffuse_bounce;
  int max_glossy_bounce;
  int max_transmission_bounce;
  int max_volume_bounce;

  int transparent_min_bounce;
  int transparent_max_bounce;
  int transparent_shadows;
  int caustics_reflective;

  int caustics_refractive;
  float filter_glossy;
  int seed;
  float sample_clamp_direct;

  float sample_clamp_indirect;
  int sampling_pattern;
  float scrambling_distance;
  int tabulated_sobol_sequence_size;

  int sobol_index_mask;
  int filter_closures;
  float pixel_jitter_x;
  float pixel_jitter_y;
};

struct VulkanKernelData {
  uint64_t kernel_features;
  uint max_closures;
  uint max_shaders;

  int filter_table_offset;
  int pad0;
  int pad1;
  int pad2;

  VulkanCamera cam;
  VulkanBVH bvh;
  VulkanBackground background;
  VulkanFilm film;
  VulkanIntegrator integrator;
};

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

struct VulkanIntegratorState {
  /* path */
  uint64_t path_render_pixel_index;
  uint64_t path_sample;
  uint64_t path_bounce;
  uint64_t path_transparent_bounce;
  uint64_t path_diffuse_bounce;
  uint64_t path_glossy_bounce;
  uint64_t path_transmission_bounce;
  uint64_t path_volume_bounce;
  uint64_t path_volume_bounds_bounce;
  uint64_t path_queued_kernel;
  uint64_t path_rng_pixel;
  uint64_t path_rng_offset;
  uint64_t path_visibility;
  uint64_t path_flag;
  uint64_t path_mnee;
  uint64_t path_optical_depth;
  uint64_t path_mis_ray_pdf;
  uint64_t path_mis_origin_n;
  uint64_t path_min_ray_pdf;
  uint64_t path_continuation_prob;
  uint64_t path_throughput;
  uint64_t path_shader_sort_key;

  /* ray */
  uint64_t ray_P;
  uint64_t ray_D;
  uint64_t ray_tmin;
  uint64_t ray_tmax;
  uint64_t ray_dP;
  uint64_t ray_dD;
  uint64_t ray_time;
  uint64_t ray_previous_dt;

  /* isect */
  uint64_t isect_t;
  uint64_t isect_u;
  uint64_t isect_v;
  uint64_t isect_prim;
  uint64_t isect_object;
  uint64_t isect_type;

  /* shadow_path */
  uint64_t shadow_path_render_pixel_index;
  uint64_t shadow_path_sample;
  uint64_t shadow_path_rng_pixel;
  uint64_t shadow_path_rng_offset;
  uint64_t shadow_path_bounce;
  uint64_t shadow_path_transparent_bounce;
  uint64_t shadow_path_diffuse_bounce;
  uint64_t shadow_path_glossy_bounce;
  uint64_t shadow_path_transmission_bounce;
  uint64_t shadow_path_volume_bounds_bounce;
  uint64_t shadow_path_queued_kernel;
  uint64_t shadow_path_visibility;
  uint64_t shadow_path_flag;
  uint64_t shadow_path_throughput;
  uint64_t shadow_path_packed_num_hits;
  uint64_t shadow_path_lightgroup;
  uint64_t shadow_path_bsdf_eval_average;

  /* shadow_ray */
  uint64_t shadow_ray_P;
  uint64_t shadow_ray_D;
  uint64_t shadow_ray_tmin;
  uint64_t shadow_ray_tmax;
  uint64_t shadow_ray_dP;
  uint64_t shadow_ray_self_light_object;
  uint64_t shadow_ray_self_light_prim;
  uint64_t shadow_ray_time;
  uint64_t shadow_ray_dD;

  /* shadow_isect[0..3] */
  uint64_t shadow_isect_t[4];
  uint64_t shadow_isect_u[4];
  uint64_t shadow_isect_v[4];
  uint64_t shadow_isect_prim[4];
  uint64_t shadow_isect_object[4];
  uint64_t shadow_isect_type[4];

  /* Wavefront queue & sort control */
  uint64_t queue_counter;
  uint64_t sort_key_counter[18];
  uint64_t next_shadow_path_index;
  uint64_t next_main_path_index;
  uint64_t sort_partition_key_offsets;

  uint sort_partition_divisor;
  uint pad0;
};

/* Append-Only Extended ABI (exact match to params.h offsets 2144 / 3200 / 4360) */
struct VulkanTables {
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

struct VulkanCameraExt {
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

struct VulkanIntegratorExt {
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

struct VulkanFilmExt {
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

struct VulkanSceneExt {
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

struct VulkanKernelDataExt {
  VulkanTables tables;
  VulkanCameraExt cam;
  VulkanIntegratorExt integrator;
  VulkanFilmExt film;
  VulkanSceneExt scene;
};

struct VulkanIntegratorStateExt {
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

struct VulkanFilmConvert {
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

struct VulkanKernelParams {
  VulkanKernelData data;
  VulkanDataArrays arrays;
  VulkanIntegratorState state;
  VulkanKernelDataExt data_ext;
  VulkanIntegratorStateExt state_ext;
  VulkanFilmConvert film_convert;
  int pass_volume_scatter_denoised;
  int pass_volume_transmit_denoised;
};

/* --------------------------------------------------------------------
 * Descriptor Set 0 Binding 0 & Push Constants (shared across all kernels)
 */

layout(set = 0, binding = 0, scalar) readonly buffer KernelParamsBuf
{
  VulkanKernelParams params;
};

layout(push_constant, scalar) uniform PushConstants
{
  uint64_t params_bda;
  uint work_size;
  uint arg_count;
  uint64_t args[12];
}
pc;

uint64_t arg_ptr(int i)
{
  return pc.args[i];
}

int arg_int(int i)
{
  return int(uint(pc.args[i]));
}

uint arg_uint(int i)
{
  return uint(pc.args[i]);
}

float arg_float(int i)
{
  return uintBitsToFloat(uint(pc.args[i]));
}

/* --------------------------------------------------------------------
 * Scalar-Layout Buffer Device Address (BDA) Reference Types
 */

layout(buffer_reference, scalar, buffer_reference_align = 1) buffer U8Buf
{
  uint8_t v[];
};

layout(buffer_reference, scalar, buffer_reference_align = 2) buffer U16Buf
{
  uint16_t v[];
};

layout(buffer_reference, scalar, buffer_reference_align = 4) buffer U32Buf
{
  uint v[];
};

layout(buffer_reference, scalar, buffer_reference_align = 4) buffer I32Buf
{
  int v[];
};

layout(buffer_reference, scalar, buffer_reference_align = 4) buffer F32Buf
{
  float v[];
};

layout(buffer_reference, scalar, buffer_reference_align = 4) buffer Vec2Buf
{
  vec2 v[];
};

layout(buffer_reference, scalar, buffer_reference_align = 4) buffer Vec3Buf
{
  vec3 v[];
};

layout(buffer_reference, scalar, buffer_reference_align = 4) buffer Vec4Buf
{
  vec4 v[];
};

layout(buffer_reference, scalar, buffer_reference_align = 4) buffer Uvec3Buf
{
  uvec3 v[];
};

/* --------------------------------------------------------------------
 * Cycles Host Struct Mirrors (scalar layout, verified by static_assert)
 */

/* IntegratorQueueCounter: 76 bytes */
layout(buffer_reference, scalar, buffer_reference_align = 4) buffer QueueCounterBuf
{
  int num_queued[18];
  int cache_miss;
};

/* KernelWorkTile: 44 bytes */
struct KernelWorkTile {
  uint x;
  uint y;
  uint w;
  uint h;
  uint start_sample;
  uint num_samples;
  uint sample_offset;
  int offset;
  uint stride;
  int path_index_offset;
  int work_size;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer WorkTileBuf
{
  KernelWorkTile v[];
};

/* KernelShader: 32 bytes */
struct KernelShader {
  vec3 constant_emission;
  float cryptomatte_id;
  int flags;
  int pass_id;
  int pad2;
  int pad3;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer ShaderBuf
{
  KernelShader v[];
};

/* KernelObject: 256 bytes (exact offsets verified against C++) */
struct KernelObject {
  vec4 tfm[3];             /*   0..47 */
  vec4 itfm[3];            /*  48..95 */
  float pass_id;           /*  96 */
  float random_number;     /* 100 */
  vec3 color;              /* 104..115 */
  float alpha;             /* 116 */
  int particle_index;      /* 120 */
  vec3 dupli_generated;    /* 124..135 */
  vec2 dupli_uv;           /* 136..143 */
  uint16_t num_geom_steps; /* 144 */
  uint16_t num_tfm_steps;  /* 146 */
  int numverts;            /* 148 */
  uint attribute_map_offset; /* 152 */
  uint motion_offset;      /* 156 */
  int position_offset;     /* 160 */
  int num_prims;           /* 164 */
  float volume_density;    /* 168 */
  float volume_velocity_scale; /* 172 */
  int normal_offset;       /* 176 */
  float cryptomatte_object; /* 180 */
  float cryptomatte_asset; /* 184 */
  float shadow_terminator_shading_offset; /* 188 */
  float shadow_terminator_geometry_offset; /* 192 */
  float ao_distance;       /* 196 */
  int lightgroup;          /* 200 */
  uint visibility;         /* 204 */
  int primitive_type;      /* 208 */
  int _pad_align0;         /* 212 */
  uint64_t light_set_membership; /* 216 */
  uint receiver_light_set; /* 224 */
  uint _pad_align1;        /* 228 */
  uint64_t shadow_set_membership; /* 232 */
  uint blocker_shadow_set; /* 240 */
  uint _pad_end[3];        /* 244..255 */
};

layout(buffer_reference, scalar, buffer_reference_align = 8) readonly buffer ObjectBuf
{
  KernelObject v[];
};

/* KernelLightDistribution: 16 bytes */
struct KernelLightDistribution {
  float totarea;
  int prim;
  int visibility_flag;
  int object_id;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer LightDistBuf
{
  KernelLightDistribution v[];
};

/* KernelLight: 112 bytes (48B header + 64B union payload as 16 uints/floats) */
struct KernelLight {
  int type;        /*  0 */
  vec3 co;         /*  4..15 */
  int shader_id;   /* 16 */
  int object_id;   /* 20 */
  float max_bounces; /* 24 */
  vec3 strength;   /* 28..39 */
  int use_caustics; /* 40 */
  int pad;         /* 44 */
  /* Union @48..111 (64 bytes = 16 floats):
   *   spot: dir[0..2], radius[3], eval_fac[4], cos_half_spot[5], half_cot[6],
   *         spot_smooth[7], is_sphere(int)[8], cos_half_larger_spread[9], ray_segment_dp[10]
   *   area: axis_u[0..2], len_u[3], axis_v[4..6], len_v[7], dir[8..10], invarea[11],
   *         tan_half_spread[12], normalize_spread[13]
   *   sun:  angle[0], one_minus_cosangle[1], half_inv_sin_half_angle[2], pdf[3], eval_fac[4] */
  float u[16];
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer LightBuf
{
  KernelLight v[];
};

/* KernelLightTreeNode: 80 bytes (verified against C++) */
struct KernelLightTreeNode {
  vec3 bbox_min;       /*  0..11 */
  vec3 bbox_max;       /* 12..23 */
  vec3 bcone_axis;     /* 24..35 */
  float bcone_theta_o; /* 36 */
  float bcone_theta_e; /* 40 */
  float energy;        /* 44 */
  uint8_t type;        /* 48 */
  uint8_t _pad0[3];    /* 49..51 */
  int num_emitters;    /* 52 */
  int child0;          /* 56 (leaf.first_emitter / inner.left_child / instance.reference) */
  int child1;          /* 60 (inner.right_child) */
  uint bit_trail;      /* 64 */
  uint8_t bit_skip;    /* 68 */
  uint8_t _pad1[11];   /* 69..79 */
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer LightTreeNodeBuf
{
  KernelLightTreeNode v[];
};

/* KernelLightTreeEmitter: 32 bytes (verified against C++) */
struct KernelLightTreeEmitter {
  float theta_o;       /*  0 */
  float theta_e;       /*  4 */
  float energy;        /*  8 */
  int prim_id;         /* 12 (triangle.id / light.id / mesh.object_id) */
  int extra;           /* 16 (triangle.emission_sampling / mesh.node_id) */
  int object_id;       /* 20 */
  int visibility_flag; /* 24 */
  int bit_trail;       /* 28 */
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer LightTreeEmitterBuf
{
  KernelLightTreeEmitter v[];
};

/* AttributeMap: 16 bytes (verified against C++) */
struct AttributeMap {
  uint64_t id;
  int offset;
  uint16_t element;
  uint8_t type;
  uint8_t pad;
};

layout(buffer_reference, scalar, buffer_reference_align = 8) readonly buffer AttributeMapBuf
{
  AttributeMap v[];
};

/* KernelImageInfo: 40 bytes (verified against C++) */
struct KernelImageInfo {
  uint64_t data;
  uint data_type;
  uint interpolation;
  uint extension;
  uint width;
  uint height;
  float inv_width;
  float inv_height;
};

layout(buffer_reference, scalar, buffer_reference_align = 8) readonly buffer ImageInfoBuf
{
  KernelImageInfo v[];
};

/* KernelImageUDIM: 8 bytes */
struct KernelImageUDIM {
  int tile;
  int image_texture_id;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer ImageUdimBuf
{
  KernelImageUDIM v[];
};

/* KernelImageTexture: 112 bytes (verified against C++) */
struct KernelImageTexture {
  uint image_info_id;
  uint tile_descriptor_offset;
  int tile_size_shift;
  int tile_levels;
  int tile_num;
  int width;
  int height;
  uint interpolation;
  uint extension;
  uint use_transform_3d;
  uint _pad_transform0;
  uint _pad_transform1;
  vec4 transform_3d[3];
  vec4 average_color;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer ImageTexBuf
{
  KernelImageTexture v[];
};

const uint KERNEL_IMAGE_NONE = 0x7FFFFFFFu;
const uint KERNEL_TILE_LOAD_NONE = 0xFFFFFFFFu;
const uint KERNEL_TILE_LOAD_FAILED = 0xFFFFFFFEu;
const uint KERNEL_TILE_LOAD_IN_PROGRESS = 0xFFFFFFFDu;

const uint IMAGE_DATA_TYPE_FLOAT4 = 0u;
const uint IMAGE_DATA_TYPE_BYTE4 = 1u;
const uint IMAGE_DATA_TYPE_HALF4 = 2u;
const uint IMAGE_DATA_TYPE_FLOAT = 3u;
const uint IMAGE_DATA_TYPE_BYTE = 4u;
const uint IMAGE_DATA_TYPE_HALF = 5u;
const uint IMAGE_DATA_TYPE_USHORT4 = 6u;
const uint IMAGE_DATA_TYPE_USHORT = 7u;

const uint INTERPOLATION_LINEAR = 0u;
const uint INTERPOLATION_CLOSEST = 1u;
const uint INTERPOLATION_CUBIC = 2u;
const uint INTERPOLATION_SMART = 3u;

const uint EXTENSION_REPEAT = 0u;
const uint EXTENSION_EXTEND = 1u;
const uint EXTENSION_CLIP = 2u;
const uint EXTENSION_MIRROR = 3u;

/* KernelShaderEvalInput: 16 bytes */
struct KernelShaderEvalInput {
  int object;
  int prim;
  float u;
  float v;
};

layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer ShaderEvalInputBuf
{
  KernelShaderEvalInput v[];
};

#endif /* VULKAN_SHADERS_PARAMS_GLSL */
