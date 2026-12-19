/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#pragma once

#ifdef WITH_VULKAN

#  include <vulkan/vulkan.h>

#  include <atomic>

#  include "device/kernel.h"
#  include "kernel/device/vulkan/params.h"
#  include "util/string.h"
#  include "util/thread.h"

CCL_NAMESPACE_BEGIN

class VulkanDevice;

class VulkanDeviceKernels {
 public:
  VulkanDeviceKernels();
  ~VulkanDeviceKernels();

  bool init_layouts(VulkanDevice *device);
  void destroy(VkDevice vk_device);

  bool load(VulkanDevice *device, uint64_t kernel_features);

  /* Thread-safe pipeline lookup with lazy compilation on first use for non-preloaded kernels. */
  VkPipeline get_or_load_pipeline(VulkanDevice *device, DeviceKernel kernel);

  VkDescriptorSetLayout descriptor_set_layout() const
  {
    return descriptor_set_layout_;
  }

  VkPipelineLayout pipeline_layout() const
  {
    return pipeline_layout_;
  }

  VkPipeline pipeline(const DeviceKernel kernel) const
  {
    if (!loaded_[static_cast<int>(kernel)].load(std::memory_order_acquire)) {
      return VK_NULL_HANDLE;
    }
    return pipelines_[static_cast<int>(kernel)];
  }

  uint32_t local_size(const DeviceKernel kernel) const
  {
    return local_sizes_[static_cast<int>(kernel)];
  }

  bool available(const DeviceKernel kernel) const
  {
    return loaded_[static_cast<int>(kernel)].load(std::memory_order_acquire);
  }

  bool has_local_atomic_sort() const
  {
    return has_local_atomic_sort_;
  }

  static string resolve_shader_dir();

 private:
  bool load_kernel_locked(VulkanDevice *device,
                          const string &shader_dir,
                          DeviceKernel kernel,
                          bool log_timing = false);
  void save_pipeline_cache(VkDevice vk_device);

  static bool is_core_kernel(DeviceKernel kernel);
  bool should_preload_kernel(DeviceKernel kernel, uint64_t kernel_features) const;

  VkDescriptorSetLayout descriptor_set_layout_ = VK_NULL_HANDLE;
  VkPipelineLayout pipeline_layout_ = VK_NULL_HANDLE;
  VkPipelineCache pipeline_cache_ = VK_NULL_HANDLE;
  string pipeline_cache_path_;
  size_t initial_cache_size_ = 0;
  bool pipeline_cache_dirty_ = false;
  bool has_local_atomic_sort_ = false;
  string shader_dir_;

  mutable thread_mutex kernel_mutex_;
  VkPipeline pipelines_[DEVICE_KERNEL_NUM] = {};
  std::atomic<bool> loaded_[DEVICE_KERNEL_NUM];
  uint32_t local_sizes_[DEVICE_KERNEL_NUM] = {};
};

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
