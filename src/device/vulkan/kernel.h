/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#pragma once

#ifdef WITH_VULKAN

#  include <vulkan/vulkan.h>

#  include "device/kernel.h"
#  include "kernel/device/vulkan/params.h"

CCL_NAMESPACE_BEGIN

class VulkanDevice;

class VulkanDeviceKernels {
 public:
  VulkanDeviceKernels();
  ~VulkanDeviceKernels();

  bool init_layouts(VulkanDevice *device);
  void destroy(VkDevice vk_device);

  bool load(VulkanDevice *device, uint64_t kernel_features);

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
    return pipelines_[static_cast<int>(kernel)];
  }

  uint32_t local_size(const DeviceKernel kernel) const
  {
    return local_sizes_[static_cast<int>(kernel)];
  }

  bool available(const DeviceKernel kernel) const
  {
    return pipelines_[static_cast<int>(kernel)] != VK_NULL_HANDLE;
  }

 private:
  bool load_kernel(VulkanDevice *device, const string &shader_dir, DeviceKernel kernel);
  static bool is_core_kernel(DeviceKernel kernel);

  VkDescriptorSetLayout descriptor_set_layout_ = VK_NULL_HANDLE;
  VkPipelineLayout pipeline_layout_ = VK_NULL_HANDLE;
  VkPipeline pipelines_[DEVICE_KERNEL_NUM] = {};
  uint32_t local_sizes_[DEVICE_KERNEL_NUM] = {};
};

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
