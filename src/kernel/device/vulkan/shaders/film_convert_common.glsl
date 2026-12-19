/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_FILM_CONVERT_COMMON_GLSL
#define VULKAN_SHADERS_FILM_CONVERT_COMMON_GLSL

#include "params_ext.glsl"

/* Film Convert Variant IDs (exact match to src/kernel/film/read.h & device/kernel.cpp) */
const int FILM_VARIANT_DEPTH = 0;
const int FILM_VARIANT_MIST = 1;
const int FILM_VARIANT_VOLUME_MAJORANT = 2;
const int FILM_VARIANT_SAMPLE_COUNT = 3;
const int FILM_VARIANT_FLOAT = 4;
const int FILM_VARIANT_LIGHT_PATH = 5;
const int FILM_VARIANT_RGBE = 6;
const int FILM_VARIANT_FLOAT3 = 7;
const int FILM_VARIANT_MOTION = 8;
const int FILM_VARIANT_CRYPTOMATTE = 9;
const int FILM_VARIANT_SHADOW_CATCHER = 10;
const int FILM_VARIANT_SHADOW_CATCHER_MATTE_WITH_SHADOW = 11;
const int FILM_VARIANT_COMBINED = 12;
const int FILM_VARIANT_FLOAT4 = 13;

float film_transparency_to_alpha(float transparency)
{
  return saturatef(1.0 - transparency);
}

float film_get_scale(VulkanFilmConvert kfc, uint64_t buf_addr)
{
  if (kfc.pass_sample_count == PASS_UNUSED) {
    return kfc.scale;
  }
  if (kfc.pass_use_filter != 0) {
    uint sc = U32Buf(buf_addr + uint64_t(kfc.pass_sample_count) * 4ul).v[0];
    return (sc != 0u) ? (kfc.scale / float(sc)) : 0.0;
  }
  return kfc.scale;
}

float film_get_scale_exposure(VulkanFilmConvert kfc, uint64_t buf_addr)
{
  if (kfc.pass_sample_count == PASS_UNUSED) {
    return kfc.scale_exposure;
  }
  float scale = film_get_scale(kfc, buf_addr);
  return (kfc.pass_use_exposure != 0) ? (scale * kfc.exposure) : scale;
}

bool film_get_scale_and_scale_exposure(VulkanFilmConvert kfc,
                                       uint64_t buf_addr,
                                       out float scale,
                                       out float scale_exposure)
{
  if (kfc.pass_sample_count == PASS_UNUSED) {
    scale = kfc.scale;
    scale_exposure = kfc.scale_exposure;
    return true;
  }
  if (kfc.pass_use_filter != 0) {
    uint sc = U32Buf(buf_addr + uint64_t(kfc.pass_sample_count) * 4ul).v[0];
    if (sc == 0u) {
      scale = 0.0;
      scale_exposure = 0.0;
      return false;
    }
    scale = kfc.scale / float(sc);
  }
  else {
    scale = kfc.scale;
  }
  scale_exposure = (kfc.pass_use_exposure != 0) ? (scale * kfc.exposure) : scale;
  return true;
}

vec3 film_safe_divide_even_color(vec3 a, vec3 b)
{
  float x = (b.x != 0.0) ? (a.x / b.x) : 0.0;
  float y = (b.y != 0.0) ? (a.y / b.y) : 0.0;
  float z = (b.z != 0.0) ? (a.z / b.z) : 0.0;
  if (x == 0.0 && y == 0.0 && z == 0.0) {
    return vec3(0.0);
  }
  return vec3(x, y, z);
}

vec3 film_safe_divide_shadow_catcher(vec3 a, vec3 b)
{
  return vec3((b.x != 0.0) ? (a.x / b.x) : 1.0,
              (b.y != 0.0) ? (a.y / b.y) : 1.0,
              (b.z != 0.0) ? (a.z / b.z) : 1.0);
}

vec3 film_read_v3(uint64_t buf_addr, int pass_off)
{
  F32Buf b = F32Buf(buf_addr + uint64_t(pass_off) * 4ul);
  return vec3(b.v[0], b.v[1], b.v[2]);
}

vec4 film_read_v4(uint64_t buf_addr, int pass_off)
{
  F32Buf b = F32Buf(buf_addr + uint64_t(pass_off) * 4ul);
  return vec4(b.v[0], b.v[1], b.v[2], b.v[3]);
}

float film_read_f(uint64_t buf_addr, int pass_off)
{
  return F32Buf(buf_addr + uint64_t(pass_off) * 4ul).v[0];
}

vec3 film_calculate_shadow_catcher(VulkanFilmConvert kfc, uint64_t buf_addr)
{
  if (kfc.is_denoised != 0) {
    float scale, scale_exp;
    film_get_scale_and_scale_exposure(kfc, buf_addr, scale, scale_exp);
    return film_read_v3(buf_addr, kfc.pass_shadow_catcher) * scale_exp;
  }

  float num_samples = film_read_f(buf_addr, kfc.pass_shadow_catcher_sample_count);
  if (num_samples == 0.0) {
    return vec3(1.0);
  }

  vec3 color_catcher = film_read_v3(buf_addr, kfc.pass_shadow_catcher);
  vec4 combined_v4 = film_read_v4(buf_addr, kfc.pass_combined);
  vec3 color_matte = film_read_v3(buf_addr, kfc.pass_shadow_catcher_matte);

  vec3 shadow_catcher = film_safe_divide_shadow_catcher(combined_v4.xyz - color_matte, color_catcher);
  float scale = film_get_scale(kfc, buf_addr);
  float alpha = film_transparency_to_alpha(combined_v4.w * scale);
  return mix(vec3(1.0), shadow_catcher, alpha);
}

vec4 film_calculate_shadow_catcher_matte_with_shadow(VulkanFilmConvert kfc, uint64_t buf_addr)
{
  float scale, scale_exp;
  if (!film_get_scale_and_scale_exposure(kfc, buf_addr, scale, scale_exp)) {
    return vec4(0.0);
  }
  vec4 in_matte = film_read_v4(buf_addr, kfc.pass_shadow_catcher_matte);
  vec3 sc = film_calculate_shadow_catcher(kfc, buf_addr);
  vec3 color_matte = in_matte.xyz * scale_exp;
  float alpha = saturatef(1.0 - in_matte.w * scale);
  float alpha_matte = (1.0 - alpha) * (1.0 - saturatef(average_v3(sc))) + alpha;

  if (kfc.use_approximate_shadow_catcher_background != 0 && kfc.pass_background != PASS_UNUSED) {
    vec3 color_bg = film_read_v3(buf_addr, kfc.pass_background) * scale_exp;
    vec3 alpha_over = color_matte + color_bg * (1.0 - alpha_matte);
    return vec4(alpha_over, 1.0);
  }
  return vec4(color_matte, alpha_matte);
}

vec4 film_eval_pass_pixel(int variant, VulkanFilmConvert kfc, uint64_t buf_addr, out int out_comps)
{
  vec4 p = vec4(0.0, 0.0, 0.0, 1.0);
  out_comps = 4;

  if (variant == FILM_VARIANT_DEPTH) {
    float se = film_get_scale_exposure(kfc, buf_addr);
    float f = film_read_f(buf_addr, kfc.pass_offset);
    p.x = (f == 0.0) ? 1e10 : (f * se);
    out_comps = 1;
  }
  else if (variant == FILM_VARIANT_MIST) {
    float se = film_get_scale_exposure(kfc, buf_addr);
    float f = film_read_f(buf_addr, kfc.pass_offset);
    p.x = saturatef(1.0 - f * se);
    out_comps = 1;
  }
  else if (variant == FILM_VARIANT_VOLUME_MAJORANT) {
    float se = film_get_scale_exposure(kfc, buf_addr);
    float f = film_read_f(buf_addr, kfc.pass_offset);
    float cnt = film_read_f(buf_addr, kfc.pass_divide);
    p.x = (cnt != 0.0) ? exp(-(f * se) / cnt) : 0.0;
    out_comps = 1;
  }
  else if (variant == FILM_VARIANT_SAMPLE_COUNT) {
    uint sc = U32Buf(buf_addr + uint64_t(kfc.pass_offset) * 4ul).v[0];
    p.x = float(sc) * kfc.scale;
    out_comps = 1;
  }
  else if (variant == FILM_VARIANT_FLOAT) {
    float se = film_get_scale_exposure(kfc, buf_addr);
    float f = film_read_f(buf_addr, kfc.pass_offset);
    p.x = f * se;
    out_comps = 1;
  }
  else if (variant == FILM_VARIANT_LIGHT_PATH) {
    vec3 f = film_read_v3(buf_addr, kfc.pass_offset);
    if (kfc.pass_indirect != PASS_UNUSED) {
      f += film_read_v3(buf_addr, kfc.pass_indirect);
    }
    if (kfc.pass_divide != PASS_UNUSED) {
      f = film_safe_divide_even_color(f, film_read_v3(buf_addr, kfc.pass_divide)) * kfc.exposure;
    }
    else {
      f *= film_get_scale_exposure(kfc, buf_addr);
    }
    p.xyz = f;
    if (kfc.num_components >= 4) {
      if (kfc.pass_combined != PASS_UNUSED) {
        float scale, se;
        film_get_scale_and_scale_exposure(kfc, buf_addr, scale, se);
        p.w = film_transparency_to_alpha(film_read_f(buf_addr, kfc.pass_combined + 3) * scale);
      }
      else {
        p.w = 1.0;
      }
      out_comps = 4;
    }
    else {
      out_comps = 3;
    }
  }
  else if (variant == FILM_VARIANT_RGBE) {
    uint bits = U32Buf(buf_addr + uint64_t(kfc.pass_offset) * 4ul).v[0];
    p.xyz = rgbe_u32_to_rgb(bits);
    out_comps = 3;
  }
  else if (variant == FILM_VARIANT_FLOAT3) {
    float se = film_get_scale_exposure(kfc, buf_addr);
    p.xyz = film_read_v3(buf_addr, kfc.pass_offset) * se;
    if (kfc.num_components >= 4) {
      if (kfc.pass_combined != PASS_UNUSED) {
        float scale, se2;
        film_get_scale_and_scale_exposure(kfc, buf_addr, scale, se2);
        p.w = film_transparency_to_alpha(film_read_f(buf_addr, kfc.pass_combined + 3) * scale);
      }
      else {
        p.w = 1.0;
      }
      out_comps = 4;
    }
    else {
      out_comps = 3;
    }
  }
  else if (variant == FILM_VARIANT_MOTION) {
    float w = film_read_f(buf_addr, kfc.pass_motion_weight);
    float w_inv = (w > 0.0) ? (1.0 / w) : 0.0;
    p = film_read_v4(buf_addr, kfc.pass_offset) * w_inv;
    out_comps = 4;
  }
  else if (variant == FILM_VARIANT_CRYPTOMATTE) {
    float scale = film_get_scale(kfc, buf_addr);
    vec4 f = film_read_v4(buf_addr, kfc.pass_offset);
    p = vec4(f.x, f.y * scale, f.z, f.w * scale);
    out_comps = 4;
  }
  else if (variant == FILM_VARIANT_SHADOW_CATCHER) {
    p.xyz = film_calculate_shadow_catcher(kfc, buf_addr);
    out_comps = 3;
  }
  else if (variant == FILM_VARIANT_SHADOW_CATCHER_MATTE_WITH_SHADOW) {
    p = film_calculate_shadow_catcher_matte_with_shadow(kfc, buf_addr);
    out_comps = (kfc.num_components >= 4) ? 4 : 3;
  }
  else if (variant == FILM_VARIANT_COMBINED) {
    float scale, se;
    if (!film_get_scale_and_scale_exposure(kfc, buf_addr, scale, se)) {
      p = vec4(0.0);
    }
    else {
      vec4 f = film_read_v4(buf_addr, kfc.pass_offset);
      p = vec4(f.xyz * se, film_transparency_to_alpha(f.w * scale));
    }
    out_comps = 4;
  }
  else if (variant == FILM_VARIANT_FLOAT4) {
    float scale, se;
    film_get_scale_and_scale_exposure(kfc, buf_addr, scale, se);
    vec4 f = film_read_v4(buf_addr, kfc.pass_offset);
    p = vec4(f.xyz * se, f.w * scale);
    out_comps = 4;
  }

  return p;
}

void film_convert_run_float(int variant)
{
  uint64_t kfc_bda = arg_ptr(0);
  uint64_t pixels_ptr = arg_ptr(1);
  uint64_t render_buffer = arg_ptr(2);
  int num_pixels = arg_int(3);
  int width = arg_int(4);
  int offset = arg_int(5);
  int stride = arg_int(6);
  int channel_offset = arg_int(7);
  int rgba_offset = arg_int(8);
  /* int rgba_stride = arg_int(9); */

  int render_pixel_index = int(gl_GlobalInvocationID.x);
  if (render_pixel_index >= num_pixels || width <= 0 || kfc_bda == 0ul || pixels_ptr == 0ul ||
      render_buffer == 0ul)
  {
    return;
  }

  VulkanFilmConvert kfc = VkExtFilmConvertBuf(kfc_bda).v;
  int y = render_pixel_index / width;
  int x = render_pixel_index - y * width;

  uint64_t buffer_pixel_index = uint64_t(x) + uint64_t(y) * uint64_t(stride);
  uint64_t buf_addr = render_buffer +
                      (uint64_t(offset) + buffer_pixel_index * uint64_t(kfc.pass_stride)) * 4ul;

  int comps;
  vec4 p = film_eval_pass_pixel(variant, kfc, buf_addr, comps);

  uint64_t out_addr = pixels_ptr +
                      (uint64_t(channel_offset) +
                       uint64_t(render_pixel_index + rgba_offset) * uint64_t(kfc.pixel_stride)) *
                          4ul;
  F32Buf out_buf = F32Buf(out_addr);
  int n = min(comps, kfc.num_components);
  if (n >= 1) out_buf.v[0] = p.x;
  if (n >= 2) out_buf.v[1] = p.y;
  if (n >= 3) out_buf.v[2] = p.z;
  if (n >= 4) out_buf.v[3] = p.w;
}

void film_convert_run_half_rgba(int variant, int input_channels)
{
  uint64_t kfc_bda = arg_ptr(0);
  uint64_t rgba_ptr = arg_ptr(1);
  uint64_t render_buffer = arg_ptr(2);
  int num_pixels = arg_int(3);
  int width = arg_int(4);
  int offset = arg_int(5);
  int stride = arg_int(6);
  int rgba_offset = arg_int(7);
  int rgba_stride = arg_int(8);

  int render_pixel_index = int(gl_GlobalInvocationID.x);
  if (render_pixel_index >= num_pixels || width <= 0 || kfc_bda == 0ul || rgba_ptr == 0ul ||
      render_buffer == 0ul)
  {
    return;
  }

  VulkanFilmConvert kfc = VkExtFilmConvertBuf(kfc_bda).v;
  int y = render_pixel_index / width;
  int x = render_pixel_index - y * width;

  uint64_t buffer_pixel_index = uint64_t(x) + uint64_t(y) * uint64_t(stride);
  uint64_t buf_addr = render_buffer +
                      (uint64_t(offset) + buffer_pixel_index * uint64_t(kfc.pass_stride)) * 4ul;

  int comps;
  vec4 p = film_eval_pass_pixel(variant, kfc, buf_addr, comps);

  if (input_channels == 1) {
    p.y = p.x;
    p.z = p.x;
  }
  if (input_channels <= 3) {
    p.w = 1.0;
  }

  /* Active pixel overlay (film_apply_pass_pixel_overlays_rgba) */
  if (kfc.show_active_pixels != 0 && kfc.pass_adaptive_aux_buffer != PASS_UNUSED) {
    if (film_read_f(buf_addr, kfc.pass_adaptive_aux_buffer + 3) == 0.0) {
      p.xyz = mix(p.xyz, vec3(1.0, 0.0, 0.0), 0.5);
    }
  }

  vec4 c = clamp(p, vec4(0.0), vec4(65504.0));
  uint h01 = packHalf2x16(c.xy);
  uint h23 = packHalf2x16(c.zw);

  uint64_t out_addr = rgba_ptr +
                      (uint64_t(rgba_offset) + uint64_t(y) * uint64_t(rgba_stride) + uint64_t(x)) *
                          8ul;
  U32Buf out_buf = U32Buf(out_addr);
  out_buf.v[0] = h01;
  out_buf.v[1] = h23;
}

#endif /* VULKAN_SHADERS_FILM_CONVERT_COMMON_GLSL */
