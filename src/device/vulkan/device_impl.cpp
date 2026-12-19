/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifdef WITH_VULKAN

#  include "device/vulkan/device_impl.h"

#  include "kernel/svm/node_types.h"
#  include "util/log.h"
#  include "util/math_base.h"
#  include "util/string.h"

#  include <cstring>

#  ifdef __INTEGRATOR_GPU_PACKED_STATE__
#    error "Cycles Vulkan backend currently requires unpacked IntegratorStateGPU SoA layout."
#  endif

CCL_NAMESPACE_BEGIN

VulkanDevice::VulkanDevice(const DeviceInfo &info,
                           Stats &stats,
                           Profiler &profiler,
                           const bool headless)
    : Device(info, stats, profiler, headless)
{
  if (!init_vulkan()) {
    if (!have_error()) {
      set_error("Vulkan: Failed to initialize VulkanDevice.");
    }
  }
}

const string &VulkanDevice::error_message()
{
  const thread_scoped_lock lock(error_mutex_);
  return error_msg;
}

void VulkanDevice::set_error(const string &error)
{
  {
    const thread_scoped_lock lock(error_mutex_);
    if (error_msg.empty()) {
      error_msg = error;
    }
  }
  LOG_ERROR << error;
  fflush(stderr);
}

void VulkanDevice::wait_queue_idle()
{
  if (vk_device_ == VK_NULL_HANDLE || vk_queue_ == VK_NULL_HANDLE) {
    return;
  }
  const thread_scoped_lock lock(queue_mutex);
  /* All normal vkQueueSubmit calls synchronously wait on their fence or timeline semaphore
   * while holding queue_mutex, so acquiring queue_mutex alone guarantees idle unless a
   * previous wait failed. */
  if (queue_dirty_.exchange(false, std::memory_order_acq_rel)) {
    vkQueueWaitIdle(vk_queue_);
  }
}

bool VulkanDevice::submit_one_shot(const std::function<void(VkCommandBuffer)> &record_fn,
                                   const char *label)
{
  if (vk_device_ == VK_NULL_HANDLE || transfer_cmd_pool_ == VK_NULL_HANDLE ||
      transfer_fence_ == VK_NULL_HANDLE)
  {
    set_error(string_printf("Vulkan: %s called on uninitialized transfer state", label));
    return false;
  }

  const thread_scoped_lock lock(queue_mutex);

  VkCommandBufferAllocateInfo alloc_info{};
  alloc_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
  alloc_info.commandPool = transfer_cmd_pool_;
  alloc_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
  alloc_info.commandBufferCount = 1;

  VkCommandBuffer cmd = VK_NULL_HANDLE;
  VkResult res = vkAllocateCommandBuffers(vk_device_, &alloc_info, &cmd);
  if (res != VK_SUCCESS) {
    set_error(string_printf("Vulkan: vkAllocateCommandBuffers(%s) failed (%s)",
                            label,
                            vk_result_string(res)));
    return false;
  }

  VkCommandBufferBeginInfo begin_info{};
  begin_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
  begin_info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
  res = vkBeginCommandBuffer(cmd, &begin_info);
  if (res != VK_SUCCESS) {
    vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
    set_error(
        string_printf("Vulkan: vkBeginCommandBuffer(%s) failed (%s)", label, vk_result_string(res)));
    return false;
  }

  record_fn(cmd);

  res = vkEndCommandBuffer(cmd);
  if (res != VK_SUCCESS) {
    vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
    set_error(
        string_printf("Vulkan: vkEndCommandBuffer(%s) failed (%s)", label, vk_result_string(res)));
    return false;
  }

  res = vkResetFences(vk_device_, 1, &transfer_fence_);
  if (res != VK_SUCCESS) {
    vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
    set_error(string_printf("Vulkan: vkResetFences(%s) failed (%s)", label, vk_result_string(res)));
    return false;
  }

  VkSubmitInfo submit{};
  submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
  submit.commandBufferCount = 1;
  submit.pCommandBuffers = &cmd;

  res = vkQueueSubmit(vk_queue_, 1, &submit, transfer_fence_);
  if (res != VK_SUCCESS) {
    vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
    set_error(string_printf("Vulkan: vkQueueSubmit(%s) failed (%s)", label, vk_result_string(res)));
    return false;
  }

  res = vkWaitForFences(vk_device_, 1, &transfer_fence_, VK_TRUE, UINT64_MAX);
  if (res != VK_SUCCESS) {
    /* Wait for device idle before freeing command buffer on error (e.g. device lost). */
    queue_dirty_.store(true, std::memory_order_release);
    vkDeviceWaitIdle(vk_device_);
    vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
    set_error(
        string_printf("Vulkan: vkWaitForFences(%s) failed (%s)", label, vk_result_string(res)));
    return false;
  }

  vkFreeCommandBuffers(vk_device_, transfer_cmd_pool_, 1, &cmd);
  return true;
}

VulkanDevice::~VulkanDevice()
{
  if (vk_device_ != VK_NULL_HANDLE) {
    vkDeviceWaitIdle(vk_device_);

    {
      const thread_scoped_lock lock(mem_mutex_);
      for (auto &pair : mem_map_) {
        stats.mem_free(pair.second.alloc_size);
        destroy_buffer(pair.second);
      }
      mem_map_.clear();

      for (auto &pair : image_map_) {
        VulkanImage &img = pair.second;
        stats.mem_free(img.alloc_size);
        if (img.view != VK_NULL_HANDLE) {
          vkDestroyImageView(vk_device_, img.view, nullptr);
        }
        if (img.image != VK_NULL_HANDLE) {
          vkDestroyImage(vk_device_, img.image, nullptr);
        }
        if (img.memory != VK_NULL_HANDLE) {
          free_memory_suballoc(
              img.memory, img.memory_offset, img.alloc_size, img.slab_index, nullptr);
        }
      }
      image_map_.clear();
    }

    destroy_rt();

    if (image_info_mem_.buffer != VK_NULL_HANDLE) {
      destroy_buffer(image_info_mem_);
    }

    destroy_samplers_and_transfer();

    if (params_mem_.buffer != VK_NULL_HANDLE) {
      destroy_buffer(params_mem_);
      params_mapped_ = nullptr;
    }

    destroy_slabs();

    if (descriptor_pool_ != VK_NULL_HANDLE) {
      vkDestroyDescriptorPool(vk_device_, descriptor_pool_, nullptr);
      descriptor_pool_ = VK_NULL_HANDLE;
    }

    kernels_.destroy(vk_device_);

    vkDestroyDevice(vk_device_, nullptr);
    vk_device_ = VK_NULL_HANDLE;
  }

  if (vk_instance_ != VK_NULL_HANDLE) {
    vkDestroyInstance(vk_instance_, nullptr);
    vk_instance_ = VK_NULL_HANDLE;
  }
}

bool VulkanDevice::init_vulkan()
{
  VkResult res = vulkan_create_instance(vk_instance_);
  if (res != VK_SUCCESS) {
    set_error(string_printf("Vulkan: vkCreateInstance failed (%s)", vk_result_string(res)));
    return false;
  }

  uint32_t device_count = 0;
  res = vkEnumeratePhysicalDevices(vk_instance_, &device_count, nullptr);
  if (res != VK_SUCCESS || device_count == 0) {
    set_error("Vulkan: No physical devices available.");
    return false;
  }

  vector<VkPhysicalDevice> phys_devices(device_count);
  res = vkEnumeratePhysicalDevices(vk_instance_, &device_count, phys_devices.data());
  if ((res != VK_SUCCESS && res != VK_INCOMPLETE) || device_count == 0) {
    set_error(string_printf("Vulkan: vkEnumeratePhysicalDevices failed (%s)",
                            vk_result_string(res)));
    return false;
  }
  phys_devices.resize(device_count);

  if (info.num < 0 || static_cast<uint32_t>(info.num) >= device_count) {
    set_error(string_printf("Vulkan: Invalid physical device index %d.", info.num));
    return false;
  }

  vk_phys_device_ = phys_devices[info.num];
  vkGetPhysicalDeviceProperties(vk_phys_device_, &dev_props_);
  vkGetPhysicalDeviceMemoryProperties(vk_phys_device_, &mem_props_);

  /* Detect unified / ReBAR GPUs with > 512 MiB host-visible device-local heap.
   * On non-ReBAR discrete GPUs (<= 256 MiB PCIe BAR), prefer pure DEVICE_LOCAL VRAM
   * for GPU buffers with staging transfers to avoid exhausting the small BAR aperture. */
  has_large_host_visible_device_local_ = false;
  for (uint32_t i = 0; i < mem_props_.memoryTypeCount; i++) {
    const VkMemoryPropertyFlags flags = mem_props_.memoryTypes[i].propertyFlags;
    const VkMemoryPropertyFlags wanted = VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT |
                                         VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                                         VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    if ((flags & wanted) == wanted) {
      const uint32_t heap_idx = mem_props_.memoryTypes[i].heapIndex;
      if (heap_idx < mem_props_.memoryHeapCount &&
          mem_props_.memoryHeaps[heap_idx].size > (512ull << 20))
      {
        has_large_host_visible_device_local_ = true;
        break;
      }
    }
  }

  support_ = vulkan_check_physical_device(vk_phys_device_);
  if (!support_.supported) {
    set_error(string_printf("Vulkan: Device \"%s\" unsupported: %s",
                            dev_props_.deviceName,
                            support_.unsupported_reason.c_str()));
    return false;
  }
  compute_queue_family_ = support_.compute_queue_family;

  /* Create logical device with only required features for maximum ICD portability. */
  const float queue_priority = 1.0f;
  VkDeviceQueueCreateInfo queue_info{};
  queue_info.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
  queue_info.queueFamilyIndex = compute_queue_family_;
  queue_info.queueCount = 1;
  queue_info.pQueuePriorities = &queue_priority;

  vector<const char *> enabled_exts;
  void *dev_feat_tail = nullptr;

  VkPhysicalDeviceRayQueryFeaturesKHR ray_query_feats{};
  ray_query_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_QUERY_FEATURES_KHR;
  VkPhysicalDeviceAccelerationStructureFeaturesKHR accel_struct_feats{};
  accel_struct_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_FEATURES_KHR;
  if (support_.has_hwrt) {
    enabled_exts.push_back(VK_KHR_DEFERRED_HOST_OPERATIONS_EXTENSION_NAME);
    enabled_exts.push_back(VK_KHR_ACCELERATION_STRUCTURE_EXTENSION_NAME);
    enabled_exts.push_back(VK_KHR_RAY_QUERY_EXTENSION_NAME);
    ray_query_feats.rayQuery = VK_TRUE;
    ray_query_feats.pNext = dev_feat_tail;
    accel_struct_feats.accelerationStructure = VK_TRUE;
    accel_struct_feats.descriptorBindingAccelerationStructureUpdateAfterBind =
        support_.has_bindless_blas ? VK_TRUE : VK_FALSE;
    accel_struct_feats.pNext = &ray_query_feats;
    dev_feat_tail = &accel_struct_feats;
  }

  VkPhysicalDeviceShaderAtomicFloatFeaturesEXT atomic_float_feats{};
  atomic_float_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_ATOMIC_FLOAT_FEATURES_EXT;
  if (support_.has_atomic_float_add) {
    enabled_exts.push_back(VK_EXT_SHADER_ATOMIC_FLOAT_EXTENSION_NAME);
    atomic_float_feats.shaderBufferFloat32AtomicAdd = VK_TRUE;
    atomic_float_feats.pNext = dev_feat_tail;
    dev_feat_tail = &atomic_float_feats;
  }

  VkPhysicalDeviceVulkan13Features vk13_feats{};
  vk13_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES;
  vk13_feats.synchronization2 = support_.has_synchronization2 ? VK_TRUE : VK_FALSE;
  vk13_feats.pNext = dev_feat_tail;

  VkPhysicalDeviceVulkan12Features vk12_feats{};
  vk12_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES;
  vk12_feats.bufferDeviceAddress = VK_TRUE;
  vk12_feats.scalarBlockLayout = VK_TRUE;
  vk12_feats.timelineSemaphore = support_.has_timeline_semaphore ? VK_TRUE : VK_FALSE;
  vk12_feats.shaderInt8 = VK_TRUE;
  vk12_feats.storageBuffer8BitAccess = VK_TRUE;
  if (support_.has_bindless_textures) {
    vk12_feats.descriptorIndexing = VK_TRUE;
    vk12_feats.shaderSampledImageArrayNonUniformIndexing = VK_TRUE;
    vk12_feats.descriptorBindingSampledImageUpdateAfterBind = VK_TRUE;
    vk12_feats.descriptorBindingPartiallyBound = VK_TRUE;
    vk12_feats.runtimeDescriptorArray = VK_TRUE;
  }
  vk12_feats.pNext = &vk13_feats;

  VkPhysicalDeviceVulkan11Features vk11_feats{};
  vk11_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES;
  vk11_feats.storageBuffer16BitAccess = VK_TRUE;
  vk11_feats.pNext = &vk12_feats;

  VkPhysicalDeviceFeatures2 feats2{};
  feats2.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2;
  feats2.features.shaderInt64 = VK_TRUE;
  feats2.features.shaderInt16 = VK_TRUE;
  feats2.pNext = &vk11_feats;

  VkDeviceCreateInfo dev_info{};
  dev_info.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
  dev_info.pNext = &feats2;
  dev_info.queueCreateInfoCount = 1;
  dev_info.pQueueCreateInfos = &queue_info;
  dev_info.enabledExtensionCount = static_cast<uint32_t>(enabled_exts.size());
  dev_info.ppEnabledExtensionNames = enabled_exts.empty() ? nullptr : enabled_exts.data();

  res = vkCreateDevice(vk_phys_device_, &dev_info, nullptr, &vk_device_);
  if (res != VK_SUCCESS) {
    set_error(string_printf("Vulkan: vkCreateDevice failed (%s)", vk_result_string(res)));
    return false;
  }

  vkGetDeviceQueue(vk_device_, compute_queue_family_, 0, &vk_queue_);

  if (!kernels_.init_layouts(this)) {
    return false;
  }

  /* Allocate persistently mapped VulkanKernelParams SSBO. */
  if (!create_buffer(sizeof(VulkanKernelParams), params_mem_, /*require_host_visible=*/true)) {
    return false;
  }
  params_mapped_ = static_cast<VulkanKernelParams *>(params_mem_.mapped);
  memset(params_mapped_, 0, sizeof(VulkanKernelParams));

  /* Create descriptor pool & bind params buffer to set 0, binding 0. */
  vector<VkDescriptorPoolSize> pool_sizes;
  VkDescriptorPoolSize ssbo_pool{};
  ssbo_pool.type = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
  ssbo_pool.descriptorCount = 1;
  pool_sizes.push_back(ssbo_pool);

  if (support_.has_hwrt) {
    VkDescriptorPoolSize as_pool{};
    as_pool.type = VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR;
    as_pool.descriptorCount = 1u + (support_.has_bindless_textures ?
                                        (support_.has_bindless_blas ? VULKAN_MAX_BINDLESS_BLAS : 1u) :
                                        0u);
    pool_sizes.push_back(as_pool);
  }

  if (support_.has_bindless_textures) {
    VkDescriptorPoolSize img_pool{};
    img_pool.type = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    img_pool.descriptorCount = VULKAN_MAX_BINDLESS_IMAGES_2D + VULKAN_MAX_BINDLESS_IMAGES_3D;
    pool_sizes.push_back(img_pool);
  }

  VkDescriptorPoolCreateInfo pool_info{};
  pool_info.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
  pool_info.flags = support_.has_bindless_textures ?
                        VK_DESCRIPTOR_POOL_CREATE_UPDATE_AFTER_BIND_BIT :
                        0;
  pool_info.maxSets = 1;
  pool_info.poolSizeCount = static_cast<uint32_t>(pool_sizes.size());
  pool_info.pPoolSizes = pool_sizes.data();

  res = vkCreateDescriptorPool(vk_device_, &pool_info, nullptr, &descriptor_pool_);
  if (res != VK_SUCCESS) {
    set_error(string_printf("Vulkan: vkCreateDescriptorPool failed (%s)", vk_result_string(res)));
    return false;
  }

  VkDescriptorSetLayout layout = kernels_.descriptor_set_layout();
  VkDescriptorSetAllocateInfo alloc_info{};
  alloc_info.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
  alloc_info.descriptorPool = descriptor_pool_;
  alloc_info.descriptorSetCount = 1;
  alloc_info.pSetLayouts = &layout;

  res = vkAllocateDescriptorSets(vk_device_, &alloc_info, &params_descriptor_set_);
  if (res != VK_SUCCESS) {
    set_error(
        string_printf("Vulkan: vkAllocateDescriptorSets failed (%s)", vk_result_string(res)));
    return false;
  }

  VkDescriptorBufferInfo buf_info{};
  buf_info.buffer = params_mem_.buffer;
  buf_info.offset = 0;
  buf_info.range = sizeof(VulkanKernelParams);

  VkWriteDescriptorSet write{};
  write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
  write.dstSet = params_descriptor_set_;
  write.dstBinding = 0;
  write.dstArrayElement = 0;
  write.descriptorCount = 1;
  write.descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
  write.pBufferInfo = &buf_info;

  vkUpdateDescriptorSets(vk_device_, 1, &write, 0, nullptr);

  if (!init_samplers_and_transfer()) {
    return false;
  }

  use_hwrt_ = support_.has_hwrt && info.use_hardware_raytracing;
  if (support_.has_hwrt) {
    if (!init_rt()) {
      return false;
    }
  }

  LOG_INFO << "Vulkan: Initialized device \"" << dev_props_.deviceName
           << "\" (queue_family=" << compute_queue_family_
           << ", subgroup=" << support_.subgroup_size
           << ", atomic_float=" << (support_.has_atomic_float_add ? "yes" : "no")
           << ", bindless_tex=" << (support_.has_bindless_textures ? "yes" : "no")
           << ", bindless_blas=" << (support_.has_bindless_blas ? "yes" : "no")
           << ", hwrt=" << (support_.has_hwrt ? (use_hwrt_ ? "active" : "available") : "no")
           << ").";
  return true;
}

uint32_t VulkanDevice::find_memory_type(const uint32_t type_bits,
                                        const VkMemoryPropertyFlags required_flags) const
{
  for (uint32_t i = 0; i < mem_props_.memoryTypeCount; i++) {
    if ((type_bits & (1u << i)) &&
        (mem_props_.memoryTypes[i].propertyFlags & required_flags) == required_flags)
    {
      return i;
    }
  }
  return UINT32_MAX;
}

bool VulkanDevice::alloc_memory_suballoc(const VkMemoryRequirements &mem_reqs,
                                         const uint32_t mem_type,
                                         const bool need_bda,
                                         const bool host_visible,
                                         const bool is_image,
                                         VkDeviceMemory &out_memory,
                                         VkDeviceSize &out_offset,
                                         void *&out_mapped,
                                         int32_t &out_slab_index)
{
  const VkDeviceSize align = max(mem_reqs.alignment, VkDeviceSize(16));
  const VkDeviceSize req_size = mem_reqs.size;

  if (req_size <= SLAB_MAX_ALLOC) {
    const thread_scoped_lock lock(slab_mutex_);

    auto try_carve = [&](const int32_t idx) -> bool {
      VulkanMemSlab &slab = slabs_[idx];
      for (size_t r = 0; r < slab.free_ranges.size(); r++) {
        const VkDeviceSize range_start = slab.free_ranges[r].offset;
        const VkDeviceSize range_end = range_start + slab.free_ranges[r].size;
        const VkDeviceSize aligned_start = align_up(range_start, align);
        if (aligned_start + req_size <= range_end) {
          const VkDeviceSize alloc_end = aligned_start + req_size;
          const VkDeviceSize lead = aligned_start - range_start;
          const VkDeviceSize trail = range_end - alloc_end;

          if (lead > 0 && trail > 0) {
            slab.free_ranges[r] = {range_start, lead};
            slab.free_ranges.insert(slab.free_ranges.begin() + r + 1, {alloc_end, trail});
          }
          else if (lead > 0) {
            slab.free_ranges[r] = {range_start, lead};
          }
          else if (trail > 0) {
            slab.free_ranges[r] = {alloc_end, trail};
          }
          else {
            slab.free_ranges.erase(slab.free_ranges.begin() + r);
          }

          slab.active_allocs++;
          out_memory = slab.memory;
          out_offset = aligned_start;
          out_mapped = slab.mapped ? (static_cast<uint8_t *>(slab.mapped) + aligned_start) :
                                     nullptr;
          out_slab_index = idx;
          return true;
        }
      }
      return false;
    };

    for (size_t i = 0; i < slabs_.size(); i++) {
      const VulkanMemSlab &slab = slabs_[i];
      if (slab.memory != VK_NULL_HANDLE && slab.memory_type == mem_type &&
          slab.device_address == need_bda && slab.host_visible == host_visible &&
          slab.is_image == is_image)
      {
        if (try_carve(static_cast<int32_t>(i))) {
          return true;
        }
      }
    }

    /* Allocate a new 64 MiB slab. */
    VkMemoryAllocateFlagsInfo flags_info{};
    flags_info.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO;
    flags_info.flags = need_bda ? VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT : 0;

    VkMemoryAllocateInfo alloc_info{};
    alloc_info.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    alloc_info.pNext = need_bda ? &flags_info : nullptr;
    alloc_info.allocationSize = SLAB_SIZE;
    alloc_info.memoryTypeIndex = mem_type;

    VkDeviceMemory slab_mem = VK_NULL_HANDLE;
    VkResult res = vkAllocateMemory(vk_device_, &alloc_info, nullptr, &slab_mem);
    if (res == VK_SUCCESS) {
      void *slab_mapped = nullptr;
      if (host_visible) {
        res = vkMapMemory(vk_device_, slab_mem, 0, VK_WHOLE_SIZE, 0, &slab_mapped);
        if (res != VK_SUCCESS) {
          vkFreeMemory(vk_device_, slab_mem, nullptr);
          slab_mem = VK_NULL_HANDLE;
        }
      }
      if (slab_mem != VK_NULL_HANDLE) {
        VulkanMemSlab new_slab{};
        new_slab.memory_type = mem_type;
        new_slab.device_address = need_bda;
        new_slab.host_visible = host_visible;
        new_slab.is_image = is_image;
        new_slab.memory = slab_mem;
        new_slab.mapped = slab_mapped;
        new_slab.total_size = SLAB_SIZE;
        new_slab.free_ranges.push_back({0, SLAB_SIZE});

        int32_t slot = -1;
        for (size_t i = 0; i < slabs_.size(); i++) {
          if (slabs_[i].memory == VK_NULL_HANDLE) {
            slabs_[i] = std::move(new_slab);
            slot = static_cast<int32_t>(i);
            break;
          }
        }
        if (slot < 0) {
          slot = static_cast<int32_t>(slabs_.size());
          slabs_.push_back(std::move(new_slab));
        }
        if (try_carve(slot)) {
          return true;
        }
      }
    }
    /* If 64 MiB slab allocation failed (e.g. near VRAM ceiling), fall through to exact alloc. */
  }

  /* Dedicated allocation for large buffers (> 16 MiB) or slab fallback. */
  VkMemoryAllocateFlagsInfo flags_info{};
  flags_info.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO;
  flags_info.flags = need_bda ? VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT : 0;

  VkMemoryAllocateInfo alloc_info{};
  alloc_info.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
  alloc_info.pNext = need_bda ? &flags_info : nullptr;
  alloc_info.allocationSize = req_size;
  alloc_info.memoryTypeIndex = mem_type;

  VkDeviceMemory memory = VK_NULL_HANDLE;
  VkResult res = vkAllocateMemory(vk_device_, &alloc_info, nullptr, &memory);
  if (res != VK_SUCCESS) {
    return false;
  }

  void *mapped = nullptr;
  if (host_visible) {
    res = vkMapMemory(vk_device_, memory, 0, VK_WHOLE_SIZE, 0, &mapped);
    if (res != VK_SUCCESS) {
      vkFreeMemory(vk_device_, memory, nullptr);
      return false;
    }
  }

  out_memory = memory;
  out_offset = 0;
  out_mapped = mapped;
  out_slab_index = -1;
  return true;
}

void VulkanDevice::free_memory_suballoc(VkDeviceMemory memory,
                                        const VkDeviceSize offset,
                                        const VkDeviceSize size,
                                        const int32_t slab_index,
                                        void *mapped)
{
  if (memory == VK_NULL_HANDLE || vk_device_ == VK_NULL_HANDLE) {
    return;
  }

  if (slab_index < 0) {
    if (mapped) {
      vkUnmapMemory(vk_device_, memory);
    }
    vkFreeMemory(vk_device_, memory, nullptr);
    return;
  }

  const thread_scoped_lock lock(slab_mutex_);
  if (static_cast<size_t>(slab_index) >= slabs_.size()) {
    return;
  }
  VulkanMemSlab &slab = slabs_[slab_index];
  if (slab.memory == VK_NULL_HANDLE) {
    return;
  }

  /* Insert freed range sorted by offset and coalesce adjacent ranges. */
  size_t pos = 0;
  while (pos < slab.free_ranges.size() && slab.free_ranges[pos].offset < offset) {
    pos++;
  }
  slab.free_ranges.insert(slab.free_ranges.begin() + pos, {offset, size});

  if (pos + 1 < slab.free_ranges.size() &&
      slab.free_ranges[pos].offset + slab.free_ranges[pos].size ==
          slab.free_ranges[pos + 1].offset)
  {
    slab.free_ranges[pos].size += slab.free_ranges[pos + 1].size;
    slab.free_ranges.erase(slab.free_ranges.begin() + pos + 1);
  }
  if (pos > 0 &&
      slab.free_ranges[pos - 1].offset + slab.free_ranges[pos - 1].size ==
          slab.free_ranges[pos].offset)
  {
    slab.free_ranges[pos - 1].size += slab.free_ranges[pos].size;
    slab.free_ranges.erase(slab.free_ranges.begin() + pos);
  }

  if (slab.active_allocs > 0) {
    slab.active_allocs--;
  }

  /* Release excess completely empty slabs of the same class (keep up to 2 warm slabs). */
  if (slab.active_allocs == 0) {
    int empty_same_class = 0;
    for (const VulkanMemSlab &other : slabs_) {
      if (other.memory != VK_NULL_HANDLE && other.active_allocs == 0 &&
          other.memory_type == slab.memory_type && other.device_address == slab.device_address &&
          other.host_visible == slab.host_visible && other.is_image == slab.is_image)
      {
        empty_same_class++;
      }
    }
    if (empty_same_class > 2) {
      if (slab.mapped) {
        vkUnmapMemory(vk_device_, slab.memory);
        slab.mapped = nullptr;
      }
      vkFreeMemory(vk_device_, slab.memory, nullptr);
      slab.memory = VK_NULL_HANDLE;
      slab.free_ranges.clear();
    }
  }
}

void VulkanDevice::destroy_slabs()
{
  const thread_scoped_lock lock(slab_mutex_);
  for (VulkanMemSlab &slab : slabs_) {
    if (slab.memory != VK_NULL_HANDLE) {
      if (slab.mapped) {
        vkUnmapMemory(vk_device_, slab.memory);
        slab.mapped = nullptr;
      }
      vkFreeMemory(vk_device_, slab.memory, nullptr);
      slab.memory = VK_NULL_HANDLE;
    }
    slab.free_ranges.clear();
    slab.active_allocs = 0;
  }
  slabs_.clear();
}

bool VulkanDevice::create_buffer(const size_t size,
                                 VulkanMem &out_mem,
                                 const bool require_host_visible)
{
  return create_buffer_with_usage(size,
                                  VK_BUFFER_USAGE_STORAGE_BUFFER_BIT |
                                      VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT |
                                      VK_BUFFER_USAGE_TRANSFER_SRC_BIT |
                                      VK_BUFFER_USAGE_TRANSFER_DST_BIT,
                                  out_mem,
                                  require_host_visible);
}

bool VulkanDevice::create_buffer_with_usage(const size_t size,
                                            const VkBufferUsageFlags usage,
                                            VulkanMem &out_mem,
                                            const bool require_host_visible,
                                            const bool prefer_host_cached)
{
  /* Round allocation up to 16-byte multiple (ensures vkCmdFillBuffer 4-byte alignment
   * and safe scalar loads near buffer boundaries). */
  const size_t alloc_size = align_up(max(size, size_t(16)), size_t(16));

  VkBufferCreateInfo buf_info{};
  buf_info.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
  buf_info.size = alloc_size;
  buf_info.usage = usage | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT;
  buf_info.sharingMode = VK_SHARING_MODE_EXCLUSIVE;

  VkBuffer buffer = VK_NULL_HANDLE;
  VkResult res = vkCreateBuffer(vk_device_, &buf_info, nullptr, &buffer);
  if (res != VK_SUCCESS) {
    set_error(string_printf("Vulkan: vkCreateBuffer(%zu) failed (%s)",
                            alloc_size,
                            vk_result_string(res)));
    return false;
  }

  VkMemoryRequirements mem_reqs{};
  vkGetBufferMemoryRequirements(vk_device_, buffer, &mem_reqs);

  /* Build prioritized candidate memory type list (unified/ReBAR vs non-ReBAR dGPU). */
  uint32_t candidates[4];
  uint32_t num_candidates = 0;
  auto push_candidate = [&](const VkMemoryPropertyFlags flags) {
    const uint32_t idx = find_memory_type(mem_reqs.memoryTypeBits, flags);
    if (idx == UINT32_MAX) {
      return;
    }
    for (uint32_t k = 0; k < num_candidates; k++) {
      if (candidates[k] == idx) {
        return;
      }
    }
    if (num_candidates < 4) {
      candidates[num_candidates++] = idx;
    }
  };

  if (prefer_host_cached) {
    /* For GPU->CPU readback staging, prefer HOST_CACHED system RAM over uncached
     * DEVICE_LOCAL Write-Combined ReBAR VRAM so CPU memcpy runs at full DRAM speed. */
    push_candidate(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT |
                   VK_MEMORY_PROPERTY_HOST_CACHED_BIT);
    push_candidate(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
  }
  else if (require_host_visible) {
    if (has_large_host_visible_device_local_) {
      push_candidate(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                     VK_MEMORY_PROPERTY_HOST_COHERENT_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT);
      push_candidate(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                     VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    }
    push_candidate(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT |
                   VK_MEMORY_PROPERTY_HOST_CACHED_BIT);
    push_candidate(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
  }
  else if (has_large_host_visible_device_local_) {
    push_candidate(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                   VK_MEMORY_PROPERTY_HOST_COHERENT_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT);
    push_candidate(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                   VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    push_candidate(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    push_candidate(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
  }
  else {
    /* Non-ReBAR discrete GPU: prefer pure DEVICE_LOCAL VRAM, falling back to host-visible. */
    push_candidate(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    push_candidate(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
  }

  VkDeviceMemory memory = VK_NULL_HANDLE;
  VkDeviceSize mem_offset = 0;
  void *mapped = nullptr;
  int32_t slab_index = -1;
  bool is_host_cached = false;
  bool allocated = false;

  for (uint32_t c = 0; c < num_candidates; c++) {
    const uint32_t mem_type = candidates[c];
    const VkMemoryPropertyFlags props = mem_props_.memoryTypes[mem_type].propertyFlags;
    const bool is_host_visible = (props & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) != 0;
    if (alloc_memory_suballoc(mem_reqs,
                              mem_type,
                              /*need_bda=*/true,
                              is_host_visible,
                              /*is_image=*/false,
                              memory,
                              mem_offset,
                              mapped,
                              slab_index))
    {
      is_host_cached = (props & VK_MEMORY_PROPERTY_HOST_CACHED_BIT) != 0;
      allocated = true;
      break;
    }
  }

  if (!allocated) {
    vkDestroyBuffer(vk_device_, buffer, nullptr);
    set_error(string_printf("Vulkan: Failed to allocate %zu bytes of buffer memory.",
                            static_cast<size_t>(mem_reqs.size)));
    return false;
  }

  res = vkBindBufferMemory(vk_device_, buffer, memory, mem_offset);
  if (res != VK_SUCCESS) {
    vkDestroyBuffer(vk_device_, buffer, nullptr);
    free_memory_suballoc(memory, mem_offset, mem_reqs.size, slab_index, mapped);
    set_error(string_printf("Vulkan: vkBindBufferMemory failed (%s)", vk_result_string(res)));
    return false;
  }

  VkBufferDeviceAddressInfo bda_info{};
  bda_info.sType = VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO;
  bda_info.buffer = buffer;
  const VkDeviceAddress address = vkGetBufferDeviceAddress(vk_device_, &bda_info);
  if (address == 0) {
    vkDestroyBuffer(vk_device_, buffer, nullptr);
    free_memory_suballoc(memory, mem_offset, mem_reqs.size, slab_index, mapped);
    set_error("Vulkan: vkGetBufferDeviceAddress returned 0.");
    return false;
  }

  out_mem.buffer = buffer;
  out_mem.memory = memory;
  out_mem.memory_offset = mem_offset;
  out_mem.memory_size = mem_reqs.size;
  out_mem.slab_index = slab_index;
  out_mem.address = address;
  out_mem.mapped = mapped;
  out_mem.is_host_cached = is_host_cached;
  out_mem.size = size;
  out_mem.alloc_size = alloc_size;
  return true;
}

void VulkanDevice::destroy_buffer(VulkanMem &mem)
{
  if (mem.buffer != VK_NULL_HANDLE) {
    vkDestroyBuffer(vk_device_, mem.buffer, nullptr);
    mem.buffer = VK_NULL_HANDLE;
  }
  if (mem.memory != VK_NULL_HANDLE) {
    free_memory_suballoc(
        mem.memory, mem.memory_offset, mem.memory_size, mem.slab_index, mem.mapped);
    mem.memory = VK_NULL_HANDLE;
    mem.mapped = nullptr;
  }
  mem.memory_offset = 0;
  mem.memory_size = 0;
  mem.slab_index = -1;
  mem.address = 0;
  mem.is_host_cached = false;
  mem.size = 0;
  mem.alloc_size = 0;
}

bool VulkanDevice::upload_buffer_data(const VulkanMem &dst,
                                      const size_t offset,
                                      const void *src,
                                      const size_t size)
{
  if (size == 0 || !src) {
    return true;
  }
  if (dst.mapped) {
    memcpy(static_cast<uint8_t *>(dst.mapped) + offset, src, size);
    return true;
  }

  VulkanMem staging{};
  if (!create_buffer_with_usage(
          size, VK_BUFFER_USAGE_TRANSFER_SRC_BIT, staging, /*require_host_visible=*/true))
  {
    return false;
  }
  memcpy(staging.mapped, src, size);

  const bool ok = submit_one_shot(
      [&](VkCommandBuffer cmd) {
        VkBufferCopy region{};
        region.srcOffset = 0;
        region.dstOffset = offset;
        region.size = size;
        vkCmdCopyBuffer(cmd, staging.buffer, dst.buffer, 1, &region);

        VkMemoryBarrier barrier{};
        barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        barrier.dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT |
                                VK_ACCESS_ACCELERATION_STRUCTURE_READ_BIT_KHR;
        vkCmdPipelineBarrier(cmd,
                             VK_PIPELINE_STAGE_TRANSFER_BIT,
                             VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT |
                                 VK_PIPELINE_STAGE_ACCELERATION_STRUCTURE_BUILD_BIT_KHR,
                             0,
                             1,
                             &barrier,
                             0,
                             nullptr,
                             0,
                             nullptr);
      },
      "upload_buffer_data");

  destroy_buffer(staging);
  return ok;
}

bool VulkanDevice::download_buffer_data(const VulkanMem &src,
                                        const size_t offset,
                                        void *dst,
                                        const size_t size)
{
  if (size == 0 || !dst) {
    return true;
  }
  /* Direct zero-copy memcpy on HOST_CACHED memory (UMA / Apple Silicon), or for tiny uncached
   * WC readbacks (e.g. 76-byte wavefront queue counters) where a staging DMA submit costs more
   * than reading a few PCIe cachelines directly. Larger uncached ReBAR WC readbacks stage via
   * GPU DMA into HOST_CACHED system RAM to avoid ~23 MB/s uncached PCIe BAR reads. */
  constexpr size_t kUncachedReadbackStagingThreshold = 4096;
  if (src.mapped && (src.is_host_cached || size < kUncachedReadbackStagingThreshold)) {
    memcpy(dst, static_cast<const uint8_t *>(src.mapped) + offset, size);
    return true;
  }

  VulkanMem staging{};
  if (!create_buffer_with_usage(size,
                                VK_BUFFER_USAGE_TRANSFER_DST_BIT,
                                staging,
                                /*require_host_visible=*/true,
                                /*prefer_host_cached=*/true))
  {
    return false;
  }

  const bool ok = submit_one_shot(
      [&](VkCommandBuffer cmd) {
        VkBufferCopy region{};
        region.srcOffset = offset;
        region.dstOffset = 0;
        region.size = size;
        vkCmdCopyBuffer(cmd, src.buffer, staging.buffer, 1, &region);

        VkMemoryBarrier barrier{};
        barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
        vkCmdPipelineBarrier(cmd,
                             VK_PIPELINE_STAGE_TRANSFER_BIT,
                             VK_PIPELINE_STAGE_HOST_BIT,
                             0,
                             1,
                             &barrier,
                             0,
                             nullptr,
                             0,
                             nullptr);
      },
      "download_buffer_data");

  if (ok) {
    memcpy(dst, staging.mapped, size);
  }
  destroy_buffer(staging);
  return ok;
}

bool VulkanDevice::zero_buffer_data(const VulkanMem &dst)
{
  if (dst.mapped) {
    memset(dst.mapped, 0, dst.alloc_size);
    return true;
  }

  return submit_one_shot(
      [&](VkCommandBuffer cmd) {
        vkCmdFillBuffer(cmd, dst.buffer, 0, dst.alloc_size, 0);
      },
      "zero_buffer_data");
}

bool VulkanDevice::find_mem(const device_ptr ptr, VulkanMem &out_mem) const
{
  if (ptr == 0) {
    return false;
  }
  const thread_scoped_lock lock(mem_mutex_);
  auto it = mem_map_.find(ptr);
  if (it == mem_map_.end()) {
    return false;
  }
  out_mem = it->second;
  return true;
}

BVHLayoutMask VulkanDevice::get_bvh_layout_mask(const uint64_t kernel_features) const
{
  if (use_hwrt_) {
    /* Triangle BLASes only for now; fall back cleanly to BVH2 for curves/points/gsplats/motion. */
    const uint64_t hwrt_unsupported = KERNEL_FEATURE_HAIR | KERNEL_FEATURE_POINTCLOUD |
                                      KERNEL_FEATURE_GSPLATS | KERNEL_FEATURE_OBJECT_MOTION;
    if ((kernel_features & hwrt_unsupported) == 0) {
      return BVH_LAYOUT_VULKAN;
    }
  }
  return BVH_LAYOUT_BVH2;
}

bool VulkanDevice::load_kernels(const uint64_t kernel_features)
{
  if (have_error()) {
    return false;
  }
  return kernels_.load(this, kernel_features);
}

void VulkanDevice::get_device_memory_info(size_t &total, size_t &free) const
{
  total = 0;
  for (uint32_t i = 0; i < mem_props_.memoryHeapCount; i++) {
    if (mem_props_.memoryHeaps[i].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT) {
      total = max(total, static_cast<size_t>(mem_props_.memoryHeaps[i].size));
    }
  }
  if (total == 0 && mem_props_.memoryHeapCount > 0) {
    total = static_cast<size_t>(mem_props_.memoryHeaps[0].size);
  }
  const size_t used = stats.mem_used;
  free = (total > used) ? (total - used) : 0;
}

void VulkanDevice::generic_alloc(device_memory &mem)
{
  if (have_error()) {
    return;
  }

  const size_t size = mem.memory_size();
  if (size == 0) {
    mem.device_pointer = 0;
    mem.device_size = 0;
    return;
  }

  VulkanMem vk_mem;
  if (!create_buffer(size, vk_mem)) {
    return;
  }

  {
    const thread_scoped_lock lock(mem_mutex_);
    mem_map_[vk_mem.address] = vk_mem;
  }

  mem.device_pointer = static_cast<device_ptr>(vk_mem.address);
  mem.device_size = size;
  stats.mem_alloc(vk_mem.alloc_size);
}

void VulkanDevice::generic_copy_to(device_memory &mem)
{
  const size_t size = mem.memory_size();
  if (size == 0 || !mem.host_pointer || !mem.device_pointer) {
    return;
  }

  VulkanMem vk_mem;
  if (!find_mem(mem.device_pointer, vk_mem)) {
    set_error(string_printf("Vulkan: generic_copy_to unknown pointer for %s",
                            mem.log_name().c_str()));
    return;
  }

  if (size > vk_mem.alloc_size) {
    generic_free(mem);
    generic_alloc(mem);
    if (!mem.device_pointer || !find_mem(mem.device_pointer, vk_mem)) {
      return;
    }
  }

  upload_buffer_data(vk_mem, 0, mem.host_pointer, size);
}

void VulkanDevice::generic_free(device_memory &mem)
{
  if (!mem.device_pointer) {
    return;
  }

  VulkanMem vk_mem;
  {
    const thread_scoped_lock lock(mem_mutex_);
    auto it = mem_map_.find(mem.device_pointer);
    if (it != mem_map_.end()) {
      vk_mem = it->second;
      mem_map_.erase(it);
    }
  }

  if (vk_mem.buffer != VK_NULL_HANDLE && vk_device_ != VK_NULL_HANDLE) {
    wait_queue_idle();
    stats.mem_free(vk_mem.alloc_size);
    destroy_buffer(vk_mem);
  }

  mem.device_pointer = 0;
  mem.device_size = 0;
}

void VulkanDevice::global_alloc(device_memory &mem)
{
  if (!mem.device_pointer) {
    generic_alloc(mem);
    generic_copy_to(mem);
  }
  const_copy_to(mem.global_name(), &mem.device_pointer, sizeof(mem.device_pointer));
}

void VulkanDevice::mem_alloc(device_memory &mem)
{
  assert(mem.type != MEM_IMAGE_TEXTURE);
  generic_alloc(mem);
  if (mem.type == MEM_GLOBAL && mem.device_pointer) {
    const_copy_to(mem.global_name(), &mem.device_pointer, sizeof(mem.device_pointer));
  }
}

void VulkanDevice::mem_copy_to(device_memory &mem)
{
  if (mem.type == MEM_GLOBAL) {
    if (mem.global_name() && strcmp(mem.global_name(), "svm_nodes") == 0 && mem.host_pointer &&
        mem.data_size > 0)
    {
      analyze_svm_nodes(static_cast<const uint32_t *>(mem.host_pointer), mem.data_size);
    }
    if (!mem.device_pointer) {
      generic_alloc(mem);
    }
    generic_copy_to(mem);
    const_copy_to(mem.global_name(), &mem.device_pointer, sizeof(mem.device_pointer));
  }
  else if (mem.type == MEM_IMAGE_TEXTURE) {
    image_copy_to(static_cast<device_image &>(mem));
  }
  else {
    if (!mem.device_pointer) {
      generic_alloc(mem);
    }
    generic_copy_to(mem);
  }
}

void VulkanDevice::mem_move_to_host(device_memory & /*mem*/)
{
  /* Unified host-coherent memory; no host fallback migration needed. */
}

void VulkanDevice::mem_copy_from(
    device_memory &mem, const size_t y, size_t w, const size_t h, const size_t elem)
{
  if (mem.type == MEM_IMAGE_TEXTURE || !mem.host_pointer) {
    return;
  }

  const size_t size = elem * w * h;
  const size_t offset = elem * y * w;
  if (size == 0) {
    return;
  }

  if (mem.device_pointer) {
    wait_queue_idle();
    VulkanMem vk_mem;
    if (!find_mem(mem.device_pointer, vk_mem)) {
      set_error(string_printf("Vulkan: mem_copy_from unknown pointer for %s",
                              mem.log_name().c_str()));
      return;
    }
    if (offset + size > vk_mem.alloc_size) {
      set_error(string_printf("Vulkan: mem_copy_from out of bounds for %s (%zu + %zu > %zu)",
                              mem.log_name().c_str(),
                              offset,
                              size,
                              vk_mem.alloc_size));
      return;
    }
    download_buffer_data(
        vk_mem, offset, static_cast<char *>(mem.host_pointer) + offset, size);
  }
  else {
    memset(static_cast<char *>(mem.host_pointer) + offset, 0, size);
  }
}

void VulkanDevice::mem_or_from_device(device_memory &mem)
{
  const size_t size = mem.memory_size();
  if (size == 0 || !mem.host_pointer || !mem.device_pointer) {
    return;
  }

  wait_queue_idle();

  VulkanMem vk_mem;
  if (!find_mem(mem.device_pointer, vk_mem)) {
    return;
  }

  uint8_t *dst = static_cast<uint8_t *>(mem.host_pointer);
  constexpr size_t kUncachedReadbackStagingThreshold = 4096;
  if (vk_mem.mapped && (vk_mem.is_host_cached || size < kUncachedReadbackStagingThreshold)) {
    const uint8_t *src = static_cast<const uint8_t *>(vk_mem.mapped);
    for (size_t i = 0; i < size; i++) {
      dst[i] |= src[i];
    }
  }
  else {
    vector<uint8_t> tmp(size);
    if (download_buffer_data(vk_mem, 0, tmp.data(), size)) {
      for (size_t i = 0; i < size; i++) {
        dst[i] |= tmp[i];
      }
    }
  }
}

void VulkanDevice::set_film_convert(const KernelFilmConvert &kfc)
{
  if (!params_mapped_) {
    return;
  }
  static_assert(sizeof(VulkanFilmConvert) == sizeof(KernelFilmConvert));
  const thread_scoped_lock lock(params_mutex_);
  memcpy(&params_mapped_->film_convert, &kfc, sizeof(VulkanFilmConvert));
}

void VulkanDevice::mem_zero(device_memory &mem)
{
  assert(mem.type != MEM_IMAGE_TEXTURE);
  if (!mem.device_pointer) {
    mem_alloc(mem);
  }
  if (!mem.device_pointer) {
    return;
  }

  wait_queue_idle();

  VulkanMem vk_mem;
  if (!find_mem(mem.device_pointer, vk_mem)) {
    return;
  }
  zero_buffer_data(vk_mem);
}

void VulkanDevice::mem_free(device_memory &mem)
{
  if (mem.type == MEM_IMAGE_TEXTURE) {
    image_free(static_cast<device_image &>(mem));
    return;
  }
  if (mem.type == MEM_GLOBAL && mem.global_name()) {
    uint64_t zero = 0;
    const_copy_to(mem.global_name(), &zero, sizeof(zero));
  }
  generic_free(mem);
}

/* --------------------------------------------------------------------
 * Bindless VkImage texture pipeline & image_info synchronization.
 */

bool VulkanDevice::init_samplers_and_transfer()
{
  static const VkSamplerAddressMode addr_modes[4] = {
      VK_SAMPLER_ADDRESS_MODE_REPEAT,          /* EXTENSION_REPEAT */
      VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,   /* EXTENSION_EXTEND */
      VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER, /* EXTENSION_CLIP */
      VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT, /* EXTENSION_MIRROR */
  };

  for (uint32_t filt = 0; filt < 2; filt++) {
    for (uint32_t ext = 0; ext < 4; ext++) {
      VkSamplerCreateInfo s_info{};
      s_info.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
      s_info.magFilter = (filt == 0) ? VK_FILTER_NEAREST : VK_FILTER_LINEAR;
      s_info.minFilter = (filt == 0) ? VK_FILTER_NEAREST : VK_FILTER_LINEAR;
      s_info.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST;
      s_info.addressModeU = addr_modes[ext];
      s_info.addressModeV = addr_modes[ext];
      s_info.addressModeW = addr_modes[ext];
      s_info.borderColor = VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK;
      s_info.unnormalizedCoordinates = VK_FALSE;
      s_info.minLod = 0.0f;
      s_info.maxLod = 0.0f;

      const VkResult res = vkCreateSampler(vk_device_, &s_info, nullptr, &samplers_[filt * 4 + ext]);
      if (res != VK_SUCCESS) {
        set_error(string_printf("Vulkan: vkCreateSampler failed (%s)", vk_result_string(res)));
        return false;
      }
    }
  }

  VkCommandPoolCreateInfo pool_info{};
  pool_info.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
  pool_info.flags = VK_COMMAND_POOL_CREATE_TRANSIENT_BIT |
                    VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
  pool_info.queueFamilyIndex = compute_queue_family_;

  VkResult res = vkCreateCommandPool(vk_device_, &pool_info, nullptr, &transfer_cmd_pool_);
  if (res != VK_SUCCESS) {
    set_error(
        string_printf("Vulkan: vkCreateCommandPool(transfer) failed (%s)", vk_result_string(res)));
    return false;
  }

  VkFenceCreateInfo fence_info{};
  fence_info.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
  res = vkCreateFence(vk_device_, &fence_info, nullptr, &transfer_fence_);
  if (res != VK_SUCCESS) {
    set_error(
        string_printf("Vulkan: vkCreateFence(transfer) failed (%s)", vk_result_string(res)));
    return false;
  }

  return true;
}

void VulkanDevice::destroy_samplers_and_transfer()
{
  if (vk_device_ == VK_NULL_HANDLE) {
    return;
  }

  for (uint32_t i = 0; i < NUM_SAMPLERS; i++) {
    if (samplers_[i] != VK_NULL_HANDLE) {
      vkDestroySampler(vk_device_, samplers_[i], nullptr);
      samplers_[i] = VK_NULL_HANDLE;
    }
  }

  if (transfer_fence_ != VK_NULL_HANDLE) {
    vkDestroyFence(vk_device_, transfer_fence_, nullptr);
    transfer_fence_ = VK_NULL_HANDLE;
  }
  if (transfer_cmd_pool_ != VK_NULL_HANDLE) {
    vkDestroyCommandPool(vk_device_, transfer_cmd_pool_, nullptr);
    transfer_cmd_pool_ = VK_NULL_HANDLE;
  }
}

VkFormat VulkanDevice::image_vk_format(const DataType data_type, const int data_elements)
{
  switch (data_type) {
    case TYPE_UCHAR:
      if (data_elements == 1) {
        return VK_FORMAT_R8_UNORM;
      }
      if (data_elements == 2) {
        return VK_FORMAT_R8G8_UNORM;
      }
      if (data_elements == 4) {
        return VK_FORMAT_R8G8B8A8_UNORM;
      }
      break;
    case TYPE_UINT16:
      if (data_elements == 1) {
        return VK_FORMAT_R16_UNORM;
      }
      if (data_elements == 2) {
        return VK_FORMAT_R16G16_UNORM;
      }
      if (data_elements == 4) {
        return VK_FORMAT_R16G16B16A16_UNORM;
      }
      break;
    case TYPE_UINT:
      if (data_elements == 1) {
        return VK_FORMAT_R32_UINT;
      }
      if (data_elements == 2) {
        return VK_FORMAT_R32G32_UINT;
      }
      if (data_elements == 4) {
        return VK_FORMAT_R32G32B32A32_UINT;
      }
      break;
    case TYPE_INT:
      if (data_elements == 1) {
        return VK_FORMAT_R32_SINT;
      }
      if (data_elements == 2) {
        return VK_FORMAT_R32G32_SINT;
      }
      if (data_elements == 4) {
        return VK_FORMAT_R32G32B32A32_SINT;
      }
      break;
    case TYPE_FLOAT:
      if (data_elements == 1) {
        return VK_FORMAT_R32_SFLOAT;
      }
      if (data_elements == 2) {
        return VK_FORMAT_R32G32_SFLOAT;
      }
      if (data_elements == 4) {
        return VK_FORMAT_R32G32B32A32_SFLOAT;
      }
      break;
    case TYPE_HALF:
      if (data_elements == 1) {
        return VK_FORMAT_R16_SFLOAT;
      }
      if (data_elements == 2) {
        return VK_FORMAT_R16G16_SFLOAT;
      }
      if (data_elements == 4) {
        return VK_FORMAT_R16G16B16A16_SFLOAT;
      }
      break;
    default:
      break;
  }
  return VK_FORMAT_UNDEFINED;
}

bool VulkanDevice::upload_image_2d(VulkanImage &img, const void *src_data, const size_t byte_size)
{
  VulkanMem staging;
  if (!create_buffer_with_usage(
          byte_size, VK_BUFFER_USAGE_TRANSFER_SRC_BIT, staging, /*require_host_visible=*/true))
  {
    return false;
  }
  if (src_data) {
    memcpy(staging.mapped, src_data, byte_size);
  }
  else {
    memset(staging.mapped, 0, byte_size);
  }

  const bool ok = submit_one_shot(
      [&](VkCommandBuffer cmd) {
        VkImageSubresourceRange range{};
        range.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
        range.baseMipLevel = 0;
        range.levelCount = 1;
        range.baseArrayLayer = 0;
        range.layerCount = 1;

        /* Transition UNDEFINED -> TRANSFER_DST_OPTIMAL */
        VkImageMemoryBarrier to_dst{};
        to_dst.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        to_dst.srcAccessMask = 0;
        to_dst.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        to_dst.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED;
        to_dst.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        to_dst.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        to_dst.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        to_dst.image = img.image;
        to_dst.subresourceRange = range;

        vkCmdPipelineBarrier(cmd,
                             VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                             VK_PIPELINE_STAGE_TRANSFER_BIT,
                             0,
                             0,
                             nullptr,
                             0,
                             nullptr,
                             1,
                             &to_dst);

        VkBufferImageCopy region{};
        region.bufferOffset = 0;
        region.bufferRowLength = 0;
        region.bufferImageHeight = 0;
        region.imageSubresource.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
        region.imageSubresource.mipLevel = 0;
        region.imageSubresource.baseArrayLayer = 0;
        region.imageSubresource.layerCount = 1;
        region.imageOffset = {0, 0, 0};
        region.imageExtent = {img.width, img.height, 1};

        vkCmdCopyBufferToImage(
            cmd, staging.buffer, img.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);

        /* Transition TRANSFER_DST_OPTIMAL -> SHADER_READ_ONLY_OPTIMAL */
        VkImageMemoryBarrier to_read{};
        to_read.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
        to_read.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        to_read.dstAccessMask = VK_ACCESS_SHADER_READ_BIT;
        to_read.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        to_read.newLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
        to_read.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        to_read.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
        to_read.image = img.image;
        to_read.subresourceRange = range;

        vkCmdPipelineBarrier(cmd,
                             VK_PIPELINE_STAGE_TRANSFER_BIT,
                             VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                             0,
                             0,
                             nullptr,
                             0,
                             nullptr,
                             1,
                             &to_read);
      },
      "upload_image_2d");

  destroy_buffer(staging);
  return ok;
}

void VulkanDevice::update_image_descriptor_2d(const uint32_t slot,
                                              VkImageView view,
                                              const uint32_t sampler_idx)
{
  if (!support_.has_bindless_textures || slot >= VULKAN_MAX_BINDLESS_IMAGES_2D) {
    return;
  }

  VkDescriptorImageInfo img_info{};
  img_info.sampler = samplers_[min(sampler_idx, NUM_SAMPLERS - 1)];
  img_info.imageView = view;
  img_info.imageLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;

  VkWriteDescriptorSet write{};
  write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
  write.dstSet = params_descriptor_set_;
  write.dstBinding = 2;
  write.dstArrayElement = slot;
  write.descriptorCount = 1;
  write.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
  write.pImageInfo = &img_info;

  /* ImageManager loads images concurrently across TBB threads; Vulkan requires external
   * synchronization on dstSet for vkUpdateDescriptorSets. */
  const thread_scoped_lock lock(descriptor_mutex_);
  vkUpdateDescriptorSets(vk_device_, 1, &write, 0, nullptr);
}

void VulkanDevice::image_info_update(const uint32_t image_info_id, const KernelImageInfo &info)
{
  const thread_scoped_lock lock(image_info_mutex_);
  if (image_info_id >= image_info_host_.size()) {
    const size_t new_size = max(size_t(image_info_id) + 64, image_info_host_.size() * 2);
    image_info_host_.resize(new_size);
  }
  image_info_host_[image_info_id] = info;
  need_image_info_.store(true, std::memory_order_release);
}

bool VulkanDevice::has_pending_image_info() const
{
  return need_image_info_.load(std::memory_order_acquire);
}

bool VulkanDevice::load_image_info()
{
  const thread_scoped_lock lock(image_info_mutex_);
  if (!need_image_info_.load(std::memory_order_relaxed) || image_info_host_.empty()) {
    return false;
  }

  const size_t bytes = image_info_host_.size() * sizeof(KernelImageInfo);
  if (image_info_mem_.buffer == VK_NULL_HANDLE || image_info_mem_.alloc_size < bytes) {
    if (image_info_mem_.buffer != VK_NULL_HANDLE) {
      wait_queue_idle();
      destroy_buffer(image_info_mem_);
    }
    if (!create_buffer(bytes, image_info_mem_, /*require_host_visible=*/true)) {
      return false;
    }
  }

  memcpy(image_info_mem_.mapped, image_info_host_.data(), bytes);
  if (params_mapped_) {
    const thread_scoped_lock p_lock(params_mutex_);
    params_mapped_->arrays.image_info = image_info_mem_.address;
  }
  need_image_info_.store(false, std::memory_order_release);
  return true;
}

void VulkanDevice::image_alloc(device_image &mem)
{
  if (have_error() || mem.memory_size() == 0) {
    return;
  }

  /* 1D linear images and NanoVDB volumes are stored as raw BDA storage buffers. */
  if (mem.data_height == 0 || is_nanovdb_type(mem.info.data_type) ||
      !support_.has_bindless_textures)
  {
    generic_alloc(mem);
    generic_copy_to(mem);

    KernelImageInfo tex_info = mem.info;
    tex_info.data = static_cast<uint64_t>(mem.device_pointer);
    image_info_update(mem.image_info_id, tex_info);
    return;
  }

  if (mem.image_info_id >= VULKAN_MAX_BINDLESS_IMAGES_2D) {
    set_error(string_printf("Vulkan: Bindless 2D image slot %u exceeds limit %u.",
                            mem.image_info_id,
                            VULKAN_MAX_BINDLESS_IMAGES_2D));
    return;
  }

  const VkFormat format = image_vk_format(mem.data_type, mem.data_elements);
  if (format == VK_FORMAT_UNDEFINED) {
    set_error(string_printf("Vulkan: Unsupported image format (type=%d, elements=%d) for %s",
                            static_cast<int>(mem.data_type),
                            mem.data_elements,
                            mem.log_name().c_str()));
    return;
  }

  const uint32_t max_dim = dev_props_.limits.maxImageDimension2D;
  if (mem.data_width > max_dim || mem.data_height > max_dim) {
    set_error(string_printf(
        "Vulkan: Image \"%s\" dimensions (%zux%zu) exceed maxImageDimension2D (%u).",
        mem.log_name().c_str(),
        mem.data_width,
        mem.data_height,
        max_dim));
    return;
  }

  VkFormatProperties fmt_props{};
  vkGetPhysicalDeviceFormatProperties(vk_phys_device_, format, &fmt_props);
  const VkFormatFeatureFlags required_fmt =
      VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT | VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
  if ((fmt_props.optimalTilingFeatures & required_fmt) != required_fmt) {
    set_error(string_printf("Vulkan: Format %d lacks SAMPLED_IMAGE/TRANSFER_DST support for %s",
                            static_cast<int>(format),
                            mem.log_name().c_str()));
    return;
  }

  VulkanImage img{};
  img.format = format;
  img.width = static_cast<uint32_t>(mem.data_width);
  img.height = static_cast<uint32_t>(mem.data_height);
  img.image_info_id = mem.image_info_id;
  img.linear_filter_supported =
      (fmt_props.optimalTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT) != 0;

  VkImageCreateInfo img_info{};
  img_info.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
  img_info.imageType = VK_IMAGE_TYPE_2D;
  img_info.format = format;
  img_info.extent = {img.width, img.height, 1};
  img_info.mipLevels = 1;
  img_info.arrayLayers = 1;
  img_info.samples = VK_SAMPLE_COUNT_1_BIT;
  img_info.tiling = VK_IMAGE_TILING_OPTIMAL;
  img_info.usage = VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT;
  img_info.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
  img_info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;

  VkResult res = vkCreateImage(vk_device_, &img_info, nullptr, &img.image);
  if (res != VK_SUCCESS) {
    set_error(string_printf("Vulkan: vkCreateImage(%ux%u) failed (%s)",
                            img.width,
                            img.height,
                            vk_result_string(res)));
    return;
  }

  VkMemoryRequirements mem_reqs{};
  vkGetImageMemoryRequirements(vk_device_, img.image, &mem_reqs);

  uint32_t mem_type = find_memory_type(mem_reqs.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
  if (mem_type == UINT32_MAX) {
    mem_type = find_memory_type(mem_reqs.memoryTypeBits, 0);
  }
  if (mem_type == UINT32_MAX) {
    vkDestroyImage(vk_device_, img.image, nullptr);
    set_error("Vulkan: Failed to find memory type for VkImage.");
    return;
  }

  void *unused_mapped = nullptr;
  if (!alloc_memory_suballoc(mem_reqs,
                             mem_type,
                             /*need_bda=*/false,
                             /*host_visible=*/false,
                             /*is_image=*/true,
                             img.memory,
                             img.memory_offset,
                             unused_mapped,
                             img.slab_index))
  {
    vkDestroyImage(vk_device_, img.image, nullptr);
    set_error("Vulkan: Failed to allocate memory for VkImage.");
    return;
  }

  res = vkBindImageMemory(vk_device_, img.image, img.memory, img.memory_offset);
  if (res != VK_SUCCESS) {
    vkDestroyImage(vk_device_, img.image, nullptr);
    free_memory_suballoc(
        img.memory, img.memory_offset, mem_reqs.size, img.slab_index, nullptr);
    set_error(string_printf("Vulkan: vkBindImageMemory failed (%s)", vk_result_string(res)));
    return;
  }

  VkImageViewCreateInfo view_info{};
  view_info.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
  view_info.image = img.image;
  view_info.viewType = VK_IMAGE_VIEW_TYPE_2D;
  view_info.format = format;
  if (mem.data_elements == 1) {
    /* Cycles single-channel textures sample as (r, r, r, 1.0) in float4 lookups. */
    view_info.components = {VK_COMPONENT_SWIZZLE_R,
                            VK_COMPONENT_SWIZZLE_R,
                            VK_COMPONENT_SWIZZLE_R,
                            VK_COMPONENT_SWIZZLE_ONE};
  }
  else if (mem.data_elements == 2) {
    view_info.components = {VK_COMPONENT_SWIZZLE_R,
                            VK_COMPONENT_SWIZZLE_G,
                            VK_COMPONENT_SWIZZLE_ZERO,
                            VK_COMPONENT_SWIZZLE_ONE};
  }
  view_info.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
  view_info.subresourceRange.baseMipLevel = 0;
  view_info.subresourceRange.levelCount = 1;
  view_info.subresourceRange.baseArrayLayer = 0;
  view_info.subresourceRange.layerCount = 1;

  res = vkCreateImageView(vk_device_, &view_info, nullptr, &img.view);
  if (res != VK_SUCCESS) {
    vkDestroyImage(vk_device_, img.image, nullptr);
    free_memory_suballoc(
        img.memory, img.memory_offset, mem_reqs.size, img.slab_index, nullptr);
    set_error(string_printf("Vulkan: vkCreateImageView failed (%s)", vk_result_string(res)));
    return;
  }

  /* Always upload & transition layout to SHADER_READ_ONLY_OPTIMAL (zero-fill if host_pointer null). */
  if (!upload_image_2d(img, mem.host_pointer, mem.memory_size())) {
    vkDestroyImageView(vk_device_, img.view, nullptr);
    vkDestroyImage(vk_device_, img.image, nullptr);
    free_memory_suballoc(
        img.memory, img.memory_offset, mem_reqs.size, img.slab_index, nullptr);
    return;
  }

  img.alloc_size = static_cast<size_t>(mem_reqs.size);

  const uint32_t ext_idx = min(uint32_t(mem.info.extension), 3u);
  const uint32_t filt_idx =
      (mem.info.interpolation == INTERPOLATION_CLOSEST || !img.linear_filter_supported) ? 0u : 1u;
  const uint32_t sampler_idx = filt_idx * 4u + ext_idx;
  img.sampler_idx = sampler_idx;

  update_image_descriptor_2d(mem.image_info_id, img.view, sampler_idx);

  const device_ptr handle_key = static_cast<device_ptr>(reinterpret_cast<uintptr_t>(img.image));
  {
    const thread_scoped_lock lock(mem_mutex_);
    image_map_[handle_key] = img;
  }

  mem.device_pointer = handle_key;
  mem.device_size = mem.memory_size();
  stats.mem_alloc(img.alloc_size);

  KernelImageInfo tex_info = mem.info;
  tex_info.data = static_cast<uint64_t>(mem.image_info_id) |
                  (static_cast<uint64_t>(sampler_idx) << 32);
  image_info_update(mem.image_info_id, tex_info);

  LOG_DEBUG << "Vulkan: Allocated 2D bindless image \"" << mem.log_name() << "\" (" << img.width
            << "x" << img.height << ", slot=" << mem.image_info_id << ", sampler=" << sampler_idx
            << ").";
}

void VulkanDevice::image_copy_to(device_image &mem)
{
  if (!mem.device_pointer) {
    image_alloc(mem);
    return;
  }

  if (mem.data_height == 0 || is_nanovdb_type(mem.info.data_type) ||
      !support_.has_bindless_textures)
  {
    generic_copy_to(mem);
    KernelImageInfo tex_info = mem.info;
    tex_info.data = static_cast<uint64_t>(mem.device_pointer);
    image_info_update(mem.image_info_id, tex_info);
    return;
  }

  if (!mem.host_pointer || mem.memory_size() == 0) {
    return;
  }

  VulkanImage img{};
  {
    const thread_scoped_lock lock(mem_mutex_);
    auto it = image_map_.find(mem.device_pointer);
    if (it == image_map_.end()) {
      return;
    }
    img = it->second;
  }

  const VkFormat desired_format = image_vk_format(mem.data_type, mem.data_elements);
  if (img.width != static_cast<uint32_t>(mem.data_width) ||
      img.height != static_cast<uint32_t>(mem.data_height) || img.format != desired_format)
  {
    image_free(mem);
    image_alloc(mem);
    return;
  }

  upload_image_2d(img, mem.host_pointer, mem.memory_size());

  const uint32_t ext_idx = min(uint32_t(mem.info.extension), 3u);
  const uint32_t filt_idx =
      (mem.info.interpolation == INTERPOLATION_CLOSEST || !img.linear_filter_supported) ? 0u : 1u;
  const uint32_t sampler_idx = filt_idx * 4u + ext_idx;

  if (sampler_idx != img.sampler_idx || mem.image_info_id != img.image_info_id) {
    update_image_descriptor_2d(mem.image_info_id, img.view, sampler_idx);
    {
      const thread_scoped_lock lock(mem_mutex_);
      auto it = image_map_.find(mem.device_pointer);
      if (it != image_map_.end()) {
        it->second.sampler_idx = sampler_idx;
        it->second.image_info_id = mem.image_info_id;
      }
    }
  }

  KernelImageInfo tex_info = mem.info;
  tex_info.data = static_cast<uint64_t>(mem.image_info_id) |
                  (static_cast<uint64_t>(sampler_idx) << 32);
  image_info_update(mem.image_info_id, tex_info);
}

void VulkanDevice::image_free(device_image &mem)
{
  /* Clear KernelImageInfo slot on host. */
  {
    const thread_scoped_lock lock(image_info_mutex_);
    if (mem.image_info_id < image_info_host_.size()) {
      image_info_host_[mem.image_info_id] = KernelImageInfo();
      need_image_info_.store(true, std::memory_order_release);
    }
  }

  if (!mem.device_pointer) {
    return;
  }

  if (mem.data_height == 0 || is_nanovdb_type(mem.info.data_type) ||
      !support_.has_bindless_textures)
  {
    generic_free(mem);
    return;
  }

  VulkanImage img{};
  bool is_vk_image = false;
  {
    const thread_scoped_lock lock(mem_mutex_);
    auto it = image_map_.find(mem.device_pointer);
    if (it != image_map_.end()) {
      img = it->second;
      image_map_.erase(it);
      is_vk_image = true;
    }
  }

  if (!is_vk_image) {
    generic_free(mem);
    return;
  }

  if (vk_device_ != VK_NULL_HANDLE) {
    wait_queue_idle();
    stats.mem_free(img.alloc_size);
    if (img.view != VK_NULL_HANDLE) {
      vkDestroyImageView(vk_device_, img.view, nullptr);
    }
    if (img.image != VK_NULL_HANDLE) {
      vkDestroyImage(vk_device_, img.image, nullptr);
    }
    if (img.memory != VK_NULL_HANDLE) {
      free_memory_suballoc(
          img.memory, img.memory_offset, img.alloc_size, img.slab_index, nullptr);
    }
  }

  mem.device_pointer = 0;
  mem.device_size = 0;
}

void VulkanDevice::unpack_kernel_data(const KernelData &kd)
{
  bool hwrt_active = false;
  {
    const thread_scoped_lock bvh_lock(bvh_mutex_);
    hwrt_active = (use_hwrt_ && active_tlas_ != VK_NULL_HANDLE);
  }

  const thread_scoped_lock lock(params_mutex_);
  VulkanKernelData &dst = params_mapped_->data;
  memset(&dst, 0, sizeof(dst));

  dst.kernel_features = kd.kernel_features;
  dst.max_closures = kd.max_closures;
  dst.max_shaders = kd.max_shaders;
  dst.filter_table_offset = kd.tables.filter_table_offset;

  /* Camera */
  dst.cam.type = kd.cam.type;
  dst.cam.width = kd.cam.width;
  dst.cam.height = kd.cam.height;
  dst.cam.nearclip = kd.cam.nearclip;
  dst.cam.cliplength = kd.cam.cliplength;
  dst.cam.aperturesize = kd.cam.aperturesize;
  dst.cam.focaldistance = kd.cam.focaldistance;
  dst.cam.blades = kd.cam.blades;
  dst.cam.bladesrotation = kd.cam.bladesrotation;
  dst.cam.inv_aperture_ratio = kd.cam.inv_aperture_ratio;
  dst.cam.shuttertime = kd.cam.shuttertime;
  dst.cam.differential_scale = kd.cam.differential_scale;
  dst.cam.sensorwidth = kd.cam.sensorwidth;
  dst.cam.sensorheight = kd.cam.sensorheight;
  dst.cam.is_inside_volume = kd.cam.is_inside_volume;

  memcpy(dst.cam.cameratoworld, &kd.cam.cameratoworld, sizeof(dst.cam.cameratoworld));
  memcpy(dst.cam.worldtocamera, &kd.cam.worldtocamera, sizeof(dst.cam.worldtocamera));
  memcpy(dst.cam.rastertocamera, &kd.cam.rastertocamera, sizeof(dst.cam.rastertocamera));
  memcpy(dst.cam.rastertoworld, &kd.cam.rastertoworld, sizeof(dst.cam.rastertoworld));
  memcpy(dst.cam.worldtoraster, &kd.cam.worldtoraster, sizeof(dst.cam.worldtoraster));
  memcpy(dst.cam.screentoworld, &kd.cam.screentoworld, sizeof(dst.cam.screentoworld));
  memcpy(dst.cam.dx, &kd.cam.dx, sizeof(dst.cam.dx));
  memcpy(dst.cam.dy, &kd.cam.dy, sizeof(dst.cam.dy));

  /* BVH */
  dst.bvh.root = kd.bvh.root;
  dst.bvh.have_motion = kd.bvh.have_motion;
  dst.bvh.have_curves = kd.bvh.have_curves;
  dst.bvh.have_points = kd.bvh.have_points;
  dst.bvh.have_volumes = kd.bvh.have_volumes;
  dst.bvh.bvh_layout = kd.bvh.bvh_layout;
  dst.bvh.use_bvh_steps = kd.bvh.use_bvh_steps;

  /* Background */
  dst.background.surface_shader = kd.background.surface_shader;
  dst.background.volume_shader = kd.background.volume_shader;
  dst.background.transparent = kd.background.transparent;
  dst.background.transparent_roughness_squared_threshold =
      kd.background.transparent_roughness_squared_threshold;
  dst.background.use_mis = kd.background.use_mis;
  dst.background.map_res_x = kd.background.map_res_x;
  dst.background.map_res_y = kd.background.map_res_y;
  dst.background.map_weight = kd.background.map_weight;
  dst.background.sun_weight = kd.background.sun_weight;
  dst.background.portal_weight = kd.background.portal_weight;
  dst.background.lightgroup = kd.background.lightgroup;
  dst.background.object_index = kd.background.object_index;
  memcpy(dst.background.sun, &kd.background.sun, sizeof(dst.background.sun));

  /* Film */
  dst.film.pass_flag = kd.film.pass_flag;
  dst.film.light_pass_flag = kd.film.light_pass_flag;
  dst.film.pass_stride = kd.film.pass_stride;
  dst.film.pass_combined = kd.film.pass_combined;
  dst.film.pass_sample_count = kd.film.pass_sample_count;
  dst.film.pass_adaptive_aux_buffer = kd.film.pass_adaptive_aux_buffer;
  dst.film.pass_depth = kd.film.pass_depth;
  dst.film.pass_normal = kd.film.pass_normal;
  dst.film.pass_position = kd.film.pass_position;
  dst.film.pass_uv = kd.film.pass_uv;
  dst.film.pass_diffuse_color = kd.film.pass_diffuse_color;
  dst.film.pass_emission = kd.film.pass_emission;
  dst.film.pass_background = kd.film.pass_background;
  dst.film.exposure = kd.film.exposure;
  dst.film.pass_alpha_threshold = kd.film.pass_alpha_threshold;
  dst.film.is_rec709 = kd.film.is_rec709;
  memcpy(dst.film.xyz_to_r, &kd.film.xyz_to_r, sizeof(dst.film.xyz_to_r));
  memcpy(dst.film.xyz_to_g, &kd.film.xyz_to_g, sizeof(dst.film.xyz_to_g));
  memcpy(dst.film.xyz_to_b, &kd.film.xyz_to_b, sizeof(dst.film.xyz_to_b));
  memcpy(dst.film.rgb_to_y, &kd.film.rgb_to_y, sizeof(dst.film.rgb_to_y));

  /* Integrator */
  dst.integrator.use_direct_light = kd.integrator.use_direct_light;
  dst.integrator.use_light_mis = kd.integrator.use_light_mis;
  dst.integrator.use_light_tree = kd.integrator.use_light_tree;
  dst.integrator.num_lights = kd.integrator.num_lights;
  dst.integrator.num_distant_lights = kd.integrator.num_distant_lights;
  dst.integrator.num_background_lights = kd.integrator.num_background_lights;
  dst.integrator.num_distribution = kd.integrator.num_distribution;
  dst.integrator.distribution_pdf_triangles = kd.integrator.distribution_pdf_triangles;
  dst.integrator.distribution_pdf_lights = kd.integrator.distribution_pdf_lights;
  dst.integrator.light_inv_rr_threshold = kd.integrator.light_inv_rr_threshold;
  dst.integrator.min_bounce = kd.integrator.min_bounce;
  dst.integrator.max_bounce = kd.integrator.max_bounce;
  dst.integrator.max_diffuse_bounce = kd.integrator.max_diffuse_bounce;
  dst.integrator.max_glossy_bounce = kd.integrator.max_glossy_bounce;
  dst.integrator.max_transmission_bounce = kd.integrator.max_transmission_bounce;
  dst.integrator.max_volume_bounce = kd.integrator.max_volume_bounce;
  dst.integrator.transparent_min_bounce = kd.integrator.transparent_min_bounce;
  dst.integrator.transparent_max_bounce = kd.integrator.transparent_max_bounce;
  dst.integrator.transparent_shadows = kd.integrator.transparent_shadows;
  dst.integrator.caustics_reflective = kd.integrator.caustics_reflective;
  dst.integrator.caustics_refractive = kd.integrator.caustics_refractive;
  dst.integrator.filter_glossy = kd.integrator.filter_glossy;
  dst.integrator.seed = kd.integrator.seed;
  dst.integrator.sample_clamp_direct = kd.integrator.sample_clamp_direct;
  dst.integrator.sample_clamp_indirect = kd.integrator.sample_clamp_indirect;
  dst.integrator.sampling_pattern = kd.integrator.sampling_pattern;
  dst.integrator.scrambling_distance = kd.integrator.scrambling_distance;
  dst.integrator.tabulated_sobol_sequence_size = kd.integrator.tabulated_sobol_sequence_size;
  dst.integrator.sobol_index_mask = kd.integrator.sobol_index_mask;
  dst.integrator.filter_closures = kd.integrator.filter_closures;
  dst.integrator.pixel_jitter_x = kd.integrator.pixel_jitter.x;
  dst.integrator.pixel_jitter_y = kd.integrator.pixel_jitter.y;

  /* Wave 4+ extended KernelData fields (append-only block at offset 2144). */
  VulkanKernelDataExt &ext = params_mapped_->data_ext;
  memset(&ext, 0, sizeof(ext));

  /* KernelTables */
  ext.tables.filter_table_offset = kd.tables.filter_table_offset;
  ext.tables.ggx_E = kd.tables.ggx_E;
  ext.tables.ggx_Eavg = kd.tables.ggx_Eavg;
  ext.tables.ggx_glass_E = kd.tables.ggx_glass_E;
  ext.tables.ggx_glass_Eavg = kd.tables.ggx_glass_Eavg;
  ext.tables.ggx_glass_inv_E = kd.tables.ggx_glass_inv_E;
  ext.tables.ggx_glass_inv_Eavg = kd.tables.ggx_glass_inv_Eavg;
  ext.tables.sheen_ltc = kd.tables.sheen_ltc;
  ext.tables.ggx_gen_schlick_ior_s = kd.tables.ggx_gen_schlick_ior_s;
  ext.tables.ggx_gen_schlick_s = kd.tables.ggx_gen_schlick_s;
  ext.tables.thin_film_table = kd.tables.thin_film_table;

  /* CameraExt */
  ext.cam.use_dof_or_motion_blur = kd.cam.use_dof_or_motion_blur;
  ext.cam.num_motion_steps = kd.cam.num_motion_steps;
  ext.cam.have_perspective_motion = kd.cam.have_perspective_motion;
  ext.cam.shutter_table_offset = kd.cam.shutter_table_offset;
  ext.cam.panorama_type = kd.cam.panorama_type;
  ext.cam.rolling_shutter_type = kd.cam.rolling_shutter_type;
  ext.cam.motion_position = kd.cam.motion_position;
  ext.cam.fisheye_fov = kd.cam.fisheye_fov;
  ext.cam.fisheye_lens = kd.cam.fisheye_lens;
  ext.cam.fisheye_lens_polynomial_bias = kd.cam.fisheye_lens_polynomial_bias;
  ext.cam.rolling_shutter_duration = kd.cam.rolling_shutter_duration;
  memcpy(ext.cam.equirectangular_range, &kd.cam.equirectangular_range, sizeof(ext.cam.equirectangular_range));
  memcpy(ext.cam.fisheye_lens_polynomial_coefficients,
         &kd.cam.fisheye_lens_polynomial_coefficients,
         sizeof(ext.cam.fisheye_lens_polynomial_coefficients));
  memcpy(ext.cam.central_cylindrical_range,
         &kd.cam.central_cylindrical_range,
         sizeof(ext.cam.central_cylindrical_range));
  ext.cam.interocular_offset = kd.cam.interocular_offset;
  ext.cam.convergence_distance = kd.cam.convergence_distance;
  ext.cam.pole_merge_angle_from = kd.cam.pole_merge_angle_from;
  ext.cam.pole_merge_angle_to = kd.cam.pole_merge_angle_to;
  memcpy(ext.cam.ndctoworld, &kd.cam.ndctoworld, sizeof(ext.cam.ndctoworld));
  memcpy(ext.cam.worldtoscreen, &kd.cam.worldtoscreen, sizeof(ext.cam.worldtoscreen));
  memcpy(ext.cam.worldtondc, &kd.cam.worldtondc, sizeof(ext.cam.worldtondc));
  memcpy(ext.cam.perspective_pre, &kd.cam.perspective_pre, sizeof(ext.cam.perspective_pre));
  memcpy(ext.cam.perspective_post, &kd.cam.perspective_post, sizeof(ext.cam.perspective_post));

  /* IntegratorExt */
  ext.integrator.ao_bounces = kd.integrator.ao_bounces;
  ext.integrator.ao_bounces_distance = kd.integrator.ao_bounces_distance;
  ext.integrator.ao_bounces_factor = kd.integrator.ao_bounces_factor;
  ext.integrator.ao_additive_factor = kd.integrator.ao_additive_factor;
  ext.integrator.differential_widen_scale = kd.integrator.differential_widen_scale;
  ext.integrator.use_caustics = kd.integrator.use_caustics;
  ext.integrator.blue_noise_sequence_length = kd.integrator.blue_noise_sequence_length;
  ext.integrator.use_volumes = kd.integrator.use_volumes;
  ext.integrator.volume_ray_marching = kd.integrator.volume_ray_marching;
  ext.integrator.volume_max_steps = kd.integrator.volume_max_steps;
  ext.integrator.has_shadow_catcher = kd.integrator.has_shadow_catcher;
  ext.integrator.direct_light_sampling_type = kd.integrator.direct_light_sampling_type;
  ext.integrator.background_map_dD = kd.background.map_dD;
  ext.integrator.bvh_curve_subdivisions = kd.bvh.curve_subdivisions;
  ext.integrator.bvh_use_hwrt = hwrt_active ? 1u : 0u;
  ext.integrator.volume_stack_size = kd.volume_stack_size;

  /* FilmExt */
  memcpy(ext.film.rec709_to_r, &kd.film.rec709_to_r, sizeof(ext.film.rec709_to_r));
  memcpy(ext.film.rec709_to_g, &kd.film.rec709_to_g, sizeof(ext.film.rec709_to_g));
  memcpy(ext.film.rec709_to_b, &kd.film.rec709_to_b, sizeof(ext.film.rec709_to_b));
  memcpy(ext.film.white_xyz, &kd.film.white_xyz, sizeof(ext.film.white_xyz));
  ext.film.pass_roughness = kd.film.pass_roughness;
  ext.film.pass_motion = kd.film.pass_motion;
  ext.film.pass_motion_weight = kd.film.pass_motion_weight;
  ext.film.pass_object_id = kd.film.pass_object_id;
  ext.film.pass_material_id = kd.film.pass_material_id;
  ext.film.pass_glossy_color = kd.film.pass_glossy_color;
  ext.film.pass_transmission_color = kd.film.pass_transmission_color;
  ext.film.pass_diffuse_direct = kd.film.pass_diffuse_direct;
  ext.film.pass_diffuse_indirect = kd.film.pass_diffuse_indirect;
  ext.film.pass_glossy_direct = kd.film.pass_glossy_direct;
  ext.film.pass_glossy_indirect = kd.film.pass_glossy_indirect;
  ext.film.pass_transmission_direct = kd.film.pass_transmission_direct;
  ext.film.pass_transmission_indirect = kd.film.pass_transmission_indirect;
  ext.film.pass_volume_direct = kd.film.pass_volume_direct;
  ext.film.pass_volume_indirect = kd.film.pass_volume_indirect;
  ext.film.pass_volume_scatter = kd.film.pass_volume_scatter;
  ext.film.pass_volume_transmit = kd.film.pass_volume_transmit;
  ext.film.pass_volume_majorant = kd.film.pass_volume_majorant;
  ext.film.pass_volume_majorant_sample_count = kd.film.pass_volume_majorant_sample_count;
  ext.film.pass_ao = kd.film.pass_ao;
  ext.film.pass_mist = kd.film.pass_mist;
  ext.film.mist_start = kd.film.mist_start;
  ext.film.mist_inv_depth = kd.film.mist_inv_depth;
  ext.film.mist_falloff = kd.film.mist_falloff;
  ext.film.pass_aov_color = kd.film.pass_aov_color;
  ext.film.pass_aov_value = kd.film.pass_aov_value;
  ext.film.pass_lightgroup = kd.film.pass_lightgroup;
  ext.film.pass_shadow_catcher = kd.film.pass_shadow_catcher;
  ext.film.pass_shadow_catcher_sample_count = kd.film.pass_shadow_catcher_sample_count;
  ext.film.pass_shadow_catcher_matte = kd.film.pass_shadow_catcher_matte;
  ext.film.pass_denoising_albedo = kd.film.pass_denoising_albedo;
  ext.film.pass_denoising_normal = kd.film.pass_denoising_normal;
  ext.film.pass_denoising_roughness = kd.film.pass_denoising_roughness;
  ext.film.pass_denoising_depth = kd.film.pass_denoising_depth;
  ext.film.pass_cryptomatte = kd.film.pass_cryptomatte;
  ext.film.cryptomatte_passes = kd.film.cryptomatte_passes;
  ext.film.cryptomatte_depth = kd.film.cryptomatte_depth;
  ext.film.denoising_pass_flag = kd.film.denoising_pass_flag;
  ext.film.use_approximate_shadow_catcher = kd.film.use_approximate_shadow_catcher;

  /* SceneExt */
  ext.scene.scene_time = kd.scene_time.time;
  ext.scene.scene_frame = kd.scene_time.frame;
  ext.scene.bake_use = kd.bake.use;
  ext.scene.bake_object_index = kd.bake.object_index;
  ext.scene.bake_tri_offset = kd.bake.tri_offset;
  ext.scene.bake_use_camera = kd.bake.use_camera;
  ext.scene.image_mip_bias = kd.image.mip_bias;
  for (uint32_t i = 0; i < VULKAN_LIGHT_LINK_SET_MAX; i++) {
    ext.scene.light_link_sets[i] = kd.light_link_sets[i].light_tree_root;
  }

  /* Appended volume guiding denoised pass offsets. */
  params_mapped_->pass_volume_scatter_denoised = kd.film.pass_volume_scatter_denoised;
  params_mapped_->pass_volume_transmit_denoised = kd.film.pass_volume_transmit_denoised;

  /* Derive scene SVM feature bitmask & max_closures for VkSpecializationInfo. */
  const KernelSVMUsage &u = kd.svm_usage;
  uint32_t svm_features = 0;
  if (u.NODE_CLOSURE_BSDF || u.NODE_PRINCIPLED_VOLUME) {
    svm_features |= VULKAN_SVM_FEATURE_PRINCIPLED;
  }
  if (u.NODE_TEX_NOISE || u.NODE_TEX_VORONOI || u.NODE_TEX_WAVE || u.NODE_TEX_MAGIC ||
      u.NODE_TEX_BRICK || u.NODE_TEX_CHECKER || u.NODE_TEX_GRADIENT || u.NODE_TEX_WHITE_NOISE ||
      u.NODE_TEX_GABOR)
  {
    svm_features |= VULKAN_SVM_FEATURE_NOISE_PROCEDURAL;
  }
  if (u.NODE_TEX_SKY) {
    svm_features |= VULKAN_SVM_FEATURE_SKY;
  }
  if (u.NODE_TEX_IMAGE || u.NODE_TEX_IMAGE_DERIVATIVE || u.NODE_TEX_IMAGE_BOX ||
      u.NODE_TEX_IMAGE_BOX_DERIVATIVE || u.NODE_TEX_ENVIRONMENT ||
      u.NODE_TEX_ENVIRONMENT_DERIVATIVE || u.NODE_IES)
  {
    svm_features |= VULKAN_SVM_FEATURE_IMAGE_TEX;
  }
  if ((kd.kernel_features & KERNEL_FEATURE_VOLUME) != 0 || u.NODE_CLOSURE_VOLUME ||
      u.NODE_VOLUME_COEFFICIENTS || u.NODE_PRINCIPLED_VOLUME)
  {
    svm_features |= VULKAN_SVM_FEATURE_VOLUME;
  }
  if (u.NODE_SET_BUMP || u.NODE_ENTER_BUMP_EVAL || u.NODE_LEAVE_BUMP_EVAL || u.NODE_NORMAL_MAP ||
      u.NODE_CLOSURE_SET_NORMAL || u.NODE_TANGENT || u.NODE_TANGENT_DERIVATIVE || u.NODE_BEVEL)
  {
    svm_features |= VULKAN_SVM_FEATURE_BUMP;
  }
  if ((kd.kernel_features & KERNEL_FEATURE_SUBSURFACE) != 0) {
    svm_features |= VULKAN_SVM_FEATURE_SSS;
  }
  if ((kd.kernel_features & KERNEL_FEATURE_TRANSPARENT) != 0 || u.NODE_CLOSURE_HOLDOUT) {
    svm_features |= VULKAN_SVM_FEATURE_TRANSPARENT;
  }
  if ((kd.kernel_features & (KERNEL_FEATURE_NODE_BSDF | KERNEL_FEATURE_HAIR)) != 0 ||
      u.NODE_CLOSURE_BSDF)
  {
    svm_features |= VULKAN_SVM_FEATURE_GLOSSY_GLASS;
  }

  const uint32_t spec_max_closures = (kd.max_closures <= 4) ? 4u : 8u;
  kernels_.set_spec_from_kernel_data(svm_features, spec_max_closures);
}

void VulkanDevice::analyze_svm_nodes(const uint32_t *nodes, const size_t num_uints)
{
  uint32_t max_slot_end = 0;
  bool has_principled = false;
  bool has_glossy_glass = false;
  bool scan_ok = true;

  auto record_slot = [&](const SVMStackOffset off, const uint32_t width) {
    if (off != SVM_STACK_INVALID) {
      max_slot_end = max(max_slot_end, uint32_t(off) + width);
    }
  };

  size_t off = 0;
  while (off < num_uints) {
    const uint32_t node_type = nodes[off++];

    auto read_node = [&]<typename T>(T &out) -> bool {
      constexpr size_t words = sizeof(T) / sizeof(uint32_t);
      if (off + words > num_uints) {
        scan_ok = false;
        return false;
      }
      memcpy(&out, nodes + off, sizeof(T));
      off += words;
      return true;
    };

    switch (node_type) {
      case NODE_END:
      case NODE_AOV_START:
      case NODE_NONE:
      case NODE_PAD1:
        break;
      case NODE_SHADER_JUMP: {
        SVMNodeShaderJump n{};
        if (!read_node(n)) {
          break;
        }
        break;
      }
      case NODE_CLOSURE_BSDF: {
        SVMNodeClosureBsdf bsdf{};
        if (!read_node(bsdf)) {
          break;
        }
        record_slot(bsdf.mix_weight_offset, 1);
        size_t extra_words = 0;
        switch (bsdf.closure_type) {
          case CLOSURE_BSDF_PRINCIPLED_ID:
            has_principled = true;
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodePrincipledBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_HAIR_CHIANG_ID:
          case CLOSURE_BSDF_HAIR_HUANG_ID:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodePrincipledHairBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_PHYSICAL_CONDUCTOR:
          case CLOSURE_BSDF_F82_CONDUCTOR:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodeMetallicBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_DIFFUSE_ID:
          case CLOSURE_BSDF_OREN_NAYAR_ID:
          case CLOSURE_BSDF_BURLEY_ID:
            extra_words = sizeof(SVMNodeDiffuseBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_SHEEN_ID:
          case CLOSURE_BSDF_ASHIKHMIN_VELVET_ID:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodeSimpleBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_TRANSLUCENT_ID:
          case CLOSURE_BSDF_TRANSPARENT_ID:
            extra_words = sizeof(SVMNodeSimpleBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_RAY_PORTAL_ID:
            extra_words = sizeof(SVMNodeRayPortalBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_MICROFACET_GGX_ID:
          case CLOSURE_BSDF_MICROFACET_BECKMANN_ID:
          case CLOSURE_BSDF_ASHIKHMIN_SHIRLEY_ID:
          case CLOSURE_BSDF_MICROFACET_MULTI_GGX_ID:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodeGlossyBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_MICROFACET_GGX_REFRACTION_ID:
          case CLOSURE_BSDF_MICROFACET_BECKMANN_REFRACTION_ID:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodeRefractionBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_MICROFACET_GGX_GLASS_ID:
          case CLOSURE_BSDF_MICROFACET_BECKMANN_GLASS_ID:
          case CLOSURE_BSDF_MICROFACET_MULTI_GGX_GLASS_ID:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodeGlassBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_GLOSSY_TOON_ID:
          case CLOSURE_BSDF_DIFFUSE_TOON_ID:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodeToonBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSDF_HAIR_REFLECTION_ID:
          case CLOSURE_BSDF_HAIR_TRANSMISSION_ID:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodeHairBsdfData) / sizeof(uint32_t);
            break;
          case CLOSURE_BSSRDF_BURLEY_ID:
          case CLOSURE_BSSRDF_RANDOM_WALK_ID:
          case CLOSURE_BSSRDF_RANDOM_WALK_LEGACY_ID:
          case CLOSURE_BSSRDF_RANDOM_WALK_SKIN_ID:
            extra_words = sizeof(SVMNodeBssrdfData) / sizeof(uint32_t);
            break;
          default:
            has_glossy_glass = true;
            extra_words = sizeof(SVMNodeSimpleBsdfData) / sizeof(uint32_t);
            break;
        }
        if (off + extra_words > num_uints) {
          scan_ok = false;
          break;
        }
        off += extra_words;
        break;
      }
      case NODE_CLOSURE_EMISSION: {
        SVMNodeClosureEmission n{};
        if (read_node(n)) {
          record_slot(n.mix_weight_offset, 1);
        }
        break;
      }
      case NODE_CLOSURE_BACKGROUND: {
        SVMNodeClosureBackground n{};
        if (read_node(n)) {
          record_slot(n.mix_weight_offset, 1);
        }
        break;
      }
      case NODE_CLOSURE_SET_WEIGHT: {
        SVMNodeClosureSetWeight n{};
        read_node(n);
        break;
      }
      case NODE_CLOSURE_WEIGHT: {
        SVMNodeClosureWeight n{};
        if (read_node(n)) {
          record_slot(n.weight_offset, 3);
        }
        break;
      }
      case NODE_EMISSION_WEIGHT: {
        SVMNodeEmissionWeight n{};
        read_node(n);
        break;
      }
      case NODE_MIX_CLOSURE: {
        SVMNodeMixClosure n{};
        if (read_node(n)) {
          record_slot(n.in_weight_offset, 1);
          record_slot(n.weight1_offset, 1);
          record_slot(n.weight2_offset, 1);
        }
        break;
      }
      case NODE_JUMP_IF_ZERO: {
        SVMNodeJumpIfZero n{};
        if (read_node(n)) {
          record_slot(n.stack_offset, 1);
        }
        break;
      }
      case NODE_JUMP_IF_ONE: {
        SVMNodeJumpIfOne n{};
        if (read_node(n)) {
          record_slot(n.stack_offset, 1);
        }
        break;
      }
      case NODE_GEOMETRY:
      case NODE_GEOMETRY_DERIVATIVE: {
        SVMNodeGeometry n{};
        if (read_node(n)) {
          record_slot(n.out_offset, (node_type == NODE_GEOMETRY_DERIVATIVE) ? 9 : 3);
        }
        break;
      }
      case NODE_CONVERT:
      case NODE_CONVERT_DERIVATIVE: {
        SVMNodeConvert n{};
        if (read_node(n)) {
          const uint32_t w = (node_type == NODE_CONVERT_DERIVATIVE) ? 9 : 3;
          record_slot(n.from_offset, w);
          record_slot(n.to_offset, w);
        }
        break;
      }
      case NODE_TEX_COORD:
      case NODE_TEX_COORD_DERIVATIVE: {
        SVMNodeTexCoord n{};
        if (read_node(n)) {
          record_slot(n.out_offset, (node_type == NODE_TEX_COORD_DERIVATIVE) ? 9 : 3);
          if (n.texco_type == NODE_TEXCO_OBJECT_WITH_TRANSFORM) {
            constexpr size_t tfm_words = sizeof(PackedTransform) / sizeof(uint32_t);
            if (off + tfm_words > num_uints) {
              scan_ok = false;
            }
            else {
              off += tfm_words;
            }
          }
        }
        break;
      }
      case NODE_VALUE_F:
      case NODE_VALUE_F_DERIVATIVE: {
        SVMNodeValueF n{};
        if (read_node(n)) {
          record_slot(n.out_offset, (node_type == NODE_VALUE_F_DERIVATIVE) ? 3 : 1);
        }
        break;
      }
      case NODE_VALUE_V:
      case NODE_VALUE_V_DERIVATIVE: {
        SVMNodeValueV n{};
        if (read_node(n)) {
          record_slot(n.out_offset, (node_type == NODE_VALUE_V_DERIVATIVE) ? 9 : 3);
        }
        break;
      }
      case NODE_ATTR:
      case NODE_ATTR_DERIVATIVE: {
        SVMNodeAttr n{};
        if (read_node(n)) {
          record_slot(n.out_offset, (node_type == NODE_ATTR_DERIVATIVE) ? 9 : 3);
        }
        break;
      }
      case NODE_SET_DISPLACEMENT: {
        SVMNodeSetDisplacement n{};
        if (read_node(n)) {
          record_slot(n.fac_offset, 3);
        }
        break;
      }
      case NODE_DISPLACEMENT: {
        SVMNodeDisplacement n{};
        if (read_node(n)) {
          record_slot(n.normal_offset, 3);
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_VECTOR_DISPLACEMENT: {
        SVMNodeVectorDisplacement n{};
        if (read_node(n)) {
          record_slot(n.displacement_offset, 3);
        }
        break;
      }
      case NODE_TEX_IMAGE:
      case NODE_TEX_IMAGE_DERIVATIVE: {
        SVMNodeTexImage n{};
        if (read_node(n)) {
          const uint32_t w = (node_type == NODE_TEX_IMAGE_DERIVATIVE) ? 9 : 3;
          record_slot(n.co, w);
          record_slot(n.out_offset, 3);
          record_slot(n.alpha_offset, 1);
        }
        break;
      }
      case NODE_TEX_IMAGE_BOX:
      case NODE_TEX_IMAGE_BOX_DERIVATIVE: {
        SVMNodeTexImageBox n{};
        if (read_node(n)) {
          const uint32_t w = (node_type == NODE_TEX_IMAGE_BOX_DERIVATIVE) ? 9 : 3;
          record_slot(n.co, w);
          record_slot(n.out_offset, 3);
          record_slot(n.alpha_offset, 1);
        }
        break;
      }
      case NODE_TEX_NOISE: {
        SVMNodeTexNoise n{};
        if (read_node(n)) {
          record_slot(n.vector, 3);
          record_slot(n.value_offset, 1);
          record_slot(n.color_offset, 3);
        }
        break;
      }
      case NODE_SET_BUMP: {
        SVMNodeSetBump n{};
        if (read_node(n)) {
          record_slot(n.normal_offset, 3);
          record_slot(n.center_offset, 1);
          record_slot(n.dx_offset, 1);
          record_slot(n.dy_offset, 1);
          record_slot(n.out_offset, 3);
          record_slot(n.bump_state_offset, 16);
        }
        break;
      }
      case NODE_CLOSURE_SET_NORMAL: {
        SVMNodeClosureSetNormal n{};
        if (read_node(n)) {
          record_slot(n.direction_offset, 3);
          record_slot(n.normal_offset, 3);
        }
        break;
      }
      case NODE_ENTER_BUMP_EVAL: {
        SVMNodeEnterBumpEval n{};
        if (read_node(n)) {
          record_slot(n.state_offset, 16);
        }
        break;
      }
      case NODE_LEAVE_BUMP_EVAL: {
        SVMNodeLeaveBumpEval n{};
        if (read_node(n)) {
          record_slot(n.state_offset, 16);
        }
        break;
      }
      case NODE_HSV: {
        SVMNodeHSV n{};
        if (read_node(n)) {
          record_slot(n.out_color_offset, 3);
        }
        break;
      }
      case NODE_CLOSURE_HOLDOUT: {
        SVMNodeClosureHoldout n{};
        if (read_node(n)) {
          record_slot(n.mix_weight_offset, 1);
        }
        break;
      }
      case NODE_FRESNEL: {
        SVMNodeFresnel n{};
        if (read_node(n)) {
          record_slot(n.normal_offset, 3);
          record_slot(n.out_offset, 1);
        }
        break;
      }
      case NODE_LAYER_WEIGHT: {
        SVMNodeLayerWeight n{};
        if (read_node(n)) {
          record_slot(n.normal_offset, 3);
          record_slot(n.out_offset, 1);
        }
        break;
      }
      case NODE_CLOSURE_VOLUME: {
        SVMNodeClosureVolume n{};
        if (read_node(n)) {
          record_slot(n.mix_weight_offset, 1);
        }
        break;
      }
      case NODE_VOLUME_COEFFICIENTS: {
        SVMNodeVolumeCoefficients n{};
        if (read_node(n)) {
          record_slot(n.mix_weight_offset, 1);
        }
        break;
      }
      case NODE_PRINCIPLED_VOLUME: {
        SVMNodePrincipledVolume n{};
        has_principled = true;
        if (read_node(n)) {
          record_slot(n.mix_weight_offset, 1);
        }
        break;
      }
      case NODE_MATH: {
        SVMNodeMath n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 1);
        }
        break;
      }
      case NODE_BOOLEAN_MATH: {
        SVMNodeBooleanMath n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 1);
        }
        break;
      }
      case NODE_INTEGER_MATH: {
        SVMNodeIntegerMath n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 1);
        }
        break;
      }
      case NODE_VECTOR_MATH:
      case NODE_VECTOR_MATH_DERIVATIVE: {
        SVMNodeVectorMath n{};
        if (read_node(n)) {
          const uint32_t w = (node_type == NODE_VECTOR_MATH_DERIVATIVE) ? 9 : 3;
          record_slot(n.value_offset, (node_type == NODE_VECTOR_MATH_DERIVATIVE) ? 3 : 1);
          record_slot(n.vector_offset, w);
        }
        break;
      }
      case NODE_RGB_RAMP: {
        SVMNodeRGBRamp n{};
        if (read_node(n)) {
          record_slot(n.color_offset, 3);
          record_slot(n.alpha_offset, 1);
          const size_t table_words = size_t(n.table_size) * 4;
          if (off + table_words > num_uints) {
            scan_ok = false;
          }
          else {
            off += table_words;
          }
        }
        break;
      }
      case NODE_GAMMA: {
        SVMNodeGamma n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_BRIGHTCONTRAST: {
        SVMNodeBrightContrast n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_LIGHT_PATH: {
        SVMNodeLightPath n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 1);
        }
        break;
      }
      case NODE_OBJECT_INFO: {
        SVMNodeObjectInfo n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_PARTICLE_INFO: {
        SVMNodeParticleInfo n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_HAIR_INFO: {
        SVMNodeHairInfo n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_POINT_INFO: {
        SVMNodePointInfo n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_TEXTURE_MAPPING:
      case NODE_TEXTURE_MAPPING_DERIVATIVE: {
        SVMNodeTextureMapping n{};
        if (read_node(n)) {
          const uint32_t w = (node_type == NODE_TEXTURE_MAPPING_DERIVATIVE) ? 9 : 3;
          record_slot(n.vec_offset, w);
          record_slot(n.out_offset, w);
        }
        break;
      }
      case NODE_MAPPING:
      case NODE_MAPPING_DERIVATIVE: {
        SVMNodeMapping n{};
        if (read_node(n)) {
          record_slot(n.result_offset, (node_type == NODE_MAPPING_DERIVATIVE) ? 9 : 3);
        }
        break;
      }
      case NODE_MIN_MAX: {
        SVMNodeMinMax n{};
        if (read_node(n)) {
          record_slot(n.vec_offset, 3);
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_CAMERA: {
        SVMNodeCamera n{};
        if (read_node(n)) {
          record_slot(n.vector_offset, 3);
          record_slot(n.zdepth_offset, 1);
          record_slot(n.distance_offset, 1);
        }
        break;
      }
      case NODE_TEX_ENVIRONMENT:
      case NODE_TEX_ENVIRONMENT_DERIVATIVE: {
        SVMNodeTexEnvironment n{};
        if (read_node(n)) {
          record_slot(n.co, (node_type == NODE_TEX_ENVIRONMENT_DERIVATIVE) ? 9 : 3);
          record_slot(n.out_offset, 3);
          record_slot(n.alpha_offset, 1);
        }
        break;
      }
      case NODE_TEX_SKY: {
        SVMNodeTexSky n{};
        if (read_node(n)) {
          record_slot(n.dir_offset, 3);
          record_slot(n.out_offset, 3);
          const size_t extra =
              (n.sky_type == NODE_SKY_PREETHAM || n.sky_type == NODE_SKY_HOSEK) ?
                  (sizeof(SVMNodeTexSkyPreethamData) / sizeof(uint32_t)) :
                  (sizeof(SVMNodeTexSkyNishitaData) / sizeof(uint32_t));
          if (off + extra > num_uints) {
            scan_ok = false;
          }
          else {
            off += extra;
          }
        }
        break;
      }
      case NODE_TEX_GRADIENT: {
        SVMNodeTexGradient n{};
        if (read_node(n)) {
          record_slot(n.co, 3);
          record_slot(n.fac_offset, 1);
          record_slot(n.color_offset, 3);
        }
        break;
      }
      case NODE_TEX_VORONOI: {
        SVMNodeTexVoronoi n{};
        if (read_node(n)) {
          record_slot(n.coord, 3);
          record_slot(n.distance_offset, 1);
          record_slot(n.color_offset, 3);
          record_slot(n.position_offset, 3);
          record_slot(n.w_out_offset, 1);
          record_slot(n.radius_offset, 1);
        }
        break;
      }
      case NODE_TEX_GABOR: {
        SVMNodeTexGabor n{};
        if (read_node(n)) {
          record_slot(n.coordinates, 3);
          record_slot(n.value_offset, 1);
          record_slot(n.phase_offset, 1);
          record_slot(n.intensity_offset, 1);
        }
        break;
      }
      case NODE_TEX_WAVE: {
        SVMNodeTexWave n{};
        if (read_node(n)) {
          record_slot(n.co, 3);
          record_slot(n.color_offset, 3);
          record_slot(n.fac_offset, 1);
        }
        break;
      }
      case NODE_TEX_MAGIC: {
        SVMNodeTexMagic n{};
        if (read_node(n)) {
          record_slot(n.co, 3);
          record_slot(n.color_offset, 3);
          record_slot(n.fac_offset, 1);
        }
        break;
      }
      case NODE_TEX_CHECKER: {
        SVMNodeTexChecker n{};
        if (read_node(n)) {
          record_slot(n.co, 3);
          record_slot(n.color_offset, 3);
          record_slot(n.fac_offset, 1);
        }
        break;
      }
      case NODE_TEX_BRICK: {
        SVMNodeTexBrick n{};
        if (read_node(n)) {
          record_slot(n.co, 3);
          record_slot(n.color_offset, 3);
          record_slot(n.fac_offset, 1);
        }
        break;
      }
      case NODE_TEX_WHITE_NOISE: {
        SVMNodeTexWhiteNoise n{};
        if (read_node(n)) {
          record_slot(n.value_offset, 1);
          record_slot(n.color_offset, 3);
        }
        break;
      }
      case NODE_NORMAL: {
        SVMNodeNormal n{};
        if (read_node(n)) {
          record_slot(n.out_normal_offset, 3);
          record_slot(n.out_dot_offset, 1);
        }
        break;
      }
      case NODE_LIGHT_FALLOFF: {
        SVMNodeLightFalloff n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 1);
        }
        break;
      }
      case NODE_IES: {
        SVMNodeIES n{};
        if (read_node(n)) {
          record_slot(n.vector_offset, 3);
          record_slot(n.fac_offset, 1);
        }
        break;
      }
      case NODE_CURVES: {
        SVMNodeCurves n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 3);
          const size_t table_words = size_t(n.table_size) * 4;
          if (off + table_words > num_uints) {
            scan_ok = false;
          }
          else {
            off += table_words;
          }
        }
        break;
      }
      case NODE_TANGENT:
      case NODE_TANGENT_DERIVATIVE: {
        SVMNodeTangent n{};
        if (read_node(n)) {
          record_slot(n.tangent_offset, (node_type == NODE_TANGENT_DERIVATIVE) ? 9 : 3);
        }
        break;
      }
      case NODE_NORMAL_MAP: {
        SVMNodeNormalMap n{};
        if (read_node(n)) {
          record_slot(n.normal_offset, 3);
        }
        break;
      }
      case NODE_RADIAL_TILING: {
        SVMNodeRadialTiling n{};
        if (read_node(n)) {
          record_slot(n.segment_coordinates_offset, 3);
          record_slot(n.segment_id_offset, 1);
          record_slot(n.max_unit_parameter_offset, 1);
          record_slot(n.x_axis_A_angle_bisector_offset, 1);
        }
        break;
      }
      case NODE_INVERT: {
        SVMNodeInvert n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_MIX: {
        SVMNodeMix n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 3);
        }
        break;
      }
      case NODE_SEPARATE_COLOR: {
        SVMNodeSeparateColor n{};
        if (read_node(n)) {
          record_slot(n.red_offset, 1);
          record_slot(n.green_offset, 1);
          record_slot(n.blue_offset, 1);
        }
        break;
      }
      case NODE_COMBINE_COLOR: {
        SVMNodeCombineColor n{};
        if (read_node(n)) {
          record_slot(n.color_offset, 3);
        }
        break;
      }
      case NODE_SEPARATE_VECTOR:
      case NODE_SEPARATE_VECTOR_DERIVATIVE: {
        SVMNodeSeparateVector n{};
        if (read_node(n)) {
          record_slot(n.out_offset, (node_type == NODE_SEPARATE_VECTOR_DERIVATIVE) ? 3 : 1);
        }
        break;
      }
      case NODE_COMBINE_VECTOR:
      case NODE_COMBINE_VECTOR_DERIVATIVE: {
        SVMNodeCombineVector n{};
        if (read_node(n)) {
          record_slot(n.out_offset, (node_type == NODE_COMBINE_VECTOR_DERIVATIVE) ? 9 : 3);
        }
        break;
      }
      case NODE_GET_VECTOR_COMPONENT:
      case NODE_GET_VECTOR_COMPONENT_DERIVATIVE: {
        SVMNodeGetVectorComponent n{};
        if (read_node(n)) {
          record_slot(n.out_offset, (node_type == NODE_GET_VECTOR_COMPONENT_DERIVATIVE) ? 3 : 1);
        }
        break;
      }
      case NODE_VECTOR_ROTATE: {
        SVMNodeVectorRotate n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 3);
        }
        break;
      }
      case NODE_VECTOR_TRANSFORM: {
        SVMNodeVectorTransform n{};
        if (read_node(n)) {
          record_slot(n.vector_out_offset, 3);
        }
        break;
      }
      case NODE_WIREFRAME: {
        SVMNodeWireframe n{};
        if (read_node(n)) {
          record_slot(n.out_fac_offset, 1);
        }
        break;
      }
      case NODE_WAVELENGTH: {
        SVMNodeWavelength n{};
        if (read_node(n)) {
          record_slot(n.color_offset, 3);
        }
        break;
      }
      case NODE_BLACKBODY: {
        SVMNodeBlackbody n{};
        if (read_node(n)) {
          record_slot(n.color_offset, 3);
        }
        break;
      }
      case NODE_MAP_RANGE: {
        SVMNodeMapRange n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 1);
        }
        break;
      }
      case NODE_VECTOR_MAP_RANGE: {
        SVMNodeVectorMapRange n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 3);
        }
        break;
      }
      case NODE_CLAMP: {
        SVMNodeClamp n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 1);
        }
        break;
      }
      case NODE_BEVEL: {
        SVMNodeBevel n{};
        if (read_node(n)) {
          record_slot(n.normal_offset, 3);
          record_slot(n.out_offset, 3);
        }
        break;
      }
      case NODE_AMBIENT_OCCLUSION: {
        SVMNodeAmbientOcclusion n{};
        if (read_node(n)) {
          record_slot(n.normal_offset, 3);
          record_slot(n.out_ao_offset, 1);
          record_slot(n.out_color_offset, 3);
        }
        break;
      }
      case NODE_RAYCAST: {
        SVMNodeRaycast n{};
        if (read_node(n)) {
          record_slot(n.is_hit_offset, 1);
          record_slot(n.is_self_hit_offset, 1);
          record_slot(n.hit_distance_offset, 1);
          record_slot(n.hit_position_offset, 3);
          record_slot(n.hit_normal_offset, 3);
        }
        break;
      }
      case NODE_AOV_COLOR: {
        SVMNodeAOVColor n{};
        read_node(n);
        break;
      }
      case NODE_AOV_VALUE: {
        SVMNodeAOVValue n{};
        read_node(n);
        break;
      }
      case NODE_FLOAT_CURVE: {
        SVMNodeFloatCurve n{};
        if (read_node(n)) {
          record_slot(n.out_offset, 1);
          const size_t table_words = size_t(n.table_size);
          if (off + table_words > num_uints) {
            scan_ok = false;
          }
          else {
            off += table_words;
          }
        }
        break;
      }
      case NODE_MIX_COLOR: {
        SVMNodeMixColor n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 3);
        }
        break;
      }
      case NODE_MIX_FLOAT: {
        SVMNodeMixFloat n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 1);
        }
        break;
      }
      case NODE_MIX_VECTOR: {
        SVMNodeMixVector n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 3);
        }
        break;
      }
      case NODE_MIX_VECTOR_NON_UNIFORM: {
        SVMNodeMixVectorNonUniform n{};
        if (read_node(n)) {
          record_slot(n.result_offset, 3);
        }
        break;
      }
      case NODE_SCENE_TIME: {
        SVMNodeSceneTime n{};
        if (read_node(n)) {
          record_slot(n.seconds_out, 1);
          record_slot(n.frame_out, 1);
        }
        break;
      }
      default:
        scan_ok = false;
        break;
    }

    if (!scan_ok) {
      break;
    }
  }

  /* Round up stack depth to clean specialization buckets, capped by device shared memory
   * (SVM shading kernels use VULKAN_LOCAL_SIZE_SVM = 32 threads per workgroup). */
  const uint32_t max_shared_bytes = dev_props_.limits.maxComputeSharedMemorySize;
  const uint32_t max_safe_slots =
      (max_shared_bytes > 2048u) ?
          ((max_shared_bytes - 2048u) / (VULKAN_LOCAL_SIZE_SVM * sizeof(float))) :
          32u;

  uint32_t bucket = 64u;
  if (scan_ok) {
    if (max_slot_end <= 32u) {
      bucket = 32u;
    }
    else if (max_slot_end <= 48u) {
      bucket = 48u;
    }
    else if (max_slot_end <= 64u) {
      bucket = 64u;
    }
    else if (max_slot_end <= 96u) {
      bucket = 96u;
    }
    else if (max_slot_end <= 128u) {
      bucket = 128u;
    }
    else {
      bucket = 240u;
    }
  }
  bucket = min(bucket, max(max_safe_slots, 32u));

  LOG_INFO << "Vulkan SVM analysis: scan=" << (scan_ok ? "ok" : "fallback")
           << ", peak_stack=" << max_slot_end << " -> spec_stack=" << bucket
           << ", principled=" << (has_principled ? "yes" : "no")
           << ", glossy_glass=" << (has_glossy_glass ? "yes" : "no");

  kernels_.set_spec_from_svm_scan(bucket, scan_ok, has_principled, has_glossy_glass);
}

void VulkanDevice::unpack_integrator_state(const IntegratorStateGPU &st)
{
  const thread_scoped_lock lock(params_mutex_);
  VulkanIntegratorState &dst = params_mapped_->state;
  memset(&dst, 0, sizeof(dst));

  auto ptr_to_u64 = [](const void *p) -> uint64_t { return reinterpret_cast<uintptr_t>(p); };

  /* path */
  dst.path_render_pixel_index = ptr_to_u64(st.path.render_pixel_index);
  dst.path_sample = ptr_to_u64(st.path.sample);
  dst.path_bounce = ptr_to_u64(st.path.bounce);
  dst.path_transparent_bounce = ptr_to_u64(st.path.transparent_bounce);
  dst.path_diffuse_bounce = ptr_to_u64(st.path.diffuse_bounce);
  dst.path_glossy_bounce = ptr_to_u64(st.path.glossy_bounce);
  dst.path_transmission_bounce = ptr_to_u64(st.path.transmission_bounce);
  dst.path_volume_bounce = ptr_to_u64(st.path.volume_bounce);
  dst.path_volume_bounds_bounce = ptr_to_u64(st.path.volume_bounds_bounce);
  dst.path_queued_kernel = ptr_to_u64(st.path.queued_kernel);
  dst.path_rng_pixel = ptr_to_u64(st.path.rng_pixel);
  dst.path_rng_offset = ptr_to_u64(st.path.rng_offset);
  dst.path_visibility = ptr_to_u64(st.path.visibility);
  dst.path_flag = ptr_to_u64(st.path.flag);
  dst.path_mnee = ptr_to_u64(st.path.mnee);
  dst.path_optical_depth = ptr_to_u64(st.path.optical_depth);
  dst.path_mis_ray_pdf = ptr_to_u64(st.path.mis_ray_pdf);
  dst.path_mis_origin_n = ptr_to_u64(st.path.mis_origin_n);
  dst.path_min_ray_pdf = ptr_to_u64(st.path.min_ray_pdf);
  dst.path_continuation_prob = ptr_to_u64(st.path.continuation_probability);
  dst.path_throughput = ptr_to_u64(st.path.throughput);
  dst.path_shader_sort_key = ptr_to_u64(st.path.shader_sort_key);

#  ifndef __INTEGRATOR_GPU_PACKED_STATE__
  /* ray */
  dst.ray_P = ptr_to_u64(st.ray.P);
  dst.ray_D = ptr_to_u64(st.ray.D);
  dst.ray_tmin = ptr_to_u64(st.ray.tmin);
  dst.ray_tmax = ptr_to_u64(st.ray.tmax);
  dst.ray_dP = ptr_to_u64(st.ray.dP);
  dst.ray_dD = ptr_to_u64(st.ray.dD);
  dst.ray_time = ptr_to_u64(st.ray.time);
  dst.ray_previous_dt = ptr_to_u64(st.ray.previous_dt);

  /* isect */
  dst.isect_t = ptr_to_u64(st.isect.t);
  dst.isect_u = ptr_to_u64(st.isect.u);
  dst.isect_v = ptr_to_u64(st.isect.v);
  dst.isect_prim = ptr_to_u64(st.isect.prim);
  dst.isect_object = ptr_to_u64(st.isect.object);
  dst.isect_type = ptr_to_u64(st.isect.type);
#  endif

  /* shadow_path */
  dst.shadow_path_render_pixel_index = ptr_to_u64(st.shadow_path.render_pixel_index);
  dst.shadow_path_sample = ptr_to_u64(st.shadow_path.sample);
  dst.shadow_path_rng_pixel = ptr_to_u64(st.shadow_path.rng_pixel);
  dst.shadow_path_rng_offset = ptr_to_u64(st.shadow_path.rng_offset);
  dst.shadow_path_bounce = ptr_to_u64(st.shadow_path.bounce);
  dst.shadow_path_transparent_bounce = ptr_to_u64(st.shadow_path.transparent_bounce);
  dst.shadow_path_diffuse_bounce = ptr_to_u64(st.shadow_path.diffuse_bounce);
  dst.shadow_path_glossy_bounce = ptr_to_u64(st.shadow_path.glossy_bounce);
  dst.shadow_path_transmission_bounce = ptr_to_u64(st.shadow_path.transmission_bounce);
  dst.shadow_path_volume_bounds_bounce = ptr_to_u64(st.shadow_path.volume_bounds_bounce);
  dst.shadow_path_queued_kernel = ptr_to_u64(st.shadow_path.queued_kernel);
  dst.shadow_path_visibility = ptr_to_u64(st.shadow_path.visibility);
  dst.shadow_path_flag = ptr_to_u64(st.shadow_path.flag);
  dst.shadow_path_throughput = ptr_to_u64(st.shadow_path.throughput);
  dst.shadow_path_packed_num_hits = ptr_to_u64(st.shadow_path.packed_num_hits);
  dst.shadow_path_lightgroup = ptr_to_u64(st.shadow_path.lightgroup);
  dst.shadow_path_bsdf_eval_average = ptr_to_u64(st.shadow_path.bsdf_eval_average);

#  ifndef __INTEGRATOR_GPU_PACKED_STATE__
  /* shadow_ray */
  dst.shadow_ray_P = ptr_to_u64(st.shadow_ray.P);
  dst.shadow_ray_D = ptr_to_u64(st.shadow_ray.D);
  dst.shadow_ray_tmin = ptr_to_u64(st.shadow_ray.tmin);
  dst.shadow_ray_tmax = ptr_to_u64(st.shadow_ray.tmax);
  dst.shadow_ray_dP = ptr_to_u64(st.shadow_ray.dP);
  dst.shadow_ray_self_light_object = ptr_to_u64(st.shadow_ray.self_light_object);
  dst.shadow_ray_self_light_prim = ptr_to_u64(st.shadow_ray.self_light_prim);
  dst.shadow_ray_time = ptr_to_u64(st.shadow_ray.time);
  dst.shadow_ray_dD = ptr_to_u64(st.shadow_ray.dD);
#  endif

  /* shadow_isect[0..3] */
  for (uint32_t i = 0; i < VULKAN_SHADOW_ISECT_SIZE; i++) {
    dst.shadow_isect_t[i] = ptr_to_u64(st.shadow_isect[i].t);
    dst.shadow_isect_u[i] = ptr_to_u64(st.shadow_isect[i].u);
    dst.shadow_isect_v[i] = ptr_to_u64(st.shadow_isect[i].v);
    dst.shadow_isect_prim[i] = ptr_to_u64(st.shadow_isect[i].prim);
    dst.shadow_isect_object[i] = ptr_to_u64(st.shadow_isect[i].object);
    dst.shadow_isect_type[i] = ptr_to_u64(st.shadow_isect[i].type);
  }

  /* Queue & sorting pointers */
  dst.queue_counter = ptr_to_u64(st.queue_counter);
  for (uint32_t i = 0; i < VULKAN_INTEGRATOR_KERNEL_NUM; i++) {
    dst.sort_key_counter[i] = ptr_to_u64(st.sort_key_counter[i]);
  }
  dst.next_shadow_path_index = ptr_to_u64(st.next_shadow_path_index);
  dst.next_main_path_index = ptr_to_u64(st.next_main_path_index);
  dst.sort_partition_key_offsets = ptr_to_u64(st.sort_partition_key_offsets);
  dst.sort_partition_divisor = st.sort_partition_divisor;

  /* Wave 4+ extended IntegratorStateGPU SoA fields (append-only block at offset 3200). */
  VulkanIntegratorStateExt &ext = params_mapped_->state_ext;
  memset(&ext, 0, sizeof(ext));

  ext.path_portal_bounce = ptr_to_u64(st.path.portal_bounce);
  ext.path_mnee_shadow_state = ptr_to_u64(st.path.mnee_shadow_state);
  ext.path_mis_ray_object = ptr_to_u64(st.path.mis_ray_object);
  ext.path_pass_diffuse_weight = ptr_to_u64(st.path.pass_diffuse_weight);
  ext.path_pass_glossy_weight = ptr_to_u64(st.path.pass_glossy_weight);
  ext.path_denoising_feature_throughput = ptr_to_u64(st.path.denoising_feature_throughput);

#  ifndef __INTEGRATOR_GPU_PACKED_STATE__
  ext.subsurface_radius = ptr_to_u64(st.subsurface.radius);
  ext.subsurface_N = ptr_to_u64(st.subsurface.N);
  ext.subsurface_albedo = ptr_to_u64(st.subsurface.albedo);
  ext.subsurface_anisotropy = ptr_to_u64(st.subsurface.anisotropy);
#  endif

  for (uint32_t i = 0; i < VULKAN_MAX_VOLUME_STACK_SIZE; i++) {
    ext.volume_stack_object[i] = ptr_to_u64(st.volume_stack[i].object);
    ext.volume_stack_shader[i] = ptr_to_u64(st.volume_stack[i].shader);
    ext.shadow_volume_stack_object[i] = ptr_to_u64(st.shadow_volume_stack[i].object);
    ext.shadow_volume_stack_shader[i] = ptr_to_u64(st.shadow_volume_stack[i].shader);
  }

  ext.shadow_path_portal_bounce = ptr_to_u64(st.shadow_path.portal_bounce);
  ext.shadow_path_unshadowed_throughput = ptr_to_u64(st.shadow_path.unshadowed_throughput);
  ext.shadow_path_pass_diffuse_weight = ptr_to_u64(st.shadow_path.pass_diffuse_weight);
  ext.shadow_path_pass_glossy_weight = ptr_to_u64(st.shadow_path.pass_glossy_weight);

  ext.shadow_link_dedicated_light_weight = ptr_to_u64(st.shadow_link.dedicated_light_weight);
  ext.shadow_link_last_isect_prim = ptr_to_u64(st.shadow_link.last_isect_prim);
  ext.shadow_link_last_isect_object = ptr_to_u64(st.shadow_link.last_isect_object);
}

void VulkanDevice::const_copy_to(const char *name, void *host, const size_t size)
{
  if (!params_mapped_ || !name || !host) {
    return;
  }

  if (strcmp(name, "data") == 0) {
    if (size != sizeof(KernelData)) {
      set_error(string_printf("Vulkan: const_copy_to(\"data\") size mismatch (%zu != %zu)",
                              size,
                              sizeof(KernelData)));
      return;
    }
    unpack_kernel_data(*static_cast<const KernelData *>(host));
    return;
  }

  if (strcmp(name, "integrator_state") == 0) {
    if (size != sizeof(IntegratorStateGPU)) {
      set_error(
          string_printf("Vulkan: const_copy_to(\"integrator_state\") size mismatch (%zu != %zu)",
                        size,
                        sizeof(IntegratorStateGPU)));
      return;
    }
    unpack_integrator_state(*static_cast<const IntegratorStateGPU *>(host));
    return;
  }

  /* Match MEM_GLOBAL data arrays by name from kernel/data_arrays.h. */
  if (size != sizeof(uint64_t)) {
    set_error(string_printf("Vulkan: const_copy_to(\"%s\") unexpected size %zu (expected %zu)",
                            name,
                            size,
                            sizeof(uint64_t)));
    return;
  }

  uint64_t bda = 0;
  memcpy(&bda, host, sizeof(uint64_t));

  const thread_scoped_lock lock(params_mutex_);
#  define KERNEL_DATA_ARRAY(data_type, arr_name) \
    if (strcmp(name, #arr_name) == 0) { \
      params_mapped_->arrays.arr_name = bda; \
      return; \
    }
#  include "kernel/data_arrays.h"
#  undef KERNEL_DATA_ARRAY

  LOG_WARNING << "Vulkan: const_copy_to ignored unknown constant \"" << name << "\" (" << size
              << " bytes).";
}

unique_ptr<DeviceQueue> VulkanDevice::gpu_queue_create()
{
  return make_unique<VulkanDeviceQueue>(this);
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
