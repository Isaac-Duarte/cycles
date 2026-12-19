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
#  include "util/vector.h"

#  include <cstdlib>

CCL_NAMESPACE_BEGIN

VulkanDeviceKernels::VulkanDeviceKernels()
{
  for (int i = 0; i < DEVICE_KERNEL_NUM; i++) {
    pipelines_[i] = VK_NULL_HANDLE;
    local_sizes_[i] = vulkan_kernel_local_size(static_cast<DeviceKernel>(i));
  }
}

VulkanDeviceKernels::~VulkanDeviceKernels() = default;

bool VulkanDeviceKernels::init_layouts(VulkanDevice *device)
{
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

  return true;
}

void VulkanDeviceKernels::destroy(VkDevice vk_device)
{
  if (vk_device == VK_NULL_HANDLE) {
    return;
  }

  for (int i = 0; i < DEVICE_KERNEL_NUM; i++) {
    if (pipelines_[i] != VK_NULL_HANDLE) {
      vkDestroyPipeline(vk_device, pipelines_[i], nullptr);
      pipelines_[i] = VK_NULL_HANDLE;
    }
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

bool VulkanDeviceKernels::load_kernel(VulkanDevice *device,
                                      const string &shader_dir,
                                      const DeviceKernel kernel)
{
  if (available(kernel)) {
    return true;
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

  VkComputePipelineCreateInfo cp_info{};
  cp_info.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
  cp_info.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
  cp_info.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
  cp_info.stage.module = shader_module;
  cp_info.stage.pName = "main";
  cp_info.layout = pipeline_layout_;

  VkPipeline pipeline = VK_NULL_HANDLE;
  res = vkCreateComputePipelines(
      device->vk_device(), VK_NULL_HANDLE, 1, &cp_info, nullptr, &pipeline);

  vkDestroyShaderModule(device->vk_device(), shader_module, nullptr);

  if (res != VK_SUCCESS) {
    device->set_error(string_printf("Vulkan: vkCreateComputePipelines failed for %s (%s)",
                                    kernel_name,
                                    vk_result_string(res)));
    return false;
  }

  pipelines_[static_cast<int>(kernel)] = pipeline;
  local_sizes_[static_cast<int>(kernel)] = vulkan_kernel_local_size(kernel);
  LOG_DEBUG << "Vulkan: Loaded kernel " << kernel_name << " (" << bytes.size() << " bytes)";
  return true;
}

bool VulkanDeviceKernels::load(VulkanDevice *device, const uint64_t /*kernel_features*/)
{
  string shader_dir;
  if (const char *env_dir = getenv("CYCLES_VULKAN_SHADER_DIR")) {
    if (env_dir[0] != '\0') {
      shader_dir = env_dir;
    }
  }
  if (shader_dir.empty()) {
    shader_dir = path_get("lib/vulkan");
  }

  LOG_INFO << "Vulkan: Loading SPIR-V kernels from " << shader_dir;

  int loaded_count = 0;
  string missing_core;

  for (int i = 0; i < DEVICE_KERNEL_NUM; i++) {
    const DeviceKernel kernel = static_cast<DeviceKernel>(i);
    if (!device_kernel_has_gpu_function(kernel)) {
      continue;
    }

    if (load_kernel(device, shader_dir, kernel)) {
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

  LOG_INFO << "Vulkan: Loaded " << loaded_count << " compute pipelines.";

  if (!missing_core.empty() && getenv("CYCLES_VULKAN_ALLOW_MISSING_KERNELS") == nullptr) {
    device->set_error(string_printf("Vulkan: Missing required core SPIR-V kernels in %s: %s",
                                    shader_dir.c_str(),
                                    missing_core.c_str()));
    return false;
  }

  return true;
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
