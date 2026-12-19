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
  VkCommandBuffer active_cmd_buf() const
  {
    return cmd_bufs_[ring_idx_];
  }

  static constexpr uint32_t CMD_RING_SIZE = 4;

  VulkanDevice *vk_device_ = nullptr;
  VkCommandPool cmd_pool_ = VK_NULL_HANDLE;
  VkCommandBuffer cmd_bufs_[CMD_RING_SIZE] = {};
  uint64_t slot_timeline_[CMD_RING_SIZE] = {};
  bool slot_needs_reset_[CMD_RING_SIZE] = {};
  uint32_t ring_idx_ = 0;

  VkSemaphore timeline_sem_ = VK_NULL_HANDLE;
  uint64_t timeline_value_ = 0;

  bool recording_ = false;
  bool has_commands_ = false;
  bool descriptor_set_bound_ = false;
  bool pending_compute_write_ = false;
  bool pending_transfer_write_ = false;
  bool debug_sync_each_dispatch_ = false;
};

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
