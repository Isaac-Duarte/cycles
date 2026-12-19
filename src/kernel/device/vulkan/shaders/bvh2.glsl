/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_BVH2_GLSL
#define VULKAN_SHADERS_BVH2_GLSL

#include "params.glsl"

struct BvhIntersection {
  float t;
  float u;
  float v;
  int prim;
  int object;
  int type;
};

vec3 bvh_clamp_direction(vec3 dir)
{
  const float ooeps = 8.271806e-25;
  return vec3(abs(dir.x) > ooeps ? dir.x : copysignf(ooeps, dir.x),
              abs(dir.y) > ooeps ? dir.y : copysignf(ooeps, dir.y),
              abs(dir.z) > ooeps ? dir.z : copysignf(ooeps, dir.z));
}

bool bvh_ray_valid(vec3 P, vec3 D, float tmin)
{
  return isfinite_f(P.x) && isfinite_f(D.x) && dot(D, D) != 0.0 && tmin < FLT_MAX;
}

/* Watertight Plucker triangle intersection (matches src/util/math_intersect.h) */
bool ray_triangle_intersect(vec3 ray_P,
                            vec3 ray_D,
                            float ray_tmin,
                            float ray_tmax,
                            vec3 tri_a,
                            vec3 tri_b,
                            vec3 tri_c,
                            out float isect_u,
                            out float isect_v,
                            out float isect_t)
{
  vec3 v0 = tri_a - ray_P;
  vec3 v1 = tri_b - ray_P;
  vec3 v2 = tri_c - ray_P;

  vec3 e0 = v2 - v0;
  vec3 e1 = v0 - v1;
  vec3 e2 = v1 - v2;

  float U = dot(cross(e0, v2 + v0), ray_D);
  float V = dot(cross(e1, v0 + v1), ray_D);
  float W = dot(cross(e2, v1 + v2), ray_D);

  float UVW = U + V + W;
  float eps = FLT_EPSILON * abs(UVW);
  float minUVW = min(U, min(V, W));
  float maxUVW = max(U, max(V, W));

  if (!(minUVW >= -eps || maxUVW <= eps)) {
    return false;
  }

  vec3 Ng1 = cross(e1, e0);
  vec3 Ng = Ng1 + Ng1;
  float den = dot(Ng, ray_D);
  if (den == 0.0) {
    return false;
  }

  float T = dot(v0, Ng);
  float t = T / den;
  if (!(t >= ray_tmin && t <= ray_tmax)) {
    return false;
  }

  float rcp_uvw = (abs(UVW) < 1e-18) ? 0.0 : (1.0 / UVW);
  isect_u = min(U * rcp_uvw, 1.0);
  isect_v = min(V * rcp_uvw, 1.0);
  isect_t = t;
  return true;
}

vec2 ray_triangle_uv(vec3 ray_P, vec3 ray_D, vec3 tri_a, vec3 tri_b, vec3 tri_c)
{
  vec3 v0 = tri_a - ray_P;
  vec3 v1 = tri_b - ray_P;
  vec3 v2 = tri_c - ray_P;

  vec3 e0 = v2 - v0;
  vec3 e1 = v0 - v1;
  vec3 e2 = v1 - v2;

  float U = dot(cross(e0, v2 + v0), ray_D);
  float V = dot(cross(e1, v0 + v1), ray_D);
  float W = dot(cross(e2, v1 + v2), ray_D);
  float UVW = U + V + W;

  float rcp_uvw = (abs(UVW) < 1e-18) ? 0.0 : (1.0 / UVW);
  return vec2(clamp(U * rcp_uvw, 0.0, 1.0), clamp(V * rcp_uvw, 0.0, 1.0));
}

bool ray_triangle_intersect_self(vec3 ray_P, vec3 ray_D, vec3 v_a, vec3 v_b, vec3 v_c)
{
  vec3 v0 = v_a - ray_P;
  vec3 v1 = v_b - ray_P;
  vec3 v2 = v_c - ray_P;

  vec3 e0 = v2 - v0;
  vec3 e1 = v0 - v1;
  vec3 e2 = v1 - v2;

  float U = dot(cross(v2 + v0, e0), ray_D);
  float V = dot(cross(v0 + v1, e1), ray_D);
  float W = dot(cross(v1 + v2, e2), ray_D);

  float eps = FLT_EPSILON * abs(U + V + W);
  float minUVW = min(U, min(V, W));
  float maxUVW = max(U, max(V, W));
  return (minUVW >= eps || maxUVW <= -eps);
}

int bvh_aligned_node_intersect(Vec4Buf bvh_nodes,
                               vec3 P,
                               vec3 idir,
                               float tmin,
                               float tmax,
                               int node_addr,
                               uint visibility,
                               out float dist0,
                               out float dist1)
{
  vec4 cnodes = bvh_nodes.v[node_addr + 0];
  vec4 node0 = bvh_nodes.v[node_addr + 1];
  vec4 node1 = bvh_nodes.v[node_addr + 2];
  vec4 node2 = bvh_nodes.v[node_addr + 3];

  float c0lox = (node0.x - P.x) * idir.x;
  float c0hix = (node0.z - P.x) * idir.x;
  float c0loy = (node1.x - P.y) * idir.y;
  float c0hiy = (node1.z - P.y) * idir.y;
  float c0loz = (node2.x - P.z) * idir.z;
  float c0hiz = (node2.z - P.z) * idir.z;
  float c0min = max(max(tmin, min(c0lox, c0hix)), max(min(c0loy, c0hiy), min(c0loz, c0hiz)));
  float c0max = min(min(tmax, max(c0lox, c0hix)), min(max(c0loy, c0hiy), max(c0loz, c0hiz)));

  float c1lox = (node0.y - P.x) * idir.x;
  float c1hix = (node0.w - P.x) * idir.x;
  float c1loy = (node1.y - P.y) * idir.y;
  float c1hiy = (node1.w - P.y) * idir.y;
  float c1loz = (node2.y - P.z) * idir.z;
  float c1hiz = (node2.w - P.z) * idir.z;
  float c1min = max(max(tmin, min(c1lox, c1hix)), max(min(c1loy, c1hiy), min(c1loz, c1hiz)));
  float c1max = min(min(tmax, max(c1lox, c1hix)), min(max(c1loy, c1hiy), max(c1loz, c1hiz)));

  dist0 = c0min;
  dist1 = c1min;

  int mask = 0;
  if ((c0max >= c0min) && ((floatBitsToUint(cnodes.x) & visibility) != 0u)) {
    mask |= 1;
  }
  if ((c1max >= c1min) && ((floatBitsToUint(cnodes.y) & visibility) != 0u)) {
    mask |= 2;
  }
  return mask;
}

bool bvh_unaligned_child_intersect(Vec4Buf bvh_nodes,
                                   vec3 P,
                                   vec3 dir,
                                   float tmin,
                                   float tmax,
                                   int node_addr,
                                   int child,
                                   out float dist_out)
{
  int child_addr = node_addr + child * 3;
  vec4 r0 = bvh_nodes.v[child_addr + 1];
  vec4 r1 = bvh_nodes.v[child_addr + 2];
  vec4 r2 = bvh_nodes.v[child_addr + 3];
  vec3 aligned_dir = bvh_clamp_direction(transform_direction(r0, r1, r2, dir));
  vec3 aligned_P = transform_point(r0, r1, r2, P);
  vec3 nrdir = -1.0 / aligned_dir;
  vec3 lower_xyz = aligned_P * nrdir;
  vec3 upper_xyz = lower_xyz - nrdir;
  vec3 near_xyz = min(lower_xyz, upper_xyz);
  vec3 far_xyz = max(lower_xyz, upper_xyz);
  float tnear = max(max(tmin, near_xyz.x), max(near_xyz.y, near_xyz.z));
  float tfar = min(min(tmax, far_xyz.x), min(far_xyz.y, far_xyz.z));
  dist_out = tnear;
  return tnear <= tfar;
}

int bvh_node_intersect(Vec4Buf bvh_nodes,
                       vec3 P,
                       vec3 dir,
                       vec3 idir,
                       float tmin,
                       float tmax,
                       int node_addr,
                       uint visibility,
                       out float dist0,
                       out float dist1)
{
  vec4 cnodes = bvh_nodes.v[node_addr];
  if ((floatBitsToUint(cnodes.x) & PATH_RAY_VISIBILITY_NODE_UNALIGNED) != 0u) {
    int mask = 0;
    if (bvh_unaligned_child_intersect(bvh_nodes, P, dir, tmin, tmax, node_addr, 0, dist0)) {
      if ((floatBitsToUint(cnodes.x) & visibility) != 0u) {
        mask |= 1;
      }
    }
    if (bvh_unaligned_child_intersect(bvh_nodes, P, dir, tmin, tmax, node_addr, 1, dist1)) {
      if ((floatBitsToUint(cnodes.y) & visibility) != 0u) {
        mask |= 2;
      }
    }
    return mask;
  }
  return bvh_aligned_node_intersect(
      bvh_nodes, P, idir, tmin, tmax, node_addr, visibility, dist0, dist1);
}

/* Closest-hit (or opaque shadow early-exit when visibility has PATH_RAY_VISIBILITY_SHADOW_OPAQUE) */
bool bvh2_intersect(vec3 ray_P,
                    vec3 ray_D,
                    float ray_tmin,
                    float ray_tmax,
                    uint visibility,
                    int self_object,
                    int self_prim,
                    int light_object,
                    int light_prim,
                    bool early_exit_shadow,
                    out BvhIntersection isect)
{
  isect.t = ray_tmax;
  isect.u = 0.0;
  isect.v = 0.0;
  isect.prim = PRIM_NONE;
  isect.object = OBJECT_NONE;
  isect.type = PRIMITIVE_NONE;

  if (!bvh_ray_valid(ray_P, ray_D, ray_tmin)) {
    return false;
  }
  if (params.arrays.bvh_nodes == 0ul || params.arrays.bvh_leaf_nodes == 0ul) {
    return false;
  }

  Vec4Buf bvh_nodes = Vec4Buf(params.arrays.bvh_nodes);
  Vec4Buf bvh_leaf_nodes = Vec4Buf(params.arrays.bvh_leaf_nodes);
  U32Buf prim_object_buf = U32Buf(params.arrays.prim_object);
  U32Buf prim_index_buf = U32Buf(params.arrays.prim_index);
  U32Buf prim_vis_buf = U32Buf(params.arrays.prim_visibility);
  U32Buf object_node_buf = U32Buf(params.arrays.object_node);
  ObjectBuf objects_buf = ObjectBuf(params.arrays.objects);
  Uvec3Buf tri_vindex_buf = Uvec3Buf(params.arrays.tri_vindex);
  Vec3Buf tri_verts_buf = Vec3Buf(params.arrays.tri_verts);

  int traversal_stack[BVH_STACK_SIZE];
  traversal_stack[0] = ENTRYPOINT_SENTINEL;
  int stack_ptr = 0;
  int node_addr = params.data.bvh.root;

  vec3 P = ray_P;
  vec3 dir = bvh_clamp_direction(ray_D);
  vec3 idir = 1.0 / dir;
  int object = OBJECT_NONE;

  do {
    do {
      while (node_addr >= 0 && node_addr != ENTRYPOINT_SENTINEL) {
        vec4 cnodes = bvh_nodes.v[node_addr];
        float dist0, dist1;
        int traverse_mask = bvh_node_intersect(
            bvh_nodes, P, dir, idir, ray_tmin, isect.t, node_addr, visibility, dist0, dist1);

        node_addr = floatBitsToInt(cnodes.z);
        int node_addr_child1 = floatBitsToInt(cnodes.w);

        if (traverse_mask == 3) {
          if (dist1 < dist0) {
            int tmp = node_addr;
            node_addr = node_addr_child1;
            node_addr_child1 = tmp;
          }
          ++stack_ptr;
          if (stack_ptr < BVH_STACK_SIZE) {
            traversal_stack[stack_ptr] = node_addr_child1;
          }
        }
        else if (traverse_mask == 2) {
          node_addr = node_addr_child1;
        }
        else if (traverse_mask == 0) {
          node_addr = traversal_stack[stack_ptr];
          --stack_ptr;
        }
      }

      if (node_addr < 0) {
        vec4 leaf = bvh_leaf_nodes.v[-node_addr - 1];
        int prim_addr = floatBitsToInt(leaf.x);

        if (prim_addr >= 0) {
          int prim_addr2 = floatBitsToInt(leaf.y);
          uint leaf_type = floatBitsToUint(leaf.w);

          node_addr = traversal_stack[stack_ptr];
          --stack_ptr;

          if ((leaf_type & uint(PRIMITIVE_ALL)) == uint(PRIMITIVE_TRIANGLE)) {
            for (; prim_addr < prim_addr2; ++prim_addr) {
              int p_obj = (object == OBJECT_NONE) ? int(prim_object_buf.v[prim_addr]) : object;
              int p_idx = int(prim_index_buf.v[prim_addr]);

              if ((p_obj == self_object && p_idx == self_prim) ||
                  (p_obj == light_object && p_idx == light_prim))
              {
                continue;
              }

              int pos_offset = objects_buf.v[p_obj].position_offset;
              uvec3 vidx = tri_vindex_buf.v[p_idx];
              vec3 tri_a = tri_verts_buf.v[pos_offset + int(vidx.x)];
              vec3 tri_b = tri_verts_buf.v[pos_offset + int(vidx.y)];
              vec3 tri_c = tri_verts_buf.v[pos_offset + int(vidx.z)];

              float u, v, t;
              if (ray_triangle_intersect(P, dir, ray_tmin, isect.t, tri_a, tri_b, tri_c, u, v, t)) {
                if ((prim_vis_buf.v[prim_addr] & visibility) != 0u) {
                  isect.object = p_obj;
                  isect.prim = p_idx;
                  isect.type = PRIMITIVE_TRIANGLE;
                  isect.u = u;
                  isect.v = v;
                  isect.t = t;
                  if (early_exit_shadow) {
                    return true;
                  }
                }
              }
            }
          }
        }
        else {
          /* Instance push */
          object = int(prim_object_buf.v[-prim_addr - 1]);
          KernelObject kobj = objects_buf.v[object];
          P = transform_point(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], ray_P);
          dir = bvh_clamp_direction(
              transform_direction(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], ray_D));
          idir = 1.0 / dir;

          ++stack_ptr;
          if (stack_ptr < BVH_STACK_SIZE) {
            traversal_stack[stack_ptr] = ENTRYPOINT_SENTINEL;
          }
          node_addr = int(object_node_buf.v[object]);
        }
      }
    } while (node_addr != ENTRYPOINT_SENTINEL);

    if (stack_ptr >= 0) {
      /* Instance pop */
      P = ray_P;
      dir = bvh_clamp_direction(ray_D);
      idir = 1.0 / dir;
      object = OBJECT_NONE;
      node_addr = traversal_stack[stack_ptr];
      --stack_ptr;
    }
  } while (node_addr != ENTRYPOINT_SENTINEL);

  return (isect.prim != PRIM_NONE);
}

/* Triangle geometry helpers for shading */
void triangle_world_vertices(int object, int prim, out vec3 v0, out vec3 v1, out vec3 v2)
{
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[object];
  uvec3 vidx = Uvec3Buf(params.arrays.tri_vindex).v[prim];
  Vec3Buf verts = Vec3Buf(params.arrays.tri_verts);
  v0 = verts.v[kobj.position_offset + int(vidx.x)];
  v1 = verts.v[kobj.position_offset + int(vidx.y)];
  v2 = verts.v[kobj.position_offset + int(vidx.z)];

  uint obj_flag = U32Buf(params.arrays.object_flag).v[object];
  if ((obj_flag & SD_OBJECT_TRANSFORM_APPLIED) == 0u) {
    v0 = transform_point(kobj.tfm[0], kobj.tfm[1], kobj.tfm[2], v0);
    v1 = transform_point(kobj.tfm[0], kobj.tfm[1], kobj.tfm[2], v1);
    v2 = transform_point(kobj.tfm[0], kobj.tfm[1], kobj.tfm[2], v2);
  }
}

vec3 surface_ray_offset(int object, int prim, vec3 ray_P, vec3 ray_D, vec3 Ng)
{
  KernelObject kobj = ObjectBuf(params.arrays.objects).v[object];
  uvec3 vidx = Uvec3Buf(params.arrays.tri_vindex).v[prim];
  Vec3Buf verts = Vec3Buf(params.arrays.tri_verts);
  vec3 v0 = verts.v[kobj.position_offset + int(vidx.x)];
  vec3 v1 = verts.v[kobj.position_offset + int(vidx.y)];
  vec3 v2 = verts.v[kobj.position_offset + int(vidx.z)];

  vec3 local_P = ray_P;
  vec3 local_D = ray_D;
  uint obj_flag = U32Buf(params.arrays.object_flag).v[object];
  if ((obj_flag & SD_OBJECT_TRANSFORM_APPLIED) == 0u) {
    local_P = transform_point(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], local_P);
    local_D = transform_direction(kobj.itfm[0], kobj.itfm[1], kobj.itfm[2], local_D);
  }

  if (ray_triangle_intersect_self(local_P, local_D, v0, v1, v2)) {
    return ray_P;
  }
  return ray_offset(ray_P, Ng);
}

#endif /* VULKAN_SHADERS_BVH2_GLSL */
