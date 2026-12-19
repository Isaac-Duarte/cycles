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
 * Helpers for Local Triangle Vertices & Spot Light Transform
 */

void triangle_local_vertices(int object, int prim, out vec3 v0, out vec3 v1, out vec3 v2)
{
  int pos_off = ObjectBuf(params.arrays.objects).v[object].position_offset;
  uvec3 vidx = Uvec3Buf(params.arrays.tri_vindex).v[prim];
  Vec3Buf verts = Vec3Buf(params.arrays.tri_verts);
  v0 = verts.v[pos_off + int(vidx.x)];
  v1 = verts.v[pos_off + int(vidx.y)];
  v2 = verts.v[pos_off + int(vidx.z)];
}

vec3 spot_light_to_local(KernelLight kl, vec3 ray)
{
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[kl.object_id];
  vec3 tr = safe_normalize(transform_direction(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], ray));
  tr.z = -tr.z;
  return tr;
}

float spot_light_attenuation(KernelLight kl, vec3 local_ray)
{
  return smoothstepf((local_ray.z - kl.u[5]) * kl.u[7]);
}

/* --------------------------------------------------------------------
 * Light Tree Importance & Sampling (matches src/kernel/light/tree.h)
 */

float light_tree_cos_bound_subtended_angle(vec3 bmin, vec3 bmax, vec3 c_pos, vec3 P)
{
  vec3 dp = P - c_pos;
  vec3 dr = bmax - c_pos;
  float d2 = dot(dp, dp);
  float r2 = dot(dr, dr);
  return (d2 <= r2) ? -1.0 : safe_sqrtf(1.0 - r2 / d2);
}

void light_tree_to_local_space(int object_id, inout vec3 P, inout vec3 N)
{
  uint obj_flag = U32Buf(params.arrays.object_flag).v[object_id];
  if ((obj_flag & SD_OBJECT_TRANSFORM_APPLIED) == 0u) {
    KernelObject kobj = ObjectBuf(params.arrays.objects).v[object_id];
    P = transform_point(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], P);
    if (!is_zero_v3(N)) {
      N = safe_normalize(transform_direction_transposed(kobj.tfm[0], kobj.tfm[1], kobj.tfm[2], N));
    }
  }
}

void light_tree_importance(vec3 N,
                           bool has_transmission,
                           vec3 point_to_centroid,
                           float cos_theta_u,
                           vec3 bcone_axis,
                           float bcone_theta_o,
                           float bcone_theta_e,
                           float max_dist,
                           float min_dist,
                           float energy,
                           out float max_imp,
                           out float min_imp)
{
  max_imp = 0.0;
  min_imp = 0.0;
  if (energy <= 0.0 || min_dist <= 0.0) {
    return;
  }

  float sin_theta_u = sin_from_cos(cos_theta_u);
  float cos_theta_i = has_transmission ? abs(dot(point_to_centroid, N)) :
                                         dot(point_to_centroid, N);
  float sin_theta_i = sin_from_cos(cos_theta_i);

  float cos_min_inc = (cos_theta_i >= cos_theta_u) ?
                          1.0 :
                          (cos_theta_i * cos_theta_u + sin_theta_i * sin_theta_u);
  if (!has_transmission && cos_min_inc < 0.0) {
    return;
  }
  float cos_max_inc = max(cos_theta_i * cos_theta_u - sin_theta_i * sin_theta_u, 0.0);

  float cos_theta = dot(bcone_axis, -point_to_centroid);
  float sin_theta = sin_from_cos(cos_theta);
  float cos_theta_minus_u = cos_theta * cos_theta_u + sin_theta * sin_theta_u;
  float cos_theta_o = cos(bcone_theta_o);
  float sin_theta_o = sin(bcone_theta_o);

  float cos_min_out;
  if ((cos_theta >= cos_theta_u) || (cos_theta_minus_u >= cos_theta_o)) {
    cos_min_out = 1.0;
  }
  else if ((bcone_theta_o + bcone_theta_e > M_PI_F) ||
           (cos_theta_minus_u > cos(bcone_theta_o + bcone_theta_e)))
  {
    float sin_theta_minus_u = sin_from_cos(cos_theta_minus_u);
    cos_min_out = cos_theta_minus_u * cos_theta_o + sin_theta_minus_u * sin_theta_o;
  }
  else {
    return;
  }

  max_imp = abs(cos_min_inc * energy * cos_min_out / (min_dist * min_dist));

  float cos_theta_plus_u = cos_theta * cos_theta_u - sin_theta * sin_theta_u;
  if (bcone_theta_e - bcone_theta_o >= 0.0 && cos_theta >= 0.0 && cos_theta_u >= 0.0 &&
      cos_theta_plus_u >= cos(bcone_theta_e - bcone_theta_o) && max_dist > 0.0)
  {
    float sin_theta_plus_u = sin_from_cos(cos_theta_plus_u);
    float cos_max_out = cos_theta_plus_u * cos_theta_o - sin_theta_plus_u * sin_theta_o;
    min_imp = abs(cos_max_inc * energy * cos_max_out / (max_dist * max_dist));
  }
}

void light_tree_node_importance(vec3 P,
                                vec3 N,
                                bool has_transmission,
                                KernelLightTreeNode knode,
                                out float max_imp,
                                out float min_imp)
{
  max_imp = 0.0;
  min_imp = 0.0;
  vec3 pt_to_c;
  float cos_theta_u;
  float dist;

  if (uint(knode.type) == LIGHT_TREE_DISTANT) {
    pt_to_c = -knode.bcone_axis;
    cos_theta_u = cos(knode.bcone_theta_o + knode.bcone_theta_e);
    dist = 1.0;
  }
  else {
    vec3 c_pos = 0.5 * (knode.bbox_min + knode.bbox_max);
    vec3 extent = knode.bbox_max - c_pos;
    if (!has_transmission && (dot(N, c_pos - P) + dot(abs(N), abs(extent)) <= 0.0)) {
      return;
    }
    pt_to_c = safe_normalize_len(c_pos - P, dist);
    cos_theta_u = light_tree_cos_bound_subtended_angle(knode.bbox_min, knode.bbox_max, c_pos, P);
    dist = max(0.5 * length(c_pos - knode.bbox_max), dist);
  }

  light_tree_importance(N,
                        has_transmission,
                        pt_to_c,
                        cos_theta_u,
                        knode.bcone_axis,
                        knode.bcone_theta_o,
                        knode.bcone_theta_e,
                        dist,
                        dist,
                        knode.energy,
                        max_imp,
                        min_imp);
}

void light_tree_emitter_importance(vec3 P,
                                   vec3 N,
                                   bool has_transmission,
                                   int emitter_index,
                                   out float max_imp,
                                   out float min_imp)
{
  max_imp = 0.0;
  min_imp = 0.0;

  KernelLightTreeEmitter ke = LightTreeEmitterBuf(params.arrays.light_tree_emitters).v[emitter_index];

  /* Mesh instance node */
  if (ke.prim_id >= 0 && ke.object_id == OBJECT_NONE) {
    KernelLightTreeNode knode = LightTreeNodeBuf(params.arrays.light_tree_nodes).v[ke.extra];
    light_tree_node_importance(P, N, has_transmission, knode, max_imp, min_imp);
    return;
  }

  float theta_o = ke.theta_o;
  float theta_e = ke.theta_e;
  float energy = ke.energy;
  float cos_theta_u = -1.0;
  vec2 dist = vec2(1.0);
  vec3 c_pos = vec3(0.0);
  vec3 axis = vec3(0.0, 0.0, -1.0);
  vec3 pt_to_c = vec3(0.0);
  bool is_visible = true;

  if (ke.prim_id < 0) {
    /* Lamp emitter */
    KernelLight kl = LightBuf(params.arrays.lights).v[~ke.prim_id];
    c_pos = kl.co;
    if (kl.type == LIGHT_POINT) {
      axis = safe_normalize(P - c_pos);
      float min_d;
      pt_to_c = safe_normalize_len(c_pos - P, min_d);
      dist = vec2(min_d);
      float rad = kl.u[3];
      if (floatBitsToInt(kl.u[8]) != 0) {
        if (min_d > rad) {
          cos_theta_u = sin_from_cos(rad / min_d);
          dist.x = min_d / max(cos_theta_u, 1e-6);
        }
        else {
          cos_theta_u = -1.0;
          dist = vec2(rad / M_SQRT2_F);
        }
      }
      else {
        float hyp = sqrt(rad * rad + min_d * min_d);
        cos_theta_u = (hyp > 0.0) ? (min_d / hyp) : 1.0;
        dist.x = hyp;
      }
      theta_o = 0.0;
    }
    else if (kl.type == LIGHT_SPOT) {
      axis = vec3(kl.u[0], kl.u[1], kl.u[2]);
      float min_d;
      pt_to_c = safe_normalize_len(c_pos - P, min_d);
      dist = vec2(min_d);
      float rad = kl.u[3];
      if (floatBitsToInt(kl.u[8]) != 0) {
        cos_theta_u = (min_d > rad) ? sin_from_cos(rad / min_d) : -1.0;
        dist = (min_d > rad) ? vec2(min_d / max(cos_theta_u, 1e-6), min_d) :
                               vec2(rad / M_SQRT2_F);
      }
      else {
        float hyp = sqrt(rad * rad + min_d * min_d);
        cos_theta_u = (hyp > 0.0) ? (min_d / hyp) : 1.0;
        dist.x = hyp;
      }
      float cos_min_out = cos(max(0.0, safe_acosf(dot(axis, -pt_to_c)) - safe_acosf(cos_theta_u)));
      energy *= smoothstepf((cos_min_out - cos(theta_e)) * kl.u[7]);
    }
    else if (kl.type == LIGHT_AREA) {
      axis = vec3(kl.u[8], kl.u[9], kl.u[10]);
      float min_d;
      pt_to_c = safe_normalize_len(c_pos - P, min_d);
      dist = vec2(min_d);
      cos_theta_u = 1.0;
      vec3 eu = vec3(kl.u[0], kl.u[1], kl.u[2]) * kl.u[3];
      vec3 ev = vec3(kl.u[4], kl.u[5], kl.u[6]) * kl.u[7];
      for (int i = 0; i < 4; ++i) {
        vec3 corner = (float(i & 1) - 0.5) * eu + 0.5 * float((i & 2) - 1) * ev + c_pos;
        float dc;
        vec3 ptc = safe_normalize_len(corner - P, dc);
        cos_theta_u = min(cos_theta_u, dot(pt_to_c, ptc));
        dist.x = max(dist.x, dc);
      }
      bool front = dot(axis, pt_to_c) < 0.0;
      bool above = (dot(N, c_pos - P) + abs(dot(N, eu)) + abs(dot(N, ev))) > 0.0;
      is_visible = front && above;
    }
    else if (kl.type == LIGHT_SUN) {
      axis = c_pos;
      cos_theta_u = cos(theta_e);
      dist = vec2(1.0 / max(cos_theta_u, 1e-6), 1.0);
      pt_to_c = -c_pos;
    }
    else if (kl.type == LIGHT_BACKGROUND) {
      c_pos = vec3(0.0, 0.0, 1.0);
      axis = vec3(0.0, 0.0, -1.0);
      cos_theta_u = -1.0;
      dist = vec2(1.0);
      pt_to_c = -c_pos;
    }
    else {
      return;
    }
  }
  else {
    /* Triangle emitter (in local mesh space) */
    vec3 v0, v1, v2;
    triangle_local_vertices(ke.object_id, ke.prim_id, v0, v1, v2);
    c_pos = (v0 + v1 + v2) * (1.0 / 3.0);

    bool front_only = (ke.extra == EMISSION_SAMPLING_FRONT);
    bool back_only = (ke.extra == EMISSION_SAMPLING_BACK);
    if (front_only || back_only) {
      axis = safe_normalize(cross(v1 - v0, v2 - v0));
      if (back_only) {
        axis = -axis;
      }
      uint oflag = U32Buf(params.arrays.object_flag).v[ke.object_id];
      if (((oflag & SD_OBJECT_TRANSFORM_APPLIED) != 0u) && ((oflag & SD_OBJECT_NEGATIVE_SCALE) != 0u))
      {
        axis = -axis;
      }
    }
    else {
      axis = safe_normalize(v0 - v1);
    }

    float min_d;
    pt_to_c = safe_normalize_len(c_pos - P, min_d);
    dist = vec2(min_d);
    cos_theta_u = 1.0;
    bool above = false;
    for (int i = 0; i < 3; ++i) {
      vec3 corner = (i == 0) ? v0 : ((i == 1) ? v1 : v2);
      float dc;
      vec3 ptc = safe_normalize_len(corner - P, dc);
      cos_theta_u = min(cos_theta_u, dot(pt_to_c, ptc));
      above = above || (dot(ptc, N) > 0.0);
      dist.x = max(dist.x, dc);
    }
    bool front = (theta_o != 0.0) || (dot(axis, pt_to_c) < 0.0);
    is_visible = front && above;
  }

  if (!(is_visible || has_transmission)) {
    return;
  }

  light_tree_importance(
      N, has_transmission, pt_to_c, cos_theta_u, axis, theta_o, theta_e, dist.x, dist.y, energy, max_imp, min_imp);
}

void sample_reservoir(int cur_idx,
                      float cur_w,
                      inout int sel_idx,
                      inout float sel_w,
                      inout float tot_w,
                      inout float rand_u)
{
  if (!(cur_w > 0.0)) {
    return;
  }
  tot_w += cur_w;
  if (sel_idx == -1) {
    sel_idx = cur_idx;
    sel_w = cur_w;
    return;
  }
  float thresh = cur_w / tot_w;
  if (rand_u <= thresh) {
    sel_idx = cur_idx;
    sel_w = cur_w;
    rand_u = rand_u / thresh;
  }
  else {
    rand_u = (rand_u - thresh) / (1.0 - thresh);
  }
  rand_u = saturatef(rand_u);
}

/* Unified Light Tree traversal for both emitter sampling and selection PDF.
 * Sharing a single inner loop guarantees only one inlined copy of
 * light_tree_emitter_importance / light_tree_node_importance per shader. */
bool light_tree_traverse(bool sample_mode,
                         float rand_in,
                         vec3 P,
                         vec3 N,
                         bool has_transmission,
                         int target_object,
                         uint target_emitter_in,
                         out int out_emitter_id,
                         out int out_mesh_object,
                         out float out_pdf)
{
  out_emitter_id = -1;
  out_mesh_object = OBJECT_NONE;
  out_pdf = 1.0;

  if (params.arrays.light_tree_nodes == 0ul || params.arrays.light_tree_emitters == 0ul) {
    out_pdf = 0.0;
    return false;
  }

  LightTreeNodeBuf nodes = LightTreeNodeBuf(params.arrays.light_tree_nodes);
  LightTreeEmitterBuf emitters = LightTreeEmitterBuf(params.arrays.light_tree_emitters);

  int subtree_root = -1;
  uint bit_trail = 0u;
  uint target_emitter = target_emitter_in;
  uint leaf_bit_trail = 0u;

  if (!sample_mode) {
    KernelLightTreeEmitter ke_target = emitters.v[target_emitter_in];
    leaf_bit_trail = uint(ke_target.bit_trail);
    bit_trail = leaf_bit_trail;
    bool is_tri = (ke_target.prim_id >= 0 && ke_target.object_id != OBJECT_NONE);
    if (is_tri) {
      target_emitter = U32Buf(params.arrays.light_to_tree).v[target_object];
      KernelLightTreeEmitter kmesh = emitters.v[target_emitter];
      subtree_root = kmesh.extra;
      KernelLightTreeNode kroot = nodes.v[subtree_root];
      bit_trail = kroot.bit_trail;
      if (uint(kroot.type) == LIGHT_TREE_INSTANCE) {
        subtree_root = kroot.child0;
      }
    }
  }

  int node_index = 0;
  float u = clamp(rand_in, 0.0, 0.9999999);
  vec3 local_P = P;
  vec3 local_N = N;

  for (int depth = 0; depth < 64; ++depth) {
    KernelLightTreeNode knode = nodes.v[node_index];
    bool is_leaf = (uint(knode.type) >= LIGHT_TREE_LEAF);
    int loop_count = is_leaf ? knode.num_emitters : 2;
    if (loop_count <= 0) {
      out_pdf = 0.0;
      return false;
    }

    bool sample_max = false;
    if (sample_mode && is_leaf) {
      sample_max = (u > 0.5);
      if (loop_count > 1) {
        u = u * 2.0 - float(sample_max);
      }
    }

    float max_0 = 0.0;
    float min_0 = 0.0;
    float max_1 = 0.0;
    float min_1 = 0.0;
    float sel_max = 0.0;
    float sel_min = 0.0;
    float tot_max = 0.0;
    float tot_min = 0.0;
    int selected = -1;
    int fallback_sel = -1;
    float fallback_max = 0.0;
    float fallback_tot = 0.0;
    float fallback_u = u;
    int num_pos = 0;

    for (int i = 0; i < loop_count; ++i) {
      int eval_emitter = -1;
      KernelLightTreeNode cnode;
      bool eval_node = false;
      if (is_leaf) {
        eval_emitter = knode.child0 + i;
      }
      else {
        int c_idx = (i == 0) ? knode.child0 : knode.child1;
        cnode = nodes.v[c_idx];
        if (cnode.num_emitters == 1) {
          eval_emitter = cnode.child0;
        }
        else if (cnode.num_emitters != 0) {
          eval_node = true;
        }
      }

      float imax = 0.0;
      float imin = 0.0;
      if (eval_emitter >= 0) {
        light_tree_emitter_importance(local_P, local_N, has_transmission, eval_emitter, imax, imin);
      }
      else if (eval_node) {
        light_tree_node_importance(local_P, local_N, has_transmission, cnode, imax, imin);
      }

      if (!is_leaf) {
        if (i == 0) {
          max_0 = imax;
          min_0 = imin;
        }
        else {
          max_1 = imax;
          min_1 = imin;
        }
      }
      else {
        int cur = knode.child0 + i;
        if (imax > 0.0) {
          ++num_pos;
        }
        if (sample_mode) {
          if (sample_max) {
            sample_reservoir(cur, imax, selected, sel_max, tot_max, u);
            if (selected == cur) {
              sel_min = imin;
            }
            tot_min += imin;
          }
          else {
            sample_reservoir(cur, imin, selected, sel_min, tot_min, u);
            if (selected == cur) {
              sel_max = imax;
            }
            tot_max += imax;
            if (imax > 0.0) {
              float dummy_w = 0.0;
              sample_reservoir(cur, 1.0, fallback_sel, dummy_w, fallback_tot, fallback_u);
              if (fallback_sel == cur) {
                fallback_max = imax;
              }
            }
          }
        }
        else {
          if (uint(cur) == target_emitter) {
            sel_max = imax;
            sel_min = imin;
          }
          tot_max += imax;
          tot_min += imin;
        }
      }
    }

    if (is_leaf) {
      if (sample_mode) {
        if (num_pos == 0) {
          out_pdf = 0.0;
          return false;
        }
        if (tot_min == 0.0) {
          if (sample_max) {
            sel_min = 1.0;
            tot_min = float(num_pos);
          }
          else {
            selected = fallback_sel;
            sel_max = fallback_max;
            sel_min = 1.0;
            tot_min = float(num_pos);
            u = fallback_u;
          }
        }
        out_pdf *= 0.5 * (sel_max / tot_max + sel_min / tot_min);

        KernelLightTreeEmitter ke = emitters.v[selected];
        if (ke.prim_id >= 0 && ke.object_id == OBJECT_NONE) {
          out_mesh_object = ke.prim_id;
          light_tree_to_local_space(out_mesh_object, local_P, local_N);
          node_index = ke.extra;
          if (uint(nodes.v[node_index].type) == LIGHT_TREE_INSTANCE) {
            node_index = nodes.v[node_index].child0;
          }
          continue;
        }
        out_emitter_id = selected;
        return true;
      }
      else {
        if (sel_max <= 0.0) {
          out_pdf = 0.0;
          return false;
        }
        out_pdf *= 0.5 * (sel_max / tot_max +
                          ((tot_min > 0.0) ? (sel_min / tot_min) : (1.0 / float(num_pos))));
        if (subtree_root != -1) {
          light_tree_to_local_space(target_object, local_P, local_N);
          node_index = subtree_root;
          subtree_root = -1;
          target_emitter = target_emitter_in;
          bit_trail = leaf_bit_trail;
          continue;
        }
        return true;
      }
    }

    float tot_max_c = max_0 + max_1;
    if (tot_max_c <= 0.0) {
      out_pdf = 0.0;
      return false;
    }
    float tot_min_c = min_0 + min_1;
    float p_max_c = max_0 / tot_max_c;
    float p_min_c = (tot_min_c > 0.0) ? (min_0 / tot_min_c) :
                                        (0.5 * (float(max_0 > 0.0) + float(max_1 == 0.0)));
    float p_l = 0.5 * (p_max_c + p_min_c);

    if (sample_mode) {
      float discard_w = 0.0;
      float total_p = p_l;
      int picked_node = knode.child0;
      sample_reservoir(knode.child1, 1.0 - p_l, picked_node, discard_w, total_p, u);
      out_pdf *= (picked_node == knode.child0) ? p_l : (1.0 - p_l);
      node_index = picked_node;
    }
    else {
      bit_trail >>= uint(knode.bit_skip);
      bool go_left = (bit_trail & 1u) == 0u;
      bit_trail >>= 1u;
      float child_p = go_left ? p_l : (1.0 - p_l);
      if (child_p <= 0.0) {
        out_pdf = 0.0;
        return false;
      }
      out_pdf *= child_p;
      node_index = go_left ? knode.child0 : knode.child1;
    }
  }

  out_pdf = 0.0;
  return false;
}

bool light_tree_sample_emitter(float rand,
                               vec3 P,
                               vec3 N,
                               bool has_transmission,
                               out int emitter_id,
                               out int mesh_object,
                               out float pdf_selection)
{
  return light_tree_traverse(
      true, rand, P, N, has_transmission, OBJECT_NONE, 0u, emitter_id, mesh_object, pdf_selection);
}

float light_tree_selection_pdf(vec3 P,
                               vec3 N,
                               uint path_flag,
                               int object_emitter,
                               uint index_emitter)
{
  int dummy_em, dummy_obj;
  float pdf = 0.0;
  bool has_transmission = (path_flag & PATH_RAY_MIS_HAD_TRANSMISSION) != 0u;
  light_tree_traverse(
      false, 0.0, P, N, has_transmission, object_emitter, index_emitter, dummy_em, dummy_obj, pdf);
  return pdf;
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
 * Arvo Spherical-Triangle + Area Sampling (matches src/kernel/light/triangle.h)
 */

bool triangle_light_sample_pos(int prim, int object, vec2 rand, vec3 P, inout VkLightSample ls)
{
  vec3 v0, v1, v2;
  triangle_world_vertices(object, prim, v0, v1, v2);

  vec3 e0 = v1 - v0;
  vec3 e1 = v2 - v0;
  vec3 e2 = v2 - v1;
  float longest_edge_sq = max(dot(e0, e0), max(dot(e1, e1), dot(e2, e2)));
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

  ls.eval_fac = 1.0;
  ls.object = object;
  ls.prim = prim;
  ls.shader |= int(SHADER_USE_MIS);
  ls.type = LIGHT_TRIANGLE;
  ls.group = ObjectBuf(params.arrays.objects).v[object].lightgroup;

  if (longest_edge_sq > dist_to_plane * dist_to_plane) {
    /* Arvo (1995) stratified spherical-triangle solid-angle sampling */
    vec3 A = safe_normalize(v0 - P);
    vec3 B = safe_normalize(v1 - P);
    vec3 C = safe_normalize(v2 - P);
    float cos_a = dot(B, C);
    float cos_b = dot(A, C);
    float cos_c = dot(A, B);
    float mixed = abs(dot(A, cross(B, C)));
    float solid_angle = 2.0 * atan(mixed, 1.0 + cos_a + cos_b + cos_c);
    if (solid_angle <= 0.0) {
      return false;
    }

    float cos_alpha = dot(safe_normalize(cross(A, B)), safe_normalize(cross(A, C)));
    float sin_alpha = sin_from_cos(cos_alpha);
    float alpha = safe_acosf(cos_alpha);

    float A_hat = rand.x * solid_angle;
    float sin_phi = sin(A_hat - alpha);
    float cos_phi = cos(A_hat - alpha);
    float u = cos_phi - cos_alpha;
    float v = sin_phi + sin_alpha * cos_c;
    float num = (v * cos_phi - u * sin_phi) * cos_alpha - v;
    float den = (v * sin_phi + u * cos_phi) * sin_alpha;
    float q = (den == 0.0) ? 1.0 : clamp(num / den, -1.0, 1.0);

    vec3 U = safe_normalize(C - cos_b * A);
    vec3 C_ = safe_normalize(q * A + sin_from_cos(q) * U);

    float z = 1.0 - rand.y * (1.0 - dot(C_, B));
    ls.D = normalize(z * B + sin_from_cos(z) * safe_normalize(C_ - dot(C_, B) * B));

    float unused_u, unused_v;
    if (!ray_triangle_intersect(P, ls.D, 0.0, FLT_MAX, v0, v1, v2, unused_u, unused_v, ls.t)) {
      ls.pdf = 0.0;
      return false;
    }
    ls.P = P + ls.D * ls.t;
    ls.pdf = 1.0 / solid_angle;
  }
  else {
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
    ls.D = safe_normalize_len(ls.P - P, ls.t);
    ls.pdf = light_pdf_area_to_solid_angle(ls.Ng, -ls.D, ls.t) / area;
  }

  if (params.data.integrator.use_light_tree == 0) {
    ls.pdf_selection = area * params.data.integrator.distribution_pdf_triangles;
  }

  return ls.pdf > 0.0;
}

/* --------------------------------------------------------------------
 * Background MIS CDF Sampling & PDF (matches src/kernel/light/background.h)
 */

vec3 equirectangular_to_direction(float u, float v)
{
  float phi = -M_2PI_F * u + M_PI_F;
  float theta = -M_PI_F * v + M_PI_F;
  return vec3(sin(theta) * cos(phi), sin(theta) * sin(phi), cos(theta));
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

/* --------------------------------------------------------------------
 * Exact Area Light (Urena Solid-Angle Rect, Disk/Ellipse, Spread)
 */

float area_light_rect_sample(vec3 P,
                             inout vec3 light_p,
                             vec3 axis_u,
                             float len_u,
                             vec3 axis_v,
                             float len_v,
                             vec2 rand,
                             bool sample_coord)
{
  vec3 x = axis_u;
  vec3 y = axis_v;
  vec3 z = cross(x, y);
  vec3 dir = light_p - P;
  float z0 = dot(dir, z);
  if (z0 > 0.0) {
    z = -z;
    z0 = -z0;
  }
  float xc = dot(dir, x);
  float yc = dot(dir, y);
  float x0 = xc - 0.5 * len_u;
  float x1 = xc + 0.5 * len_u;
  float y0 = yc - 0.5 * len_v;
  float y1 = yc + 0.5 * len_v;

  vec4 nz = vec4(-y0, x1, y1, -x0);
  nz /= sqrt(nz * nz + z0 * z0);
  float g0 = safe_asinf(-nz.x * nz.y);
  float g1 = safe_asinf(-nz.y * nz.z);
  float g2 = safe_asinf(-nz.z * nz.w);
  float g3 = safe_asinf(-nz.w * nz.x);
  float S = -(g0 + g1 + g2 + g3);

  if (sample_coord) {
    float b0 = nz.x;
    float b1 = nz.z;
    float b0sq = b0 * b0;
    float au = rand.x * S + g2 + g3;
    float fu = safe_divide(cos(au) * b0 + b1, sin(au));
    float cu = clamp(copysignf(1.0 / sqrt(fu * fu + b0sq), fu), -1.0, 1.0);
    float xu = clamp(-(cu * z0) / max(sqrt(1.0 - cu * cu), 1e-7), x0, x1);
    float d2 = xu * xu + z0 * z0;
    float h0 = y0 / sqrt(d2 + y0 * y0);
    float h1 = y1 / sqrt(d2 + y1 * y1);
    float hv = h0 + rand.y * (h1 - h0);
    float hv2 = hv * hv;
    float yv = (hv2 < 1.0 - 1e-6) ? (hv * sqrt(d2 / (1.0 - hv2))) : y1;
    light_p = P + xu * x + yv * y + z0 * z;
  }

  float min_nz2 = min(min(nz.x * nz.x, nz.y * nz.y), min(nz.z * nz.z, nz.w * nz.w));
  if (S < 1e-5 || min_nz2 > 0.99999) {
    float t = length(dir);
    return safe_divide(-t * t * t, z0 * len_u * len_v);
  }
  return 1.0 / S;
}

float area_light_spread_attenuation(vec3 D, vec3 lightNg, float tan_half_spread, float norm_spread)
{
  float tan_a = tan_angle(-D, lightNg);
  if (tan_half_spread == 0.0) {
    return (tan_a > 1e-5) ? 0.0 : M_PI_F;
  }
  return max((tan_half_spread - tan_a) * norm_spread, 0.0);
}

bool area_light_spread_clamp_light(vec3 P,
                                   vec3 lightNg,
                                   inout vec3 lightP,
                                   inout vec3 axis_u,
                                   inout float len_u,
                                   inout vec3 axis_v,
                                   inout float len_v,
                                   float tan_half_spread,
                                   inout bool sample_rect)
{
  float t = dot(lightNg, P - lightP);
  vec3 closest_P = P - t * lightNg;
  float r_spread = t * tan_half_spread;
  float spread_u = dot(axis_u, closest_P - lightP);
  float spread_v = dot(axis_v, closest_P - lightP);
  bool is_round = !sample_rect && (len_u == len_v);
  bool sample_spread = (r_spread == 0.0);

  if (is_round && !sample_spread) {
    float dist = length(vec2(spread_u, spread_v));
    float r = len_u * 0.5;
    if (dist >= r + r_spread) {
      return false;
    }
    sample_spread = (dist <= abs(r - r_spread)) && (r_spread < r);
    if (dist > abs(r - r_spread)) {
      float lu_ = r + r_spread - dist;
      float lv_ = (abs(r * r - r_spread * r_spread) >= dist * dist) ?
                      (2.0 * min(r, r_spread)) :
                      safe_sqrtf(sqr(2.0 * r_spread) -
                                 sqr(dist + (r_spread * r_spread - r * r) / dist));
      float rect_a = lu_ * lv_;
      float circ_a = M_PI_F * r * r;
      float spr_a = M_PI_F * r_spread * r_spread;
      if (rect_a < min(circ_a, spr_a)) {
        sample_rect = true;
        axis_u = safe_normalize(lightP - closest_P);
        axis_v = rotate_around_axis(axis_u, lightNg, M_PI_2_F);
        len_u = lu_;
        len_v = lv_;
        lightP = 0.5 * (lightP + closest_P + axis_u * (r_spread - r));
        return true;
      }
      sample_spread = (spr_a < circ_a);
    }
  }
  else if (!is_round && !sample_spread) {
    float min_u = max(spread_u - r_spread, -len_u * 0.5);
    float max_u = min(spread_u + r_spread, len_u * 0.5);
    float min_v = max(spread_v - r_spread, -len_v * 0.5);
    float max_v = min(spread_v + r_spread, len_v * 0.5);
    if (min_u >= max_u || min_v >= max_v) {
      return false;
    }
    float rlu = max_u - min_u;
    float rlv = max_v - min_v;
    float rect_a = rlu * rlv;
    float ell_a = sample_rect ? FLT_MAX : (M_PI_4_F * len_u * len_v);
    float spr_a = M_PI_F * r_spread * r_spread;
    if (sample_rect || rect_a < min(ell_a, spr_a)) {
      sample_rect = true;
      lightP = lightP + axis_u * (0.5 * (min_u + max_u)) + axis_v * (0.5 * (min_v + max_v));
      len_u = rlu;
      len_v = rlv;
      return true;
    }
    sample_rect = false;
    sample_spread = (spr_a < ell_a);
  }

  if (sample_spread) {
    sample_rect = false;
    lightP = lightP + axis_u * spread_u + axis_v * spread_v;
    len_u = r_spread * 2.0;
    len_v = r_spread * 2.0;
    return true;
  }
  return true;
}

bool area_light_eval_common(KernelLight kl,
                            vec3 ray_P,
                            inout vec3 light_P,
                            inout VkLightSample ls,
                            vec2 rand,
                            bool sample_coord)
{
  vec3 axis_u = vec3(kl.u[0], kl.u[1], kl.u[2]);
  float len_u = kl.u[3];
  vec3 axis_v = vec3(kl.u[4], kl.u[5], kl.u[6]);
  float len_v = kl.u[7];
  vec3 Ng = vec3(kl.u[8], kl.u[9], kl.u[10]);
  float invarea = abs(kl.u[11]);
  float tan_half_spread = kl.u[12];
  float norm_spread = kl.u[13];
  bool sample_rect = (kl.u[11] > 0.0);

  vec3 lp = light_P;
  if (norm_spread > 0.0) {
    if (!area_light_spread_clamp_light(
            ray_P, Ng, lp, axis_u, len_u, axis_v, len_v, tan_half_spread, sample_rect))
    {
      return false;
    }
  }

  if (sample_rect) {
    ls.pdf = area_light_rect_sample(ray_P, lp, axis_u, len_u, axis_v, len_v, rand, sample_coord);
  }
  else {
    if (tan_half_spread == 0.0) {
      ls.pdf = 1.0;
    }
    else {
      if (sample_coord) {
        vec2 d = sample_uniform_disk(rand);
        lp += axis_u * (d.x * len_u * 0.5) + axis_v * (d.y * len_v * 0.5);
      }
      ls.pdf = (4.0 * M_1_PI_F) / max(len_u * len_v, 1e-12);
    }
  }

  if (sample_coord) {
    light_P = lp;
    ls.D = safe_normalize_len(light_P - ray_P, ls.t);
  }

  ls.eval_fac = M_1_PI_F * invarea;
  if (norm_spread > 0.0) {
    ls.eval_fac *= area_light_spread_attenuation(ls.D, Ng, tan_half_spread, norm_spread);
  }
  if (!sample_rect && tan_half_spread > 0.0) {
    ls.pdf *= light_pdf_area_to_solid_angle(Ng, -ls.D, ls.t);
  }
  return ls.eval_fac > 0.0 && ls.pdf > 0.0;
}

/* --------------------------------------------------------------------
 * Exact Lamp Light Sampling (Point, Spot, Area, Sun, Background)
 */

bool lamp_light_sample_pos(int lamp,
                           vec2 rand,
                           vec3 P,
                           vec3 N,
                           bool has_transmission,
                           inout VkLightSample ls)
{
  KernelLight kl = LightBuf(params.arrays.lights).v[lamp];
  ls.type = kl.type;
  ls.shader = kl.shader_id;
  ls.object = kl.object_id;
  ls.prim = lamp;
  ls.group = ObjectBuf(params.arrays.objects).v[kl.object_id].lightgroup;

  if (kl.type == LIGHT_POINT || kl.type == LIGHT_SPOT) {
    float radius = kl.u[3];
    float r_sq = radius * radius;
    vec3 lightN = P - kl.co;
    float d_sq = dot(lightN, lightN);
    float d = sqrt(d_sq);
    if (d <= 0.0) {
      return false;
    }
    lightN /= d;

    ls.eval_fac = kl.u[4];
    bool is_sphere = (floatBitsToInt(kl.u[8]) != 0);

    if (is_sphere) {
      float cos_theta = 1.0;
      ls.t = FLT_MAX;
      if (d_sq > r_sq) {
        float one_minus_cos_angle = sin_sqr_to_one_minus_cos(r_sq / d_sq);
        if (kl.type == LIGHT_SPOT) {
          float one_minus_cos_spread = 1.0 - kl.u[9];
          if (one_minus_cos_angle < one_minus_cos_spread) {
            ls.D = sample_uniform_cone(-lightN, one_minus_cos_angle, rand, cos_theta, ls.pdf);
          }
          else {
            vec3 spot_dir = vec3(kl.u[0], kl.u[1], kl.u[2]);
            ls.D = sample_uniform_cone(-spot_dir, one_minus_cos_spread, rand, cos_theta, ls.pdf);
            if (!ray_sphere_intersect(P, ls.D, 0.0, FLT_MAX, kl.co, radius, ls.P, ls.t)) {
              return false;
            }
          }
        }
        else {
          ls.D = sample_uniform_cone(-lightN, one_minus_cos_angle, rand, cos_theta, ls.pdf);
        }
      }
      else {
        if (has_transmission) {
          ls.D = sample_uniform_sphere(rand);
          ls.pdf = M_1_2PI_F * 0.5;
        }
        else {
          sample_cos_hemisphere(N, rand, ls.D, ls.pdf);
        }
        cos_theta = -dot(ls.D, lightN);
      }

      if (kl.type == LIGHT_SPOT && d_sq > r_sq) {
        ls.eval_fac *= spot_light_attenuation(kl, spot_light_to_local(kl, -ls.D));
        if (ls.eval_fac <= 0.0) {
          return false;
        }
      }

      if (ls.t == FLT_MAX) {
        ls.t = d * cos_theta - copysignf(safe_sqrtf(r_sq - d_sq + d_sq * cos_theta * cos_theta),
                                         d_sq - r_sq);
        ls.P = P + ls.D * ls.t;
      }
      ls.Ng = safe_normalize(ls.P - kl.co);
      ls.P = ls.Ng * radius + kl.co;
      return ls.pdf > 0.0;
    }
    else {
      ls.P = kl.co;
      if (r_sq > 0.0) {
        vec3 T, B;
        make_orthonormals(lightN, T, B);
        vec2 disk = sample_uniform_disk(rand) * radius;
        ls.P += T * disk.x + B * disk.y;
      }
      ls.D = safe_normalize_len(ls.P - P, ls.t);
      ls.Ng = -ls.D;

      if (kl.type == LIGHT_SPOT) {
        ls.eval_fac *= spot_light_attenuation(kl, spot_light_to_local(kl, -ls.D));
        if (ls.eval_fac <= 0.0) {
          return false;
        }
      }

      float invarea = (r_sq > 0.0) ? (1.0 / (r_sq * M_PI_F)) : 1.0;
      ls.pdf = invarea * light_pdf_area_to_solid_angle(lightN, -ls.D, ls.t);
      return ls.pdf > 0.0;
    }
  }
  else if (kl.type == LIGHT_AREA) {
    vec3 lp = kl.co;
    ls.P = lp;
    ls.Ng = vec3(kl.u[8], kl.u[9], kl.u[10]);
    if (dot(lp - P, ls.Ng) > 0.0) {
      return false;
    }
    if (!area_light_eval_common(kl, P, lp, ls, rand, true)) {
      return false;
    }
    ls.P = lp;
    if (kl.u[13] > 0.0) {
      vec3 inplane = ls.P - kl.co;
      float lu = dot(inplane, vec3(kl.u[0], kl.u[1], kl.u[2]));
      float lv = dot(inplane, vec3(kl.u[4], kl.u[5], kl.u[6]));
      float eps_u = (0.5 + 1e-7) * kl.u[3] + 1e-6;
      float eps_v = (0.5 + 1e-7) * kl.u[7] + 1e-6;
      bool is_ell = (kl.u[11] < 0.0);
      if (is_ell && (sqr(lu / eps_u) + sqr(lv / eps_v) > 1.0)) {
        return false;
      }
      if (!is_ell && (abs(lu) > eps_u || abs(lv) > eps_v)) {
        return false;
      }
    }
    return true;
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

bool light_sample_from_position(vec3 rand_light,
                                vec3 P,
                                vec3 N,
                                bool has_transmission,
                                int bounce,
                                out VkLightSample ls)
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
    if (!light_tree_sample_emitter(
            rand_light.z, P, N, has_transmission, ls.emitter_id, mesh_obj, ls.pdf_selection))
    {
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
    if (!lamp_light_sample_pos(lamp, rand_light.xy, P, N, has_transmission, ls)) {
      return false;
    }
  }

  ls.pdf *= ls.pdf_selection;
  return ls.pdf > 0.0;
}

/* --------------------------------------------------------------------
 * Forward Surface & Background Emission MIS Weights
 */

float light_mis_weight_forward_surface(VkShaderData sd,
                                       vec3 ray_P,
                                       vec3 mis_origin_n,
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
  vec3 e0 = v1 - v0;
  vec3 e1 = v2 - v0;
  vec3 e2 = v2 - v1;
  float longest_edge_sq = max(dot(e0, e0), max(dot(e1, e1), dot(e2, e2)));
  vec3 Ntri = cross(e0, e1);
  float Nlen2 = dot(Ntri, Ntri);
  if (Nlen2 <= 0.0) {
    return 1.0;
  }
  float dist_to_plane = abs(dot(Ntri, sd.wi * sd.ray_length)) / Nlen2;
  float area = 0.5 * sqrt(Nlen2);

  float light_pdf = 0.0;
  if (longest_edge_sq > dist_to_plane * dist_to_plane) {
    vec3 Px = sd.P + sd.wi * sd.ray_length;
    vec3 A = safe_normalize(v0 - Px);
    vec3 B = safe_normalize(v1 - Px);
    vec3 C = safe_normalize(v2 - Px);
    float solid_angle = 2.0 * atan(abs(dot(A, cross(B, C))),
                                   1.0 + dot(B, C) + dot(A, C) + dot(A, B));
    if (solid_angle <= 0.0) {
      return 1.0;
    }
    light_pdf = 1.0 / solid_angle;
  }
  else {
    if (area <= 0.0) {
      return 1.0;
    }
    light_pdf = light_pdf_area_to_solid_angle(sd.Ng, sd.wi, sd.ray_length) / area;
  }

  if (params.data.integrator.use_light_tree != 0) {
    if (params.arrays.object_lookup_offset == 0ul || params.arrays.object_prim_offset == 0ul ||
        params.arrays.triangle_to_tree == 0ul)
    {
      return 1.0;
    }
    uint lookup_off = U32Buf(params.arrays.object_lookup_offset).v[sd.object];
    uint prim_off = U32Buf(params.arrays.object_prim_offset).v[sd.object];
    uint tri_emitter = U32Buf(params.arrays.triangle_to_tree).v[uint(sd.prim) - prim_off + lookup_off];
    light_pdf *= light_tree_selection_pdf(ray_P, mis_origin_n, path_flag, sd.object, tri_emitter);
  }
  else {
    light_pdf *= area * params.data.integrator.distribution_pdf_triangles;
  }

  return power_heuristic(mis_ray_pdf, light_pdf);
}

float light_mis_weight_forward_background(vec3 ray_P,
                                          vec3 ray_D,
                                          vec3 mis_origin_n,
                                          uint path_flag,
                                          float mis_ray_pdf)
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
      pdf *= light_tree_selection_pdf(ray_P, mis_origin_n, path_flag, 0, light_id);
    }
  }
  else {
    pdf *= params.data.integrator.distribution_pdf_lights;
  }

  return power_heuristic(mis_ray_pdf, pdf);
}

/* --------------------------------------------------------------------
 * Direct Lamp Intersection & Forward Eval (Area, Point, Spot, Sun)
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
      float invarea = abs(kl.u[11]);
      if (invarea > 0.0) {
        vec3 dir = vec3(kl.u[8], kl.u[9], kl.u[10]);
        if (dot(ray_D, dir) < 0.0) {
          vec3 inv_eu = vec3(kl.u[0], kl.u[1], kl.u[2]) / max(kl.u[3], 1e-7);
          vec3 inv_ev = vec3(kl.u[4], kl.u[5], kl.u[6]) / max(kl.u[7], 1e-7);
          bool is_ell = (kl.u[11] < 0.0);
          hit = ray_quad_intersect(
              ray_P, ray_D, ray_tmin, isect.t, kl.co, inv_eu, inv_ev, dir, is_ell, t_hit);
        }
      }
    }
    else if (kl.type == LIGHT_POINT || kl.type == LIGHT_SPOT) {
      float radius = kl.u[3];
      if (radius > 0.0) {
        bool valid_side = (kl.type == LIGHT_POINT) || (dot(ray_D, ray_P - kl.co) < 0.0);
        if (valid_side) {
          if (floatBitsToInt(kl.u[8]) != 0) {
            vec3 unused_P;
            hit = ray_sphere_intersect(ray_P, ray_D, ray_tmin, isect.t, kl.co, radius, unused_P, t_hit);
          }
          else {
            vec3 diskN = safe_normalize(ray_P - kl.co);
            hit = ray_disk_intersect(ray_P, ray_D, ray_tmin, isect.t, kl.co, diskN, radius, t_hit);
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

void light_eval_from_intersection(KernelLight kl,
                                  vec3 ray_P,
                                  vec3 ray_D,
                                  float isect_t,
                                  vec3 origin_N,
                                  uint path_flag,
                                  out float eval_fac,
                                  out float light_pdf)
{
  eval_fac = 0.0;
  light_pdf = 0.0;

  if (kl.type == LIGHT_AREA) {
    VkLightSample ls;
    ls.t = isect_t;
    ls.P = ray_P + ray_D * isect_t;
    ls.D = ray_D;
    ls.Ng = vec3(kl.u[8], kl.u[9], kl.u[10]);
    vec3 lp = kl.co;
    if (area_light_eval_common(kl, ray_P, lp, ls, vec2(0.0), false)) {
      eval_fac = ls.eval_fac;
      light_pdf = ls.pdf;
    }
  }
  else if (kl.type == LIGHT_POINT || kl.type == LIGHT_SPOT) {
    float radius = kl.u[3];
    float r_sq = radius * radius;
    vec3 dvec = ray_P - kl.co;
    float d_sq = dot(dvec, dvec);
    eval_fac = kl.u[4];
    bool is_sphere = (floatBitsToInt(kl.u[8]) != 0);

    if (is_sphere) {
      if (d_sq > r_sq) {
        float cone = sin_sqr_to_one_minus_cos(r_sq / d_sq);
        if (kl.type == LIGHT_SPOT) {
          cone = min(cone, 1.0 - kl.u[9]);
        }
        light_pdf = (cone > 0.0) ? (M_1_2PI_F / cone) : 0.0;
      }
      else {
        bool has_trans = (path_flag & PATH_RAY_MIS_HAD_TRANSMISSION) != 0u;
        light_pdf = has_trans ? (M_1_2PI_F * 0.5) : (max(dot(origin_N, ray_D), 0.0) * M_1_PI_F);
      }
    }
    else if (isect_t < FLT_MAX * 0.5) {
      vec3 lightN = safe_normalize(dvec);
      float invarea = (r_sq > 0.0) ? (1.0 / (r_sq * M_PI_F)) : 1.0;
      light_pdf = invarea * light_pdf_area_to_solid_angle(lightN, -ray_D, isect_t);
    }

    if (kl.type == LIGHT_SPOT && (!is_sphere || d_sq > r_sq)) {
      eval_fac *= spot_light_attenuation(kl, spot_light_to_local(kl, -ray_D));
    }
  }
  else if (kl.type == LIGHT_SUN) {
    if (kl.u[0] > 0.0 && vector_angle(-kl.co, ray_D) <= kl.u[0]) {
      eval_fac = kl.u[4];
      light_pdf = kl.u[3];
    }
  }
}

/* Update light sample with new shading point position for MNEE (src/kernel/light/sample.h:428) */
void light_sample_update(inout VkLightSample ls, vec3 P, vec3 N, uint path_flag)
{
  if (ls.prim < 0 || params.arrays.lights == 0ul) {
    return;
  }
  KernelLight kl = LightBuf(params.arrays.lights).v[ls.prim];

  if (ls.type == LIGHT_POINT || ls.type == LIGHT_SPOT) {
    ls.D = safe_normalize_len(ls.P - P, ls.t);
    ls.eval_fac = kl.u[4];
    float radius = kl.u[3];
    bool is_sphere = (floatBitsToInt(kl.u[8]) != 0) && (radius > 0.0);
    bool use_atten = (ls.type == LIGHT_SPOT);

    if (is_sphere) {
      vec3 dvec = P - kl.co;
      float d_sq = dot(dvec, dvec);
      float r_sq = radius * radius;
      float t_sq = ls.t * ls.t;
      float jac = 0.5 * abs(d_sq - r_sq - t_sq) / max(radius * ls.t * t_sq, 1e-12);

      float spdf;
      if (d_sq > r_sq) {
        float cone = sin_sqr_to_one_minus_cos(r_sq / d_sq);
        if (ls.type == LIGHT_SPOT) {
          cone = min(cone, 1.0 - kl.u[9]);
        }
        spdf = (cone > 0.0) ? (M_1_2PI_F / cone) : 0.0;
      }
      else {
        bool has_trans = (path_flag & PATH_RAY_MIS_HAD_TRANSMISSION) != 0u;
        spdf = has_trans ? (M_1_2PI_F * 0.5) : (max(dot(N, ls.D), 0.0) * M_1_PI_F);
        use_atten = false;
      }
      ls.pdf = spdf * jac;
      ls.Ng = safe_normalize(ls.P - kl.co);
    }
    else {
      ls.pdf = ls.eval_fac * M_4PI_F;
      ls.Ng = -ls.D;
    }

    if (use_atten) {
      ls.eval_fac *= spot_light_attenuation(kl, spot_light_to_local(kl, -ls.D));
    }
    ls.pdf *= ls.pdf_selection;
  }
  else if (ls.type == LIGHT_AREA) {
    vec3 lp = kl.co;
    if (kl.u[12] == 0.0) {
      area_light_eval_common(kl, P, lp, ls, vec2(0.0), true);
      ls.P = lp;
    }
    else {
      ls.D = safe_normalize_len(ls.P - P, ls.t);
      area_light_eval_common(kl, P, lp, ls, vec2(0.0), false);
      ls.pdf /= max(light_pdf_area_to_solid_angle(ls.Ng, -ls.D, ls.t), 1e-12);
    }
    ls.pdf *= ls.pdf_selection;
  }
}

#endif /* VULKAN_SHADERS_LIGHT_GLSL */
