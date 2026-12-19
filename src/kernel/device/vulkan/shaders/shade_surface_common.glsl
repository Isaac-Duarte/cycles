/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef CURRENT_SURFACE_KERNEL
#define CURRENT_SURFACE_KERNEL DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE
#endif

#include "light.glsl"
#include "params_ext.glsl"
#include "state.glsl"
#include "svm.glsl"

layout(local_size_x = 32, local_size_y = 1, local_size_z = 1) in;

void vk_cleanup_mnee_pending(int state)
{
  uint mnee_flags = state_get_mnee(state);
  if ((mnee_flags & PATH_MNEE_SAMPLED) != 0u) {
    state_set_mnee(state, mnee_flags & ~PATH_MNEE_SAMPLED);
    int sh = state_get_mnee_shadow_state(state);
    if (sh >= 0 &&
        shadow_get_queued_kernel(sh) == DEVICE_KERNEL_INTEGRATOR_SHADOW_PATH_MNEE_PENDING)
    {
      integrator_shadow_path_terminate(sh, DEVICE_KERNEL_INTEGRATOR_SHADOW_PATH_MNEE_PENDING);
    }
  }
}

void vk_surface_terminate(int state)
{
  vk_cleanup_mnee_pending(state);
  integrator_path_terminate(state, CURRENT_SURFACE_KERNEL);
}

float bssrdf_dipole_compute_alpha_prime(float rd, float fourthirdA)
{
  if (rd < 1e-4) {
    return 0.0;
  }
  if (rd >= 0.995) {
    return 0.999999;
  }
  float x0 = 0.0;
  float x1 = 1.0;
  float xmid = 0.5;
  for (int i = 0; i < 12; ++i) {
    xmid = 0.5 * (x0 + x1);
    float s = sqrt(3.0 * (1.0 - xmid));
    float fmid = 0.5 * xmid * (1.0 + exp(-fourthirdA * s)) * exp(-s);
    if (fmid < rd) {
      x0 = xmid;
    }
    else {
      x1 = xmid;
    }
  }
  return xmid;
}

/* --------------------------------------------------------------------
 * Closure Classification & Fresnel Helpers
 */

bool closure_is_diffuse(uint t)
{
  return t == VK_BSDF_DIFFUSE || t == VK_BSDF_OREN_NAYAR;
}

bool closure_is_diffuse_pass(uint t)
{
  return t == VK_BSDF_DIFFUSE || t == VK_BSDF_OREN_NAYAR || t == VK_BSDF_TRANSLUCENT ||
         t == VK_BSDF_SHEEN;
}

bool closure_is_glossy(uint t)
{
  return t == VK_BSDF_GLOSSY_GGX || t == VK_BSDF_GLOSSY_BECKMANN;
}

bool closure_is_glass(uint t)
{
  return t == VK_BSDF_GLASS_GGX || t == VK_BSDF_GLASS_BECKMANN;
}

bool closure_is_refraction(uint t)
{
  return t == VK_BSDF_REFRACTION_GGX || t == VK_BSDF_REFRACTION_BECKMANN;
}

bool closure_is_beckmann(uint t)
{
  return t == VK_BSDF_GLOSSY_BECKMANN || t == VK_BSDF_GLASS_BECKMANN ||
         t == VK_BSDF_REFRACTION_BECKMANN;
}

bool closure_has_transmission(uint t)
{
  return closure_is_glass(t) || closure_is_refraction(t) || t == VK_BSDF_TRANSLUCENT;
}

bool alpha_is_almost_specular(float alpha_x, float alpha_y)
{
  return (alpha_x * alpha_y) <= 2e-10;
}

float fresnel_dielectric_t(float cos_theta_i, float eta, out float cos_theta_t)
{
  float eta_cos_t_sq = eta * eta - (1.0 - cos_theta_i * cos_theta_i);
  if (eta_cos_t_sq <= 0.0) {
    cos_theta_t = 0.0;
    return 1.0;
  }
  float ci = abs(cos_theta_i);
  cos_theta_t = -safe_sqrtf(eta_cos_t_sq) / eta;
  float r_s = (ci + eta * cos_theta_t) / (ci - eta * cos_theta_t);
  float r_p = (cos_theta_t + eta * ci) / (eta * ci - cos_theta_t);
  return 0.5 * (r_s * r_s + r_p * r_p);
}

/* Unified microfacet Fresnel evaluator (NONE, DIELECTRIC, GENERALIZED_SCHLICK, F82) */
void vk_microfacet_fresnel(VkClosure sc,
                           float cos_HI,
                           out vec3 refl_w,
                           out vec3 trans_w,
                           out float cos_HO)
{
  uint sc_type = closure_get_type(sc);
  uint sc_fresnel = closure_get_fresnel_type(sc);
  float sc_ior = closure_get_ior(sc);
  bool has_refl = !closure_is_refraction(sc_type);
  bool has_trans = closure_is_glass(sc_type) || !has_refl;
  refl_w = has_refl ? vec3(1.0) : vec3(0.0);
  trans_w = has_trans ? vec3(1.0) : vec3(0.0);
  cos_HO = 0.0;

  if (sc_fresnel == VK_FRESNEL_F82) {
    refl_w = has_refl ? fresnel_f82(cos_HI, closure_get_color(sc), closure_get_f90_or_b(sc)) :
                        vec3(0.0);
    trans_w = vec3(0.0);
  }
  else if (sc_fresnel == VK_FRESNEL_GEN_SCHLICK) {
    float F_d = fresnel_dielectric_t(cos_HI, sc_ior, cos_HO);
    float F0_ior = F0_from_ior(sc_ior);
    float s = saturatef(inverse_lerp(F0_ior, 1.0, F_d));
    vec3 F_col = mix(closure_get_color(sc), vec3(1.0), s);
    refl_w *= F_col;
    if (has_trans) {
      trans_w = (vec3(1.0) - F_col) * closure_get_f90_or_b(sc);
    }
  }
  else if (sc_fresnel == VK_FRESNEL_DIELECTRIC) {
    float F = fresnel_dielectric_t(cos_HI, sc_ior, cos_HO);
    refl_w *= F;
    trans_w *= (1.0 - F);
  }
  else {
    if (has_trans && fresnel_dielectric_t(cos_HI, sc_ior, cos_HO) >= 1.0) {
      trans_w = vec3(0.0);
    }
  }
}

/* --------------------------------------------------------------------
 * Exact Fujii Oren-Nayar + OpenPBR Multi-Scatter (bsdf_oren_nayar.h)
 */

float bsdf_oren_nayar_G(float cos_theta)
{
  if (cos_theta < 1e-6) {
    return (M_PI_2_F - 2.0 / 3.0) - cos_theta;
  }
  float sin_theta = sin_from_cos(cos_theta);
  float theta = safe_acosf(cos_theta);
  return sin_theta * (theta - 2.0 / 3.0 - sin_theta * cos_theta) +
         (2.0 / 3.0) * (sin_theta / cos_theta) * (1.0 - sin_theta * sin_theta * sin_theta);
}

vec3 bsdf_oren_nayar_intensity(vec3 albedo, float roughness, vec3 N, vec3 wi, vec3 wo)
{
  float nl = max(dot(N, wo), 0.0);
  if (nl <= 0.0) {
    return vec3(0.0);
  }
  float sigma = saturatef(roughness);
  float a = 1.0 / (M_PI_F + sigma * (M_PI_2_F - 2.0 / 3.0));
  float b = sigma * a;
  if (b <= 0.0) {
    return vec3(nl * M_1_PI_F);
  }

  float nv = max(dot(N, wi), 0.0);
  float t = dot(wo, wi) - nl * nv;
  if (t > 0.0) {
    t /= max(nl, nv) + FLT_MIN;
  }

  float single_scatter = a + b * t;
  vec3 alb = clamp(albedo, vec3(0.0), vec3(1.0));
  float Eavg = a * M_PI_F + ((M_2PI_F - 5.6) / 3.0) * b;
  vec3 Ems = M_1_PI_F * alb * (Eavg / (1.0 - Eavg)) / (vec3(1.0) - alb * (1.0 - Eavg));
  float Ev = a * M_PI_F + b * bsdf_oren_nayar_G(nv);
  float El = a * M_PI_F + b * bsdf_oren_nayar_G(nl);
  vec3 multi_scatter = Ems * (1.0 - Ev) * (1.0 - El);

  return nl * (vec3(single_scatter) + multi_scatter);
}

/* --------------------------------------------------------------------
 * Exact Beckmann & GGX Microfacet VNDF + Smith G2 (bsdf_microfacet.h)
 */

float bsdf_lambda_from_tan2(bool is_beckmann, float sqr_alpha_tan_n)
{
  if (!is_beckmann) {
    return 0.5 * (sqrt(1.0 + sqr_alpha_tan_n) - 1.0);
  }
  if (sqr_alpha_tan_n < 0.39) {
    return 0.0;
  }
  float a = inversesqrt(sqr_alpha_tan_n);
  return ((0.396 * a - 1.259) * a + 1.0) / ((2.181 * a + 3.535) * a);
}

float bsdf_lambda_microfacet(bool is_beckmann, float alpha2, float cos_N)
{
  float cos2 = cos_N * cos_N;
  return bsdf_lambda_from_tan2(is_beckmann, alpha2 * max(1.0 / max(cos2, 1e-12) - 1.0, 0.0));
}

float bsdf_aniso_lambda(bool is_beckmann, float ax, float ay, vec3 V)
{
  float sqr_alpha_tan_n = (sqr(ax * V.x) + sqr(ay * V.y)) / max(V.z * V.z, 1e-12);
  return bsdf_lambda_from_tan2(is_beckmann, sqr_alpha_tan_n);
}

float bsdf_D_microfacet(bool is_beckmann, float alpha2, float cos_NH)
{
  float cos_NH2 = min(cos_NH * cos_NH, 1.0);
  float one_minus = 1.0 - cos_NH2;
  if (is_beckmann) {
    float denom = max(cos_NH2 * alpha2, 1e-12);
    return 1.0 / max(exp(one_minus / denom) * M_PI_F * alpha2 * sqr(cos_NH2), 1e-12);
  }
  return alpha2 / max(M_PI_F * sqr(one_minus + alpha2 * cos_NH2), 1e-12);
}

float bsdf_aniso_D(bool is_beckmann, float ax, float ay, vec3 H)
{
  vec3 h = vec3(H.x / ax, H.y / ay, H.z);
  float cos_NH2 = h.z * h.z;
  float alpha2 = ax * ay;
  if (is_beckmann) {
    return exp(-(h.x * h.x + h.y * h.y) / max(cos_NH2, 1e-12)) /
           max(M_PI_F * alpha2 * sqr(cos_NH2), 1e-12);
  }
  return M_1_PI_F / max(alpha2 * sqr(dot(h, h)), 1e-12);
}

vec3 microfacet_ggx_sample_vndf(vec3 wi, float ax, float ay, vec2 rand)
{
  vec3 wi_ = normalize(vec3(ax * wi.x, ay * wi.y, wi.z));
  float lensq = wi_.x * wi_.x + wi_.y * wi_.y;
  vec3 T1, T2;
  if (lensq > 1e-7) {
    T1 = vec3(-wi_.y, wi_.x, 0.0) * inversesqrt(lensq);
    T2 = cross(wi_, T1);
  }
  else {
    T1 = vec3(1.0, 0.0, 0.0);
    T2 = vec3(0.0, 1.0, 0.0);
  }
  vec2 t = sample_uniform_disk(rand);
  t.y = mix(safe_sqrtf(1.0 - t.x * t.x), t.y, 0.5 * (1.0 + wi_.z));
  float hz = safe_sqrtf(1.0 - dot(t, t));
  vec3 H_ = t.x * T1 + t.y * T2 + hz * wi_;
  return normalize(vec3(ax * H_.x, ay * H_.y, max(0.0, H_.z)));
}

vec3 microfacet_beckmann_sample_vndf(vec3 wi, float ax, float ay, vec2 rand)
{
  vec3 wi_ = normalize(vec3(ax * wi.x, ay * wi.y, wi.z));
  vec2 slope;
  float cos_phi_i = 1.0;
  float sin_phi_i = 0.0;

  if (wi_.z >= 0.99999) {
    float r = sqrt(-log(max(rand.x, 1e-7)));
    float phi = M_2PI_F * rand.y;
    slope = vec2(r * cos(phi), r * sin(phi));
  }
  else {
    float cos_theta_i = wi_.z;
    float sin_theta_i = sin_from_cos(cos_theta_i);
    float tan_theta_i = sin_theta_i / cos_theta_i;
    float cot_theta_i = 1.0 / tan_theta_i;
    float erf_a = fast_erff(cot_theta_i);
    float exp_a2 = exp(-cot_theta_i * cot_theta_i);
    const float SQRT_PI_INV = 0.56418958354;

    float invlen = 1.0 / sin_theta_i;
    cos_phi_i = wi_.x * invlen;
    sin_phi_i = wi_.y * invlen;

    float K = tan_theta_i * SQRT_PI_INV;
    float y_approx = rand.x * (1.0 + erf_a + K * (1.0 - erf_a * erf_a));
    float y_exact = rand.x * (1.0 + erf_a + K * exp_a2);
    float b = (K > 0.0) ? ((0.5 - safe_sqrtf(K * (K - y_approx + 1.0) + 0.25)) / K) :
                          (y_approx - 1.0);

    float inv_erf = fast_ierff(b);
    vec2 begin = vec2(-1.0, -y_exact);
    vec2 end = vec2(erf_a, 1.0 + erf_a + K * exp_a2 - y_exact);
    vec2 current = vec2(b, 1.0 + b + K * exp(-inv_erf * inv_erf) - y_exact);

    for (int iter = 0; iter < 3 && abs(current.y) > 1e-6; ++iter) {
      if ((begin.y < 0.0) == (current.y < 0.0)) {
        begin = current;
      }
      else {
        end.x = current.x;
      }
      float newton_x = current.x - current.y / (1.0 - inv_erf * tan_theta_i);
      current.x = (newton_x >= begin.x && newton_x <= end.x) ? newton_x : 0.5 * (begin.x + end.x);
      inv_erf = fast_ierff(current.x);
      current.y = 1.0 + current.x + K * exp(-inv_erf * inv_erf) - y_exact;
    }

    slope.x = inv_erf;
    slope.y = fast_ierff(2.0 * rand.y - 1.0);
  }

  vec2 rot_slope = vec2(cos_phi_i * slope.x - sin_phi_i * slope.y,
                        sin_phi_i * slope.x + cos_phi_i * slope.y);
  return normalize(vec3(-rot_slope.x * ax, -rot_slope.y * ay, 1.0));
}

/* Bump terminator shadowing term (src/kernel/closure/bsdf.h:97) */
float bump_shadowing_term(VkShaderData sd, VkClosure sc, vec3 I, bool is_eval)
{
  if (sc.N == sd.N) {
    return 1.0;
  }
  float cosNsI = dot(sd.N, I);
  float cosNsN = dot(sd.N, sc.N);
  float cosNI = dot(sc.N, I);
  bool is_diff = closure_is_diffuse(closure_get_type(sc));
  if (cosNsI * cosNsN * cosNI < 0.0 && (is_eval || is_diff)) {
    return 0.0;
  }
  if (!is_diff || (sd.shader_flag & SD_USE_BUMP_MAP_CORRECTION) == 0) {
    return 1.0;
  }
  float cos_i = abs(cosNsI);
  float cos_d = abs(cosNsN);
  if (cos_d >= 1.0 || cos_i >= 1.0) {
    return 1.0;
  }
  if (cos_i < 1e-6) {
    return 0.0;
  }
  float tan2_d = 1.0 / (cos_d * cos_d) - 1.0;
  float bump_alpha2 = saturatef(0.125 * tan2_d);
  return 1.0 / (1.0 + bsdf_lambda_microfacet(false, bump_alpha2, cos_i));
}

/* --------------------------------------------------------------------
 * Data, Denoising & AO Render Pass Writers
 * (Exact match to src/kernel/film/{data_passes,denoising_passes}.h & shade_surface.h)
 *
 * Uses a single-call-site microfacet albedo LUT lookup shared across color &
 * denoising passes so Combined-only renders suffer zero AGX spill/runtime regression.
 */

float vk_bsdf_specular_roughness_squared(VkClosure sc)
{
  uint t = closure_get_type(sc);
  if (t == VK_BSDF_TRANSPARENT) {
    return 0.0;
  }
  if (closure_is_glossy(t) || closure_is_glass(t) || closure_is_refraction(t)) {
    vec2 axy = closure_get_roughness_xy(sc);
    return axy.x * axy.y;
  }
  return 1.0;
}

void vk_closure_albedo_rt(VkShaderData sd, VkClosure sc, out vec3 refl, out vec3 trans)
{
  uint sc_type = closure_get_type(sc);
  if (!closure_is_glossy(sc_type) && !closure_is_glass(sc_type) && !closure_is_refraction(sc_type)) {
    refl = sc.weight;
    trans = vec3(0.0);
    return;
  }

  bool is_glass = closure_is_glass(sc_type);
  bool is_refr = closure_is_refraction(sc_type);
  uint sc_fresnel = closure_get_fresnel_type(sc);
  float cos_NI = max(dot(sd.wi, sc.N), 0.0);
  vec2 axy = closure_get_roughness_xy(sc);
  float sc_ior = closure_get_ior(sc);

  /* Single vk_ggx_gen_schlick_s call site shared across F82, GenSchlick, and Dielectric. */
  float lut_s = 0.0;
  bool use_lut = (sc_fresnel == VK_FRESNEL_F82) ||
                 ((sc_fresnel == VK_FRESNEL_GEN_SCHLICK || sc_fresnel == VK_FRESNEL_DIELECTRIC) &&
                  sc_ior > 1.0);
  if (use_lut) {
    bool use_ior = (sc_fresnel != VK_FRESNEL_F82);
    lut_s = vk_ggx_gen_schlick_s(axy.x, axy.y, cos_NI, use_ior ? sc_ior : 1.0, use_ior);
  }

  vec3 r = vec3(0.0);
  vec3 t = vec3(0.0);
  if (sc_fresnel == VK_FRESNEL_F82) {
    if (!is_refr) {
      r = mix(closure_get_color(sc), vec3(1.0), lut_s);
    }
  }
  else if (sc_fresnel == VK_FRESNEL_GEN_SCHLICK) {
    float s = lut_s;
    if (!use_lut) {
      float unused_ct;
      float F_d = fresnel_dielectric_t(cos_NI, sc_ior, unused_ct);
      s = saturatef(inverse_lerp(F0_from_ior(sc_ior), 1.0, F_d));
    }
    vec3 F_col = mix(closure_get_color(sc), vec3(1.0), s);
    if (!is_refr) {
      r = F_col;
    }
    if (is_glass || is_refr) {
      t = (vec3(1.0) - F_col) * closure_get_f90_or_b(sc);
    }
  }
  else if (sc_fresnel == VK_FRESNEL_DIELECTRIC) {
    float F;
    if (use_lut) {
      F = mix(F0_from_ior(sc_ior), 1.0, lut_s);
    }
    else {
      float unused_ct;
      F = fresnel_dielectric_t(cos_NI, sc_ior, unused_ct);
    }
    if (!is_refr) {
      r = vec3(F);
    }
    if (is_glass || is_refr) {
      t = vec3(1.0 - F);
    }
  }
  else {
    if (!is_refr) {
      r = vec3(1.0);
    }
    if (is_glass || is_refr) {
      t = vec3(1.0);
    }
  }

  refl = sc.weight * r;
  trans = sc.weight * t;
}

void film_write_surface_passes(int state,
                               VkShaderData sd,
                               inout uint path_flag,
                               uint64_t render_buffer)
{
  if (render_buffer == 0ul || (path_flag & PATH_RAY_SHADOW_CATCHER_PASS) != 0u) {
    return;
  }

  int flag = params.data.film.pass_flag;
  bool do_data = ((path_flag & PATH_RAY_TRANSPARENT_BACKGROUND) != 0u) &&
                 ((flag & PASSMASK_DATA_WRITE_ANY) != 0);
  bool do_denoise = ((params.data.kernel_features & KERNEL_FEATURE_DENOISING) != 0ul) &&
                    ((path_flag & PATH_RAY_DENOISING_FEATURES) != 0u);
  if (!do_data && !do_denoise) {
    return;
  }

  uint pixel_index = state_get_render_pixel_index(state);
  uint sample_idx = state_get_sample(state);
  int bounce = int(state_get_bounce(state));
  vec3 throughput = state_get_throughput(state);
  uint64_t pixel_base = film_pixel_base_addr(render_buffer, pixel_index);

  /* 1. Single-hit data passes (sample-0 overwrites + normal/roughness/UV) */
  if (do_data && (path_flag & PATH_RAY_SINGLE_PASS_DONE) == 0u) {
    if (sample_idx == 0u) {
      if ((flag & PASSMASK_DEPTH) != 0 && params.data.film.pass_depth != PASS_UNUSED) {
        film_overwrite_float(pixel_base, params.data.film.pass_depth, camera_z_depth(sd.P));
      }
      if ((flag & PASSMASK_OBJECT_ID) != 0 && params.data_ext.film.pass_object_id != PASS_UNUSED) {
        float oid = (sd.object != OBJECT_NONE && params.arrays.objects != 0ul) ?
                        ObjectBuf(params.arrays.objects).v[sd.object].pass_id :
                        0.0;
        film_overwrite_float(pixel_base, params.data_ext.film.pass_object_id, oid);
      }
      if ((flag & PASSMASK_MATERIAL_ID) != 0 &&
          params.data_ext.film.pass_material_id != PASS_UNUSED)
      {
        float mid = (sd.shader != SHADER_NONE && params.arrays.shaders != 0ul) ?
                        float(ShaderBuf(params.arrays.shaders).v[sd.shader & int(SHADER_MASK)].pass_id) :
                        0.0;
        film_overwrite_float(pixel_base, params.data_ext.film.pass_material_id, mid);
      }
      if ((flag & PASSMASK_POSITION) != 0 && params.data.film.pass_position != PASS_UNUSED) {
        film_overwrite_vec3(pixel_base, params.data.film.pass_position, sd.P);
      }
    }

    bool has_transparent = !is_zero_v3(g_svm_transparent_weight);
    vec3 alpha = clamp(vec3(1.0) - g_svm_transparent_weight, vec3(0.0), vec3(1.0));
    if (!has_transparent || params.data.film.pass_alpha_threshold == 0.0 ||
        average_v3(alpha) >= params.data.film.pass_alpha_threshold)
    {
      if ((flag & PASSMASK_NORMAL) != 0 && params.data.film.pass_normal != PASS_UNUSED) {
        vec3 avg_N = vec3(0.0);
        for (int i = 0; i < g_svm_num_closures; ++i) {
          avg_N += g_svm_closures[i].N * abs(average_v3(g_svm_closures[i].weight));
        }
        vec3 normal = is_zero_v3(avg_N) ? sd.N : normalize(avg_N);
        film_add_vec3(pixel_base, params.data.film.pass_normal, normal);
      }
      if ((flag & PASSMASK_ROUGHNESS) != 0 && params.data_ext.film.pass_roughness != PASS_UNUSED) {
        float rough_sum = 0.0;
        float w_sum = 0.0;
        for (int i = 0; i < g_svm_num_closures; ++i) {
          VkClosure sc = g_svm_closures[i];
          uint ct = closure_get_type(sc);
          if (ct == VK_BSDF_BSSRDF || ct == VK_BSDF_DIFFUSE || ct == VK_BSDF_TRANSLUCENT ||
              ct == VK_BSDF_SHEEN)
          {
            continue;
          }
          float r_val;
          if (ct == VK_BSDF_OREN_NAYAR) {
            r_val = closure_get_roughness(sc);
          }
          else if (ct == VK_BSDF_TRANSPARENT) {
            r_val = 0.0;
          }
          else {
            vec2 axy = closure_get_roughness_xy(sc);
            r_val = safe_sqrtf(safe_sqrtf(axy.x * axy.y));
          }
          float cw = abs(average_v3(sc.weight));
          rough_sum += cw * r_val;
          w_sum += cw;
        }
        float roughness = (w_sum > 0.0) ? (rough_sum / w_sum) : 1.0;
        film_add_float(pixel_base, params.data_ext.film.pass_roughness, roughness);
      }
      if ((flag & PASSMASK_UV) != 0 && params.data.film.pass_uv != PASS_UNUSED) {
        vec3 uv_attr;
        vec3 uv = find_triangle_attribute(sd.object, sd.prim, sd.u, sd.v, ATTR_STD_UV, uv_attr) ?
                      vec3(uv_attr.x, uv_attr.y, 1.0) :
                      vec3(0.0);
        film_add_vec3(pixel_base, params.data.film.pass_uv, uv);
      }

      path_flag |= PATH_RAY_SINGLE_PASS_DONE;
      state_set_flag(state, path_flag);
    }
  }

  /* 2. Mist pass */
  if (do_data && (flag & PASSMASK_MIST) != 0 && params.data_ext.film.pass_mist != PASS_UNUSED) {
    float mist_start = params.data_ext.film.mist_start;
    float mist_inv_depth = params.data_ext.film.mist_inv_depth;
    float depth = camera_distance(sd.P);
    float mist = saturatef((depth - mist_start) * mist_inv_depth);
    float mist_falloff = params.data_ext.film.mist_falloff;
    if (mist_falloff == 1.0) {
    }
    else if (mist_falloff == 2.0) {
      mist = mist * mist;
    }
    else if (mist_falloff == 0.5) {
      mist = sqrt(mist);
    }
    else {
      mist = safe_powf(mist, mist_falloff);
    }
    vec3 alpha = clamp(vec3(1.0) - g_svm_transparent_weight, vec3(0.0), vec3(1.0));
    float mist_output = (1.0 - mist) * average_v3(throughput * alpha);
    film_add_float(pixel_base, params.data_ext.film.pass_mist, mist_output);
  }

  /* 3. Unified single-loop closure albedo pass (Color passes + Denoising feature passes) */
  bool do_colors = do_data &&
                   ((flag & (PASSMASK_DIFFUSE_COLOR | PASSMASK_GLOSSY_COLOR |
                             PASSMASK_TRANSMISSION_COLOR)) != 0);
  if (!do_colors && !do_denoise) {
    return;
  }

  vec3 d_normal = vec3(0.0);
  vec3 d_diff_albedo = vec3(0.0);
  vec3 d_spec_albedo = vec3(0.0);
  float d_spec_rough = 0.0;
  float d_sum_w = 0.0;
  float d_sum_nonspec_w = 0.0;

  for (int i = 0; i < g_svm_num_closures; ++i) {
    VkClosure sc = g_svm_closures[i];
    uint ct = closure_get_type(sc);
    if (ct == VK_BSDF_TRANSPARENT) {
      continue;
    }

    vec3 a_refl, a_trans;
    vk_closure_albedo_rt(sd, sc, a_refl, a_trans);
    vec3 albedo = a_refl + a_trans;

    if (do_colors) {
      if (closure_is_diffuse_pass(ct) || ct == VK_BSDF_BSSRDF) {
        if ((flag & PASSMASK_DIFFUSE_COLOR) != 0 &&
            params.data.film.pass_diffuse_color != PASS_UNUSED)
        {
          film_add_vec3(pixel_base, params.data.film.pass_diffuse_color, albedo * throughput);
        }
      }
      else {
        if ((closure_is_glossy(ct) || closure_is_glass(ct)) &&
            (flag & PASSMASK_GLOSSY_COLOR) != 0 &&
            params.data_ext.film.pass_glossy_color != PASS_UNUSED)
        {
          film_add_vec3(pixel_base, params.data_ext.film.pass_glossy_color, a_refl * throughput);
        }
        if ((closure_is_refraction(ct) || closure_is_glass(ct)) &&
            (flag & PASSMASK_TRANSMISSION_COLOR) != 0 &&
            params.data_ext.film.pass_transmission_color != PASS_UNUSED)
        {
          film_add_vec3(
              pixel_base, params.data_ext.film.pass_transmission_color, a_trans * throughput);
        }
      }
    }

    if (do_denoise) {
      float cw = average_v3(albedo);
      d_normal += sc.N * cw;
      float r = safe_sqrtf(vk_bsdf_specular_roughness_squared(sc));
      float dw = smoothstep(0.0, 0.15, r);
      d_diff_albedo += albedo * dw;
      d_spec_albedo += albedo * (1.0 - dw);
      d_spec_rough += safe_sqrtf(r) * cw;
      d_sum_w += cw;
      d_sum_nonspec_w += cw * dw;
    }
  }

  if (do_denoise) {
    vec3 d_trans_albedo = g_svm_transparent_weight;
    float trans_w = average_v3(d_trans_albedo);
    float total_w = d_sum_w + trans_w;
    float feat_w = 0.0;
    if (d_sum_w > 0.0) {
      d_normal /= d_sum_w;
      d_spec_rough /= d_sum_w;
      feat_w = smoothstep(0.0, 0.5, d_sum_nonspec_w / d_sum_w);
    }
    float def_w = 1.0 - feat_w;
    bool is_first_bounce = (bounce == 0);
    vec3 dft = state_get_denoising_feature_throughput(state);

    if (params.data_ext.film.pass_denoising_depth != PASS_UNUSED) {
      float depth = sd.ray_length - state_get_ray_tmin(state);
      if (is_first_bounce && state_get_transparent_bounce(state) == 0u &&
          state_get_volume_bounds_bounce(state) == 0u && params.data.cam.nearclip > 0.0)
      {
        if (params.data.cam.type == CAMERA_PERSPECTIVE) {
          vec3 camD = vec3(params.data.cam.cameratoworld[0].z,
                           params.data.cam.cameratoworld[1].z,
                           params.data.cam.cameratoworld[2].z);
          float denom = dot(-sd.wi, camD);
          if (abs(denom) > 1e-7) {
            depth += params.data.cam.nearclip / denom;
          }
        }
        else {
          depth += params.data.cam.nearclip;
        }
      }
      float dval = depth * average_v3(dft);
      if (isfinite_f(dval)) {
        film_add_float(pixel_base, params.data_ext.film.pass_denoising_depth, dval);
      }
    }

    if (params.data_ext.film.pass_denoising_normal != PASS_UNUSED && feat_w > 0.0) {
      vec3 dn = transform_direction(params.data.cam.worldtocamera[0],
                                    params.data.cam.worldtocamera[1],
                                    params.data.cam.worldtocamera[2],
                                    d_normal);
      float opaque_frac = (total_w > 0.0) ? (d_sum_w / total_w) : 1.0;
      dn = ensure_finite_v3(dn * (opaque_frac * feat_w * average_v3(dft)));
      film_add_vec3(pixel_base, params.data_ext.film.pass_denoising_normal, dn);
    }

    if (params.data_ext.film.pass_denoising_albedo != PASS_UNUSED && feat_w > 0.0) {
      vec3 da = ensure_finite_v3(d_diff_albedo * feat_w * dft);
      film_add_vec3(pixel_base, params.data_ext.film.pass_denoising_albedo, da);
    }

    if (is_first_bounce && params.data_ext.film.pass_denoising_roughness != PASS_UNUSED) {
      float dr = d_spec_rough * average_v3(dft);
      if (isfinite_f(dr)) {
        film_add_float(pixel_base, params.data_ext.film.pass_denoising_roughness, dr);
      }
    }

    vec3 deferred_albedo = d_spec_albedo * def_w + d_trans_albedo;
    if (reduce_max_v3(abs(deferred_albedo)) > 1e-4) {
      state_set_denoising_feature_throughput(state, dft * deferred_albedo);
    }
    else {
      path_flag &= ~PATH_RAY_DENOISING_FEATURES;
      state_set_flag(state, path_flag);
    }
  }
}

void integrate_surface_ao(int state, VkShaderData sd, uint path_visibility, uint path_flag)
{
  if ((params.data.kernel_features & KERNEL_FEATURE_AO_ADDITIVE) == 0ul &&
      (path_visibility & PATH_RAY_VISIBILITY_CAMERA) == 0u)
  {
    return;
  }
  if ((path_flag & PATH_RAY_SHADOW_CATCHER_PASS) != 0u) {
    return;
  }

  uint rng_pixel = state_get_rng_pixel(state);
  uint sample_idx = state_get_sample(state);
  uint rng_offset = state_get_rng_offset(state);
  int bounce = int(state_get_bounce(state));
  vec3 throughput = state_get_throughput(state);

  vec2 rand_bsdf = path_rng_2D(rng_pixel, sample_idx, rng_offset + uint(PRNG_SURFACE_BSDF));

  vec3 ao_eval = vec3(0.0);
  vec3 ao_N = vec3(0.0);
  float ao_factor = params.data_ext.integrator.ao_additive_factor;
  for (int i = 0; i < g_svm_num_closures; ++i) {
    VkClosure sc = g_svm_closures[i];
    if (closure_is_diffuse_pass(closure_get_type(sc))) {
      ao_eval += sc.weight * ao_factor;
      ao_N += sc.N * abs(average_v3(sc.weight));
    }
  }
  ao_N = is_zero_v3(ao_N) ? sd.N : normalize(ao_N);

  vec3 ao_D;
  float ao_pdf;
  sample_cos_hemisphere(ao_N, rand_bsdf, ao_D, ao_pdf);

  bool skip_self = true;
  vec3 ao_P = shadow_ray_offset_terminator(
      sd.object, sd.prim, sd.shader, sd.object_flag, sd.u, sd.v, sd.P, sd.N, sd.Ng, ao_D, skip_self);
  if (skip_self) {
    ao_P = surface_ray_offset(sd.object, sd.prim, ao_P, ao_D, sd.Ng);
  }

  int sh = integrator_shadow_path_init(DEVICE_KERNEL_INTEGRATOR_INTERSECT_SHADOW);
  shadow_set_ray_P(sh, ao_P);
  shadow_set_ray_D(sh, ao_D);
  shadow_set_ray_tmin(sh, 0.0);
  shadow_set_ray_tmax(sh, params.data_ext.integrator.ao_bounces_distance);
  shadow_set_ray_dP(sh, 0.0);
  shadow_set_ray_dD(sh, 0.0);
  shadow_set_ray_time(sh, state_get_ray_time(state));
  shadow_set_ray_self_light_object(sh, OBJECT_NONE);
  shadow_set_ray_self_light_prim(sh, PRIM_NONE);

  if (params.state.shadow_isect_object[3] != 0ul) {
    I32Buf(params.state.shadow_isect_object[3]).v[sh] = skip_self ? sd.object : OBJECT_NONE;
  }
  if (params.state.shadow_isect_prim[3] != 0ul) {
    I32Buf(params.state.shadow_isect_prim[3]).v[sh] = skip_self ? sd.prim : PRIM_NONE;
  }

  vec3 alpha = clamp(vec3(1.0) - g_svm_transparent_weight, vec3(0.0), vec3(1.0));
  shadow_set_render_pixel_index(sh, state_get_render_pixel_index(state));
  shadow_set_sample(sh, sample_idx);
  shadow_set_rng_pixel(sh, rng_pixel);
  shadow_set_rng_offset(sh, rng_offset);
  shadow_set_bounce(sh, uint(bounce));
  shadow_set_transparent_bounce(sh, state_get_transparent_bounce(state));
  shadow_set_diffuse_bounce(sh, state_get_diffuse_bounce(state));
  shadow_set_glossy_bounce(sh, state_get_glossy_bounce(state));
  shadow_set_transmission_bounce(sh, state_get_transmission_bounce(state));
  shadow_set_visibility(sh, path_visibility);
  shadow_set_flag(sh, path_flag | PATH_RAY_SHADOW_FOR_AO);
  shadow_set_throughput(sh, throughput * alpha);
  shadow_set_packed_num_hits(sh, 0u);
  shadow_set_lightgroup(sh, 0u);

  if ((params.data.kernel_features & VKEXT_KERNEL_FEATURE_VOLUME) != 0ul) {
    shadow_set_volume_bounds_bounce(sh, state_get_volume_bounds_bounce(state));
    volume_stack_copy_to_shadow(sh, state);
  }
  if ((params.data.kernel_features & KERNEL_FEATURE_AO_ADDITIVE) != 0ul) {
    shadow_set_unshadowed_throughput(sh, ao_eval);
  }
}

/* --------------------------------------------------------------------
 * NEE BSDF Evaluation (Diffuse, Oren-Nayar, Beckmann/GGX Glossy/Glass/Refraction)
 */

void eval_surface_bsdf_nee(VkShaderData sd,
                           float total_w,
                           float term_freq,
                           vec3 wo,
                           uint light_shader_flags,
                           out vec3 bsdf_eval,
                           out vec3 bsdf_diffuse,
                           out vec3 bsdf_glossy,
                           out float bsdf_pdf)
{
  bsdf_eval = vec3(0.0);
  bsdf_diffuse = vec3(0.0);
  bsdf_glossy = vec3(0.0);
  bsdf_pdf = 0.0;
  if (total_w <= 0.0) {
    return;
  }

  for (int i = 0; i < g_svm_num_closures; ++i) {
    VkClosure sc = g_svm_closures[i];
    float pick_prob = max(sc.sample_weight, 0.0) / total_w;
    if (pick_prob <= 0.0) {
      continue;
    }

    float bump_shadow = bump_shadowing_term(sd, sc, wo, true);
    if (bump_shadow <= 0.0) {
      continue;
    }
    float cosNO_sc = dot(wo, sc.N);
    float term_fac = (term_freq > 1.0 && cosNO_sc >= 0.0) ? shift_cos_in(cosNO_sc, term_freq) : 1.0;
    float shadow_fac = bump_shadow * term_fac;

    const bool skip_diffuse = (light_shader_flags & SHADER_EXCLUDE_DIFFUSE) != 0u;
    const bool skip_glossy = (light_shader_flags & SHADER_EXCLUDE_GLOSSY) != 0u;
    const bool skip_transmit = (light_shader_flags & SHADER_EXCLUDE_TRANSMIT) != 0u;

    uint sc_type = closure_get_type(sc);
    if (sc_type == VK_BSDF_DIFFUSE) {
      if (skip_diffuse) {
        continue;
      }
      float NdotL = cosNO_sc;
      if (NdotL > 0.0) {
        float pdf_c = NdotL * M_1_PI_F;
        vec3 c_eval = sc.weight * (pdf_c * shadow_fac);
        bsdf_eval += c_eval;
        bsdf_diffuse += c_eval;
        bsdf_pdf += pick_prob * pdf_c;
      }
    }
    else if (sc_type == VK_BSDF_OREN_NAYAR) {
      if (skip_diffuse) {
        continue;
      }
      float NdotL = cosNO_sc;
      if (NdotL > 0.0) {
        float pdf_c = NdotL * M_1_PI_F;
        vec3 eval_c = bsdf_oren_nayar_intensity(
            closure_get_color(sc), closure_get_roughness(sc), sc.N, sd.wi, wo);
        vec3 c_eval = sc.weight * eval_c * shadow_fac;
        bsdf_eval += c_eval;
        bsdf_diffuse += c_eval;
        bsdf_pdf += pick_prob * pdf_c;
      }
    }
    else if ((SPEC_SVM_FEATURES & SVM_FEAT_GLOSSY_GLASS) != 0u && sc_type == VK_BSDF_SHEEN) {
      if (skip_diffuse) {
        continue;
      }
      if (cosNO_sc > 0.0) {
        vec3 sc_T = closure_get_T(sc);
        vec3 B = cross(sc.N, sc_T);
        vec3 lo = vec3(dot(sc_T, wo), dot(B, wo), cosNO_sc);
        vec2 ab = closure_get_roughness_xy(sc);
        float a = ab.x;
        float b = ab.y;
        float len2 = sqr(a * lo.x + b * lo.z) + sqr(a * lo.y) + sqr(lo.z);
        float val = M_1_PI_F * lo.z * sqr(a / max(len2, 1e-12));
        vec3 c_eval = sc.weight * (val * shadow_fac);
        bsdf_eval += c_eval;
        bsdf_diffuse += c_eval;
        bsdf_pdf += pick_prob * val;
      }
    }
    else if (sc_type == VK_BSDF_TRANSLUCENT) {
      if (skip_transmit) {
        continue;
      }
      float NdotL = -cosNO_sc;
      if (NdotL > 0.0) {
        float pdf_c = NdotL * M_1_PI_F;
        vec3 c_eval = sc.weight * (pdf_c * bump_shadow);
        bsdf_eval += c_eval;
        bsdf_diffuse += c_eval;
        bsdf_pdf += pick_prob * pdf_c;
      }
    }
    else if ((SPEC_SVM_FEATURES & SVM_FEAT_GLOSSY_GLASS) != 0u &&
             (closure_is_glossy(sc_type) || closure_is_glass(sc_type) ||
              closure_is_refraction(sc_type)))
    {
      vec2 axy = closure_get_roughness_xy(sc);
      float ax = axy.x;
      float ay = axy.y;
      if (alpha_is_almost_specular(ax, ay)) {
        continue;
      }
      float cos_NI = dot(sc.N, sd.wi);
      float cos_NO = cosNO_sc;
      bool is_trans = (cos_NO < 0.0);
      bool has_refl = !closure_is_refraction(sc_type);
      bool has_trans = closure_has_transmission(sc_type);

      if (cos_NI <= 0.0 || (is_trans && (!has_trans || skip_transmit)) ||
          (!is_trans && (!has_refl || skip_glossy)))
      {
        continue;
      }

      float sc_ior = closure_get_ior(sc);
      vec3 H = is_trans ? -(sc_ior * wo + sd.wi) : (sd.wi + wo);
      float len_H = length(H);
      if (len_H <= 1e-7) {
        continue;
      }
      float inv_len_H = 1.0 / len_H;
      H *= inv_len_H;

      float cos_NH = dot(sc.N, H);
      float cos_HI = dot(H, sd.wi);
      if (cos_NH <= 0.0 || cos_HI <= 0.0) {
        continue;
      }

      vec3 refl_w, trans_w;
      float unused_ct;
      vk_microfacet_fresnel(sc, cos_HI, refl_w, trans_w, unused_ct);
      float coeff_sum = average_v3(refl_w + trans_w);
      if (coeff_sum <= 0.0) {
        continue;
      }

      bool is_beckmann = closure_is_beckmann(sc_type);
      float D, lambdaI, lambdaO;
      if (ax == ay) {
        float alpha2 = ax * ay;
        D = bsdf_D_microfacet(is_beckmann, alpha2, cos_NH);
        lambdaI = bsdf_lambda_microfacet(is_beckmann, alpha2, cos_NI);
        lambdaO = bsdf_lambda_microfacet(is_beckmann, alpha2, cos_NO);
      }
      else {
        vec3 X, Y;
        make_orthonormals_tangent(sc.N, closure_get_T(sc), X, Y);
        vec3 lH = vec3(dot(X, H), dot(Y, H), cos_NH);
        vec3 lI = vec3(dot(X, sd.wi), dot(Y, sd.wi), cos_NI);
        vec3 lO = vec3(dot(X, wo), dot(Y, wo), cos_NO);
        D = bsdf_aniso_D(is_beckmann, ax, ay, lH);
        lambdaI = bsdf_aniso_lambda(is_beckmann, ax, ay, lI);
        lambdaO = bsdf_aniso_lambda(is_beckmann, ax, ay, lO);
      }

      float common_fac = (D / cos_NI) *
                         (is_trans ? (sqr(sc_ior * inv_len_H) * abs(cos_HI * dot(H, wo))) : 0.25);
      float pdf_reflect = average_v3(refl_w) / coeff_sum;
      float lobe_pdf = is_trans ? (1.0 - pdf_reflect) : pdf_reflect;
      float pdf_c = common_fac * lobe_pdf / (1.0 + lambdaI);
      vec3 eval_c = (is_trans ? trans_w : refl_w) * (common_fac / (1.0 + lambdaI + lambdaO));

      vec3 c_eval = sc.weight * eval_c * shadow_fac;
      bsdf_eval += c_eval;
      if (closure_is_glossy(sc_type) || (closure_is_glass(sc_type) && !is_trans)) {
        bsdf_glossy += c_eval;
      }
      bsdf_pdf += pick_prob * pdf_c;
    }
  }
}

void integrate_direct_light(int state,
                            VkShaderData sd,
                            float total_w,
                            float term_freq,
                            bool has_transmission,
                            vec3 throughput,
                            uint rng_pixel,
                            uint sample_idx,
                            uint rng_offset,
                            int bounce)
{
  if (params.data.integrator.use_direct_light == 0) {
    return;
  }

  bool has_eval = false;
  for (int i = 0; i < g_svm_num_closures; ++i) {
    uint t = closure_get_type(g_svm_closures[i]);
    vec2 rxy = closure_get_roughness_xy(g_svm_closures[i]);
    if (closure_is_diffuse(t) || t == VK_BSDF_TRANSLUCENT || t == VK_BSDF_SHEEN ||
        ((closure_is_glossy(t) || closure_is_glass(t) || closure_is_refraction(t)) &&
         !alpha_is_almost_specular(rxy.x, rxy.y)))
    {
      has_eval = true;
      break;
    }
  }
  if (!has_eval) {
    return;
  }

  bool has_mnee = ((state_get_mnee(state) & PATH_MNEE_SAMPLED) != 0u);
  int mnee_vertex_count = 0;
  int mnee_sh = -1;
  vec3 mnee_tp = vec3(1.0);
  vec3 mnee_ray_P = vec3(0.0);
  vec3 mnee_ray_D = vec3(0.0);
  float mnee_ray_dP = sd.dP;
  float mnee_ray_dD = state_get_ray_dD(state);
  int mnee_self_obj = OBJECT_NONE;
  int mnee_self_prim = PRIM_NONE;

  VkLightSample ls;
  if (has_mnee) {
    mnee_sh = state_get_mnee_shadow_state(state);
    if (mnee_sh < 0) {
      return;
    }
    ls.P = vec3(
        shadow_get_isect_t(mnee_sh, 0), shadow_get_isect_u(mnee_sh, 0), shadow_get_isect_v(mnee_sh, 0));
    ls.D = vec3(
        shadow_get_isect_t(mnee_sh, 1), shadow_get_isect_u(mnee_sh, 1), shadow_get_isect_v(mnee_sh, 1));
    ls.Ng = vec3(0.0);
    ls.t = shadow_get_ray_tmin(mnee_sh);
    ls.pdf = shadow_get_ray_tmax(mnee_sh);
    ls.eval_fac = shadow_get_isect_t(mnee_sh, 2);
    ls.pdf_selection = 0.0;
    ls.object = shadow_get_ray_self_light_object(mnee_sh);
    ls.prim = shadow_get_ray_self_light_prim(mnee_sh);
    ls.shader = shadow_get_isect_object(mnee_sh, 0);
    ls.group = shadow_get_isect_prim(mnee_sh, 0) - 1;
    ls.type = shadow_get_isect_type(mnee_sh, 0);
    ls.emitter_id = -1;
    mnee_vertex_count = shadow_get_isect_prim(mnee_sh, 1);
    mnee_tp = shadow_get_throughput(mnee_sh);
    mnee_ray_P = shadow_get_ray_P(mnee_sh);
    mnee_ray_D = shadow_get_ray_D(mnee_sh);
    mnee_ray_dP = shadow_get_ray_dP(mnee_sh);
    mnee_ray_dD = shadow_get_ray_dD(mnee_sh);
    mnee_self_obj = shadow_get_isect_object(mnee_sh, 1);
    mnee_self_prim = shadow_get_isect_type(mnee_sh, 1);
    if (mnee_vertex_count <= 0) {
      return;
    }
  }
  else {
    vec3 rand_light = path_rng_3D(rng_pixel, sample_idx, rng_offset + uint(PRNG_LIGHT));
    if (!light_sample_from_position(rand_light, sd.P, sd.N, has_transmission, bounce, ls)) {
      return;
    }
  }

  bool is_transmission = (dot(ls.D, sd.N) < 0.0);
  if (ls.prim != PRIM_NONE && ls.prim == sd.prim && ls.object == sd.object) {
    if (dot(ls.D, is_transmission ? -sd.Ng : sd.Ng) > 0.0) {
      return;
    }
  }

  /* On a caustic caster, avoid double-counting caustic lights delivered via MNEE. */
  if (mnee_vertex_count == 0 && params.data_ext.integrator.use_caustics != 0 && is_transmission &&
      (sd.object_flag & SD_OBJECT_CAUSTICS_CASTER) != 0u && ls.type != LIGHT_TRIANGLE &&
      ls.prim >= 0 && params.arrays.lights != 0ul &&
      LightBuf(params.arrays.lights).v[ls.prim].use_caustics != 0)
  {
    return;
  }

  vec3 bsdf_eval;
  vec3 bsdf_diffuse;
  vec3 bsdf_glossy;
  float bsdf_pdf;
  eval_surface_bsdf_nee(
      sd, total_w, term_freq, ls.D, uint(ls.shader), bsdf_eval, bsdf_diffuse, bsdf_glossy, bsdf_pdf);
  if (reduce_max_v3(bsdf_eval) <= 0.0) {
    return;
  }

  vec3 light_eval = vec3(1.0);
  bool is_constant = shader_constant_emission(ls.shader, light_eval);
  if (ls.type != LIGHT_TRIANGLE && ls.prim >= 0 && params.arrays.lights != 0ul) {
    light_eval *= LightBuf(params.arrays.lights).v[ls.prim].strength;
  }
  if (is_constant && reduce_max_v3(light_eval) <= 0.0) {
    return;
  }

  vec3 contrib;
  if (mnee_vertex_count > 0) {
    contrib = bsdf_eval * light_eval * mnee_tp;
  }
  else {
    float mis_weight = ((uint(ls.shader) & SHADER_USE_MIS) == 0u) ?
                           1.0 :
                           power_heuristic(ls.pdf, bsdf_pdf);
    contrib = bsdf_eval * light_eval * (ls.eval_fac / ls.pdf * mis_weight);
  }
  if (reduce_max_v3(contrib) <= 0.0) {
    return;
  }

  vec3 shadow_throughput = throughput * contrib;
  if (reduce_max_v3(shadow_throughput) <= 0.0) {
    return;
  }

  uint next_kernel = is_constant ? DEVICE_KERNEL_INTEGRATOR_INTERSECT_SHADOW :
                                   DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_NEE;
  int sh;
  if (mnee_vertex_count > 0) {
    sh = mnee_sh;
    integrator_shadow_path_next(sh, DEVICE_KERNEL_INTEGRATOR_SHADOW_PATH_MNEE_PENDING, next_kernel);
  }
  else {
    sh = integrator_shadow_path_init(next_kernel);
  }

  vec3 ray_P;
  vec3 ray_D;
  float ray_tmin = ((uint(ls.shader) & SHADER_CAST_SHADOW) == 0u) ? FLT_MAX : 0.0;
  float ray_tmax;
  int self_obj;
  int self_prim;

  if (mnee_vertex_count > 0) {
    ray_P = mnee_ray_P;
    if (ls.t == FLT_MAX) {
      ray_D = mnee_ray_D;
      ray_tmax = ls.t;
    }
    else {
      ray_D = safe_normalize_len(ls.P - ray_P, ray_tmax);
    }
    self_obj = mnee_self_obj;
    self_prim = mnee_self_prim;
  }
  else {
    bool skip_self = true;
    ray_P = shadow_ray_offset_terminator(
        sd.object, sd.prim, sd.shader, sd.object_flag, sd.u, sd.v, sd.P, sd.N, sd.Ng, ls.D, skip_self);
    vec3 offset_Ng = is_transmission ? -sd.Ng : sd.Ng;
    if (skip_self) {
      ray_P = surface_ray_offset(sd.object, sd.prim, ray_P, ls.D, offset_Ng);
    }
    ray_tmax = ls.t;
    ray_D = ls.D;
    if (ls.t < FLT_MAX) {
      ray_D = safe_normalize_len(ls.P - ray_P, ray_tmax);
    }
    self_obj = skip_self ? sd.object : OBJECT_NONE;
    self_prim = skip_self ? sd.prim : PRIM_NONE;
  }

  shadow_set_ray_P(sh, ray_P);
  shadow_set_ray_D(sh, ray_D);
  shadow_set_ray_tmin(sh, ray_tmin);
  shadow_set_ray_tmax(sh, ray_tmax);
  shadow_set_ray_dP(sh, mnee_ray_dP);
  shadow_set_ray_dD(sh, mnee_ray_dD);
  shadow_set_ray_time(sh, state_get_ray_time(state));
  shadow_set_ray_self_light_object(sh, ls.object);
  shadow_set_ray_self_light_prim(sh, ls.prim);

  /* Match state_util.h:114 — store self.object/prim in shadow_isect[3] for intersect_shadow */
  if (params.state.shadow_isect_object[3] != 0ul) {
    I32Buf(params.state.shadow_isect_object[3]).v[sh] = self_obj;
  }
  if (params.state.shadow_isect_prim[3] != 0ul) {
    I32Buf(params.state.shadow_isect_prim[3]).v[sh] = self_prim;
  }

  shadow_set_render_pixel_index(sh, state_get_render_pixel_index(state));
  shadow_set_sample(sh, sample_idx);
  shadow_set_rng_pixel(sh, rng_pixel);
  shadow_set_rng_offset(sh, rng_offset);
  shadow_set_transparent_bounce(sh, state_get_transparent_bounce(state));
  shadow_set_glossy_bounce(sh, state_get_glossy_bounce(state));
  if (mnee_vertex_count > 0) {
    shadow_set_bounce(sh, uint(bounce + mnee_vertex_count));
    shadow_set_diffuse_bounce(sh, state_get_diffuse_bounce(state) + 1u);
    shadow_set_transmission_bounce(sh, state_get_transmission_bounce(state) + uint(mnee_vertex_count - 1));
  }
  else {
    shadow_set_bounce(sh, uint(bounce));
    shadow_set_diffuse_bounce(sh, state_get_diffuse_bounce(state));
    shadow_set_transmission_bounce(sh, state_get_transmission_bounce(state));
  }
  uint shadow_flag = state_get_flag(state);
  if ((params.data.kernel_features & KERNEL_FEATURE_LIGHT_PASSES) != 0ul) {
    vec3 pass_dw;
    vec3 pass_gw;
    if ((shadow_flag & PATH_RAY_ANY_PASS) != 0u) {
      pass_dw = state_get_pass_diffuse_weight(state);
      pass_gw = state_get_pass_glossy_weight(state);
    }
    else {
      shadow_flag |= PATH_RAY_SURFACE_PASS;
      pass_dw = vec3(safe_divide(bsdf_diffuse.x, bsdf_eval.x),
                     safe_divide(bsdf_diffuse.y, bsdf_eval.y),
                     safe_divide(bsdf_diffuse.z, bsdf_eval.z));
      pass_gw = vec3(safe_divide(bsdf_glossy.x, bsdf_eval.x),
                     safe_divide(bsdf_glossy.y, bsdf_eval.y),
                     safe_divide(bsdf_glossy.z, bsdf_eval.z));
    }
    shadow_set_pass_diffuse_weight(sh, pass_dw);
    shadow_set_pass_glossy_weight(sh, pass_gw);
  }
  shadow_set_visibility(sh, state_get_visibility(state));
  shadow_set_flag(sh, shadow_flag);
  shadow_set_throughput(sh, shadow_throughput);
  shadow_set_packed_num_hits(sh, 0u);
  shadow_set_lightgroup(sh, uint(ls.group + 1));

  if (params.state.shadow_path_bsdf_eval_average != 0ul) {
    F32Buf(params.state.shadow_path_bsdf_eval_average).v[sh] = average_v3(contrib);
  }

  if ((params.data.kernel_features & VKEXT_KERNEL_FEATURE_VOLUME) != 0ul) {
    shadow_set_volume_bounds_bounce(sh, state_get_volume_bounds_bounce(state));
    volume_stack_copy_to_shadow(sh, state);
  }
}

void main()
{
  uint64_t path_index_ptr = arg_ptr(0);
  uint64_t render_buffer = arg_ptr(1);
  int work_size = arg_int(2);

  int global_index = int(gl_GlobalInvocationID.x);
  if (global_index >= work_size) {
    return;
  }

  int state = (path_index_ptr != 0ul) ? I32Buf(path_index_ptr).v[global_index] : global_index;

  int object = state_get_isect_object(state);
  int prim = state_get_isect_prim(state);
  float u = state_get_isect_u(state);
  float v = state_get_isect_v(state);
  float t = state_get_isect_t(state);
  vec3 ray_D = state_get_ray_D(state);
  float ray_dP = state_get_ray_dP(state);
  float ray_dD = state_get_ray_dD(state);

  VkShaderData sd;
  shader_setup_from_triangle_diff(object, prim, u, v, t, ray_D, ray_dP, ray_dD, sd);

  uint path_visibility = state_get_visibility(state);
  uint path_flag = state_get_flag(state);
  path_denoising_lazy_init(state, path_flag);
  uint pixel_index = state_get_render_pixel_index(state);
  uint sample_idx = state_get_sample(state);
  uint rng_pixel = state_get_rng_pixel(state);
  uint rng_offset = state_get_rng_offset(state);
  int bounce = int(state_get_bounce(state));
  vec3 throughput = state_get_throughput(state);
  sd.ray_bounces = uvec4(uint(bounce),
                         state_get_diffuse_bounce(state),
                         state_get_glossy_bounce(state),
                         (state_get_transparent_bounce(state) & 0xFFFFu) |
                             (state_get_transmission_bounce(state) << 16u));
  sd.rng_info = uvec3(rng_pixel, sample_idx, rng_offset);

  bool from_subsurface = ((path_flag & PATH_RAY_SUBSURFACE) != 0u);
  if (!from_subsurface || (sd.shader_flag & SD_HAS_BSSRDF_BUMP) != 0) {
    g_svm_aov_pixel_base = 0ul;
    if (!from_subsurface && render_buffer != 0ul &&
        (params.data_ext.film.pass_aov_color != PASS_UNUSED ||
         params.data_ext.film.pass_aov_value != PASS_UNUSED) &&
        (path_flag & PATH_RAY_TRANSPARENT_BACKGROUND) != 0u &&
        (path_flag & PATH_RAY_SINGLE_PASS_DONE) == 0u)
    {
      g_svm_aov_pixel_base = film_pixel_base_addr(render_buffer, pixel_index);
    }
    svm_eval_surface(sd, path_visibility, path_flag);
  }

  if (from_subsurface) {
    vec3 N_exit = sd.N;
    if ((sd.shader_flag & SD_HAS_BSSRDF_BUMP) != 0) {
      for (int i = 0; i < g_svm_num_closures; ++i) {
        if (closure_get_type(g_svm_closures[i]) == VK_BSDF_BSSRDF) {
          N_exit = g_svm_closures[i].N;
          break;
        }
      }
    }
    g_svm_num_closures = 0;
    g_svm_emission = vec3(0.0);
    g_svm_has_holdout = false;
    svm_add_closure(VK_BSDF_DIFFUSE, vec3(1.0), vec3(1.0), N_exit, 0.0, 1.0);
    path_flag &= ~PATH_RAY_SUBSURFACE;
    state_set_flag(state, path_flag);
  }
  else {
    /* Holdout */
    if (g_svm_has_holdout || ((sd.object_flag & SD_OBJECT_HOLDOUT_MASK) != 0u)) {
      if ((path_flag & PATH_RAY_TRANSPARENT_BACKGROUND) != 0u) {
        film_write_transparent(render_buffer, pixel_index, average_v3(throughput));
      }
      vk_surface_terminate(state);
      return;
    }

    /* Surface emission with MIS weight against NEE */
    if (!is_zero_v3(g_svm_emission) &&
        (params.data.integrator.filter_closures & FILTER_CLOSURE_EMISSION) == 0)
    {
      float mis_w = light_mis_weight_forward_surface(
          sd, state_get_ray_P(state), state_get_mis_origin_n(state), path_flag, state_get_mis_ray_pdf(state));
      vec3 contribution = film_clamp_light(throughput * g_svm_emission * mis_w, bounce - 1);
      film_write_combined(render_buffer, pixel_index, sample_idx, contribution);
      if (render_buffer != 0ul) {
        int obj_lg = (params.arrays.objects != 0ul && sd.object != OBJECT_NONE) ?
                         ObjectBuf(params.arrays.objects).v[sd.object].lightgroup :
                         LIGHTGROUP_NONE;
        film_write_emission_or_background_pass(state,
                                               path_flag,
                                               bounce,
                                               contribution,
                                               film_pixel_base_addr(render_buffer, pixel_index),
                                               params.data.film.pass_emission,
                                               obj_lg);
      }
    }

    /* Path termination after emission */
    float cont_prob = ((path_flag & PATH_RAY_TERMINATE_ON_NEXT_SURFACE) != 0u) ?
                          0.0 :
                          state_get_continuation_prob(state);
    if (cont_prob <= 0.0) {
      vk_surface_terminate(state);
      return;
    }
    if (cont_prob < 1.0) {
      throughput /= cont_prob;
      state_set_throughput(state, throughput);
    }

    /* Data & Denoising feature passes (single fast coarse gate) */
    if ((params.data.film.pass_flag & PASSMASK_DATA_WRITE_ANY) != 0 ||
        (params.data.kernel_features & KERNEL_FEATURE_DENOISING) != 0ul)
    {
      film_write_surface_passes(state, sd, path_flag, render_buffer);
    }
  }

  /* Ambient Occlusion pass / additive AO shadow ray (runs even on emissive-only surfaces) */
  if ((params.data.kernel_features & KERNEL_FEATURE_AO) != 0ul) {
    integrate_surface_ao(state, sd, path_visibility, path_flag);
  }

  if (g_svm_num_closures == 0) {
    vk_surface_terminate(state);
    return;
  }

  /* Filter glossy (widen roughness on indirect bounces, matching surface_shader.h:201) */
  if (params.data.integrator.filter_glossy < FLT_MAX * 0.5) {
    float blur_pdf = params.data.integrator.filter_glossy * state_get_min_ray_pdf(state);
    if (blur_pdf < 1.0) {
      float blur_rough = safe_sqrtf(1.0 - blur_pdf) * 0.5;
      for (int i = 0; i < g_svm_num_closures; ++i) {
        uint ct = closure_get_type(g_svm_closures[i]);
        if (closure_is_glossy(ct) || closure_is_glass(ct) || closure_is_refraction(ct)) {
          vec2 rxy = closure_get_roughness_xy(g_svm_closures[i]);
          closure_set_roughness_xy(
              g_svm_closures[i], max(rxy.x, blur_rough), max(rxy.y, blur_rough));
        }
      }
    }
  }

  float total_w = 0.0;
  bool any_transmission = false;
  for (int i = 0; i < g_svm_num_closures; ++i) {
    total_w += max(g_svm_closures[i].sample_weight, 0.0);
    if (closure_has_transmission(closure_get_type(g_svm_closures[i]))) {
      any_transmission = true;
    }
  }
  if (total_w <= 0.0) {
    vk_surface_terminate(state);
    return;
  }

  float term_freq = (params.arrays.objects != 0ul) ?
                        ObjectBuf(params.arrays.objects).v[sd.object].shadow_terminator_shading_offset :
                        0.0;

  /* Direct light (Next Event Estimation + MNEE handoff) */
  integrate_direct_light(state,
                         sd,
                         total_w,
                         term_freq,
                         any_transmission,
                         throughput,
                         rng_pixel,
                         sample_idx,
                         rng_offset,
                         bounce);

  /* Clean up unused MNEE pending shadow path before indirect bounce */
  vk_cleanup_mnee_pending(state);

  /* Indirect light: pick & sample BSDF closure */
  vec3 rand_bsdf = path_rng_3D(rng_pixel, sample_idx, rng_offset + uint(PRNG_SURFACE_BSDF));

  float r_pick = rand_bsdf.z * total_w;
  int picked = g_svm_num_closures - 1;
  float accum = 0.0;
  float picked_lo = 0.0;
  float picked_cw = 0.0;
  for (int i = 0; i < g_svm_num_closures; ++i) {
    float cw = max(g_svm_closures[i].sample_weight, 0.0);
    if (r_pick <= accum + cw || i == g_svm_num_closures - 1) {
      picked = i;
      picked_lo = accum;
      picked_cw = cw;
      break;
    }
    accum += cw;
  }

  /* Rescale rand_bsdf.z into [0, 1) for lobe selection inside the picked closure */
  float rand_lobe = (picked_cw > 0.0) ? saturatef((r_pick - picked_lo) / picked_cw) : 0.5;

  VkClosure sc = g_svm_closures[picked];
  uint sc_type = closure_get_type(sc);
  uint sc_fresnel = closure_get_fresnel_type(sc);
  float pick_prob = max(sc.sample_weight, 1e-6) / total_w;

  /* BSSRDF entry bounce -> integrator_intersect_subsurface (subsurface.h:85) */
  if ((SPEC_SVM_FEATURES & SVM_FEAT_SSS) != 0u && sc_type == VK_BSDF_BSSRDF) {
    uint next_rng_offset = rng_offset + uint(PRNG_BOUNCE_NUM);
    vec2 rand_sss = path_rng_2D(rng_pixel, sample_idx, next_rng_offset + uint(PRNG_SUBSURFACE_BSDF));
    vec3 sss_wo = vec3(0.0);
    bool sss_ok = false;

    if (sc_fresnel == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID && rand_sss.x < 0.5) {
      rand_sss.x *= 2.0;
      float unused_pdf;
      sample_cos_hemisphere(-sc.N, rand_sss, sss_wo, unused_pdf);
      sss_ok = true;
    }
    else {
      if (sc_fresnel == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID) {
        rand_sss.x = 2.0 * (rand_sss.x - 0.5);
      }
      float cos_NI = dot(sc.N, sd.wi);
      if (cos_NI > 0.0) {
        vec3 X, Y;
        make_orthonormals(sc.N, X, Y);
        float alpha = (sc_fresnel == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID) ?
                          1.0 :
                          max(closure_get_roughness(sc), 1e-4);
        float neta = 1.0 / max(closure_get_ior(sc), 1.001);
        vec3 lI = vec3(dot(X, sd.wi), dot(Y, sd.wi), cos_NI);
        vec3 lH = microfacet_ggx_sample_vndf(lI, alpha, alpha, rand_sss);
        vec3 H = normalize(lH.x * X + lH.y * Y + lH.z * sc.N);
        float cos_HI = dot(H, sd.wi);
        float arg = max(1.0 - neta * neta * (1.0 - cos_HI * cos_HI), 0.0);
        float dnp = max(sqrt(arg), 1e-7);
        float nK = neta * cos_HI - dnp;
        sss_wo = normalize(-(neta * sd.wi) + nK * H);
        sss_ok = true;
      }
    }

    if (!sss_ok || dot(sd.Ng, sss_wo) >= 0.0) {
      vk_surface_terminate(state);
      return;
    }

    throughput *= sc.weight / pick_prob;
    if (reduce_max_v3(throughput) <= 0.0) {
      vk_surface_terminate(state);
      return;
    }

    /* Apply Cycles bssrdf_setup_radius scaling (bssrdf.h:76) */
    vec3 sc_col = closure_get_color(sc);
    vec3 eff_rad = closure_get_f90_or_b(sc);
    if (sc_fresnel == CLOSURE_BSSRDF_BURLEY_ID ||
        sc_fresnel == CLOSURE_BSSRDF_RANDOM_WALK_LEGACY_ID)
    {
      eff_rad *= 0.25 * M_1_PI_F;
    }
    else if (sc_fresnel == CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID) {
      float ior_s = max(closure_get_ior(sc), 1.001);
      float inv_eta = 1.0 / ior_s;
      float F_dr = inv_eta * (-1.440 * inv_eta + 0.710) + 0.668 + 0.0636 * ior_s;
      float fourthirdA = (4.0 / 3.0) * (1.0 + F_dr) / max(1.0 - F_dr, 1e-5);
      vec3 ap = vec3(bssrdf_dipole_compute_alpha_prime(sc_col.x, fourthirdA),
                     bssrdf_dipole_compute_alpha_prime(sc_col.y, fourthirdA),
                     bssrdf_dipole_compute_alpha_prime(sc_col.z, fourthirdA));
      eff_rad *= sqrt(max(3.0 * (vec3(1.0) - ap), vec3(0.0)));
    }

    state_set_throughput(state, throughput);
    state_set_ray_P(state, sd.P);
    state_set_ray_D(state, sss_wo);
    state_set_ray_tmin(state, 0.0);
    state_set_ray_tmax(state, FLT_MAX);
    state_set_ray_dP(state, sd.dP);
    state_set_ray_dD(state, 0.0);
    state_set_rng_offset(state, next_rng_offset);

    path_flag |= PATH_RAY_SUBSURFACE_RANDOM_WALK;
    if (sd.backfacing) {
      path_flag |= PATH_RAY_SUBSURFACE_BACKFACING;
    }
    state_set_flag(state, path_flag);
    state_set_visibility(state, path_visibility & ~PATH_RAY_VISIBILITY_CAMERA);

    if ((params.data.kernel_features & KERNEL_FEATURE_LIGHT_PASSES) != 0ul && bounce == 0) {
      state_set_pass_diffuse_weight(state, vec3(1.0));
      state_set_pass_glossy_weight(state, vec3(0.0));
    }

    state_set_subsurface_albedo(state, sc_col);
    state_set_subsurface_radius(state, eff_rad);
    state_set_subsurface_N(state, sd.N);
    state_set_subsurface_anisotropy(state, closure_get_alpha_y(sc));

    integrator_path_next(state, CURRENT_SURFACE_KERNEL, DEVICE_KERNEL_INTEGRATOR_INTERSECT_SUBSURFACE);
    return;
  }

  vec3 wo = vec3(0.0);
  vec3 bsdf_weight = vec3(0.0);
  float bsdf_pdf = 0.0;
  float sampled_alpha = 1.0;
  bool is_transparent = false;
  bool is_transmit = false;
  bool is_diffuse = false;
  bool is_glossy = false;
  bool is_singular = false;

  if (sc_type == VK_BSDF_TRANSPARENT) {
    is_transparent = true;
    bsdf_weight = sc.weight / pick_prob;
  }
  else if (sc_type == VK_BSDF_DIFFUSE || sc_type == VK_BSDF_OREN_NAYAR) {
    sample_cos_hemisphere(sc.N, rand_bsdf.xy, wo, bsdf_pdf);
    if (dot(wo, sd.Ng) <= 0.0 || bsdf_pdf <= 0.0) {
      vk_surface_terminate(state);
      return;
    }
    float bump_shadow = bump_shadowing_term(sd, sc, wo, false);
    if (bump_shadow <= 0.0) {
      vk_surface_terminate(state);
      return;
    }
    if (sc_type == VK_BSDF_DIFFUSE) {
      bsdf_weight = (sc.weight * bump_shadow) / pick_prob;
    }
    else {
      vec3 eval_on = bsdf_oren_nayar_intensity(
          closure_get_color(sc), closure_get_roughness(sc), sc.N, sd.wi, wo);
      bsdf_weight = (sc.weight * eval_on * bump_shadow) / (bsdf_pdf * pick_prob);
    }
    bsdf_pdf *= pick_prob;
    is_diffuse = true;
    sampled_alpha = 1.0;
  }
  else if (sc_type == VK_BSDF_TRANSLUCENT) {
    sample_cos_hemisphere(-sc.N, rand_bsdf.xy, wo, bsdf_pdf);
    if (dot(wo, sd.Ng) >= 0.0 || bsdf_pdf <= 0.0) {
      vk_surface_terminate(state);
      return;
    }
    bsdf_weight = sc.weight / pick_prob;
    bsdf_pdf *= pick_prob;
    is_diffuse = true;
    is_transmit = true;
    sampled_alpha = 1.0;
  }
  else if (sc_type == VK_BSDF_SHEEN) {
    vec2 disk = sample_uniform_disk(rand_bsdf.xy);
    float diskZ = safe_sqrtf(1.0 - dot(disk, disk));
    vec2 ab = closure_get_roughness_xy(sc);
    float a = ab.x;
    float b = ab.y;
    vec3 lo = normalize(vec3(disk.x - diskZ * b, disk.y, diskZ * a));
    vec3 sc_T = closure_get_T(sc);
    vec3 B = cross(sc.N, sc_T);
    wo = normalize(lo.x * sc_T + lo.y * B + lo.z * sc.N);
    if (dot(wo, sd.Ng) <= 0.0) {
      vk_surface_terminate(state);
      return;
    }
    float bump_shadow = bump_shadowing_term(sd, sc, wo, false);
    if (bump_shadow <= 0.0) {
      vk_surface_terminate(state);
      return;
    }
    float len2 = sqr(a * lo.x + b * lo.z) + sqr(a * lo.y) + sqr(lo.z);
    float val = M_1_PI_F * lo.z * sqr(a / max(len2, 1e-12));
    bsdf_pdf = val * pick_prob;
    bsdf_weight = (sc.weight * bump_shadow) / pick_prob;
    is_diffuse = true;
    sampled_alpha = 1.0;
  }
  else if (closure_is_glossy(sc_type) || closure_is_glass(sc_type) ||
           closure_is_refraction(sc_type))
  {
    float cos_NI = dot(sc.N, sd.wi);
    if (cos_NI <= 0.0) {
      vk_surface_terminate(state);
      return;
    }

    vec2 axy = closure_get_roughness_xy(sc);
    float ax = axy.x;
    float ay = axy.y;
    float sc_ior = closure_get_ior(sc);
    sampled_alpha = sqrt(ax * ay);
    bool is_beckmann = closure_is_beckmann(sc_type);
    bool m_singular = alpha_is_almost_specular(ax, ay);

    vec3 X, Y, local_I, local_H, H;
    if (m_singular) {
      H = sc.N;
      local_H = vec3(0.0, 0.0, 1.0);
    }
    else {
      if (ax == ay) {
        make_orthonormals(sc.N, X, Y);
      }
      else {
        make_orthonormals_tangent(sc.N, closure_get_T(sc), X, Y);
      }
      local_I = vec3(dot(X, sd.wi), dot(Y, sd.wi), cos_NI);
      local_H = is_beckmann ? microfacet_beckmann_sample_vndf(local_I, ax, ay, rand_bsdf.xy) :
                              microfacet_ggx_sample_vndf(local_I, ax, ay, rand_bsdf.xy);
      H = normalize(local_H.x * X + local_H.y * Y + local_H.z * sc.N);
    }

    float cos_HI = dot(H, sd.wi);
    if (cos_HI <= 0.0) {
      vk_surface_terminate(state);
      return;
    }

    vec3 refl_w, trans_w;
    float cos_HO = 0.0;
    vk_microfacet_fresnel(sc, cos_HI, refl_w, trans_w, cos_HO);
    float coeff_sum = average_v3(refl_w + trans_w);
    if (coeff_sum <= 0.0) {
      vk_surface_terminate(state);
      return;
    }

    float pdf_reflect = average_v3(refl_w) / coeff_sum;
    bool do_refract = (rand_lobe >= pdf_reflect);
    float m_inv_eta = safe_divide(1.0, sc_ior);

    if (do_refract) {
      wo = normalize((m_inv_eta * cos_HI + cos_HO) * H - m_inv_eta * sd.wi);
    }
    else {
      wo = normalize(2.0 * cos_HI * H - sd.wi);
    }

    float cos_NO = dot(sc.N, wo);
    float cos_NgO = dot(sd.Ng, wo);
    if ((cos_NgO < 0.0) != do_refract || (cos_NO < 0.0) != do_refract) {
      vk_surface_terminate(state);
      return;
    }

    float bump_shadow = bump_shadowing_term(sd, sc, wo, false);
    if (bump_shadow <= 0.0) {
      vk_surface_terminate(state);
      return;
    }

    vec3 lobe_coeff = do_refract ? trans_w : refl_w;
    float lobe_pdf = do_refract ? (1.0 - pdf_reflect) : pdf_reflect;
    if (do_refract && abs(sc_ior - 1.0) < 1e-4) {
      m_singular = true;
    }

    if (m_singular) {
      bsdf_pdf = 1e6 * lobe_pdf * pick_prob;
      bsdf_weight = (sc.weight * (lobe_coeff / max(lobe_pdf, 1e-7)) * bump_shadow) / pick_prob;
      is_singular = true;
    }
    else {
      float D, lambdaI, lambdaO;
      if (ax == ay) {
        float alpha2 = ax * ay;
        D = bsdf_D_microfacet(is_beckmann, alpha2, local_H.z);
        lambdaI = bsdf_lambda_microfacet(is_beckmann, alpha2, cos_NI);
        lambdaO = bsdf_lambda_microfacet(is_beckmann, alpha2, cos_NO);
      }
      else {
        vec3 local_O = vec3(dot(X, wo), dot(Y, wo), cos_NO);
        D = bsdf_aniso_D(is_beckmann, ax, ay, local_H);
        lambdaI = bsdf_aniso_lambda(is_beckmann, ax, ay, local_I);
        lambdaO = bsdf_aniso_lambda(is_beckmann, ax, ay, local_O);
      }
      float common_fac = (D / cos_NI) *
                         (do_refract ? (abs(cos_HI * cos_HO) / max(sqr(cos_HO + cos_HI * m_inv_eta), 1e-12)) :
                                       0.25);
      float pdf_c = lobe_pdf * common_fac / (1.0 + lambdaI);
      float g_ratio = (1.0 + lambdaI) / (1.0 + lambdaI + lambdaO);
      bsdf_pdf = pdf_c * pick_prob;
      bsdf_weight = (sc.weight * (lobe_coeff / max(lobe_pdf, 1e-7)) * g_ratio * bump_shadow) /
                    pick_prob;
      is_glossy = true;
    }
    is_transmit = do_refract;
  }

  if (!is_transparent && !is_transmit && term_freq > 1.0) {
    bsdf_weight *= shift_cos_in(dot(wo, sc.N), term_freq);
  }

  throughput *= bsdf_weight;
  if (reduce_max_v3(throughput) <= 0.0) {
    vk_surface_terminate(state);
    return;
  }
  state_set_throughput(state, throughput);

  /* Update ray & path state for next bounce */
  if (is_transparent) {
    uint tb = state_get_transparent_bounce(state) + 1u;
    state_set_transparent_bounce(state, tb);
    path_flag |= PATH_RAY_TRANSPARENT;
    if (int(tb) >= params.data.integrator.transparent_max_bounce) {
      path_flag |= PATH_RAY_TERMINATE_ON_NEXT_SURFACE;
    }
    state_set_flag(state, path_flag);
    state_set_ray_tmin(state, intersection_t_offset(sd.ray_length));
    state_set_rng_offset(state, rng_offset + uint(PRNG_BOUNCE_NUM));
  }
  else {
    vec3 D = normalize(wo);
    vec3 offset_Ng = (dot(D, sd.Ng) >= 0.0) ? sd.Ng : -sd.Ng;
    vec3 next_P = surface_ray_offset(sd.object, sd.prim, sd.P, D, offset_Ng);

    state_set_ray_P(state, next_P);
    state_set_ray_D(state, D);
    state_set_ray_tmin(state, 0.0);
    state_set_ray_tmax(state, FLT_MAX);
    state_set_ray_dP(state, sd.dP);
    if (!is_singular && sampled_alpha > 0.0) {
      state_set_ray_dD(state, max(ray_dD, 0.25 * sampled_alpha));
    }

    uint next_bounce = uint(bounce + 1);
    state_set_bounce(state, next_bounce);

    path_flag &= ~(PATH_RAY_REFLECT | PATH_RAY_SINGULAR | PATH_RAY_TRANSPARENT |
                   PATH_RAY_IMPORTANCE_BAKE | PATH_RAY_MIS_SKIP | PATH_RAY_MIS_HAD_TRANSMISSION);
    uint next_vis = PATH_RAY_VISIBILITY_NONE;

    if (int(next_bounce) >= params.data.integrator.max_bounce) {
      path_flag |= PATH_RAY_TERMINATE_AFTER_TRANSPARENT;
    }

    if (!is_transmit) {
      path_flag |= PATH_RAY_REFLECT;
      path_flag &= ~PATH_RAY_TRANSPARENT_BACKGROUND;
      if (is_diffuse) {
        uint db = state_get_diffuse_bounce(state) + 1u;
        state_set_diffuse_bounce(state, db);
        if (int(db) >= params.data.integrator.max_diffuse_bounce) {
          path_flag |= PATH_RAY_TERMINATE_AFTER_TRANSPARENT;
        }
      }
      else {
        uint gb = state_get_glossy_bounce(state) + 1u;
        state_set_glossy_bounce(state, gb);
        if (int(gb) >= params.data.integrator.max_glossy_bounce) {
          path_flag |= PATH_RAY_TERMINATE_AFTER_TRANSPARENT;
        }
      }
    }
    else {
      next_vis |= PATH_RAY_VISIBILITY_TRANSMIT;
      path_flag &= ~PATH_RAY_TRANSPARENT_BACKGROUND;
      uint trb = state_get_transmission_bounce(state) + 1u;
      state_set_transmission_bounce(state, trb);
      if (int(trb) >= params.data.integrator.max_transmission_bounce) {
        path_flag |= PATH_RAY_TERMINATE_AFTER_TRANSPARENT;
      }
    }

    if (is_diffuse) {
      next_vis |= PATH_RAY_VISIBILITY_DIFFUSE;
      path_flag |= PATH_RAY_DIFFUSE_ANCESTOR;
    }
    else if (is_glossy) {
      next_vis |= PATH_RAY_VISIBILITY_GLOSSY;
    }
    else if (is_singular) {
      next_vis |= PATH_RAY_VISIBILITY_GLOSSY;
      path_flag |= PATH_RAY_SINGULAR | PATH_RAY_MIS_SKIP;
    }

    if (any_transmission) {
      path_flag |= PATH_RAY_MIS_HAD_TRANSMISSION;
    }

    if ((path_flag & PATH_RAY_ANY_PASS) == 0u &&
        (path_flag & PATH_RAY_TRANSPARENT_BACKGROUND) == 0u)
    {
      path_flag |= PATH_RAY_SURFACE_PASS;
    }

    if ((params.data.kernel_features & KERNEL_FEATURE_LIGHT_PASSES) != 0ul && bounce == 0) {
      vec3 dw = is_diffuse ? vec3(1.0) : vec3(0.0);
      vec3 gw = (!is_diffuse && (closure_is_glossy(sc_type) ||
                                 (closure_is_glass(sc_type) && !is_transmit))) ?
                    vec3(1.0) :
                    vec3(0.0);
      state_set_pass_diffuse_weight(state, dw);
      state_set_pass_glossy_weight(state, gw);
    }

    state_set_visibility(state, next_vis);
    state_set_flag(state, path_flag);
    state_set_mis_ray_pdf(state, bsdf_pdf);
    state_set_mis_origin_n(state, sd.N);
    state_set_min_ray_pdf(state, min(bsdf_pdf, state_get_min_ray_pdf(state)));
    state_set_rng_offset(state, rng_offset + uint(PRNG_BOUNCE_NUM));
  }

  if (is_transparent || is_transmit) {
    vk_volume_surface_enter_exit(state,
                                 sd.object,
                                 int(U32Buf(params.arrays.tri_shader).v[sd.prim]),
                                 sd.shader_flag,
                                 ray_D,
                                 sd.backfacing ? -sd.Ng : sd.Ng);
  }

  integrator_path_next(state,
                       CURRENT_SURFACE_KERNEL,
                       DEVICE_KERNEL_INTEGRATOR_INTERSECT_CLOSEST);
}
