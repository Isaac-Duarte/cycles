/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#pragma once

#ifdef WITH_VULKAN

#  include <vulkan/vulkan.h>

#  include <unordered_map>

#  include "device/device.h"
#  include "device/vulkan/kernel.h"
#  include "device/vulkan/queue.h"
#  include "device/vulkan/util.h"
#  include "kernel/device/vulkan/params.h"

CCL_NAMESPACE_BEGIN

class DeviceQueue;

struct VulkanMem {
  VkBuffer buffer = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  VkDeviceAddress address = 0;
  void *mapped = nullptr;
  size_t size = 0;
  size_t alloc_size = 0;
};

class VulkanDevice : public Device {
 public:
  VulkanDevice(const DeviceInfo &info, Stats &stats, Profiler &profiler, bool headless);
  ~VulkanDevice() override;

  BVHLayoutMask get_bvh_layout_mask(uint64_t kernel_features) const override;

  bool load_kernels(uint64_t kernel_features) override;

  void const_copy_to(const char *name, void *host, const size_t size) override;

  void mem_alloc(device_memory &mem) override;
  void mem_copy_to(device_memory &mem) override;
  void mem_move_to_host(device_memory &mem) override;
  void mem_copy_from(
      device_memory &mem, const size_t y, size_t w, const size_t h, size_t elem) override;
  void mem_or_from_device(device_memory &mem) override;
  void mem_zero(device_memory &mem) override;
  void mem_free(device_memory &mem) override;

  unique_ptr<DeviceQueue> gpu_queue_create() override;

  /* Internal helpers used by VulkanDeviceQueue / VulkanDeviceKernels. */
  VkDevice vk_device() const
  {
    return vk_device_;
  }
  VkQueue vk_queue() const
  {
    return vk_queue_;
  }
  uint32_t compute_queue_family() const
  {
    return compute_queue_family_;
  }
  VkDescriptorSet params_descriptor_set() const
  {
    return params_descriptor_set_;
  }
  VkDeviceAddress params_bda() const
  {
    return params_mem_.address;
  }
  const VulkanPhysicalDeviceSupport &support() const
  {
    return support_;
  }
  const VulkanDeviceKernels &kernels() const
  {
    return kernels_;
  }

  void get_device_memory_info(size_t &total, size_t &free) const;
  bool find_mem(device_ptr ptr, VulkanMem &out_mem) const;
  void global_alloc(device_memory &mem);
  void set_film_convert(const KernelFilmConvert &kfc);

  /* Queue submission mutex (a single VulkanDevice may have short-lived queues). */
  thread_mutex queue_mutex;

 private:
  bool init_vulkan();
  bool create_buffer(size_t size, VulkanMem &out_mem);
  void destroy_buffer(VulkanMem &mem);
  uint32_t find_memory_type(uint32_t type_bits, VkMemoryPropertyFlags required_flags) const;

  void generic_alloc(device_memory &mem);
  void generic_copy_to(device_memory &mem);
  void generic_free(device_memory &mem);

  void unpack_kernel_data(const KernelData &kd);
  void unpack_integrator_state(const IntegratorStateGPU &st);

  VkInstance vk_instance_ = VK_NULL_HANDLE;
  VkPhysicalDevice vk_phys_device_ = VK_NULL_HANDLE;
  VkDevice vk_device_ = VK_NULL_HANDLE;
  VkQueue vk_queue_ = VK_NULL_HANDLE;
  uint32_t compute_queue_family_ = UINT32_MAX;

  VkPhysicalDeviceProperties dev_props_{};
  VkPhysicalDeviceMemoryProperties mem_props_{};
  VulkanPhysicalDeviceSupport support_{};

  VulkanDeviceKernels kernels_;
  VkDescriptorPool descriptor_pool_ = VK_NULL_HANDLE;
  VkDescriptorSet params_descriptor_set_ = VK_NULL_HANDLE;

  VulkanMem params_mem_{};
  VulkanKernelParams *params_mapped_ = nullptr;

  mutable thread_mutex mem_mutex_;
  std::unordered_map<device_ptr, VulkanMem> mem_map_;
};

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
