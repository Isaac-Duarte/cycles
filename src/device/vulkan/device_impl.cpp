/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifdef WITH_VULKAN

#  include "device/vulkan/device_impl.h"

#  include "util/log.h"
#  include "util/math_base.h"
#  include "util/string.h"

#  include <cstring>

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
    }

    if (params_mem_.buffer != VK_NULL_HANDLE) {
      destroy_buffer(params_mem_);
      params_mapped_ = nullptr;
    }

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
  vkEnumeratePhysicalDevices(vk_instance_, &device_count, phys_devices.data());

  if (info.num < 0 || static_cast<uint32_t>(info.num) >= device_count) {
    set_error(string_printf("Vulkan: Invalid physical device index %d.", info.num));
    return false;
  }

  vk_phys_device_ = phys_devices[info.num];
  vkGetPhysicalDeviceProperties(vk_phys_device_, &dev_props_);
  vkGetPhysicalDeviceMemoryProperties(vk_phys_device_, &mem_props_);

  support_ = vulkan_check_physical_device(vk_phys_device_);
  if (!support_.supported) {
    set_error(string_printf("Vulkan: Device \"%s\" unsupported: %s",
                            dev_props_.deviceName,
                            support_.unsupported_reason.c_str()));
    return false;
  }
  compute_queue_family_ = support_.compute_queue_family;

  /* Create logical device with ONLY required features (no fp64 or buffer int64 atomics so
   * default packaged Borealis Mesa 26.3.0-46 ICD works seamlessly). */
  const float queue_priority = 1.0f;
  VkDeviceQueueCreateInfo queue_info{};
  queue_info.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
  queue_info.queueFamilyIndex = compute_queue_family_;
  queue_info.queueCount = 1;
  queue_info.pQueuePriorities = &queue_priority;

  vector<const char *> enabled_exts;

  VkPhysicalDeviceShaderAtomicFloatFeaturesEXT atomic_float_feats{};
  atomic_float_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_ATOMIC_FLOAT_FEATURES_EXT;
  if (support_.has_atomic_float_add) {
    enabled_exts.push_back(VK_EXT_SHADER_ATOMIC_FLOAT_EXTENSION_NAME);
    atomic_float_feats.shaderBufferFloat32AtomicAdd = VK_TRUE;
  }

  VkPhysicalDeviceVulkan13Features vk13_feats{};
  vk13_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES;
  vk13_feats.synchronization2 = support_.has_synchronization2 ? VK_TRUE : VK_FALSE;
  vk13_feats.pNext = support_.has_atomic_float_add ? &atomic_float_feats : nullptr;

  VkPhysicalDeviceVulkan12Features vk12_feats{};
  vk12_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES;
  vk12_feats.bufferDeviceAddress = VK_TRUE;
  vk12_feats.scalarBlockLayout = VK_TRUE;
  vk12_feats.shaderInt8 = VK_TRUE;
  vk12_feats.storageBuffer8BitAccess = VK_TRUE;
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
  if (!create_buffer(sizeof(VulkanKernelParams), params_mem_)) {
    return false;
  }
  params_mapped_ = static_cast<VulkanKernelParams *>(params_mem_.mapped);
  memset(params_mapped_, 0, sizeof(VulkanKernelParams));

  /* Create descriptor pool & bind params buffer to set 0, binding 0. */
  VkDescriptorPoolSize pool_size{};
  pool_size.type = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
  pool_size.descriptorCount = 1;

  VkDescriptorPoolCreateInfo pool_info{};
  pool_info.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
  pool_info.maxSets = 1;
  pool_info.poolSizeCount = 1;
  pool_info.pPoolSizes = &pool_size;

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

  LOG_INFO << "Vulkan: Initialized device \"" << dev_props_.deviceName
           << "\" (queue_family=" << compute_queue_family_
           << ", subgroup=" << support_.subgroup_size
           << ", atomic_float=" << (support_.has_atomic_float_add ? "yes" : "no") << ").";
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

bool VulkanDevice::create_buffer(const size_t size, VulkanMem &out_mem)
{
  /* Round allocation up to 16-byte multiple (ensures vkCmdFillBuffer 4-byte alignment
   * and safe scalar loads near buffer boundaries). */
  const size_t alloc_size = align_up(max(size, size_t(16)), size_t(16));

  VkBufferCreateInfo buf_info{};
  buf_info.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
  buf_info.size = alloc_size;
  buf_info.usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT |
                   VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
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

  /* Prefer unified DEVICE_LOCAL | HOST_VISIBLE | HOST_COHERENT | HOST_CACHED (Apple M5 Pro). */
  uint32_t mem_type = find_memory_type(
      mem_reqs.memoryTypeBits,
      VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT | VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
          VK_MEMORY_PROPERTY_HOST_COHERENT_BIT | VK_MEMORY_PROPERTY_HOST_CACHED_BIT);
  if (mem_type == UINT32_MAX) {
    mem_type = find_memory_type(mem_reqs.memoryTypeBits,
                                VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT |
                                    VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                                    VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
  }
  if (mem_type == UINT32_MAX) {
    mem_type = find_memory_type(
        mem_reqs.memoryTypeBits,
        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
  }
  if (mem_type == UINT32_MAX) {
    vkDestroyBuffer(vk_device_, buffer, nullptr);
    set_error("Vulkan: Failed to find host-visible coherent memory type.");
    return false;
  }

  VkMemoryAllocateFlagsInfo flags_info{};
  flags_info.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO;
  flags_info.flags = VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT;

  VkMemoryAllocateInfo alloc_info{};
  alloc_info.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
  alloc_info.pNext = &flags_info;
  alloc_info.allocationSize = mem_reqs.size;
  alloc_info.memoryTypeIndex = mem_type;

  VkDeviceMemory memory = VK_NULL_HANDLE;
  res = vkAllocateMemory(vk_device_, &alloc_info, nullptr, &memory);
  if (res != VK_SUCCESS) {
    vkDestroyBuffer(vk_device_, buffer, nullptr);
    set_error(string_printf("Vulkan: vkAllocateMemory(%zu) failed (%s)",
                            static_cast<size_t>(mem_reqs.size),
                            vk_result_string(res)));
    return false;
  }

  res = vkBindBufferMemory(vk_device_, buffer, memory, 0);
  if (res != VK_SUCCESS) {
    vkFreeMemory(vk_device_, memory, nullptr);
    vkDestroyBuffer(vk_device_, buffer, nullptr);
    set_error(string_printf("Vulkan: vkBindBufferMemory failed (%s)", vk_result_string(res)));
    return false;
  }

  void *mapped = nullptr;
  res = vkMapMemory(vk_device_, memory, 0, VK_WHOLE_SIZE, 0, &mapped);
  if (res != VK_SUCCESS) {
    vkFreeMemory(vk_device_, memory, nullptr);
    vkDestroyBuffer(vk_device_, buffer, nullptr);
    set_error(string_printf("Vulkan: vkMapMemory failed (%s)", vk_result_string(res)));
    return false;
  }

  VkBufferDeviceAddressInfo bda_info{};
  bda_info.sType = VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO;
  bda_info.buffer = buffer;
  const VkDeviceAddress address = vkGetBufferDeviceAddress(vk_device_, &bda_info);
  if (address == 0) {
    vkUnmapMemory(vk_device_, memory);
    vkFreeMemory(vk_device_, memory, nullptr);
    vkDestroyBuffer(vk_device_, buffer, nullptr);
    set_error("Vulkan: vkGetBufferDeviceAddress returned 0.");
    return false;
  }

  out_mem.buffer = buffer;
  out_mem.memory = memory;
  out_mem.address = address;
  out_mem.mapped = mapped;
  out_mem.size = size;
  out_mem.alloc_size = alloc_size;
  return true;
}

void VulkanDevice::destroy_buffer(VulkanMem &mem)
{
  if (mem.memory != VK_NULL_HANDLE) {
    if (mem.mapped) {
      vkUnmapMemory(vk_device_, mem.memory);
      mem.mapped = nullptr;
    }
    vkFreeMemory(vk_device_, mem.memory, nullptr);
    mem.memory = VK_NULL_HANDLE;
  }
  if (mem.buffer != VK_NULL_HANDLE) {
    vkDestroyBuffer(vk_device_, mem.buffer, nullptr);
    mem.buffer = VK_NULL_HANDLE;
  }
  mem.address = 0;
  mem.size = 0;
  mem.alloc_size = 0;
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

BVHLayoutMask VulkanDevice::get_bvh_layout_mask(uint64_t /*kernel_features*/) const
{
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

  memcpy(vk_mem.mapped, mem.host_pointer, size);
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

  if (vk_mem.buffer != VK_NULL_HANDLE) {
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
  generic_alloc(mem);
  if (mem.type == MEM_GLOBAL && mem.device_pointer) {
    const_copy_to(mem.global_name(), &mem.device_pointer, sizeof(mem.device_pointer));
  }
}

void VulkanDevice::mem_copy_to(device_memory &mem)
{
  if (mem.type == MEM_GLOBAL) {
    if (!mem.device_pointer) {
      generic_alloc(mem);
    }
    generic_copy_to(mem);
    const_copy_to(mem.global_name(), &mem.device_pointer, sizeof(mem.device_pointer));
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
    VulkanMem vk_mem;
    if (!find_mem(mem.device_pointer, vk_mem)) {
      set_error(string_printf("Vulkan: mem_copy_from unknown pointer for %s",
                              mem.log_name().c_str()));
      return;
    }
    memcpy(static_cast<char *>(mem.host_pointer) + offset,
           static_cast<const char *>(vk_mem.mapped) + offset,
           size);
  }
  else {
    memset(static_cast<char *>(mem.host_pointer) + offset, 0, size);
  }
}

void VulkanDevice::mem_zero(device_memory &mem)
{
  if (!mem.device_pointer) {
    mem_alloc(mem);
  }
  if (!mem.device_pointer) {
    return;
  }

  VulkanMem vk_mem;
  if (!find_mem(mem.device_pointer, vk_mem)) {
    return;
  }
  memset(vk_mem.mapped, 0, vk_mem.alloc_size);
}

void VulkanDevice::mem_free(device_memory &mem)
{
  if (mem.type == MEM_GLOBAL && mem.global_name()) {
    uint64_t zero = 0;
    const_copy_to(mem.global_name(), &zero, sizeof(zero));
  }
  generic_free(mem);
}

void VulkanDevice::unpack_kernel_data(const KernelData &kd)
{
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
}

void VulkanDevice::unpack_integrator_state(const IntegratorStateGPU &st)
{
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
}

void VulkanDevice::const_copy_to(const char *name, void *host, const size_t size)
{
  if (!params_mapped_ || !name || !host) {
    return;
  }

  if (strcmp(name, "data") == 0) {
    assert(size == sizeof(KernelData));
    unpack_kernel_data(*static_cast<const KernelData *>(host));
    return;
  }

  if (strcmp(name, "integrator_state") == 0) {
    assert(size == sizeof(IntegratorStateGPU));
    unpack_integrator_state(*static_cast<const IntegratorStateGPU *>(host));
    return;
  }

  /* Match MEM_GLOBAL data arrays by name from kernel/data_arrays.h. */
  uint64_t bda = 0;
  if (size == sizeof(uint64_t)) {
    memcpy(&bda, host, sizeof(uint64_t));
  }

#  define KERNEL_DATA_ARRAY(data_type, arr_name) \
    if (strcmp(name, #arr_name) == 0) { \
      params_mapped_->arrays.arr_name = bda; \
      return; \
    }
#  include "kernel/data_arrays.h"
#  undef KERNEL_DATA_ARRAY
}

unique_ptr<DeviceQueue> VulkanDevice::gpu_queue_create()
{
  return make_unique<VulkanDeviceQueue>(this);
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
