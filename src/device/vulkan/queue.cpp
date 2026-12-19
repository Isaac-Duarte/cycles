/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifdef WITH_VULKAN

#  include "device/vulkan/queue.h"

#  include "device/vulkan/device_impl.h"
#  include "device/vulkan/util.h"
#  include "kernel/device/vulkan/params.h"

#  include "util/log.h"
#  include "util/math_base.h"
#  include "util/string.h"

#  include <chrono>
#  include <cstdlib>
#  include <cstring>

CCL_NAMESPACE_BEGIN

VulkanDeviceQueue::VulkanDeviceQueue(VulkanDevice *device)
    : DeviceQueue(device), vk_device_(device)
{
  if (const char *dbg = getenv("CYCLES_VULKAN_DEBUG")) {
    debug_sync_each_dispatch_ = (atoi(dbg) != 0);
  }

  if (vk_device_->have_error() || vk_device_->vk_device() == VK_NULL_HANDLE) {
    return;
  }

  VkCommandPoolCreateInfo pool_info{};
  pool_info.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
  pool_info.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
  pool_info.queueFamilyIndex = vk_device_->compute_queue_family();

  VkResult res = vkCreateCommandPool(vk_device_->vk_device(), &pool_info, nullptr, &cmd_pool_);
  if (res != VK_SUCCESS) {
    vk_device_->set_error(
        string_printf("Vulkan: vkCreateCommandPool failed (%s)", vk_result_string(res)));
    return;
  }

  VkCommandBufferAllocateInfo alloc_info{};
  alloc_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
  alloc_info.commandPool = cmd_pool_;
  alloc_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
  alloc_info.commandBufferCount = CMD_RING_SIZE;

  res = vkAllocateCommandBuffers(vk_device_->vk_device(), &alloc_info, cmd_bufs_);
  if (res != VK_SUCCESS) {
    vk_device_->set_error(
        string_printf("Vulkan: vkAllocateCommandBuffers failed (%s)", vk_result_string(res)));
    return;
  }

  VkSemaphoreTypeCreateInfo sem_type_info{};
  sem_type_info.sType = VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO;
  sem_type_info.semaphoreType = VK_SEMAPHORE_TYPE_TIMELINE;
  sem_type_info.initialValue = 0;

  VkSemaphoreCreateInfo sem_info{};
  sem_info.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;
  sem_info.pNext = &sem_type_info;

  res = vkCreateSemaphore(vk_device_->vk_device(), &sem_info, nullptr, &timeline_sem_);
  if (res != VK_SUCCESS) {
    vk_device_->set_error(
        string_printf("Vulkan: vkCreateSemaphore(timeline) failed (%s)", vk_result_string(res)));
    return;
  }
}

VulkanDeviceQueue::~VulkanDeviceQueue()
{
  if (vk_device_->vk_device() == VK_NULL_HANDLE) {
    return;
  }

  if (recording_ && has_commands_ && !vk_device_->have_error()) {
    synchronize();
  }
  else {
    if (recording_ && active_cmd_buf() != VK_NULL_HANDLE) {
      vkEndCommandBuffer(active_cmd_buf());
      recording_ = false;
      has_commands_ = false;
    }
    if (vk_device_->have_error()) {
      vk_device_->wait_queue_idle();
    }
  }

  if (timeline_sem_ != VK_NULL_HANDLE) {
    if (timeline_value_ > 0 && !vk_device_->have_error()) {
      VkSemaphoreWaitInfo wait_info{};
      wait_info.sType = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO;
      wait_info.semaphoreCount = 1;
      wait_info.pSemaphores = &timeline_sem_;
      wait_info.pValues = &timeline_value_;
      vkWaitSemaphores(vk_device_->vk_device(), &wait_info, UINT64_MAX);
    }
    vkDestroySemaphore(vk_device_->vk_device(), timeline_sem_, nullptr);
    timeline_sem_ = VK_NULL_HANDLE;
  }
  if (cmd_pool_ != VK_NULL_HANDLE) {
    vkDestroyCommandPool(vk_device_->vk_device(), cmd_pool_, nullptr);
    cmd_pool_ = VK_NULL_HANDLE;
    for (uint32_t i = 0; i < CMD_RING_SIZE; i++) {
      cmd_bufs_[i] = VK_NULL_HANDLE;
    }
  }
}

bool VulkanDeviceQueue::supports_local_atomic_sort() const
{
  return vk_device_->kernels().has_local_atomic_sort() &&
         vk_device_->dev_props().limits.maxComputeWorkGroupInvocations >= VULKAN_LOCAL_SIZE_SORT;
}

int VulkanDeviceQueue::num_sort_partitions(int max_num_paths, uint max_scene_shaders) const
{
  if (!supports_local_atomic_sort()) {
    return 1;
  }
  const uint max_shared_ints =
      vk_device_->dev_props().limits.maxComputeSharedMemorySize / uint(sizeof(int));
  if (max_scene_shaders < min(300u, max_shared_ints)) {
    return max(max_num_paths / 65536, 1);
  }
  return 1;
}

ConcurrentStatesParams VulkanDeviceQueue::concurrent_states_params() const
{
  size_t total = 0;
  size_t free_mem = 0;
  vk_device_->get_device_memory_info(total, free_mem);

  int baseline = 4194304;
  if (total > 0 && total < (size_t(8) << 30)) {
    if (total >= (size_t(4) << 30)) {
      baseline = 2097152;
    }
    else if (total >= (size_t(2) << 30)) {
      baseline = 1048576;
    }
    else {
      baseline = 524288;
    }
  }

  if (const char *env = getenv("CYCLES_VULKAN_MAX_STATES")) {
    const int parsed = atoi(env);
    if (parsed >= 1024) {
      baseline = parsed;
    }
  }

  ConcurrentStatesParams params;
  params.baseline = baseline;
  params.min = min(65536, baseline);
  params.max = baseline;
  params.reserve_percent = 10;
  return params;
}

void VulkanDeviceQueue::get_memory_info(size_t &total, size_t &free) const
{
  vk_device_->get_device_memory_info(total, free);
}

void VulkanDeviceQueue::init_execution()
{
  if (vk_device_->have_error()) {
    return;
  }
  vk_device_->load_image_info();
  debug_init_execution();
}

void VulkanDeviceQueue::load_image_info()
{
  if (vk_device_->have_error()) {
    return;
  }
  if (has_commands_) {
    synchronize();
  }
  vk_device_->load_image_info();
}

bool VulkanDeviceQueue::ensure_recording()
{
  if (recording_) {
    return true;
  }

  VkCommandBuffer cmd = active_cmd_buf();
  if (slot_needs_reset_[ring_idx_]) {
    const uint64_t required_val = slot_timeline_[ring_idx_];
    if (required_val > 0) {
      uint64_t completed = 0;
      VkResult wait_res = vkGetSemaphoreCounterValue(
          vk_device_->vk_device(), timeline_sem_, &completed);
      if (wait_res == VK_SUCCESS && completed < required_val) {
        VkSemaphoreWaitInfo wait_info{};
        wait_info.sType = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO;
        wait_info.semaphoreCount = 1;
        wait_info.pSemaphores = &timeline_sem_;
        wait_info.pValues = &required_val;
        wait_res = vkWaitSemaphores(vk_device_->vk_device(), &wait_info, UINT64_MAX);
      }
      if (wait_res != VK_SUCCESS) {
        vk_device_->mark_queue_dirty();
        vk_device_->set_error(string_printf("Vulkan: Waiting for ring slot %u failed (%s)",
                                            ring_idx_,
                                            vk_result_string(wait_res)));
        return false;
      }
    }

    VkResult reset_res = vkResetCommandBuffer(cmd, 0);
    if (reset_res != VK_SUCCESS) {
      vk_device_->set_error(
          string_printf("Vulkan: vkResetCommandBuffer failed (%s)", vk_result_string(reset_res)));
      return false;
    }
    slot_needs_reset_[ring_idx_] = false;
  }

  VkCommandBufferBeginInfo begin_info{};
  begin_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
  begin_info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;

  VkResult res = vkBeginCommandBuffer(cmd, &begin_info);
  if (res != VK_SUCCESS) {
    vk_device_->set_error(
        string_printf("Vulkan: vkBeginCommandBuffer failed (%s)", vk_result_string(res)));
    return false;
  }

  slot_needs_reset_[ring_idx_] = true;
  recording_ = true;
  has_commands_ = false;
  descriptor_set_bound_ = false;
  pending_compute_write_ = false;
  pending_transfer_write_ = false;
  return true;
}

void VulkanDeviceQueue::insert_barrier(const bool dst_is_transfer)
{
  if (!pending_compute_write_ && !pending_transfer_write_) {
    return;
  }

  if (vk_device_->support().has_synchronization2) {
    VkMemoryBarrier2 barrier{};
    barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER_2;
    if (pending_compute_write_) {
      barrier.srcStageMask |= VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT;
      barrier.srcAccessMask |= VK_ACCESS_2_SHADER_WRITE_BIT;
    }
    if (pending_transfer_write_) {
      barrier.srcStageMask |= VK_PIPELINE_STAGE_2_TRANSFER_BIT;
      barrier.srcAccessMask |= VK_ACCESS_2_TRANSFER_WRITE_BIT;
    }
    if (dst_is_transfer) {
      barrier.dstStageMask = VK_PIPELINE_STAGE_2_TRANSFER_BIT;
      barrier.dstAccessMask = VK_ACCESS_2_TRANSFER_READ_BIT | VK_ACCESS_2_TRANSFER_WRITE_BIT;
    }
    else {
      barrier.dstStageMask = VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT;
      barrier.dstAccessMask = VK_ACCESS_2_SHADER_READ_BIT | VK_ACCESS_2_SHADER_WRITE_BIT;
    }

    VkDependencyInfo dep{};
    dep.sType = VK_STRUCTURE_TYPE_DEPENDENCY_INFO;
    dep.memoryBarrierCount = 1;
    dep.pMemoryBarriers = &barrier;

    vkCmdPipelineBarrier2(active_cmd_buf(), &dep);
  }
  else {
    VkPipelineStageFlags src_stage = 0;
    VkAccessFlags src_access = 0;
    if (pending_compute_write_) {
      src_stage |= VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
      src_access |= VK_ACCESS_SHADER_WRITE_BIT;
    }
    if (pending_transfer_write_) {
      src_stage |= VK_PIPELINE_STAGE_TRANSFER_BIT;
      src_access |= VK_ACCESS_TRANSFER_WRITE_BIT;
    }

    VkMemoryBarrier barrier{};
    barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
    barrier.srcAccessMask = src_access;
    barrier.dstAccessMask = dst_is_transfer ?
                                (VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT) :
                                (VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT);

    vkCmdPipelineBarrier(active_cmd_buf(),
                         src_stage,
                         dst_is_transfer ? VK_PIPELINE_STAGE_TRANSFER_BIT :
                                           VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                         0,
                         1,
                         &barrier,
                         0,
                         nullptr,
                         0,
                         nullptr);
  }

  pending_compute_write_ = false;
  pending_transfer_write_ = false;
}

bool VulkanDeviceQueue::enqueue(const DeviceKernel kernel,
                                const int work_size,
                                const DeviceKernelArguments &args)
{
  if (vk_device_->have_error()) {
    return false;
  }
  if (work_size <= 0) {
    return true;
  }

  if (vk_device_->has_pending_image_info()) {
    if (has_commands_ && !synchronize()) {
      return false;
    }
    vk_device_->load_image_info();
    if (vk_device_->have_error()) {
      return false;
    }
  }

  debug_enqueue_begin(kernel, work_size);

  VulkanDeviceKernels &kernels = vk_device_->kernels();
  VkPipeline pipeline = kernels.get_or_load_pipeline(vk_device_, kernel);
  if (pipeline == VK_NULL_HANDLE) {
    if (!vk_device_->have_error()) {
      vk_device_->set_error(string_printf("Vulkan: Kernel \"%s\" is not loaded (missing .spv).",
                                          device_kernel_as_string(kernel)));
    }
    return false;
  }

  if (args.count > VULKAN_MAX_PUSH_ARGS) {
    vk_device_->set_error(string_printf("Vulkan: Kernel \"%s\" has %zu args (max %u).",
                                        device_kernel_as_string(kernel),
                                        args.count,
                                        VULKAN_MAX_PUSH_ARGS));
    return false;
  }

  const uint32_t local_size = kernels.local_size(kernel);
  const uint32_t group_count = divide_up(static_cast<uint32_t>(work_size), local_size);
  const uint32_t max_groups_x = vk_device_->dev_props().limits.maxComputeWorkGroupCount[0];
  if (group_count > max_groups_x) {
    vk_device_->set_error(
        string_printf("Vulkan: Dispatch workgroup count %u exceeds maxComputeWorkGroupCount[0] %u "
                      "for kernel \"%s\" (work_size=%d, local_size=%u).",
                      group_count,
                      max_groups_x,
                      device_kernel_as_string(kernel),
                      work_size,
                      local_size));
    return false;
  }

  VulkanPushArgs push{};
  push.params_bda = vk_device_->params_bda();
  push.work_size = static_cast<uint32_t>(work_size);
  push.arg_count = static_cast<uint32_t>(args.count);

  for (size_t i = 0; i < args.count; i++) {
    switch (args.types[i]) {
      case DeviceKernelArguments::POINTER: {
        uint64_t ptr = 0;
        memcpy(&ptr, args.values[i], sizeof(uint64_t));
        push.args[i] = ptr;
        break;
      }
      case DeviceKernelArguments::INT32:
      case DeviceKernelArguments::FLOAT32: {
        uint32_t val = 0;
        memcpy(&val, args.values[i], sizeof(uint32_t));
        push.args[i] = static_cast<uint64_t>(val);
        break;
      }
      case DeviceKernelArguments::KERNEL_FILM_CONVERT: {
        if (has_commands_) {
          if (!synchronize()) {
            return false;
          }
        }
        vk_device_->set_film_convert(*static_cast<const KernelFilmConvert *>(args.values[i]));
        push.args[i] = vk_device_->params_bda() + offsetof(VulkanKernelParams, film_convert);
        break;
      }
      default:
        vk_device_->set_error(string_printf("Vulkan: Unsupported argument type %d for kernel %s.",
                                            static_cast<int>(args.types[i]),
                                            device_kernel_as_string(kernel)));
        return false;
    }
  }

  if (!ensure_recording()) {
    return false;
  }

  insert_barrier(/*dst_is_transfer=*/false);

  VkCommandBuffer cmd = active_cmd_buf();
  vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline);
  if (!descriptor_set_bound_) {
    VkDescriptorSet params_set = vk_device_->params_descriptor_set();
    vkCmdBindDescriptorSets(cmd,
                            VK_PIPELINE_BIND_POINT_COMPUTE,
                            kernels.pipeline_layout(),
                            0,
                            1,
                            &params_set,
                            0,
                            nullptr);
    descriptor_set_bound_ = true;
  }
  vkCmdPushConstants(cmd,
                     kernels.pipeline_layout(),
                     VK_SHADER_STAGE_COMPUTE_BIT,
                     0,
                     sizeof(VulkanPushArgs),
                     &push);

  vkCmdDispatch(cmd, group_count, 1, 1);
  has_commands_ = true;
  pending_compute_write_ = true;

  if (debug_sync_each_dispatch_) {
    LOG_INFO << "Vulkan dispatch: " << device_kernel_as_string(kernel)
             << " work_size=" << work_size << " groups=" << group_count
             << " local=" << local_size;
    if (!synchronize()) {
      return false;
    }
  }

  debug_enqueue_end();
  return !vk_device_->have_error();
}

bool VulkanDeviceQueue::synchronize()
{
  if (vk_device_->have_error()) {
    return false;
  }

  if (!recording_) {
    return true;
  }

  VkCommandBuffer cmd = active_cmd_buf();
  VkResult res = vkEndCommandBuffer(cmd);
  recording_ = false;
  descriptor_set_bound_ = false;
  pending_compute_write_ = false;
  pending_transfer_write_ = false;
  if (res != VK_SUCCESS) {
    vk_device_->set_error(
        string_printf("Vulkan: vkEndCommandBuffer failed (%s)", vk_result_string(res)));
    has_commands_ = false;
    return false;
  }

  if (!has_commands_) {
    return true;
  }
  has_commands_ = false;

  const thread_scoped_lock lock(vk_device_->queue_mutex);

  const uint64_t signal_value = ++timeline_value_;

  VkTimelineSemaphoreSubmitInfo timeline_info{};
  timeline_info.sType = VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO;
  timeline_info.signalSemaphoreValueCount = 1;
  timeline_info.pSignalSemaphoreValues = &signal_value;

  VkSubmitInfo submit{};
  submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
  submit.pNext = &timeline_info;
  submit.commandBufferCount = 1;
  submit.pCommandBuffers = &cmd;
  submit.signalSemaphoreCount = 1;
  submit.pSignalSemaphores = &timeline_sem_;

  res = vkQueueSubmit(vk_device_->vk_queue(), 1, &submit, VK_NULL_HANDLE);
  if (res != VK_SUCCESS) {
    timeline_value_--;
    vk_device_->set_error(
        string_printf("Vulkan: vkQueueSubmit failed (%s)", vk_result_string(res)));
    return false;
  }

  slot_timeline_[ring_idx_] = signal_value;
  ring_idx_ = (ring_idx_ + 1) % CMD_RING_SIZE;

  /* Brief user-space poll (~40 us) to avoid kernel sleep latency on short dispatches. */
  uint64_t counter = 0;
  res = vkGetSemaphoreCounterValue(vk_device_->vk_device(), timeline_sem_, &counter);
  if (res == VK_SUCCESS && counter < signal_value) {
    const auto spin_start = std::chrono::steady_clock::now();
    constexpr auto max_spin = std::chrono::microseconds(40);
    while (counter < signal_value) {
      res = vkGetSemaphoreCounterValue(vk_device_->vk_device(), timeline_sem_, &counter);
      if (res != VK_SUCCESS || counter >= signal_value) {
        break;
      }
      if (std::chrono::steady_clock::now() - spin_start >= max_spin) {
        break;
      }
    }
  }
  if (res != VK_SUCCESS) {
    vk_device_->mark_queue_dirty();
    vk_device_->set_error(string_printf("Vulkan: vkGetSemaphoreCounterValue failed (%s)",
                                        vk_result_string(res)));
    return false;
  }

  if (counter < signal_value) {
    VkSemaphoreWaitInfo wait_info{};
    wait_info.sType = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO;
    wait_info.semaphoreCount = 1;
    wait_info.pSemaphores = &timeline_sem_;
    wait_info.pValues = &signal_value;

    res = vkWaitSemaphores(vk_device_->vk_device(), &wait_info, UINT64_MAX);
    if (res != VK_SUCCESS) {
      vk_device_->mark_queue_dirty();
      vk_device_->set_error(
          string_printf("Vulkan: vkWaitSemaphores failed (%s)", vk_result_string(res)));
      return false;
    }
  }

  debug_synchronize();
  return !vk_device_->have_error();
}

void VulkanDeviceQueue::zero_to_device(device_memory &mem)
{
  assert(mem.type != MEM_IMAGE_TEXTURE);

  if (mem.memory_size() == 0 || vk_device_->have_error()) {
    return;
  }

  if (mem.device_pointer == 0) {
    if (mem.type == MEM_GLOBAL) {
      vk_device_->global_alloc(mem);
    }
    else {
      vk_device_->mem_alloc(mem);
    }
  }

  VulkanMem vk_mem;
  if (!vk_device_->find_mem(mem.device_pointer, vk_mem)) {
    return;
  }

  if (!ensure_recording()) {
    return;
  }

  insert_barrier(/*dst_is_transfer=*/true);

  /* Record in-order GPU zero-fill (alloc_size is guaranteed 16-byte aligned). */
  vkCmdFillBuffer(active_cmd_buf(), vk_mem.buffer, 0, vk_mem.alloc_size, 0);
  has_commands_ = true;
  pending_transfer_write_ = true;
}

void VulkanDeviceQueue::copy_to_device(device_memory &mem)
{
  assert(mem.type != MEM_IMAGE_TEXTURE);

  const size_t size = mem.memory_size();
  if (size == 0 || vk_device_->have_error()) {
    return;
  }

  if (!mem.host_pointer) {
    return;
  }

  if (mem.device_pointer == 0) {
    if (mem.type == MEM_GLOBAL) {
      vk_device_->mem_copy_to(mem);
      return;
    }
    vk_device_->mem_alloc(mem);
    if (!mem.device_pointer) {
      return;
    }
  }

  VulkanMem vk_mem;
  if (!vk_device_->find_mem(mem.device_pointer, vk_mem)) {
    return;
  }

  /* Inline small 4-byte-aligned updates via vkCmdUpdateBuffer (<= 65,536 B) to avoid
   * flushing and stalling the active command buffer on host-side memcpy. */
  if (size <= 65536 && (size & 3) == 0 && size <= vk_mem.alloc_size) {
    if (!ensure_recording()) {
      return;
    }
    insert_barrier(/*dst_is_transfer=*/true);
    vkCmdUpdateBuffer(active_cmd_buf(), vk_mem.buffer, 0, size, mem.host_pointer);
    has_commands_ = true;
    pending_transfer_write_ = true;
    return;
  }

  /* Ensure any previously recorded GPU work referencing this buffer completes before
   * overwriting host-coherent memory from CPU. */
  if (has_commands_) {
    synchronize();
  }

  if (mem.type == MEM_GLOBAL) {
    vk_device_->mem_copy_to(mem);
    return;
  }

  if (size > vk_mem.alloc_size) {
    vk_device_->mem_free(mem);
    vk_device_->mem_alloc(mem);
    if (!vk_device_->find_mem(mem.device_pointer, vk_mem)) {
      return;
    }
  }

  vk_device_->upload_buffer_data(vk_mem, 0, mem.host_pointer, size);
}

void VulkanDeviceQueue::copy_from_device(device_memory &mem)
{
  assert(mem.type != MEM_GLOBAL && mem.type != MEM_IMAGE_TEXTURE);

  if (mem.memory_size() == 0 || vk_device_->have_error()) {
    return;
  }

  assert(mem.device_pointer != 0);
  assert(mem.host_pointer != nullptr);

  /* Flush and wait for pending GPU work so GPU writes are visible. */
  if (!synchronize()) {
    return;
  }

  VulkanMem vk_mem;
  if (!vk_device_->find_mem(mem.device_pointer, vk_mem)) {
    return;
  }

  vk_device_->download_buffer_data(vk_mem, 0, mem.host_pointer, mem.memory_size());
}

void *VulkanDeviceQueue::copy_from_device_synchronized(device_memory &mem,
                                                       vector<uint8_t> &storage)
{
  if (mem.memory_size() == 0 || vk_device_->have_error()) {
    return nullptr;
  }

  if (!synchronize()) {
    return nullptr;
  }

  VulkanMem vk_mem;
  if (!vk_device_->find_mem(mem.device_pointer, vk_mem)) {
    return nullptr;
  }

  storage.resize(mem.memory_size());
  if (!vk_device_->download_buffer_data(vk_mem, 0, storage.data(), mem.memory_size())) {
    return nullptr;
  }
  return storage.data();
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
