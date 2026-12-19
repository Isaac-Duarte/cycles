/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifdef WITH_VULKAN

#  include "device/vulkan/kernel.h"

#  include "device/vulkan/device_impl.h"
#  include "device/vulkan/util.h"

#  include "util/log.h"
#  include "util/path.h"
#  include "util/string.h"
#  include "util/time.h"
#  include "util/vector.h"

#  include <cstdlib>
#  include <filesystem>
#  ifdef _WIN32
#    include <process.h>
#  else
#    include <unistd.h>
#  endif

CCL_NAMESPACE_BEGIN

VulkanDeviceKernels::VulkanDeviceKernels()
{
  if (const char *env_spec = getenv("CYCLES_VULKAN_SPEC_CONSTANTS")) {
    if (env_spec[0] != '\0') {
      use_specialization_ = (atoi(env_spec) != 0);
    }
  }
  for (int i = 0; i < DEVICE_KERNEL_NUM; i++) {
    pipelines_[i] = VK_NULL_HANDLE;
    loaded_[i].store(false, std::memory_order_relaxed);
    local_sizes_[i] = vulkan_kernel_local_size(static_cast<DeviceKernel>(i));
  }
}

VulkanDeviceKernels::~VulkanDeviceKernels() = default;

string VulkanDeviceKernels::resolve_shader_dir()
{
  if (const char *env_dir = getenv("CYCLES_VULKAN_SHADER_DIR")) {
    if (env_dir[0] != '\0') {
      return string(env_dir);
    }
  }
  return path_get("lib/vulkan");
}

bool VulkanDeviceKernels::init_layouts(VulkanDevice *device)
{
  shader_dir_ = resolve_shader_dir();

  has_local_atomic_sort_ =
      path_exists(path_join(shader_dir_, "integrator_sort_bucket_pass.spv")) &&
      path_exists(path_join(shader_dir_, "integrator_sort_write_pass.spv"));
  if (const char *env_sort = getenv("CYCLES_VULKAN_LOCAL_ATOMIC_SORT")) {
    if (env_sort[0] != '\0' && atoi(env_sort) == 0) {
      has_local_atomic_sort_ = false;
    }
  }

  const bool bindless = device->support().has_bindless_textures;
  const bool hwrt = device->support().has_hwrt;

  vector<VkDescriptorSetLayoutBinding> bindings;
  vector<VkDescriptorBindingFlags> binding_flags;

  /* binding 0: VulkanKernelParams SSBO */
  VkDescriptorSetLayoutBinding params_binding{};
  params_binding.binding = 0;
  params_binding.descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
  params_binding.descriptorCount = 1;
  params_binding.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
  bindings.push_back(params_binding);
  binding_flags.push_back(0);

  /* binding 1: Top-level acceleration structure (TLAS) for VK_KHR_ray_query */
  if (hwrt) {
    VkDescriptorSetLayoutBinding tlas_binding{};
    tlas_binding.binding = 1;
    tlas_binding.descriptorType = VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR;
    tlas_binding.descriptorCount = 1;
    tlas_binding.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    bindings.push_back(tlas_binding);
    binding_flags.push_back(0);
  }

  if (bindless) {
    const VkDescriptorBindingFlags bindless_flags =
        VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT | VK_DESCRIPTOR_BINDING_UPDATE_AFTER_BIND_BIT;

    /* binding 2: bindless 2D textures */
    VkDescriptorSetLayoutBinding tex2d_binding{};
    tex2d_binding.binding = 2;
    tex2d_binding.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    tex2d_binding.descriptorCount = VULKAN_MAX_BINDLESS_IMAGES_2D;
    tex2d_binding.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    bindings.push_back(tex2d_binding);
    binding_flags.push_back(bindless_flags);

    /* binding 3: bindless 3D textures */
    VkDescriptorSetLayoutBinding tex3d_binding{};
    tex3d_binding.binding = 3;
    tex3d_binding.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    tex3d_binding.descriptorCount = VULKAN_MAX_BINDLESS_IMAGES_3D;
    tex3d_binding.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    bindings.push_back(tex3d_binding);
    binding_flags.push_back(bindless_flags);

    /* binding 4: bindless per-object acceleration structures (1-instance world-space TLASes).
     * Keep a 1-slot partially-bound placeholder when UPDATE_AFTER_BIND for AS is unavailable so
     * shaders declaring `vk_blas[]` still match the unified pipeline layout and fall back cleanly. */
    if (hwrt) {
      const bool bindless_blas = device->support().has_bindless_blas;
      VkDescriptorSetLayoutBinding blas_binding{};
      blas_binding.binding = 4;
      blas_binding.descriptorType = VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR;
      blas_binding.descriptorCount = bindless_blas ? VULKAN_MAX_BINDLESS_BLAS : 1u;
      blas_binding.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
      bindings.push_back(blas_binding);
      binding_flags.push_back(bindless_blas ? bindless_flags :
                                              VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT);
    }
  }

  VkDescriptorSetLayoutBindingFlagsCreateInfo flags_info{};
  flags_info.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_BINDING_FLAGS_CREATE_INFO;
  flags_info.bindingCount = static_cast<uint32_t>(binding_flags.size());
  flags_info.pBindingFlags = binding_flags.data();

  VkDescriptorSetLayoutCreateInfo dsl_info{};
  dsl_info.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
  dsl_info.pNext = bindless ? &flags_info : nullptr;
  dsl_info.flags = bindless ? VK_DESCRIPTOR_SET_LAYOUT_CREATE_UPDATE_AFTER_BIND_POOL_BIT : 0;
  dsl_info.bindingCount = static_cast<uint32_t>(bindings.size());
  dsl_info.pBindings = bindings.data();

  VkResult res = vkCreateDescriptorSetLayout(
      device->vk_device(), &dsl_info, nullptr, &descriptor_set_layout_);
  if (res != VK_SUCCESS) {
    device->set_error(
        string_printf("Vulkan: vkCreateDescriptorSetLayout failed (%s)", vk_result_string(res)));
    return false;
  }

  VkPushConstantRange push_range{};
  push_range.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
  push_range.offset = 0;
  push_range.size = sizeof(VulkanPushArgs);

  VkPipelineLayoutCreateInfo pl_info{};
  pl_info.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
  pl_info.setLayoutCount = 1;
  pl_info.pSetLayouts = &descriptor_set_layout_;
  pl_info.pushConstantRangeCount = 1;
  pl_info.pPushConstantRanges = &push_range;

  res = vkCreatePipelineLayout(device->vk_device(), &pl_info, nullptr, &pipeline_layout_);
  if (res != VK_SUCCESS) {
    device->set_error(
        string_printf("Vulkan: vkCreatePipelineLayout failed (%s)", vk_result_string(res)));
    return false;
  }

  /* Best-effort persistent on-disk VkPipelineCache keyed by GPU & driver version. */
  const VkPhysicalDeviceProperties &dev_props = device->dev_props();
  pipeline_cache_path_ = path_cache_get(string_printf("vulkan_pipeline_cache_%04x_%04x_%08x.bin",
                                                      dev_props.vendorID,
                                                      dev_props.deviceID,
                                                      dev_props.driverVersion));
  vector<uint8_t> cache_bytes;
  if (path_exists(pipeline_cache_path_)) {
    if (!path_read_binary(pipeline_cache_path_, cache_bytes)) {
      cache_bytes.clear();
    }
  }
  initial_cache_size_ = cache_bytes.size();

  VkPipelineCacheCreateInfo cache_info{};
  cache_info.sType = VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO;
  cache_info.initialDataSize = cache_bytes.size();
  cache_info.pInitialData = cache_bytes.empty() ? nullptr : cache_bytes.data();

  res = vkCreatePipelineCache(device->vk_device(), &cache_info, nullptr, &pipeline_cache_);
  if (res != VK_SUCCESS && !cache_bytes.empty()) {
    LOG_WARNING << "Vulkan: Ignoring invalid pipeline cache at " << pipeline_cache_path_ << " ("
                << vk_result_string(res) << "), starting fresh.";
    cache_info.initialDataSize = 0;
    cache_info.pInitialData = nullptr;
    initial_cache_size_ = 0;
    res = vkCreatePipelineCache(device->vk_device(), &cache_info, nullptr, &pipeline_cache_);
  }
  if (res != VK_SUCCESS) {
    LOG_WARNING << "Vulkan: vkCreatePipelineCache failed (" << vk_result_string(res)
                << "), continuing without pipeline cache.";
    pipeline_cache_ = VK_NULL_HANDLE;
  }
  else if (!cache_bytes.empty()) {
    LOG_INFO << "Vulkan: Loaded pipeline cache from " << pipeline_cache_path_ << " ("
             << cache_bytes.size() << " bytes)";
  }

  return true;
}

void VulkanDeviceKernels::save_pipeline_cache(VkDevice vk_device)
{
  if (vk_device == VK_NULL_HANDLE || pipeline_cache_ == VK_NULL_HANDLE ||
      !pipeline_cache_dirty_ || pipeline_cache_path_.empty())
  {
    return;
  }

  size_t cache_size = 0;
  VkResult res = vkGetPipelineCacheData(vk_device, pipeline_cache_, &cache_size, nullptr);
  if (res != VK_SUCCESS || cache_size == 0) {
    return;
  }

  vector<uint8_t> data(cache_size);
  res = vkGetPipelineCacheData(vk_device, pipeline_cache_, &cache_size, data.data());
  if (res != VK_SUCCESS && res != VK_INCOMPLETE) {
    LOG_WARNING << "Vulkan: vkGetPipelineCacheData failed (" << vk_result_string(res) << ").";
    return;
  }
  data.resize(cache_size);

#  ifdef _WIN32
  const int pid = _getpid();
#  else
  const int pid = static_cast<int>(getpid());
#  endif
  const string tmp_path = string_printf("%s.tmp.%d", pipeline_cache_path_.c_str(), pid);

  if (path_write_binary(tmp_path, data)) {
    std::error_code ec;
    std::filesystem::rename(tmp_path, pipeline_cache_path_, ec);
    if (ec) {
      path_remove(tmp_path);
      if (!path_write_binary(pipeline_cache_path_, data)) {
        LOG_WARNING << "Vulkan: Failed to save pipeline cache to " << pipeline_cache_path_;
        return;
      }
    }
    LOG_INFO << "Vulkan: Saved pipeline cache to " << pipeline_cache_path_ << " (" << data.size()
             << " bytes)";
    pipeline_cache_dirty_ = false;
  }
  else {
    LOG_WARNING << "Vulkan: Failed to save pipeline cache to " << pipeline_cache_path_;
  }
}

void VulkanDeviceKernels::destroy(VkDevice vk_device)
{
  if (vk_device == VK_NULL_HANDLE) {
    return;
  }

  const thread_scoped_lock lock(kernel_mutex_);

  save_pipeline_cache(vk_device);

  for (int i = 0; i < DEVICE_KERNEL_NUM; i++) {
    for (auto &entry : pipeline_variants_[i]) {
      if (entry.second != VK_NULL_HANDLE) {
        vkDestroyPipeline(vk_device, entry.second, nullptr);
      }
    }
    pipeline_variants_[i].clear();
    pipelines_[i] = VK_NULL_HANDLE;
    loaded_[i].store(false, std::memory_order_relaxed);
  }

  if (pipeline_cache_ != VK_NULL_HANDLE) {
    vkDestroyPipelineCache(vk_device, pipeline_cache_, nullptr);
    pipeline_cache_ = VK_NULL_HANDLE;
  }

  if (pipeline_layout_ != VK_NULL_HANDLE) {
    vkDestroyPipelineLayout(vk_device, pipeline_layout_, nullptr);
    pipeline_layout_ = VK_NULL_HANDLE;
  }

  if (descriptor_set_layout_ != VK_NULL_HANDLE) {
    vkDestroyDescriptorSetLayout(vk_device, descriptor_set_layout_, nullptr);
    descriptor_set_layout_ = VK_NULL_HANDLE;
  }
}

bool VulkanDeviceKernels::is_core_kernel(const DeviceKernel kernel)
{
  switch (kernel) {
    case DEVICE_KERNEL_INTEGRATOR_RESET:
    case DEVICE_KERNEL_INTEGRATOR_INIT_FROM_CAMERA:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_CLOSEST:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_BACKGROUND:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE:
    case DEVICE_KERNEL_INTEGRATOR_QUEUED_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_SORTED_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_TERMINATED_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_COMPACT_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_COMPACT_STATES:
    case DEVICE_KERNEL_PREFIX_SUM:
      return true;
    default:
      return false;
  }
}

bool VulkanDeviceKernels::should_preload_kernel(const DeviceKernel kernel,
                                                const uint64_t kernel_features) const
{
  switch (kernel) {
    /* Core wavefront kernels (always preloaded). */
    case DEVICE_KERNEL_INTEGRATOR_RESET:
    case DEVICE_KERNEL_INTEGRATOR_INIT_FROM_CAMERA:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_CLOSEST:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_SHADOW:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_BACKGROUND:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SHADOW:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_NEE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_FORWARD:
    case DEVICE_KERNEL_INTEGRATOR_QUEUED_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_QUEUED_SHADOW_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_ACTIVE_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_SORTED_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_TERMINATED_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_TERMINATED_SHADOW_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_COMPACT_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_COMPACT_STATES:
    case DEVICE_KERNEL_INTEGRATOR_COMPACT_SHADOW_PATHS_ARRAY:
    case DEVICE_KERNEL_INTEGRATOR_COMPACT_SHADOW_STATES:
    case DEVICE_KERNEL_PREFIX_SUM:
    case DEVICE_KERNEL_ADAPTIVE_SAMPLING_CONVERGENCE_CHECK:
    case DEVICE_KERNEL_ADAPTIVE_SAMPLING_CONVERGENCE_FILTER_X:
    case DEVICE_KERNEL_ADAPTIVE_SAMPLING_CONVERGENCE_FILTER_Y:
      return true;

    case DEVICE_KERNEL_INTEGRATOR_SORT_BUCKET_PASS:
    case DEVICE_KERNEL_INTEGRATOR_SORT_WRITE_PASS:
      return has_local_atomic_sort_;

    /* Feature-gated optional heavy kernels. */
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_MNEE:
      return (kernel_features & KERNEL_FEATURE_MNEE) != 0;

    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_SUBSURFACE:
      return (kernel_features & KERNEL_FEATURE_SUBSURFACE) != 0;

    case DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE_RAYTRACE:
      return (kernel_features & KERNEL_FEATURE_NODE_RAYTRACE) != 0;

    case DEVICE_KERNEL_SHADER_EVAL_VOLUME_DENSITY:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_VOLUME_STACK:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_VOLUME:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_VOLUME_RAY_MARCHING:
    case DEVICE_KERNEL_VOLUME_GUIDING_FILTER_X:
    case DEVICE_KERNEL_VOLUME_GUIDING_FILTER_Y:
      return (kernel_features & KERNEL_FEATURE_VOLUME) != 0;

    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_DEDICATED_LIGHT:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_DEDICATED_LIGHT:
      return (kernel_features & (KERNEL_FEATURE_LIGHT_LINKING | KERNEL_FEATURE_SHADOW_LINKING)) !=
             0;

    /* Film convert, shader_eval_*, cryptomatte_postprocess, and other optional kernels
     * compile lazily on first enqueue(). */
    default:
      return false;
  }
}

bool VulkanDeviceKernels::kernel_uses_hwrt(const DeviceKernel kernel)
{
  switch (kernel) {
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_CLOSEST:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_SHADOW:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_SUBSURFACE:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_VOLUME_STACK:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_DEDICATED_LIGHT:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_MNEE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE_RAYTRACE:
      return true;
    default:
      return false;
  }
}

bool VulkanDeviceKernels::kernel_uses_svm(const DeviceKernel kernel)
{
  switch (kernel) {
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SURFACE_RAYTRACE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_SHADOW:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_BACKGROUND:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_NEE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_LIGHT_FORWARD:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_DEDICATED_LIGHT:
    case DEVICE_KERNEL_INTEGRATOR_INTERSECT_MNEE:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_VOLUME:
    case DEVICE_KERNEL_INTEGRATOR_SHADE_VOLUME_RAY_MARCHING:
    case DEVICE_KERNEL_SHADER_EVAL_BACKGROUND:
    case DEVICE_KERNEL_SHADER_EVAL_DISPLACE:
    case DEVICE_KERNEL_SHADER_EVAL_VOLUME_DENSITY:
      return true;
    default:
      return false;
  }
}

VulkanSpecKey VulkanDeviceKernels::kernel_effective_spec(const DeviceKernel kernel,
                                                         const VulkanSpecKey &raw)
{
  VulkanSpecKey eff{};
  eff.use_hwrt = kernel_uses_hwrt(kernel) ? raw.use_hwrt : 1u;
  if (kernel_uses_svm(kernel)) {
    eff.svm_stack_size = raw.svm_stack_size;
    eff.svm_features = raw.svm_features;
    eff.max_closures = raw.max_closures;
  }
  else {
    eff.svm_stack_size = 32u;
    eff.svm_features = VULKAN_SVM_FEATURE_ALL;
    eff.max_closures = 4u;
  }
  return eff;
}

void VulkanDeviceKernels::apply_spec_key_locked()
{
  for (int i = 0; i < DEVICE_KERNEL_NUM; i++) {
    if (!loaded_[i].load(std::memory_order_relaxed)) {
      continue;
    }
    const DeviceKernel kernel = static_cast<DeviceKernel>(i);
    const VulkanSpecKey eff = kernel_effective_spec(kernel, spec_key_);
    if (eff == active_specs_[i]) {
      continue;
    }

    /* Check if this specialized pipeline variant was already compiled earlier. */
    VkPipeline cached = VK_NULL_HANDLE;
    for (const auto &entry : pipeline_variants_[i]) {
      if (entry.first == eff) {
        cached = entry.second;
        break;
      }
    }
    if (cached != VK_NULL_HANDLE) {
      pipelines_[i] = cached;
      active_specs_[i] = eff;
    }
    else {
      loaded_[i].store(false, std::memory_order_release);
    }
  }
}

void VulkanDeviceKernels::set_spec_hwrt(const bool use_hwrt)
{
  const thread_scoped_lock lock(kernel_mutex_);
  const uint32_t hwrt_val = use_hwrt ? 1u : 0u;
  if (spec_key_.use_hwrt == hwrt_val) {
    return;
  }
  spec_key_.use_hwrt = hwrt_val;
  apply_spec_key_locked();
}

void VulkanDeviceKernels::set_spec_from_kernel_data(const uint32_t svm_features,
                                                    const uint32_t max_closures)
{
  const thread_scoped_lock lock(kernel_mutex_);
  kd_svm_features_ = svm_features;
  uint32_t merged_features = kd_svm_features_;
  if (bsdf_scan_valid_) {
    if (!bsdf_has_principled_) {
      merged_features &= ~VULKAN_SVM_FEATURE_PRINCIPLED;
    }
    if (!bsdf_has_glossy_glass_) {
      merged_features &= ~VULKAN_SVM_FEATURE_GLOSSY_GLASS;
    }
  }

  const uint32_t clamped_closures = (max_closures <= 4u) ? 4u : 8u;
  const bool changed = (spec_key_.svm_features != merged_features) ||
                       (spec_key_.max_closures != clamped_closures);
  spec_key_.svm_features = merged_features;
  spec_key_.max_closures = clamped_closures;
  svm_spec_ready_ = true;
  if (changed) {
    apply_spec_key_locked();
  }
}

void VulkanDeviceKernels::set_spec_from_svm_scan(const uint32_t svm_stack_size,
                                                 const bool refine_bsdf,
                                                 const bool has_principled,
                                                 const bool has_glossy_glass)
{
  const thread_scoped_lock lock(kernel_mutex_);
  bsdf_scan_valid_ = refine_bsdf;
  bsdf_has_principled_ = has_principled;
  bsdf_has_glossy_glass_ = has_glossy_glass;

  uint32_t merged_features = kd_svm_features_;
  if (bsdf_scan_valid_) {
    if (!bsdf_has_principled_) {
      merged_features &= ~VULKAN_SVM_FEATURE_PRINCIPLED;
    }
    if (!bsdf_has_glossy_glass_) {
      merged_features &= ~VULKAN_SVM_FEATURE_GLOSSY_GLASS;
    }
  }

  const bool changed = (spec_key_.svm_stack_size != svm_stack_size) ||
                       (spec_key_.svm_features != merged_features);
  spec_key_.svm_stack_size = svm_stack_size;
  spec_key_.svm_features = merged_features;
  svm_spec_ready_ = true;
  if (changed) {
    apply_spec_key_locked();
  }
}

bool VulkanDeviceKernels::load_kernel_locked(VulkanDevice *device,
                                             const string &shader_dir,
                                             const DeviceKernel kernel,
                                             const bool log_timing)
{
  const int idx = static_cast<int>(kernel);
  const VulkanSpecKey raw_spec = use_specialization_ ? spec_key_ :
                                                       VulkanSpecKey{1u, 64u, VULKAN_SVM_FEATURE_ALL, 4u};
  const VulkanSpecKey eff_spec = kernel_effective_spec(kernel, raw_spec);

  if (loaded_[idx].load(std::memory_order_relaxed) && active_specs_[idx] == eff_spec) {
    return true;
  }

  /* Check per-kernel compiled variant cache first. */
  for (const auto &entry : pipeline_variants_[idx]) {
    if (entry.first == eff_spec && entry.second != VK_NULL_HANDLE) {
      pipelines_[idx] = entry.second;
      active_specs_[idx] = eff_spec;
      loaded_[idx].store(true, std::memory_order_release);
      return true;
    }
  }

  if (!device_kernel_has_gpu_function(kernel)) {
    return false;
  }

  const char *kernel_name = device_kernel_as_string(kernel);
  const string spv_path = path_join(shader_dir, string(kernel_name) + ".spv");

  if (!path_exists(spv_path)) {
    if (is_core_kernel(kernel)) {
      LOG_ERROR << "Vulkan: Missing required core shader: " << spv_path;
    }
    else {
      LOG_DEBUG << "Vulkan: Optional shader not present: " << spv_path;
    }
    return false;
  }

  const double start_time = log_timing ? time_dt() : 0.0;

  vector<uint8_t> bytes;
  if (!path_read_binary(spv_path, bytes) || bytes.empty() || (bytes.size() % 4) != 0) {
    device->set_error(
        string_printf("Vulkan: Failed to read valid SPIR-V binary: %s", spv_path.c_str()));
    return false;
  }

  VkShaderModuleCreateInfo sm_info{};
  sm_info.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
  sm_info.codeSize = bytes.size();
  sm_info.pCode = reinterpret_cast<const uint32_t *>(bytes.data());

  VkShaderModule shader_module = VK_NULL_HANDLE;
  VkResult res = vkCreateShaderModule(device->vk_device(), &sm_info, nullptr, &shader_module);
  if (res != VK_SUCCESS) {
    device->set_error(string_printf("Vulkan: vkCreateShaderModule failed for %s (%s)",
                                    kernel_name,
                                    vk_result_string(res)));
    return false;
  }

  const uint32_t spec_data[4] = {
      eff_spec.use_hwrt,
      eff_spec.svm_stack_size,
      eff_spec.svm_features,
      eff_spec.max_closures,
  };
  const VkSpecializationMapEntry spec_entries[4] = {
      {VULKAN_SPEC_ID_USE_HWRT, 0 * sizeof(uint32_t), sizeof(uint32_t)},
      {VULKAN_SPEC_ID_SVM_STACK_SIZE, 1 * sizeof(uint32_t), sizeof(uint32_t)},
      {VULKAN_SPEC_ID_SVM_FEATURES, 2 * sizeof(uint32_t), sizeof(uint32_t)},
      {VULKAN_SPEC_ID_MAX_CLOSURES, 3 * sizeof(uint32_t), sizeof(uint32_t)},
  };
  VkSpecializationInfo spec_info{};
  spec_info.mapEntryCount = 4;
  spec_info.pMapEntries = spec_entries;
  spec_info.dataSize = sizeof(spec_data);
  spec_info.pData = spec_data;

  VkComputePipelineCreateInfo cp_info{};
  cp_info.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
  cp_info.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
  cp_info.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
  cp_info.stage.module = shader_module;
  cp_info.stage.pName = "main";
  cp_info.stage.pSpecializationInfo = use_specialization_ ? &spec_info : nullptr;
  cp_info.layout = pipeline_layout_;

  VkPipeline pipeline = VK_NULL_HANDLE;
  res = vkCreateComputePipelines(
      device->vk_device(), pipeline_cache_, 1, &cp_info, nullptr, &pipeline);

  vkDestroyShaderModule(device->vk_device(), shader_module, nullptr);

  if (res != VK_SUCCESS) {
    device->set_error(string_printf("Vulkan: vkCreateComputePipelines failed for %s (%s)",
                                    kernel_name,
                                    vk_result_string(res)));
    return false;
  }

  pipeline_variants_[idx].emplace_back(eff_spec, pipeline);
  pipelines_[idx] = pipeline;
  active_specs_[idx] = eff_spec;
  local_sizes_[idx] = vulkan_kernel_local_size(kernel);
  pipeline_cache_dirty_ = true;
  loaded_[idx].store(true, std::memory_order_release);

  if (log_timing) {
    LOG_INFO << "Vulkan: Lazily compiled pipeline " << kernel_name << " (hwrt=" << eff_spec.use_hwrt
             << ", stack=" << eff_spec.svm_stack_size
             << ", svm_feat=0x" << string_printf("%x", eff_spec.svm_features)
             << ", closures=" << eff_spec.max_closures << ") in "
             << string_printf("%.1f ms", (time_dt() - start_time) * 1000.0);
  }
  else {
    LOG_DEBUG << "Vulkan: Loaded kernel " << kernel_name << " (" << bytes.size() << " bytes)";
  }
  return true;
}

VkPipeline VulkanDeviceKernels::get_or_load_pipeline(VulkanDevice *device,
                                                     const DeviceKernel kernel)
{
  const int idx = static_cast<int>(kernel);
  if (loaded_[idx].load(std::memory_order_acquire)) {
    return pipelines_[idx];
  }

  const thread_scoped_lock lock(kernel_mutex_);
  if (!loaded_[idx].load(std::memory_order_relaxed)) {
    if (shader_dir_.empty()) {
      shader_dir_ = resolve_shader_dir();
    }
    load_kernel_locked(device, shader_dir_, kernel, /*log_timing=*/true);
  }
  return pipelines_[idx];
}

bool VulkanDeviceKernels::load(VulkanDevice *device, const uint64_t kernel_features)
{
  const thread_scoped_lock lock(kernel_mutex_);

  shader_dir_ = resolve_shader_dir();
  LOG_INFO << "Vulkan: Loading SPIR-V kernels from " << shader_dir_;

  /* Set initial HWRT specialization from BVH layout mask before preloading intersect kernels. */
  const uint32_t hwrt_val =
      (device->get_bvh_layout_mask(kernel_features) == BVH_LAYOUT_VULKAN) ? 1u : 0u;
  if (spec_key_.use_hwrt != hwrt_val) {
    spec_key_.use_hwrt = hwrt_val;
    apply_spec_key_locked();
  }

  const double start_time = time_dt();
  int loaded_count = 0;
  int already_loaded_count = 0;
  string missing_core;

  for (int i = 0; i < DEVICE_KERNEL_NUM; i++) {
    const DeviceKernel kernel = static_cast<DeviceKernel>(i);
    if (!device_kernel_has_gpu_function(kernel)) {
      continue;
    }
    if (!should_preload_kernel(kernel, kernel_features)) {
      continue;
    }

    /* Defer compiling heavy SVM shaders until KernelData & svm_nodes arrive so we never
     * double-compile them once with unspecialized defaults and again with scene features. */
    if (use_specialization_ && kernel_uses_svm(kernel) && !svm_spec_ready_) {
      const string spv_path = path_join(shader_dir_, string(device_kernel_as_string(kernel)) + ".spv");
      if (!path_exists(spv_path) && is_core_kernel(kernel)) {
        if (!missing_core.empty()) {
          missing_core += ", ";
        }
        missing_core += device_kernel_as_string(kernel);
      }
      continue;
    }

    if (loaded_[i].load(std::memory_order_relaxed)) {
      already_loaded_count++;
      continue;
    }

    if (load_kernel_locked(device, shader_dir_, kernel)) {
      loaded_count++;
    }
    else {
      if (device->have_error()) {
        return false;
      }
      if (is_core_kernel(kernel)) {
        if (!missing_core.empty()) {
          missing_core += ", ";
        }
        missing_core += device_kernel_as_string(kernel);
      }
    }
  }

  const double elapsed_ms = (time_dt() - start_time) * 1000.0;
  LOG_INFO << "Vulkan: Loaded " << (loaded_count + already_loaded_count) << " compute pipelines ("
           << loaded_count << " compiled in " << string_printf("%.1f ms", elapsed_ms) << ").";

  /* Persist cold cache immediately so subsequent runs benefit even if interrupted. */
  if (initial_cache_size_ == 0 && pipeline_cache_dirty_) {
    save_pipeline_cache(device->vk_device());
  }

  if (!missing_core.empty() && getenv("CYCLES_VULKAN_ALLOW_MISSING_KERNELS") == nullptr) {
    device->set_error(string_printf("Vulkan: Missing required core SPIR-V kernels in %s: %s",
                                    shader_dir_.c_str(),
                                    missing_core.c_str()));
    return false;
  }

  return true;
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
