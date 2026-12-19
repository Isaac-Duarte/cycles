/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#pragma once

#ifdef WITH_VULKAN

#  include <vulkan/vulkan.h>

#  include <atomic>
#  include <functional>

#  include "device/device.h"
#  include "device/vulkan/kernel.h"
#  include "device/vulkan/queue.h"
#  include "device/vulkan/util.h"
#  include "kernel/device/vulkan/params.h"
#  include "util/map.h"

CCL_NAMESPACE_BEGIN

class DeviceQueue;
class BVHVulkan;

struct VulkanMem {
  VkBuffer buffer = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  VkDeviceSize memory_offset = 0;
  VkDeviceSize memory_size = 0;
  int32_t slab_index = -1;
  VkDeviceAddress address = 0;
  void *mapped = nullptr;
  bool is_host_cached = false;
  size_t size = 0;
  size_t alloc_size = 0;
};

struct VulkanMemRange {
  VkDeviceSize offset = 0;
  VkDeviceSize size = 0;
};

struct VulkanMemSlab {
  uint32_t memory_type = UINT32_MAX;
  bool device_address = false;
  bool host_visible = false;
  bool is_image = false;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  void *mapped = nullptr;
  VkDeviceSize total_size = 0;
  vector<VulkanMemRange> free_ranges;
  uint32_t active_allocs = 0;
};

struct VulkanAS {
  VkAccelerationStructureKHR handle = VK_NULL_HANDLE;
  VulkanMem buffer{};
  VkDeviceAddress address = 0;
  bool top_level = false;
};

struct PendingBLASBuild {
  BVHVulkan *bvh = nullptr;
  VulkanAS as{};
  VulkanMem vert_buf{};
  VulkanMem idx_buf{};
  VkAccelerationStructureGeometryKHR geom_desc{};
  uint32_t prim_count = 0;
  VkDeviceSize scratch_size = 0;
  VkDeviceSize as_size = 0;
  bool is_opaque = false;
  string geom_name;
};

struct VulkanRTFuncs {
  PFN_vkCreateAccelerationStructureKHR create_as = nullptr;
  PFN_vkDestroyAccelerationStructureKHR destroy_as = nullptr;
  PFN_vkGetAccelerationStructureBuildSizesKHR get_as_build_sizes = nullptr;
  PFN_vkCmdBuildAccelerationStructuresKHR cmd_build_as = nullptr;
  PFN_vkGetAccelerationStructureDeviceAddressKHR get_as_device_address = nullptr;
  PFN_vkCmdWriteAccelerationStructuresPropertiesKHR cmd_write_as_props = nullptr;
  PFN_vkCmdCopyAccelerationStructureKHR cmd_copy_as = nullptr;
};

struct VulkanImage {
  VkImage image = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  VkDeviceSize memory_offset = 0;
  int32_t slab_index = -1;
  VkImageView view = VK_NULL_HANDLE;
  VkFormat format = VK_FORMAT_UNDEFINED;
  uint32_t width = 0;
  uint32_t height = 0;
  uint32_t image_info_id = 0;
  uint32_t sampler_idx = UINT32_MAX;
  bool linear_filter_supported = true;
  size_t alloc_size = 0;
};

class VulkanDevice : public Device {
 public:
  VulkanDevice(const DeviceInfo &info, Stats &stats, Profiler &profiler, bool headless);
  ~VulkanDevice() override;

  const string &error_message() override;
  void set_error(const string &error) override;

  BVHLayoutMask get_bvh_layout_mask(uint64_t kernel_features) const override;

  void build_bvh(BVH *bvh, Progress &progress, bool refit) override;
  void release_bvh(BVH *bvh) override;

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
  const VkPhysicalDeviceProperties &dev_props() const
  {
    return dev_props_;
  }
  const VulkanDeviceKernels &kernels() const
  {
    return kernels_;
  }
  VulkanDeviceKernels &kernels()
  {
    return kernels_;
  }

  void get_device_memory_info(size_t &total, size_t &free) const;
  bool find_mem(device_ptr ptr, VulkanMem &out_mem) const;
  void global_alloc(device_memory &mem);
  void set_film_convert(const KernelFilmConvert &kfc);
  bool load_image_info();
  bool has_pending_image_info() const;
  void wait_queue_idle();
  void mark_queue_dirty()
  {
    queue_dirty_.store(true, std::memory_order_release);
  }
  bool submit_one_shot(const std::function<void(VkCommandBuffer)> &record_fn, const char *label);
  bool upload_buffer_data(const VulkanMem &dst, size_t offset, const void *src, size_t size);
  bool download_buffer_data(const VulkanMem &src, size_t offset, void *dst, size_t size);
  bool zero_buffer_data(const VulkanMem &dst);

  /* Queue submission mutex (a single VulkanDevice may have short-lived queues). */
  thread_mutex queue_mutex;

 private:
  bool init_vulkan();
  bool init_rt();
  void destroy_rt();
  bool create_buffer(size_t size, VulkanMem &out_mem, bool require_host_visible = false);
  bool create_buffer_with_usage(size_t size,
                                VkBufferUsageFlags usage,
                                VulkanMem &out_mem,
                                bool require_host_visible = false,
                                bool prefer_host_cached = false);
  void destroy_buffer(VulkanMem &mem);
  bool alloc_memory_suballoc(const VkMemoryRequirements &mem_reqs,
                             uint32_t mem_type,
                             bool need_bda,
                             bool host_visible,
                             bool is_image,
                             VkDeviceMemory &out_memory,
                             VkDeviceSize &out_offset,
                             void *&out_mapped,
                             int32_t &out_slab_index);
  void free_memory_suballoc(VkDeviceMemory memory,
                            VkDeviceSize offset,
                            VkDeviceSize size,
                            int32_t slab_index,
                            void *mapped);
  void destroy_slabs();
  uint32_t find_memory_type(uint32_t type_bits, VkMemoryPropertyFlags required_flags) const;

  void build_bvh_vulkan(BVHVulkan *bvh_vk, Progress &progress, bool refit);
  bool prepare_blas(BVHVulkan *bvh_vk, PendingBLASBuild &out_pending);
  bool flush_pending_blas_builds(Progress &progress);
  void discard_pending_blas_builds();
  void flush_deferred_free_as();
  bool build_tlas(BVHVulkan *bvh_vk,
                  VulkanAS &out_as,
                  VulkanMem &out_local_buf,
                  vector<VkAccelerationStructureKHR> &out_local_handles,
                  vector<VkAccelerationStructureKHR> &out_slot_handles);
  bool build_local_tlas_array(const vector<VkAccelerationStructureInstanceKHR> &instances,
                              const VulkanMem &inst_buf,
                              VulkanMem &out_buf,
                              vector<VkAccelerationStructureKHR> &out_handles,
                              vector<VkAccelerationStructureKHR> &out_slot_handles);
  void destroy_local_tlas();
  bool build_empty_tlas(VulkanAS &out_as);
  void destroy_as(VulkanAS &as);
  void update_tlas_descriptor(VkAccelerationStructureKHR tlas);
  void update_bindless_blas_descriptors(const vector<VkAccelerationStructureKHR> &slot_handles);

  void generic_alloc(device_memory &mem);
  void generic_copy_to(device_memory &mem);
  void generic_free(device_memory &mem);

  bool init_samplers_and_transfer();
  void destroy_samplers_and_transfer();
  static VkFormat image_vk_format(DataType data_type, int data_elements);
  bool upload_image_2d(VulkanImage &img, const void *src_data, size_t byte_size);
  void update_image_descriptor_2d(uint32_t slot, VkImageView view, uint32_t sampler_idx);
  void image_alloc(device_image &mem);
  void image_copy_to(device_image &mem);
  void image_free(device_image &mem);
  void image_info_update(uint32_t image_info_id, const KernelImageInfo &info);

  void unpack_kernel_data(const KernelData &kd);
  void unpack_integrator_state(const IntegratorStateGPU &st);
  void analyze_svm_nodes(const uint32_t *nodes, size_t num_uints);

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
  mutable thread_mutex descriptor_mutex_;

  /* Bindless image samplers (4 ExtensionType x 2 Filter = 8) & transfer resources. */
  static constexpr uint32_t NUM_SAMPLERS = 8;
  VkSampler samplers_[NUM_SAMPLERS] = {};
  VkCommandPool transfer_cmd_pool_ = VK_NULL_HANDLE;
  VkFence transfer_fence_ = VK_NULL_HANDLE;

  mutable thread_mutex error_mutex_;
  mutable thread_mutex params_mutex_;
  std::atomic<bool> queue_dirty_{false};
  bool has_large_host_visible_device_local_ = false;

  static constexpr VkDeviceSize SLAB_SIZE = 64ull * 1024ull * 1024ull;
  static constexpr VkDeviceSize SLAB_MAX_ALLOC = 16ull * 1024ull * 1024ull;
  mutable thread_mutex slab_mutex_;
  vector<VulkanMemSlab> slabs_;

  VulkanMem params_mem_{};
  VulkanKernelParams *params_mapped_ = nullptr;

  mutable thread_mutex mem_mutex_;
  unordered_map<device_ptr, VulkanMem> mem_map_;
  unordered_map<device_ptr, VulkanImage> image_map_;

  mutable thread_mutex image_info_mutex_;
  vector<KernelImageInfo> image_info_host_;
  VulkanMem image_info_mem_{};
  std::atomic<bool> need_image_info_{false};

  /* Hardware ray tracing (VK_KHR_acceleration_structure + VK_KHR_ray_query). */
  bool use_hwrt_ = false;
  VulkanRTFuncs rt_funcs_{};
  VulkanAS dummy_tlas_{};
  VulkanMem local_tlas_buf_{};
  vector<VkAccelerationStructureKHR> local_tlas_handles_;
  uint32_t bound_bindless_blas_count_ = 0;
  VkAccelerationStructureKHR active_tlas_ = VK_NULL_HANDLE;
  BVH *active_tlas_bvh_ = nullptr;
  mutable thread_mutex bvh_mutex_;
  unordered_map<BVH *, VulkanAS> bvh_as_map_;
  vector<PendingBLASBuild> pending_blas_builds_;
  vector<VulkanAS> deferred_free_as_;
};

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
