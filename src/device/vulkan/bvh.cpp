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
          64, VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR, inst_buf))
  {
    return false;
  }
  memset(inst_buf.mapped, 0, inst_buf.alloc_size);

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

  {
    const thread_scoped_lock lock(queue_mutex);

    VkCommandBufferAllocateInfo alloc_info{};
    alloc_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    alloc_info.commandPool = transfer_cmd_pool_;
    alloc_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    alloc_info.commandBufferCount = 1;

    VkCommandBuffer cmd = VK_NULL_HANDLE;
    res = vkAllocateCommandBuffers(vk_device_, &alloc_info, &cmd);
    if (res == VK_SUCCESS) {
      VkCommandBufferBeginInfo begin_info{};
      begin_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
      begin_info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
      vkBeginCommandBuffer(cmd, &begin_info);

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

      vkEndCommandBuffer(cmd);

      vkResetFences(vk_device_, 1, &transfer_fence_);
      VkSubmitInfo submit{};
      submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
      submit.commandBufferCount = 1;
      submit.pCommandBuffers = &cmd;
      res = vkQueueSubmit(vk_queue_, 1, &submit, transfer_fence_);
      if (res == VK_SUCCESS) {
        res = vkWaitForFences(vk_device_, 1, &transfer_fence_, VK_TRUE, UINT64_MAX);
      }
      vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
    }
  }

  destroy_buffer(scratch_buf);
  destroy_buffer(inst_buf);

  if (res != VK_SUCCESS) {
    rt_funcs_.destroy_as(vk_device_, out_as.handle, nullptr);
    out_as.handle = VK_NULL_HANDLE;
    destroy_buffer(out_as.buffer);
    set_error(string_printf("Vulkan: Empty TLAS build failed (%s)", vk_result_string(res)));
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

bool VulkanDevice::build_blas(BVHVulkan *bvh_vk, VulkanAS &out_as)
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

  VulkanMem vert_buf{};
  VulkanMem idx_buf{};
  const size_t vert_bytes = num_verts * sizeof(packed_float3);
  const size_t idx_bytes = tris.size() * sizeof(uint32_t);

  if (!create_buffer_with_usage(
          vert_bytes, VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR, vert_buf))
  {
    return false;
  }
  if (!create_buffer_with_usage(
          idx_bytes, VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR, idx_buf))
  {
    destroy_buffer(vert_buf);
    return false;
  }

  memcpy(vert_buf.mapped, verts, vert_bytes);
  memcpy(idx_buf.mapped, tris.data(), idx_bytes);

  VkAccelerationStructureGeometryTrianglesDataKHR tri_data{};
  tri_data.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_TRIANGLES_DATA_KHR;
  tri_data.vertexFormat = VK_FORMAT_R32G32B32_SFLOAT;
  tri_data.vertexData.deviceAddress = vert_buf.address;
  tri_data.vertexStride = sizeof(packed_float3);
  tri_data.maxVertex = static_cast<uint32_t>(num_verts - 1);
  tri_data.indexType = VK_INDEX_TYPE_UINT32;
  tri_data.indexData.deviceAddress = idx_buf.address;

  VkAccelerationStructureGeometryKHR geom_desc{};
  geom_desc.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR;
  geom_desc.geometryType = VK_GEOMETRY_TYPE_TRIANGLES_KHR;
  /* Leave flags = 0 (non-opaque) so rayQueryEXT can filter self-intersections & transparent
   * shadow hits per ray; opaque rays can pass gl_RayFlagsOpaqueEXT in shader. */
  geom_desc.flags = 0;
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
          out_as.buffer))
  {
    destroy_buffer(idx_buf);
    destroy_buffer(vert_buf);
    return false;
  }

  VkAccelerationStructureCreateInfoKHR create_info{};
  create_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_CREATE_INFO_KHR;
  create_info.buffer = out_as.buffer.buffer;
  create_info.offset = 0;
  create_info.size = sizes.accelerationStructureSize;
  create_info.type = VK_ACCELERATION_STRUCTURE_TYPE_BOTTOM_LEVEL_KHR;

  VkResult res = rt_funcs_.create_as(vk_device_, &create_info, nullptr, &out_as.handle);
  if (res != VK_SUCCESS) {
    destroy_buffer(out_as.buffer);
    destroy_buffer(idx_buf);
    destroy_buffer(vert_buf);
    set_error(string_printf("Vulkan: vkCreateAccelerationStructureKHR(BLAS) failed (%s)",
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
    destroy_buffer(idx_buf);
    destroy_buffer(vert_buf);
    return false;
  }

  build_info.dstAccelerationStructure = out_as.handle;
  build_info.scratchData.deviceAddress = align_up(scratch_buf.address, scratch_align);

  VkAccelerationStructureBuildRangeInfoKHR range_info{};
  range_info.primitiveCount = prim_count;
  const VkAccelerationStructureBuildRangeInfoKHR *p_range = &range_info;

  {
    const thread_scoped_lock lock(queue_mutex);

    VkCommandBufferAllocateInfo alloc_info{};
    alloc_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    alloc_info.commandPool = transfer_cmd_pool_;
    alloc_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    alloc_info.commandBufferCount = 1;

    VkCommandBuffer cmd = VK_NULL_HANDLE;
    res = vkAllocateCommandBuffers(vk_device_, &alloc_info, &cmd);
    if (res == VK_SUCCESS) {
      VkCommandBufferBeginInfo begin_info{};
      begin_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
      begin_info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
      vkBeginCommandBuffer(cmd, &begin_info);

      rt_funcs_.cmd_build_as(cmd, 1, &build_info, &p_range);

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

      vkEndCommandBuffer(cmd);

      vkResetFences(vk_device_, 1, &transfer_fence_);
      VkSubmitInfo submit{};
      submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
      submit.commandBufferCount = 1;
      submit.pCommandBuffers = &cmd;
      res = vkQueueSubmit(vk_queue_, 1, &submit, transfer_fence_);
      if (res == VK_SUCCESS) {
        res = vkWaitForFences(vk_device_, 1, &transfer_fence_, VK_TRUE, UINT64_MAX);
      }
      vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
    }
  }

  destroy_buffer(scratch_buf);
  destroy_buffer(idx_buf);
  destroy_buffer(vert_buf);

  if (res != VK_SUCCESS) {
    rt_funcs_.destroy_as(vk_device_, out_as.handle, nullptr);
    out_as.handle = VK_NULL_HANDLE;
    destroy_buffer(out_as.buffer);
    set_error(string_printf("Vulkan: BLAS build failed (%s)", vk_result_string(res)));
    return false;
  }

  VkAccelerationStructureDeviceAddressInfoKHR addr_info{};
  addr_info.sType = VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_DEVICE_ADDRESS_INFO_KHR;
  addr_info.accelerationStructure = out_as.handle;
  out_as.address = rt_funcs_.get_as_device_address(vk_device_, &addr_info);
  out_as.top_level = false;
  stats.mem_alloc(out_as.buffer.alloc_size);

  LOG_INFO << "Vulkan HWRT: Built BLAS for \"" << geom->name << "\" (" << num_tris << " tris, "
           << sizes.accelerationStructureSize << " bytes)";
  return true;
}

bool VulkanDevice::build_tlas(BVHVulkan *bvh_vk, VulkanAS &out_as)
{
  /* Size instance table to cover all object device indices directly so
   * rayQueryGetIntersectionInstanceIdEXT(rq, true) == Cycles object index! */
  size_t num_slots = bvh_vk->objects.size();
  for (Object *ob : bvh_vk->objects) {
    if (ob) {
      num_slots = max(num_slots, size_t(ob->get_device_index()) + 1);
    }
  }

  if (num_slots == 0) {
    return build_empty_tlas(out_as);
  }

  vector<VkAccelerationStructureInstanceKHR> instances(num_slots);
  memset(instances.data(), 0, instances.size() * sizeof(VkAccelerationStructureInstanceKHR));

  uint32_t active_instances = 0;
  for (Object *ob : bvh_vk->objects) {
    if (!ob) {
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

    const uint32_t obj_idx = ob->get_device_index();
    VkAccelerationStructureInstanceKHR &inst = instances[obj_idx];

    if (geom->is_instanced()) {
      /* ccl::Transform is 3 rows of float4 (row-major 3x4), identical to VkTransformMatrixKHR. */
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
    inst.mask = static_cast<uint8_t>(ob->visibility_for_tracing() & 0xFFu);
    inst.instanceShaderBindingTableRecordOffset = 0;
    inst.flags = VK_GEOMETRY_INSTANCE_TRIANGLE_FACING_CULL_DISABLE_BIT_KHR;
    inst.accelerationStructureReference = blas_addr;
    active_instances++;
  }

  const size_t inst_bytes = instances.size() * sizeof(VkAccelerationStructureInstanceKHR);
  VulkanMem inst_buf{};
  if (!create_buffer_with_usage(
          inst_bytes, VK_BUFFER_USAGE_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT_KHR, inst_buf))
  {
    return false;
  }
  memcpy(inst_buf.mapped, instances.data(), inst_bytes);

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

  {
    const thread_scoped_lock lock(queue_mutex);

    VkCommandBufferAllocateInfo alloc_info{};
    alloc_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    alloc_info.commandPool = transfer_cmd_pool_;
    alloc_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    alloc_info.commandBufferCount = 1;

    VkCommandBuffer cmd = VK_NULL_HANDLE;
    res = vkAllocateCommandBuffers(vk_device_, &alloc_info, &cmd);
    if (res == VK_SUCCESS) {
      VkCommandBufferBeginInfo begin_info{};
      begin_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
      begin_info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
      vkBeginCommandBuffer(cmd, &begin_info);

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

      vkEndCommandBuffer(cmd);

      vkResetFences(vk_device_, 1, &transfer_fence_);
      VkSubmitInfo submit{};
      submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
      submit.commandBufferCount = 1;
      submit.pCommandBuffers = &cmd;
      res = vkQueueSubmit(vk_queue_, 1, &submit, transfer_fence_);
      if (res == VK_SUCCESS) {
        res = vkWaitForFences(vk_device_, 1, &transfer_fence_, VK_TRUE, UINT64_MAX);
      }
      vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
    }
  }

  destroy_buffer(scratch_buf);
  destroy_buffer(inst_buf);

  if (res != VK_SUCCESS) {
    rt_funcs_.destroy_as(vk_device_, out_as.handle, nullptr);
    out_as.handle = VK_NULL_HANDLE;
    destroy_buffer(out_as.buffer);
    set_error(string_printf("Vulkan: TLAS build failed (%s)", vk_result_string(res)));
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

void VulkanDevice::build_bvh_vulkan(BVHVulkan *bvh_vk, Progress & /*progress*/, bool /*refit*/)
{
  if (have_error() || !support_.has_hwrt) {
    return;
  }

  /* Release any previous acceleration structure associated with this BVH. */
  release_bvh(bvh_vk);

  VulkanAS as{};
  const bool ok = bvh_vk->params.top_level ? build_tlas(bvh_vk, as) : build_blas(bvh_vk, as);
  if (!ok) {
    return;
  }

  if (as.handle != VK_NULL_HANDLE) {
    const thread_scoped_lock lock(bvh_mutex_);
    bvh_as_map_[bvh_vk] = as;
    if (bvh_vk->params.top_level) {
      active_tlas_ = as.handle;
      active_tlas_bvh_ = bvh_vk;
      update_tlas_descriptor(active_tlas_);
      if (params_mapped_) {
        params_mapped_->data_ext.integrator.bvh_use_hwrt = 1;
      }
    }
  }
}

void VulkanDevice::build_bvh(BVH *bvh, Progress &progress, const bool refit)
{
  if (bvh->params.bvh_layout == BVH_LAYOUT_VULKAN) {
    build_bvh_vulkan(static_cast<BVHVulkan *>(bvh), progress, refit);
  }
  else {
    if (params_mapped_ && bvh->params.top_level) {
      params_mapped_->data_ext.integrator.bvh_use_hwrt = 0;
    }
    Device::build_bvh(bvh, progress, refit);
  }
}

void VulkanDevice::release_bvh(BVH *bvh)
{
  if (!bvh || vk_device_ == VK_NULL_HANDLE) {
    return;
  }

  VulkanAS old_as{};
  bool found = false;
  {
    const thread_scoped_lock lock(bvh_mutex_);
    auto it = bvh_as_map_.find(bvh);
    if (it != bvh_as_map_.end()) {
      old_as = it->second;
      bvh_as_map_.erase(it);
      found = true;

      if (active_tlas_bvh_ == bvh) {
        active_tlas_ = VK_NULL_HANDLE;
        active_tlas_bvh_ = nullptr;
        if (dummy_tlas_.handle != VK_NULL_HANDLE) {
          update_tlas_descriptor(dummy_tlas_.handle);
        }
        if (params_mapped_) {
          params_mapped_->data_ext.integrator.bvh_use_hwrt = 0;
        }
      }
    }
  }

  if (found) {
    {
      const thread_scoped_lock lock(queue_mutex);
      vkQueueWaitIdle(vk_queue_);
    }
    destroy_as(old_as);
  }
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
