/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#pragma once

#ifdef WITH_VULKAN

#  include <vulkan/vulkan.h>

#  include "device/memory.h"
#  include "device/queue.h"

CCL_NAMESPACE_BEGIN

class VulkanDevice;

class VulkanDeviceQueue : public DeviceQueue {
 public:
  explicit VulkanDeviceQueue(VulkanDevice *device);
  ~VulkanDeviceQueue() override;

  int num_sort_partitions(int max_num_paths, uint max_scene_shaders) const override;
  bool supports_local_atomic_sort() const override;

  void init_execution() override;
  void load_image_info() override;

  bool enqueue(DeviceKernel kernel,
               const int work_size,
               const DeviceKernelArguments &args) override;

  bool synchronize() override;

  void zero_to_device(device_memory &mem) override;
  void copy_to_device(device_memory &mem) override;
  void copy_from_device(device_memory &mem) override;
  void *copy_from_device_synchronized(device_memory &mem, vector<uint8_t> &storage) override;

 protected:
  ConcurrentStatesParams concurrent_states_params() const override;
  void get_memory_info(size_t &total, size_t &free) const override;

  bool ensure_recording();
  void insert_barrier(bool dst_is_transfer);

  VulkanDevice *vk_device_ = nullptr;
  VkCommandPool cmd_pool_ = VK_NULL_HANDLE;
  VkCommandBuffer cmd_buf_ = VK_NULL_HANDLE;
  VkFence fence_ = VK_NULL_HANDLE;

  bool recording_ = false;
  bool has_commands_ = false;
  bool descriptor_set_bound_ = false;
  bool pending_compute_write_ = false;
  bool pending_transfer_write_ = false;
  bool debug_sync_each_dispatch_ = false;
};

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
