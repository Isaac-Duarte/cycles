/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_LIGHT_GLSL
#define VULKAN_SHADERS_LIGHT_GLSL

#include "bvh2.glsl"
#include "svm.glsl"

struct VkLightSample {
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

/* --------------------------------------------------------------------
 * Light Tree Sampling & Exact Matching MIS PDF
 */

bool light_tree_sample_emitter(float rand,
                               out int emitter_id,
                               out int mesh_object,
                               out float pdf_selection)
{
  emitter_id = -1;
  mesh_object = OBJECT_NONE;
  pdf_selection = 1.0;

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

      pdf_selection *= picked_prob;

      KernelLightTreeEmitter ke = emitters.v[selected];
      if (ke.prim_id >= 0 && ke.object_id == OBJECT_NONE) {
        /* Mesh instance: descend into triangle subtree */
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

    /* Inner node */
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
      pdf_selection *= p_l;
      u = (p_l > 0.0) ? clamp(u / p_l, 0.0, 0.9999999) : 0.0;
    }
    else {
      node_index = right_idx;
      float p_r = 1.0 - p_l;
      pdf_selection *= p_r;
      u = (p_r > 0.0) ? clamp((u - p_l) / p_r, 0.0, 0.9999999) : 0.0;
    }
  }
  return false;
}

float light_tree_selection_pdf(int object_emitter, uint index_emitter)
{
  if (params.arrays.light_tree_nodes == 0ul || params.arrays.light_tree_emitters == 0ul) {
    return 0.0;
  }

  LightTreeNodeBuf nodes = LightTreeNodeBuf(params.arrays.light_tree_nodes);
  LightTreeEmitterBuf emitters = LightTreeEmitterBuf(params.arrays.light_tree_emitters);
  KernelLightTreeEmitter ke = emitters.v[index_emitter];

  bool is_tri = (ke.prim_id >= 0 && ke.object_id != OBJECT_NONE);
  int subtree_root = -1;
  uint bit_trail = uint(ke.bit_trail);
  uint target_emitter = index_emitter;

  if (is_tri) {
    target_emitter = U32Buf(params.arrays.light_to_tree).v[object_emitter];
    KernelLightTreeEmitter kmesh = emitters.v[target_emitter];
    subtree_root = kmesh.extra;
    KernelLightTreeNode kroot = nodes.v[subtree_root];
    bit_trail = kroot.bit_trail;
    if (uint(kroot.type) == LIGHT_TREE_INSTANCE) {
      subtree_root = kroot.child0;
    }
  }

  float pdf = 1.0;
  int node_index = 0;

  for (int depth = 0; depth < 64; ++depth) {
    KernelLightTreeNode knode = nodes.v[node_index];
    uint ntype = uint(knode.type);

    if (ntype >= LIGHT_TREE_LEAF) {
      int count = knode.num_emitters;
      int first = knode.child0;
      float total_e = 0.0;
      float target_e = 0.0;
      for (int i = 0; i < count; ++i) {
        int cur = first + i;
        float e = max(emitters.v[cur].energy, 0.0);
        total_e += e;
        if (uint(cur) == target_emitter) {
          target_e = e;
        }
      }

      if (total_e > 0.0) {
        if (target_e <= 0.0) {
          return 0.0;
        }
        pdf *= target_e / total_e;
      }
      else if (count > 0) {
        pdf *= 1.0 / float(count);
      }
      else {
        return 0.0;
      }

      if (subtree_root != -1) {
        node_index = subtree_root;
        subtree_root = -1;
        target_emitter = index_emitter;
        bit_trail = uint(ke.bit_trail);
        continue;
      }
      return pdf;
    }

    int left_idx = knode.child0;
    int right_idx = knode.child1;
    float e_l = max(nodes.v[left_idx].energy, 0.0);
    float e_r = max(nodes.v[right_idx].energy, 0.0);
    float tot = e_l + e_r;
    if (tot <= 0.0) {
      return 0.0;
    }
    float p_l = e_l / tot;

    bit_trail >>= uint(knode.bit_skip);
    bool go_left = (bit_trail & 1u) == 0u;
    bit_trail >>= 1u;

    node_index = go_left ? left_idx : right_idx;
    pdf *= go_left ? p_l : (1.0 - p_l);
    if (pdf <= 0.0) {
      return 0.0;
    }
  }
  return 0.0;
}

/* --------------------------------------------------------------------
 * Flat Light Distribution Sampling
 */

int light_distribution_sample_idx(float rand)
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

/* --------------------------------------------------------------------
 * Triangle & Lamp Light Sampling
 */

bool triangle_light_sample_pos(int prim, int object, vec2 rand, vec3 P, inout VkLightSample ls)
{
  vec3 v0, v1, v2;
  triangle_world_vertices(object, prim, v0, v1, v2);

  vec3 e0 = v1 - v0;
  vec3 e1 = v2 - v0;
  vec3 N0 = cross(e0, e1);

  uint obj_flag = U32Buf(params.arrays.object_flag).v[object];
  if ((obj_flag & SD_OBJECT_NEGATIVE_SCALE) != 0u) {
    N0 = -N0;
  }

  ls.shader = int(U32Buf(params.arrays.tri_shader).v[prim]);
  float N0_len2 = dot(N0, N0);
  if (N0_len2 <= 0.0) {
    return false;
  }

  float dist_to_plane = dot(N0, v0 - P) / N0_len2;
  int sflags = ShaderBuf(params.arrays.shaders).v[ls.shader & int(SHADER_MASK)].flags;
  int side_flag = (dist_to_plane > 0.0) ? SD_MIS_BACK : SD_MIS_FRONT;
  if ((sflags & side_flag) == 0) {
    return false;
  }

  float Nl = sqrt(N0_len2);
  ls.Ng = N0 / Nl;
  float area = 0.5 * Nl;
  if (area <= 0.0) {
    return false;
  }

  /* Heitz low-distortion square-to-triangle map */
  float u = rand.x;
  float v = rand.y;
  if (v > u) {
    u *= 0.5;
    v -= u;
  }
  else {
    v *= 0.5;
    u -= v;
  }
  float w = 1.0 - u - v;
  ls.P = w * v0 + u * v1 + v * v2;

  float len_t;
  ls.D = safe_normalize_len(ls.P - P, len_t);
  ls.t = len_t;

  float cos_pi = abs(dot(ls.Ng, -ls.D));
  if (cos_pi <= 0.0 || ls.t <= 0.0) {
    return false;
  }

  ls.pdf = (ls.t * ls.t) / (cos_pi * area);
  ls.eval_fac = 1.0;
  ls.object = object;
  ls.prim = prim;
  ls.shader |= int(SHADER_USE_MIS);
  ls.type = LIGHT_TRIANGLE;
  ls.group = ObjectBuf(params.arrays.objects).v[object].lightgroup;

  if (params.data.integrator.use_light_tree == 0) {
    ls.pdf_selection = area * params.data.integrator.distribution_pdf_triangles;
  }

  return ls.pdf > 0.0;
}

vec3 equirectangular_to_direction(float u, float v)
{
  float phi = -M_2PI_F * u + M_PI_F;
  float theta = -M_PI_F * v + M_PI_F;
  return vec3(sin(theta) * cos(phi), sin(theta) * sin(phi), cos(theta));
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

vec3 background_map_sample(vec2 rand, out float pdf)
{
  int res_x = params.data.background.map_res_x;
  int res_y = params.data.background.map_res_y;
  int cdf_width = res_x + 1;
  Vec2Buf marg = Vec2Buf(params.arrays.light_background_marginal_cdf);
  Vec2Buf cond = Vec2Buf(params.arrays.light_background_conditional_cdf);

  int first = 0;
  int count = res_y;
  while (count > 0) {
    int step = count >> 1;
    int middle = first + step;
    if (marg.v[middle].y < rand.y) {
      first = middle + 1;
      count -= step + 1;
    }
    else {
      count = step;
    }
  }
  int index_v = clamp(first - 1, 0, res_y - 1);
  vec2 cdf_v = marg.v[index_v];
  vec2 cdf_next_v = marg.v[index_v + 1];
  vec2 cdf_last_v = marg.v[res_y];
  float dv = inverse_lerp(cdf_v.y, cdf_next_v.y, rand.y);
  float v = (float(index_v) + dv) / float(res_y);

  int row_off = index_v * cdf_width;
  first = 0;
  count = res_x;
  while (count > 0) {
    int step = count >> 1;
    int middle = first + step;
    if (cond.v[row_off + middle].y < rand.x) {
      first = middle + 1;
      count -= step + 1;
    }
    else {
      count = step;
    }
  }
  int index_u = clamp(first - 1, 0, res_x - 1);
  vec2 cdf_u = cond.v[row_off + index_u];
  vec2 cdf_next_u = cond.v[row_off + index_u + 1];
  vec2 cdf_last_u = cond.v[row_off + res_x];
  float du = inverse_lerp(cdf_u.y, cdf_next_u.y, rand.x);
  float u = (float(index_u) + du) / float(res_x);

  float sin_theta = sin(M_PI_F * v);
  float denom = (M_2PI_F * M_PI_F * sin_theta) * cdf_last_u.x * cdf_last_v.x;
  pdf = (sin_theta == 0.0 || denom == 0.0) ? 0.0 : ((cdf_u.x * cdf_v.x) / denom);
  return equirectangular_to_direction(u, v);
}

float background_map_pdf(vec3 direction)
{
  vec2 uv = direction_to_equirectangular(direction);
  int res_x = params.data.background.map_res_x;
  int res_y = params.data.background.map_res_y;
  int cdf_width = res_x + 1;
  float sin_theta = sin(uv.y * M_PI_F);
  if (sin_theta == 0.0) {
    return 0.0;
  }
  int index_u = clamp(int(uv.x * float(res_x)), 0, res_x - 1);
  int index_v = clamp(int(uv.y * float(res_y)), 0, res_y - 1);

  Vec2Buf marg = Vec2Buf(params.arrays.light_background_marginal_cdf);
  Vec2Buf cond = Vec2Buf(params.arrays.light_background_conditional_cdf);
  vec2 cdf_last_u = cond.v[index_v * cdf_width + res_x];
  vec2 cdf_last_v = marg.v[res_y];
  float denom = (M_2PI_F * M_PI_F * sin_theta) * cdf_last_u.x * cdf_last_v.x;
  if (denom == 0.0) {
    return 0.0;
  }
  vec2 cdf_u = cond.v[index_v * cdf_width + index_u];
  vec2 cdf_v = marg.v[index_v];
  return (cdf_u.x * cdf_v.x) / denom;
}

vec3 background_sun_sample(vec2 rand, out float pdf)
{
  vec3 N = params.data.background.sun.xyz;
  float angle = params.data.background.sun.w;
  float unused;
  return sample_uniform_cone(N, one_minus_cos(angle), rand, unused, pdf);
}

float background_sun_pdf(vec3 D)
{
  return pdf_uniform_cone(params.data.background.sun.xyz, D, params.data.background.sun.w);
}

vec3 background_light_sample(vec2 rand, out float pdf)
{
  bool have_map = (params.data.background.map_res_x > 0 && params.data.background.map_res_y > 0 &&
                   params.arrays.light_background_marginal_cdf != 0ul &&
                   params.arrays.light_background_conditional_cdf != 0ul);
  float sun_w = params.data.background.sun_weight;
  float map_w = have_map ? params.data.background.map_weight : 0.0;
  float total_w = sun_w + map_w;
  if (total_w <= 0.0) {
    pdf = 1.0 / M_4PI_F;
    return sample_uniform_sphere(rand);
  }
  float inv_tot = 1.0 / total_w;
  sun_w *= inv_tot;
  map_w *= inv_tot;

  vec3 D;
  if (rand.x < sun_w) {
    if (sun_w != 1.0) {
      rand.x /= sun_w;
    }
    D = background_sun_sample(rand, pdf);
    if (sun_w == 1.0) {
      return D;
    }
    pdf *= sun_w;
    if (map_w > 0.0) {
      pdf += map_w * background_map_pdf(D);
    }
  }
  else {
    if (map_w != 1.0) {
      rand.x = (rand.x - sun_w) / map_w;
    }
    D = background_map_sample(rand, pdf);
    if (map_w == 1.0) {
      return D;
    }
    pdf *= map_w;
    if (sun_w > 0.0) {
      pdf += sun_w * background_sun_pdf(D);
    }
  }
  return D;
}

float background_light_pdf(vec3 direction)
{
  bool have_map = (params.data.background.map_res_x > 0 && params.data.background.map_res_y > 0 &&
                   params.arrays.light_background_marginal_cdf != 0ul &&
                   params.arrays.light_background_conditional_cdf != 0ul);
  float sun_w = params.data.background.sun_weight;
  float map_w = have_map ? params.data.background.map_weight : 0.0;
  float total_w = sun_w + map_w;
  if (total_w <= 0.0) {
    return 1.0 / M_4PI_F;
  }
  float inv_tot = 1.0 / total_w;
  sun_w *= inv_tot;
  map_w *= inv_tot;

  float pdf = 0.0;
  if (sun_w > 0.0) {
    pdf += background_sun_pdf(direction) * sun_w;
  }
  if (map_w > 0.0) {
    pdf += background_map_pdf(direction) * map_w;
  }
  return pdf;
}

bool lamp_light_sample_pos(int lamp, vec2 rand, vec3 P, vec3 N, inout VkLightSample ls)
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
      return false;
    }
    ls.P = kl.co;
    ls.Ng = -ls.D;
    ls.t = dist;
    ls.eval_fac = kl.u[4]; /* spot.eval_fac */
    ls.pdf = 1.0;          /* delta point/spot approximation */
    float radius = kl.u[3];
    if (radius > 0.0 && dist > radius) {
      vec3 T, B;
      make_orthonormals(ls.D, T, B);
      vec2 disk = sample_uniform_disk(rand) * radius;
      ls.P = kl.co + T * disk.x + B * disk.y;
      ls.D = safe_normalize_len(ls.P - P, ls.t);
      float sin_t2 = min((radius * radius) / (dist * dist), 1.0);
      float cos_t = safe_sqrtf(1.0 - sin_t2);
      float solid_angle = M_2PI_F * (1.0 - cos_t);
      ls.pdf = (solid_angle > 0.0) ? (1.0 / solid_angle) : 0.0;
    }
    else {
      /* Point light: eval_fac = 1/(4*pi), divide by dist^2 */
      ls.eval_fac /= (dist * dist);
    }

    if (kl.type == LIGHT_SPOT) {
      vec3 spot_dir = vec3(kl.u[0], kl.u[1], kl.u[2]);
      float cos_a = dot(-ls.D, spot_dir);
      float cos_half = kl.u[5];
      if (cos_a < cos_half) {
        return false;
      }
      float smooth_f = kl.u[7];
      if (smooth_f > 0.0) {
        float t_spot = clamp((cos_a - cos_half) / max(1.0 - cos_half, 1e-6), 0.0, 1.0);
        ls.eval_fac *= smoothstep(0.0, smooth_f, t_spot);
      }
    }
    return ls.pdf > 0.0;
  }
  else if (kl.type == LIGHT_AREA) {
    vec3 axis_u = vec3(kl.u[0], kl.u[1], kl.u[2]);
    float len_u = kl.u[3];
    vec3 axis_v = vec3(kl.u[4], kl.u[5], kl.u[6]);
    float len_v = kl.u[7];
    vec3 dir = vec3(kl.u[8], kl.u[9], kl.u[10]);
    float invarea = kl.u[11];

    ls.P = kl.co + axis_u * ((rand.x - 0.5) * len_u) + axis_v * ((rand.y - 0.5) * len_v);
    ls.Ng = dir;
    ls.D = safe_normalize_len(ls.P - P, ls.t);
    float cos_l = dot(-ls.D, ls.Ng);
    if (cos_l <= 0.0 || ls.t <= 0.0) {
      return false;
    }
    ls.eval_fac = 0.25 * invarea;
    ls.pdf = (ls.t * ls.t * abs(invarea)) / cos_l;
    return ls.pdf > 0.0;
  }
  else if (kl.type == LIGHT_SUN) {
    vec3 sun_dir = normalize(kl.co);
    ls.D = sun_dir;
    ls.Ng = -sun_dir;
    ls.P = -sun_dir;
    ls.t = FLT_MAX;
    ls.pdf = kl.u[3];      /* sun.pdf */
    ls.eval_fac = kl.u[4]; /* sun.eval_fac */
    return ls.pdf > 0.0;
  }
  else if (kl.type == LIGHT_BACKGROUND) {
    float bg_pdf = 0.0;
    vec3 D;
    if (params.data.background.use_mis != 0) {
      D = background_light_sample(rand, bg_pdf);
    }
    else {
      D = sample_uniform_sphere(rand);
      bg_pdf = 1.0 / M_4PI_F;
    }
    ls.D = D;
    ls.P = -D;
    ls.Ng = -D;
    ls.t = FLT_MAX;
    ls.eval_fac = 1.0;
    ls.pdf = bg_pdf;
    return bg_pdf > 0.0;
  }

  return false;
}

bool light_sample_from_position(vec3 rand_light, vec3 P, vec3 N, int bounce, out VkLightSample ls)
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
    if (!light_tree_sample_emitter(rand_light.z, ls.emitter_id, mesh_obj, ls.pdf_selection)) {
      return false;
    }
    KernelLightTreeEmitter ke = LightTreeEmitterBuf(params.arrays.light_tree_emitters).v[ls.emitter_id];
    prim = ke.prim_id;
    vis_flag = ke.visibility_flag;
    object_id = (prim >= 0 && mesh_obj != OBJECT_NONE) ? mesh_obj : ke.object_id;
  }
  else {
    if (params.data.integrator.num_distribution <= 0 || params.arrays.light_distribution == 0ul) {
      return false;
    }
    ls.emitter_id = light_distribution_sample_idx(rand_light.z);
    ls.pdf_selection = params.data.integrator.distribution_pdf_lights;
    KernelLightDistribution kd = LightDistBuf(params.arrays.light_distribution).v[ls.emitter_id];
    prim = kd.prim;
    object_id = kd.object_id;
    vis_flag = kd.visibility_flag;
  }

  if (prim >= 0) {
    if (!triangle_light_sample_pos(prim, object_id, rand_light.xy, P, ls)) {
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
    if (!lamp_light_sample_pos(lamp, rand_light.xy, P, N, ls)) {
      return false;
    }
  }

  ls.pdf *= ls.pdf_selection;
  return ls.pdf > 0.0;
}

/* --------------------------------------------------------------------
 * Forward Surface Emission MIS Weight (matches src/kernel/light/sample.h)
 */

float light_mis_weight_forward_surface(VkShaderData sd,
                                       uint path_flag,
                                       float mis_ray_pdf)
{
  if (params.data.integrator.use_direct_light == 0) {
    return 1.0;
  }
  int side_flag = sd.backfacing ? SD_MIS_BACK : SD_MIS_FRONT;
  bool has_mis = ((path_flag & PATH_RAY_MIS_SKIP) == 0u) && ((sd.shader_flag & side_flag) != 0);
  if (!has_mis || mis_ray_pdf <= 0.0) {
    return 1.0;
  }

  vec3 v0, v1, v2;
  triangle_world_vertices(sd.object, sd.prim, v0, v1, v2);
  float area = 0.5 * length(cross(v1 - v0, v2 - v0));
  float cos_pi = abs(dot(sd.Ng, sd.wi));
  if (area <= 0.0 || cos_pi <= 0.0) {
    return 1.0;
  }

  float light_pdf = (sd.ray_length * sd.ray_length) / (cos_pi * area);

  if (params.data.integrator.use_light_tree != 0) {
    if (params.arrays.object_lookup_offset == 0ul || params.arrays.object_prim_offset == 0ul ||
        params.arrays.triangle_to_tree == 0ul)
    {
      return 1.0;
    }
    uint lookup_off = U32Buf(params.arrays.object_lookup_offset).v[sd.object];
    uint prim_off = U32Buf(params.arrays.object_prim_offset).v[sd.object];
    uint tri_emitter = U32Buf(params.arrays.triangle_to_tree).v[uint(sd.prim) - prim_off + lookup_off];
    light_pdf *= light_tree_selection_pdf(sd.object, tri_emitter);
  }
  else {
    light_pdf *= area * params.data.integrator.distribution_pdf_triangles;
  }

  return power_heuristic(mis_ray_pdf, light_pdf);
}

float light_mis_weight_forward_background(vec3 ray_D, uint path_flag, float mis_ray_pdf)
{
  if (params.data.integrator.use_direct_light == 0 || params.data.background.use_mis == 0 ||
      (path_flag & PATH_RAY_MIS_SKIP) != 0u || mis_ray_pdf <= 0.0)
  {
    return 1.0;
  }

  float pdf = background_light_pdf(ray_D);
  if (params.data.integrator.use_light_tree != 0) {
    if (params.arrays.light_to_tree != 0ul && params.data.background.object_index >= 0) {
      uint light_id = U32Buf(params.arrays.light_to_tree).v[params.data.background.object_index];
      pdf *= light_tree_selection_pdf(0, light_id);
    }
  }
  else {
    pdf *= params.data.integrator.distribution_pdf_lights;
  }

  return power_heuristic(mis_ray_pdf, pdf);
}

/* --------------------------------------------------------------------
 * Direct Lamp Intersection (Area / Point / Spot for forward rays)
 */

bool lights_intersect(vec3 ray_P,
                      vec3 ray_D,
                      float ray_tmin,
                      uint path_visibility,
                      int last_prim,
                      int last_object,
                      int last_type,
                      inout BvhIntersection isect)
{
  if (params.data.integrator.num_lights <= 0 || params.arrays.lights == 0ul) {
    return false;
  }

  LightBuf lights = LightBuf(params.arrays.lights);
  bool hit_any = false;

  for (int lamp = 0; lamp < params.data.integrator.num_lights; ++lamp) {
    KernelLight kl = lights.v[lamp];
    if ((path_visibility & PATH_RAY_VISIBILITY_CAMERA) != 0u) {
      if ((uint(kl.shader_id) & SHADER_EXCLUDE_CAMERA) != 0u) {
        continue;
      }
    }
    else {
      if ((uint(kl.shader_id) & SHADER_USE_MIS) == 0u) {
        continue;
      }
    }

    if (last_type == PRIMITIVE_LAMP && last_prim == lamp && last_object == kl.object_id) {
      continue;
    }

    float t_hit = 0.0;
    bool hit = false;

    if (kl.type == LIGHT_AREA) {
      vec3 axis_u = vec3(kl.u[0], kl.u[1], kl.u[2]);
      float len_u = kl.u[3];
      vec3 axis_v = vec3(kl.u[4], kl.u[5], kl.u[6]);
      float len_v = kl.u[7];
      vec3 dir = vec3(kl.u[8], kl.u[9], kl.u[10]);

      float denom = dot(ray_D, dir);
      if (denom < 0.0) {
        float t = dot(kl.co - ray_P, dir) / denom;
        if (t > ray_tmin && t < isect.t) {
          vec3 hit_p = ray_P + ray_D * t - kl.co;
          float u = dot(hit_p, axis_u) / max(len_u, 1e-6);
          float v = dot(hit_p, axis_v) / max(len_v, 1e-6);
          if (abs(u) <= 0.5 && abs(v) <= 0.5) {
            t_hit = t;
            hit = true;
          }
        }
      }
    }
    else if (kl.type == LIGHT_POINT || kl.type == LIGHT_SPOT) {
      float radius = kl.u[3];
      if (radius > 0.0) {
        vec3 oc = kl.co - ray_P;
        float b = dot(oc, ray_D);
        float det = radius * radius - (dot(oc, oc) - b * b);
        if (det > 0.0) {
          float t = b - sqrt(det);
          if (t > ray_tmin && t < isect.t) {
            t_hit = t;
            hit = true;
          }
        }
      }
    }

    if (hit) {
      isect.t = t_hit;
      isect.u = 0.0;
      isect.v = 0.0;
      isect.type = PRIMITIVE_LAMP;
      isect.prim = lamp;
      isect.object = kl.object_id;
      hit_any = true;
    }
  }

  return hit_any;
}

#endif /* VULKAN_SHADERS_LIGHT_GLSL */
