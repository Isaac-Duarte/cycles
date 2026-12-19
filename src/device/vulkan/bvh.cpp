/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifdef WITH_VULKAN

#  include "bvh/vulkan.h"
#  include "device/vulkan/device_impl.h"
#  include "device/vulkan/util.h"

#  include "scene/geometry.h"
#  include "scene/mesh.h"
#  include "scene/object.h"
#  include "scene/shader.h"

#  include "util/log.h"
#  include "util/math_base.h"
#  include "util/progress.h"
#  include "util/string.h"

#  include <cstring>

CCL_NAMESPACE_BEGIN

bool VulkanDevice::init_rt()
{
  rt_funcs_.create_as = reinterpret_cast<PFN_vkCreateAccelerationStructureKHR>(
      vkGetDeviceProcAddr(vk_device_, "vkCreateAccelerationStructureKHR"));
  rt_funcs_.destroy_as = reinterpret_cast<PFN_vkDestroyAccelerationStructureKHR>(
      vkGetDeviceProcAddr(vk_device_, "vkDestroyAccelerationStructureKHR"));
  rt_funcs_.get_as_build_sizes = reinterpret_cast<PFN_vkGetAccelerationStructureBuildSizesKHR>(
      vkGetDeviceProcAddr(vk_device_, "vkGetAccelerationStructureBuildSizesKHR"));
  rt_funcs_.cmd_build_as = reinterpret_cast<PFN_vkCmdBuildAccelerationStructuresKHR>(
      vkGetDeviceProcAddr(vk_device_, "vkCmdBuildAccelerationStructuresKHR"));
  rt_funcs_.get_as_device_address =
      reinterpret_cast<PFN_vkGetAccelerationStructureDeviceAddressKHR>(
          vkGetDeviceProcAddr(vk_device_, "vkGetAccelerationStructureDeviceAddressKHR"));

  if (!rt_funcs_.create_as || !rt_funcs_.destroy_as || !rt_funcs_.get_as_build_sizes ||
      !rt_funcs_.cmd_build_as || !rt_funcs_.get_as_device_address)
  {
    set_error("Vulkan: Failed to load VK_KHR_acceleration_structure device function pointers.");
    return false;
  }

  /* Build an empty dummy TLAS and bind it to set=0, binding=1 so all shaders share one
   * unified descriptor set layout even when BVH2 mode is active. */
  if (!build_empty_tlas(dummy_tlas_)) {
    return false;
  }
  update_tlas_descriptor(dummy_tlas_.handle);
  return true;
}

void VulkanDevice::destroy_rt()
{
  if (vk_device_ == VK_NULL_HANDLE) {
    return;
  }

  discard_pending_blas_builds();
  flush_deferred_free_as();

  {
    const thread_scoped_lock lock(bvh_mutex_);
    for (auto &pair : bvh_as_map_) {
      destroy_as(pair.second);
    }
    bvh_as_map_.clear();
    active_tlas_ = VK_NULL_HANDLE;
    active_tlas_bvh_ = nullptr;
  }

  destroy_as(dummy_tlas_);
}

void VulkanDevice::destroy_as(VulkanAS &as)
{
  if (as.handle != VK_NULL_HANDLE && rt_funcs_.destroy_as) {
    rt_funcs_.destroy_as(vk_device_, as.handle, nullptr);
    as.handle = VK_NULL_HANDLE;
  }
  if (as.buffer.buffer != VK_NULL_HANDLE) {
    stats.mem_free(as.buffer.alloc_size);
    destroy_buffer(as.buffer);
  }
  as.address = 0;
  as.top_level = false;
}

void VulkanDevice::update_tlas_descriptor(VkAccelerationStructureKHR tlas)
{
  if (!support_.has_hwrt || tlas == VK_NULL_HANDLE) {
    return;
  }

  VkWriteDescriptorSetAccelerationStructureKHR as_write{};
  as_write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET_ACCELERATION_STRUCTURE_KHR;
  as_write.accelerationStructureCount = 1;
  as_write.pAccelerationStructures = &tlas;

  VkWriteDescriptorSet write{};
  write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
  write.pNext = &as_write;
  write.dstSet = params_descriptor_set_;
  write.dstBinding = 1;
  write.dstArrayElement = 0;
  write.descriptorCount = 1;
  write.descriptorType = VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR;

  const thread_scoped_lock lock(descriptor_mutex_);
  vkUpdateDescriptorSets(vk_device_, 1, &write, 0, nullptr);
}

bool VulkanDevice::build_empty_tlas(VulkanAS &out_as)
{
  /* Allocate a small valid build-input buffer even for 0 instances. */
  VulkanMem inst_buf{};
  if (!create_buffer_with_usage(
          64,
          VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR |
              VK_BUFFER_USAGE_TRANSFER_DST_BIT,
          inst_buf))
  {
    return false;
  }
  zero_buffer_data(inst_buf);

  VkAccelerationStructureGeometryInstancesDataKHR instances_data{};
  instances_data.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_INSTANCES_DATA_KHR;
  instances_data.arrayOfPointers = VK_FALSE;
  instances_data.data.deviceAddress = inst_buf.address;

  VkAccelerationStructureGeometryKHR geom{};
  geom.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR;
  geom.geometryType = VK_GEOMETRY_TYPE_INSTANCES_KHR;
  geom.geometry.instances = instances_data;

  VkAccelerationStructureBuildGeometryInfoKHR build_info{};
  build_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_GEOMETRY_INFO_KHR;
  build_info.type = VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR;
  build_info.flags = VK_BUILD_ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT_KHR;
  build_info.mode = VK_BUILD_ACCELERATION_STRUCTURE_MODE_BUILD_KHR;
  build_info.geometryCount = 1;
  build_info.pGeometries = &geom;

  const uint32_t prim_count = 0;
  VkAccelerationStructureBuildSizesInfoKHR sizes{};
  sizes.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_SIZES_INFO_KHR;
  rt_funcs_.get_as_build_sizes(
      vk_device_, VK_ACCELERATION_STRUCTURE_BUILD_TYPE_DEVICE_KHR, &build_info, &prim_count, &sizes);

  if (!create_buffer_with_usage(
          max(size_t(sizes.accelerationStructureSize), size_t(256)),
          VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_STORAGE_BIT_KHR,
          out_as.buffer))
  {
    destroy_buffer(inst_buf);
    return false;
  }

  VkAccelerationStructureCreateInfoKHR create_info{};
  create_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_CREATE_INFO_KHR;
  create_info.buffer = out_as.buffer.buffer;
  create_info.offset = 0;
  create_info.size = sizes.accelerationStructureSize;
  create_info.type = VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR;

  VkResult res = rt_funcs_.create_as(vk_device_, &create_info, nullptr, &out_as.handle);
  if (res != VK_SUCCESS) {
    destroy_buffer(out_as.buffer);
    destroy_buffer(inst_buf);
    set_error(string_printf("Vulkan: vkCreateAccelerationStructureKHR(dummy TLAS) failed (%s)",
                            vk_result_string(res)));
    return false;
  }

  const size_t scratch_align = max(size_t(support_.min_as_scratch_alignment), size_t(256));
  VulkanMem scratch_buf{};
  if (!create_buffer_with_usage(
          max(size_t(sizes.buildScratchSize), size_t(256)) + scratch_align,
          VK_BUFFER_USAGE_STORAGE_BUFFER_BIT,
          scratch_buf))
  {
    rt_funcs_.destroy_as(vk_device_, out_as.handle, nullptr);
    out_as.handle = VK_NULL_HANDLE;
    destroy_buffer(out_as.buffer);
    destroy_buffer(inst_buf);
    return false;
  }

  build_info.dstAccelerationStructure = out_as.handle;
  build_info.scratchData.deviceAddress = align_up(scratch_buf.address, scratch_align);

  VkAccelerationStructureBuildRangeInfoKHR range_info{};
  range_info.primitiveCount = 0;
  const VkAccelerationStructureBuildRangeInfoKHR *p_range = &range_info;

  const bool build_ok = submit_one_shot(
      [&](VkCommandBuffer cmd) {
        rt_funcs_.cmd_build_as(cmd, 1, &build_info, &p_range);

        VkMemoryBarrier barrier{};
        barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR;
        barrier.dstAccessMask = VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR;
        vkCmdPipelineBarrier(cmd,
                             VK_PIPELINE_STAGE_ACCELERATION_STRUCTURE_BUILD_BIT_KHR,
                             VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                             0,
                             1,
                             &barrier,
                             0,
                             nullptr,
                             0,
                             nullptr);
      },
      "build_empty_tlas");

  destroy_buffer(scratch_buf);
  destroy_buffer(inst_buf);

  if (!build_ok) {
    rt_funcs_.destroy_as(vk_device_, out_as.handle, nullptr);
    out_as.handle = VK_NULL_HANDLE;
    destroy_buffer(out_as.buffer);
    return false;
  }

  VkAccelerationStructureDeviceAddressInfoKHR addr_info{};
  addr_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_DEVICE_ADDRESS_INFO_KHR;
  addr_info.accelerationStructure = out_as.handle;
  out_as.address = rt_funcs_.get_as_device_address(vk_device_, &addr_info);
  out_as.top_level = true;
  stats.mem_alloc(out_as.buffer.alloc_size);
  return true;
}

bool VulkanDevice::prepare_blas(BVHVulkan *bvh_vk, PendingBLASBuild &out_pending)
{
  if (bvh_vk->geometry.empty()) {
    return true;
  }

  Geometry *const geom = bvh_vk->geometry[0];
  if (!geom || (!geom->is_mesh() && !geom->is_volume())) {
    return true;
  }

  Mesh *const mesh = static_cast<Mesh *>(geom);
  const size_t num_tris = mesh->num_triangles();
  const size_t num_verts = mesh->num_verts();
  if (num_tris == 0 || num_verts == 0) {
    return true;
  }

  const packed_float3 *verts = mesh->get_position();
  const array<int> &tris = mesh->get_triangles();
  static_assert(sizeof(int) == sizeof(uint32_t));

  const size_t vert_bytes = num_verts * sizeof(packed_float3);
  const size_t idx_bytes = tris.size() * sizeof(uint32_t);
  const VkBufferUsageFlags build_input_usage =
      VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR |
      VK_BUFFER_USAGE_TRANSFER_DST_BIT;

  if (!create_buffer_with_usage(vert_bytes, build_input_usage, out_pending.vert_buf)) {
    return false;
  }
  if (!create_buffer_with_usage(idx_bytes, build_input_usage, out_pending.idx_buf)) {
    destroy_buffer(out_pending.vert_buf);
    return false;
  }

  if (!upload_buffer_data(out_pending.vert_buf, 0, verts, vert_bytes) ||
      !upload_buffer_data(out_pending.idx_buf, 0, tris.data(), idx_bytes))
  {
    destroy_buffer(out_pending.idx_buf);
    destroy_buffer(out_pending.vert_buf);
    return false;
  }

  /* Mark meshes with no transparent-shadow or volume shader as hardware-opaque;
   * non-opaque meshes get NO_DUPLICATE_ANY_HIT_INVOCATION to guarantee each triangle
   * is evaluated at most once per transparent shadow ray. */
  bool allow_opaque = true;
  if (const char *env_opaque = getenv("CYCLES_VULKAN_OPAQUE_BLAS")) {
    if (env_opaque[0] != '\0') {
      allow_opaque = (atoi(env_opaque) != 0);
    }
  }
  bool all_opaque = allow_opaque && !geom->is_volume();
  if (all_opaque) {
    for (const Node *node : geom->get_used_shaders()) {
      const Shader *shader = static_cast<const Shader *>(node);
      if (shader &&
          ((shader->has_surface_transparent && shader->get_use_transparent_shadow()) ||
           shader->has_volume))
      {
        all_opaque = false;
        break;
      }
    }
  }

  VkAccelerationStructureGeometryTrianglesDataKHR tri_data{};
  tri_data.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_TRIANGLES_DATA_KHR;
  tri_data.vertexFormat = VK_FORMAT_R32G32B32_SFLOAT;
  tri_data.vertexData.deviceAddress = out_pending.vert_buf.address;
  tri_data.vertexStride = sizeof(packed_float3);
  tri_data.maxVertex = static_cast<uint32_t>(num_verts - 1);
  tri_data.indexType = VK_INDEX_TYPE_UINT32;
  tri_data.indexData.deviceAddress = out_pending.idx_buf.address;

  VkAccelerationStructureGeometryKHR geom_desc{};
  geom_desc.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR;
  geom_desc.geometryType = VK_GEOMETRY_TYPE_TRIANGLES_KHR;
  geom_desc.flags = all_opaque ? VK_GEOMETRY_OPAQUE_BIT_KHR :
                                 VK_GEOMETRY_NO_DUPLICATE_ANY_HIT_INVOCATION_BIT_KHR;
  geom_desc.geometry.triangles = tri_data;

  VkAccelerationStructureBuildGeometryInfoKHR build_info{};
  build_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_GEOMETRY_INFO_KHR;
  build_info.type = VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR;
  build_info.flags = VK_BUILD_ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT_KHR;
  build_info.mode = VK_BUILD_ACCELERATION_STRUCTURE_MODE_BUILD_KHR;
  build_info.geometryCount = 1;
  build_info.pGeometries = &geom_desc;

  const uint32_t prim_count = static_cast<uint32_t>(num_tris);
  VkAccelerationStructureBuildSizesInfoKHR sizes{};
  sizes.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_SIZES_INFO_KHR;
  rt_funcs_.get_as_build_sizes(
      vk_device_, VK_ACCELERATION_STRUCTURE_BUILD_TYPE_DEVICE_KHR, &build_info, &prim_count, &sizes);

  if (!create_buffer_with_usage(
          max(size_t(sizes.accelerationStructureSize), size_t(256)),
          VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_STORAGE_BIT_KHR,
          out_pending.as.buffer))
  {
    destroy_buffer(out_pending.idx_buf);
    destroy_buffer(out_pending.vert_buf);
    return false;
  }

  VkAccelerationStructureCreateInfoKHR create_info{};
  create_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_CREATE_INFO_KHR;
  create_info.buffer = out_pending.as.buffer.buffer;
  create_info.offset = 0;
  create_info.size = sizes.accelerationStructureSize;
  create_info.type = VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR;

  const VkResult res = rt_funcs_.create_as(
      vk_device_, &create_info, nullptr, &out_pending.as.handle);
  if (res != VK_SUCCESS) {
    destroy_buffer(out_pending.as.buffer);
    destroy_buffer(out_pending.idx_buf);
    destroy_buffer(out_pending.vert_buf);
    set_error(string_printf("Vulkan: vkCreateAccelerationStructureKHR(BLAS) failed (%s)",
                            vk_result_string(res)));
    return false;
  }

  out_pending.bvh = bvh_vk;
  out_pending.geom_desc = geom_desc;
  out_pending.prim_count = prim_count;
  out_pending.scratch_size = max(sizes.buildScratchSize, VkDeviceSize(256));
  out_pending.as_size = sizes.accelerationStructureSize;
  out_pending.is_opaque = all_opaque;
  out_pending.geom_name = geom->name.string();
  return true;
}

void VulkanDevice::discard_pending_blas_builds()
{
  vector<PendingBLASBuild> pending;
  {
    const thread_scoped_lock lock(bvh_mutex_);
    pending.swap(pending_blas_builds_);
  }
  for (PendingBLASBuild &item : pending) {
    destroy_buffer(item.idx_buf);
    destroy_buffer(item.vert_buf);
    if (item.as.handle != VK_NULL_HANDLE && rt_funcs_.destroy_as) {
      rt_funcs_.destroy_as(vk_device_, item.as.handle, nullptr);
      item.as.handle = VK_NULL_HANDLE;
    }
    if (item.as.buffer.buffer != VK_NULL_HANDLE) {
      destroy_buffer(item.as.buffer);
    }
  }
}

void VulkanDevice::flush_deferred_free_as()
{
  vector<VulkanAS> to_free;
  {
    const thread_scoped_lock lock(bvh_mutex_);
    to_free.swap(deferred_free_as_);
  }
  if (to_free.empty()) {
    return;
  }
  wait_queue_idle();
  for (VulkanAS &as : to_free) {
    destroy_as(as);
  }
}

bool VulkanDevice::flush_pending_blas_builds(Progress &progress)
{
  vector<PendingBLASBuild> pending;
  {
    const thread_scoped_lock lock(bvh_mutex_);
    pending.swap(pending_blas_builds_);
  }

  if (pending.empty()) {
    return true;
  }

  const size_t scratch_align = max(size_t(support_.min_as_scratch_alignment), size_t(256));
  const size_t max_chunk_scratch = 64ull * 1024ull * 1024ull;

  size_t total_tris = 0;
  size_t total_as_bytes = 0;
  size_t opaque_count = 0;
  size_t batch_count = 0;

  size_t cursor = 0;
  bool all_ok = true;

  while (cursor < pending.size()) {
    if (progress.get_cancel() || have_error()) {
      all_ok = false;
      break;
    }

    /* Group BLASes into a single chunk sharing one scratch buffer (capped at 64 MiB). */
    size_t chunk_end = cursor;
    size_t chunk_scratch = 0;
    vector<size_t> scratch_offsets;

    while (chunk_end < pending.size()) {
      const size_t aligned_off = align_up(chunk_scratch, scratch_align);
      const size_t next_size = aligned_off + static_cast<size_t>(pending[chunk_end].scratch_size);
      if (chunk_end > cursor && next_size > max_chunk_scratch) {
        break;
      }
      scratch_offsets.push_back(aligned_off);
      chunk_scratch = next_size;
      chunk_end++;
    }

    const size_t chunk_len = chunk_end - cursor;

    VulkanMem scratch_buf{};
    if (!create_buffer_with_usage(
            chunk_scratch + scratch_align, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, scratch_buf))
    {
      all_ok = false;
      break;
    }

    const VkDeviceAddress scratch_base = align_up(scratch_buf.address, scratch_align);

    vector<VkAccelerationStructureBuildGeometryInfoKHR> build_infos(chunk_len);
    vector<VkAccelerationStructureBuildRangeInfoKHR> range_infos(chunk_len);
    vector<const VkAccelerationStructureBuildRangeInfoKHR *> range_ptrs(chunk_len);

    for (size_t i = 0; i < chunk_len; i++) {
      PendingBLASBuild &item = pending[cursor + i];
      VkAccelerationStructureBuildGeometryInfoKHR &bi = build_infos[i];
      bi = {};
      bi.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_GEOMETRY_INFO_KHR;
      bi.type = VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR;
      bi.flags = VK_BUILD_ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT_KHR;
      bi.mode = VK_BUILD_ACCELERATION_STRUCTURE_MODE_BUILD_KHR;
      bi.dstAccelerationStructure = item.as.handle;
      bi.geometryCount = 1;
      bi.pGeometries = &item.geom_desc;
      bi.scratchData.deviceAddress = scratch_base + scratch_offsets[i];

      range_infos[i] = {};
      range_infos[i].primitiveCount = item.prim_count;
      range_ptrs[i] = &range_infos[i];
    }

    const bool build_ok = submit_one_shot(
        [&](VkCommandBuffer cmd) {
          rt_funcs_.cmd_build_as(
              cmd, static_cast<uint32_t>(chunk_len), build_infos.data(), range_ptrs.data());

          VkMemoryBarrier barrier{};
          barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
          barrier.srcAccessMask = VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR;
          barrier.dstAccessMask = VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR;
          vkCmdPipelineBarrier(cmd,
                               VK_PIPELINE_STAGE_ACCELERATION_STRUCTURE_BUILD_BIT_KHR,
                               VK_PIPELINE_STAGE_ACCELERATION_STRUCTURE_BUILD_BIT_KHR |
                                   VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                               0,
                               1,
                               &barrier,
                               0,
                               nullptr,
                               0,
                               nullptr);
        },
        "build_blas_batch");

    destroy_buffer(scratch_buf);

    for (size_t i = 0; i < chunk_len; i++) {
      PendingBLASBuild &item = pending[cursor + i];
      destroy_buffer(item.idx_buf);
      destroy_buffer(item.vert_buf);

      if (!build_ok) {
        if (item.as.handle != VK_NULL_HANDLE && rt_funcs_.destroy_as) {
          rt_funcs_.destroy_as(vk_device_, item.as.handle, nullptr);
          item.as.handle = VK_NULL_HANDLE;
        }
        destroy_buffer(item.as.buffer);
        continue;
      }

      VkAccelerationStructureDeviceAddressInfoKHR addr_info{};
      addr_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_DEVICE_ADDRESS_INFO_KHR;
      addr_info.accelerationStructure = item.as.handle;
      item.as.address = rt_funcs_.get_as_device_address(vk_device_, &addr_info);
      item.as.top_level = false;
      stats.mem_alloc(item.as.buffer.alloc_size);

      total_tris += item.prim_count;
      total_as_bytes += static_cast<size_t>(item.as_size);
      if (item.is_opaque) {
        opaque_count++;
      }

      {
        const thread_scoped_lock lock(bvh_mutex_);
        bvh_as_map_[item.bvh] = item.as;
      }
    }

    batch_count++;
    cursor = chunk_end;
    if (!build_ok) {
      all_ok = false;
      break;
    }
  }

  /* Clean up any remaining unbuilt items if cancelled or failed mid-batch. */
  for (size_t i = cursor; i < pending.size(); i++) {
    PendingBLASBuild &item = pending[i];
    destroy_buffer(item.idx_buf);
    destroy_buffer(item.vert_buf);
    if (item.as.handle != VK_NULL_HANDLE && rt_funcs_.destroy_as) {
      rt_funcs_.destroy_as(vk_device_, item.as.handle, nullptr);
      item.as.handle = VK_NULL_HANDLE;
    }
    if (item.as.buffer.buffer != VK_NULL_HANDLE) {
      destroy_buffer(item.as.buffer);
    }
  }

  if (all_ok) {
    LOG_INFO << "Vulkan HWRT: Built " << pending.size() << " BLAS(es) in " << batch_count
             << " batch(es) (" << opaque_count << " opaque, " << total_tris << " tris, "
             << string_printf("%.2f MB", double(total_as_bytes) / (1024.0 * 1024.0)) << ")";
  }
  return all_ok;
}

bool VulkanDevice::build_tlas(BVHVulkan *bvh_vk, VulkanAS &out_as)
{
  /* Size instance table to cover all object device indices directly so
   * rayQueryGetIntersectionInstanceIdEXT(rq, true) == Cycles object index! */
  size_t num_slots = bvh_vk->objects.size();
  for (Object *ob : bvh_vk->objects) {
    if (ob) {
      const int dev_idx = ob->get_device_index();
      if (dev_idx >= 0) {
        num_slots = max(num_slots, size_t(dev_idx) + 1);
      }
    }
  }

  if (num_slots == 0) {
    return build_empty_tlas(out_as);
  }

  vector<VkAccelerationStructureInstanceKHR> instances(num_slots);
  memset(instances.data(), 0, instances.size() * sizeof(VkAccelerationStructureInstanceKHR));

  uint32_t active_instances = 0;
  for (Object *ob : bvh_vk->objects) {
    if (!ob || !ob->is_traceable()) {
      continue;
    }
    Geometry *const geom = ob->get_geometry();
    if (!geom || !geom->bvh) {
      continue;
    }

    VkDeviceAddress blas_addr = 0;
    {
      const thread_scoped_lock lock(bvh_mutex_);
      auto it = bvh_as_map_.find(geom->bvh.get());
      if (it != bvh_as_map_.end()) {
        blas_addr = it->second.address;
      }
    }
    if (blas_addr == 0) {
      continue;
    }

    const int dev_idx = ob->get_device_index();
    if (dev_idx < 0 || static_cast<size_t>(dev_idx) >= instances.size()) {
      continue;
    }
    const uint32_t obj_idx = static_cast<uint32_t>(dev_idx);
    VkAccelerationStructureInstanceKHR &inst = instances[obj_idx];

    if (geom->is_instanced()) {
      /* ccl::Transform is 3 rows of float4 (row-major 3x4), identical to VkTransformMatrixKHR. */
      static_assert(sizeof(Transform) == sizeof(inst.transform.matrix));
      const Transform &tfm = ob->get_tfm();
      memcpy(inst.transform.matrix, &tfm, sizeof(inst.transform.matrix));
    }
    else {
      inst.transform.matrix[0][0] = 1.0f;
      inst.transform.matrix[1][1] = 1.0f;
      inst.transform.matrix[2][2] = 1.0f;
    }

    uint32_t prim_offset = 0;
    if (geom->is_mesh() || geom->is_volume()) {
      prim_offset = static_cast<uint32_t>(geom->prim_offset);
    }
    inst.instanceCustomIndex = prim_offset & 0xFFFFFFu;

    const uint32_t vis = ob->visibility_for_tracing();
    uint8_t mask = static_cast<uint8_t>(vis & 0xFFu);
    if (mask == 0 && vis != 0) {
      mask = 0xFFu;
    }
    inst.mask = mask;
    inst.instanceShaderBindingTableRecordOffset = 0;
    inst.flags = VK_GEOMETRY_INSTANCE_TRIANGLE_FACING_CULL_DISABLE_BIT_KHR;
    inst.accelerationStructureReference = blas_addr;
    active_instances++;
  }

  const size_t inst_bytes = instances.size() * sizeof(VkAccelerationStructureInstanceKHR);
  VulkanMem inst_buf{};
  if (!create_buffer_with_usage(
          inst_bytes,
          VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR |
              VK_BUFFER_USAGE_TRANSFER_DST_BIT,
          inst_buf))
  {
    return false;
  }
  if (!upload_buffer_data(inst_buf, 0, instances.data(), inst_bytes)) {
    destroy_buffer(inst_buf);
    return false;
  }

  VkAccelerationStructureGeometryInstancesDataKHR instances_data{};
  instances_data.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_INSTANCES_DATA_KHR;
  instances_data.arrayOfPointers = VK_FALSE;
  instances_data.data.deviceAddress = inst_buf.address;

  VkAccelerationStructureGeometryKHR geom{};
  geom.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR;
  geom.geometryType = VK_GEOMETRY_TYPE_INSTANCES_KHR;
  geom.geometry.instances = instances_data;

  VkAccelerationStructureBuildGeometryInfoKHR build_info{};
  build_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_GEOMETRY_INFO_KHR;
  build_info.type = VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR;
  build_info.flags = VK_BUILD_ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT_KHR;
  build_info.mode = VK_BUILD_ACCELERATION_STRUCTURE_MODE_BUILD_KHR;
  build_info.geometryCount = 1;
  build_info.pGeometries = &geom;

  const uint32_t prim_count = static_cast<uint32_t>(instances.size());
  VkAccelerationStructureBuildSizesInfoKHR sizes{};
  sizes.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_SIZES_INFO_KHR;
  rt_funcs_.get_as_build_sizes(
      vk_device_, VK_ACCELERATION_STRUCTURE_BUILD_TYPE_DEVICE_KHR, &build_info, &prim_count, &sizes);

  if (!create_buffer_with_usage(
          max(size_t(sizes.accelerationStructureSize), size_t(256)),
          VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_STORAGE_BIT_KHR,
          out_as.buffer))
  {
    destroy_buffer(inst_buf);
    return false;
  }

  VkAccelerationStructureCreateInfoKHR create_info{};
  create_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_CREATE_INFO_KHR;
  create_info.buffer = out_as.buffer.buffer;
  create_info.offset = 0;
  create_info.size = sizes.accelerationStructureSize;
  create_info.type = VK_ACCELERATION_STRUCTURE_TYPE_TOP_LEVEL_KHR;

  VkResult res = rt_funcs_.create_as(vk_device_, &create_info, nullptr, &out_as.handle);
  if (res != VK_SUCCESS) {
    destroy_buffer(out_as.buffer);
    destroy_buffer(inst_buf);
    set_error(string_printf("Vulkan: vkCreateAccelerationStructureKHR(TLAS) failed (%s)",
                            vk_result_string(res)));
    return false;
  }

  const size_t scratch_align = max(size_t(support_.min_as_scratch_alignment), size_t(256));
  VulkanMem scratch_buf{};
  if (!create_buffer_with_usage(
          max(size_t(sizes.buildScratchSize), size_t(256)) + scratch_align,
          VK_BUFFER_USAGE_STORAGE_BUFFER_BIT,
          scratch_buf))
  {
    rt_funcs_.destroy_as(vk_device_, out_as.handle, nullptr);
    out_as.handle = VK_NULL_HANDLE;
    destroy_buffer(out_as.buffer);
    destroy_buffer(inst_buf);
    return false;
  }

  build_info.dstAccelerationStructure = out_as.handle;
  build_info.scratchData.deviceAddress = align_up(scratch_buf.address, scratch_align);

  VkAccelerationStructureBuildRangeInfoKHR range_info{};
  range_info.primitiveCount = prim_count;
  const VkAccelerationStructureBuildRangeInfoKHR *p_range = &range_info;

  const bool build_ok = submit_one_shot(
      [&](VkCommandBuffer cmd) {
        rt_funcs_.cmd_build_as(cmd, 1, &build_info, &p_range);

        VkMemoryBarrier barrier{};
        barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_ACCELERATION_STRUCTURE_WRITE_BIT_KHR;
        barrier.dstAccessMask = VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR;
        vkCmdPipelineBarrier(cmd,
                             VK_PIPELINE_STAGE_ACCELERATION_STRUCTURE_BUILD_BIT_KHR,
                             VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                             0,
                             1,
                             &barrier,
                             0,
                             nullptr,
                             0,
                             nullptr);
      },
      "build_tlas");

  destroy_buffer(scratch_buf);
  destroy_buffer(inst_buf);

  if (!build_ok) {
    rt_funcs_.destroy_as(vk_device_, out_as.handle, nullptr);
    out_as.handle = VK_NULL_HANDLE;
    destroy_buffer(out_as.buffer);
    return false;
  }

  VkAccelerationStructureDeviceAddressInfoKHR addr_info{};
  addr_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_DEVICE_ADDRESS_INFO_KHR;
  addr_info.accelerationStructure = out_as.handle;
  out_as.address = rt_funcs_.get_as_device_address(vk_device_, &addr_info);
  out_as.top_level = true;
  stats.mem_alloc(out_as.buffer.alloc_size);

  LOG_INFO << "Vulkan HWRT: Built TLAS (" << active_instances << "/" << instances.size()
           << " active instances, " << sizes.accelerationStructureSize << " bytes)";
  return true;
}

void VulkanDevice::build_bvh_vulkan(BVHVulkan *bvh_vk, Progress &progress, bool /*refit*/)
{
  if (have_error() || !support_.has_hwrt || progress.get_cancel()) {
    return;
  }

  if (!bvh_vk->params.top_level) {
    /* Defer destruction of any replaced BLAS until the batch flush. */
    {
      const thread_scoped_lock lock(bvh_mutex_);
      auto it = bvh_as_map_.find(bvh_vk);
      if (it != bvh_as_map_.end()) {
        deferred_free_as_.push_back(it->second);
        bvh_as_map_.erase(it);
      }
    }

    PendingBLASBuild pending{};
    if (!prepare_blas(bvh_vk, pending)) {
      return;
    }
    if (pending.as.handle != VK_NULL_HANDLE) {
      const thread_scoped_lock lock(bvh_mutex_);
      pending_blas_builds_.push_back(std::move(pending));
    }
    return;
  }

  /* Top-level TLAS build: first flush all queued mesh BLAS builds in batched submits. */
  if (!flush_pending_blas_builds(progress)) {
    return;
  }
  flush_deferred_free_as();

  if (progress.get_cancel() || have_error()) {
    return;
  }

  /* Release any previous TLAS associated with this BVH. */
  release_bvh(bvh_vk);

  VulkanAS as{};
  if (!build_tlas(bvh_vk, as)) {
    return;
  }

  if (as.handle != VK_NULL_HANDLE) {
    wait_queue_idle();
    const thread_scoped_lock lock(bvh_mutex_);
    bvh_as_map_[bvh_vk] = as;
    active_tlas_ = as.handle;
    active_tlas_bvh_ = bvh_vk;
    update_tlas_descriptor(active_tlas_);
    if (params_mapped_) {
      const thread_scoped_lock p_lock(params_mutex_);
      params_mapped_->data_ext.integrator.bvh_use_hwrt = 1;
    }
    kernels_.set_spec_hwrt(true);
  }
}

void VulkanDevice::build_bvh(BVH *bvh, Progress &progress, const bool refit)
{
  if (bvh->params.bvh_layout == BVH_LAYOUT_VULKAN) {
    build_bvh_vulkan(static_cast<BVHVulkan *>(bvh), progress, refit);
  }
  else {
    if (params_mapped_ && bvh->params.top_level) {
      {
        const thread_scoped_lock p_lock(params_mutex_);
        params_mapped_->data_ext.integrator.bvh_use_hwrt = 0;
      }
      kernels_.set_spec_hwrt(false);
    }
    Device::build_bvh(bvh, progress, refit);
  }
}

void VulkanDevice::release_bvh(BVH *bvh)
{
  if (!bvh || vk_device_ == VK_NULL_HANDLE) {
    return;
  }

  PendingBLASBuild pending_item{};
  bool found_pending = false;
  VulkanAS old_as{};
  bool found = false;
  bool was_active_tlas = false;
  {
    const thread_scoped_lock lock(bvh_mutex_);
    for (size_t i = 0; i < pending_blas_builds_.size(); i++) {
      if (pending_blas_builds_[i].bvh == bvh) {
        pending_item = std::move(pending_blas_builds_[i]);
        pending_blas_builds_.erase(pending_blas_builds_.begin() + i);
        found_pending = true;
        break;
      }
    }

    auto it = bvh_as_map_.find(bvh);
    if (it != bvh_as_map_.end()) {
      old_as = it->second;
      bvh_as_map_.erase(it);
      found = true;

      if (active_tlas_bvh_ == bvh) {
        active_tlas_ = VK_NULL_HANDLE;
        active_tlas_bvh_ = nullptr;
        was_active_tlas = true;
      }
    }
  }

  if (found_pending) {
    destroy_buffer(pending_item.idx_buf);
    destroy_buffer(pending_item.vert_buf);
    if (pending_item.as.handle != VK_NULL_HANDLE && rt_funcs_.destroy_as) {
      rt_funcs_.destroy_as(vk_device_, pending_item.as.handle, nullptr);
    }
    if (pending_item.as.buffer.buffer != VK_NULL_HANDLE) {
      destroy_buffer(pending_item.as.buffer);
    }
  }

  if (found) {
    wait_queue_idle();
    if (was_active_tlas) {
      if (dummy_tlas_.handle != VK_NULL_HANDLE) {
        update_tlas_descriptor(dummy_tlas_.handle);
      }
      if (params_mapped_) {
        const thread_scoped_lock p_lock(params_mutex_);
        params_mapped_->data_ext.integrator.bvh_use_hwrt = 0;
      }
    }
    destroy_as(old_as);
  }
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
