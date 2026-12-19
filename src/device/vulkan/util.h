/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#pragma once

#ifdef WITH_VULKAN

#  include <vulkan/vulkan.h>

#  include <cstring>

#  include "kernel/device/vulkan/params.h"
#  include "util/string.h"
#  include "util/vector.h"

CCL_NAMESPACE_BEGIN

inline const char *vk_result_string(const VkResult result)
{
  switch (result) {
    case VK_SUCCESS:
      return "VK_SUCCESS";
    case VK_NOT_READY:
      return "VK_NOT_READY";
    case VK_TIMEOUT:
      return "VK_TIMEOUT";
    case VK_EVENT_SET:
      return "VK_EVENT_SET";
    case VK_EVENT_RESET:
      return "VK_EVENT_RESET";
    case VK_INCOMPLETE:
      return "VK_INCOMPLETE";
    case VK_ERROR_OUT_OF_HOST_MEMORY:
      return "VK_ERROR_OUT_OF_HOST_MEMORY";
    case VK_ERROR_OUT_OF_DEVICE_MEMORY:
      return "VK_ERROR_OUT_OF_DEVICE_MEMORY";
    case VK_ERROR_INITIALIZATION_FAILED:
      return "VK_ERROR_INITIALIZATION_FAILED";
    case VK_ERROR_DEVICE_LOST:
      return "VK_ERROR_DEVICE_LOST";
    case VK_ERROR_MEMORY_MAP_FAILED:
      return "VK_ERROR_MEMORY_MAP_FAILED";
    case VK_ERROR_LAYER_NOT_PRESENT:
      return "VK_ERROR_LAYER_NOT_PRESENT";
    case VK_ERROR_EXTENSION_NOT_PRESENT:
      return "VK_ERROR_EXTENSION_NOT_PRESENT";
    case VK_ERROR_FEATURE_NOT_PRESENT:
      return "VK_ERROR_FEATURE_NOT_PRESENT";
    case VK_ERROR_INCOMPATIBLE_DRIVER:
      return "VK_ERROR_INCOMPATIBLE_DRIVER";
    case VK_ERROR_TOO_MANY_OBJECTS:
      return "VK_ERROR_TOO_MANY_OBJECTS";
    case VK_ERROR_FORMAT_NOT_SUPPORTED:
      return "VK_ERROR_FORMAT_NOT_SUPPORTED";
    case VK_ERROR_FRAGMENTED_POOL:
      return "VK_ERROR_FRAGMENTED_POOL";
    case VK_ERROR_OUT_OF_POOL_MEMORY:
      return "VK_ERROR_OUT_OF_POOL_MEMORY";
    default:
      return "VK_ERROR_UNKNOWN";
  }
}

inline VkResult vulkan_create_instance(VkInstance &out_instance)
{
  uint32_t loader_version = VK_API_VERSION_1_0;
  if (vkEnumerateInstanceVersion(&loader_version) != VK_SUCCESS) {
    loader_version = VK_API_VERSION_1_0;
  }

  /* Request Vulkan 1.3 (or 1.4 if headers and loader support it, capped at 1.4). */
  uint32_t api_version = VK_API_VERSION_1_3;
#  ifdef VK_API_VERSION_1_4
  if (loader_version >= VK_API_VERSION_1_4) {
    api_version = VK_API_VERSION_1_4;
  }
  else
#  endif
      if (loader_version < VK_API_VERSION_1_3)
  {
    api_version = loader_version;
  }

  VkApplicationInfo app_info{};
  app_info.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
  app_info.pApplicationName = "Cycles";
  app_info.applicationVersion = VK_MAKE_VERSION(1, 0, 0);
  app_info.pEngineName = "Cycles";
  app_info.engineVersion = VK_MAKE_VERSION(1, 0, 0);
  app_info.apiVersion = api_version;

  VkInstanceCreateInfo create_info{};
  create_info.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
  create_info.pApplicationInfo = &app_info;

  return vkCreateInstance(&create_info, nullptr, &out_instance);
}

inline bool vulkan_device_has_extension(const vector<VkExtensionProperties> &exts,
                                        const char *name)
{
  for (const VkExtensionProperties &ext : exts) {
    if (strcmp(ext.extensionName, name) == 0) {
      return true;
    }
  }
  return false;
}

struct VulkanPhysicalDeviceSupport {
  bool supported = false;
  uint32_t compute_queue_family = UINT32_MAX;
  bool has_atomic_float_add = false;
  bool has_synchronization2 = false;
  bool has_timeline_semaphore = false;
  bool has_bindless_textures = false;
  bool has_hwrt = false;
  bool has_bindless_blas = false;
  uint32_t subgroup_size = 32;
  uint32_t min_as_scratch_alignment = 256;
  string unsupported_reason;
};

inline VulkanPhysicalDeviceSupport vulkan_check_physical_device(VkPhysicalDevice phys)
{
  VulkanPhysicalDeviceSupport out;

  VkPhysicalDeviceProperties props{};
  vkGetPhysicalDeviceProperties(phys, &props);

  if (props.apiVersion < VK_API_VERSION_1_3) {
    out.unsupported_reason = "Vulkan API < 1.3";
    return out;
  }

  /* Skip software CPU Vulkan implementations (e.g. lavapipe) unless explicitly requested. */
  if (props.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU &&
      getenv("CYCLES_VULKAN_ALLOW_CPU") == nullptr)
  {
    out.unsupported_reason = "CPU Vulkan implementation skipped";
    return out;
  }

  /* Find a compute-capable queue family (prefer general/graphics+compute or async compute). */
  uint32_t queue_family_count = 0;
  vkGetPhysicalDeviceQueueFamilyProperties(phys, &queue_family_count, nullptr);
  vector<VkQueueFamilyProperties> queue_families(queue_family_count);
  vkGetPhysicalDeviceQueueFamilyProperties(phys, &queue_family_count, queue_families.data());

  for (uint32_t i = 0; i < queue_family_count; i++) {
    if ((queue_families[i].queueFlags & VK_QUEUE_COMPUTE_BIT) && queue_families[i].queueCount > 0) {
      out.compute_queue_family = i;
      break;
    }
  }
  if (out.compute_queue_family == UINT32_MAX) {
    out.unsupported_reason = "No compute queue family";
    return out;
  }

  /* Query device extensions. */
  uint32_t ext_count = 0;
  VkResult ext_res = vkEnumerateDeviceExtensionProperties(phys, nullptr, &ext_count, nullptr);
  if (ext_res != VK_SUCCESS) {
    out.unsupported_reason = "Failed to enumerate device extensions";
    return out;
  }
  vector<VkExtensionProperties> exts(ext_count);
  if (ext_count > 0) {
    ext_res = vkEnumerateDeviceExtensionProperties(phys, nullptr, &ext_count, exts.data());
    if (ext_res != VK_SUCCESS && ext_res != VK_INCOMPLETE) {
      out.unsupported_reason = "Failed to read device extensions";
      return out;
    }
    exts.resize(ext_count);
  }

  const bool has_atomic_float_ext = vulkan_device_has_extension(
      exts, VK_EXT_SHADER_ATOMIC_FLOAT_EXTENSION_NAME);
  const bool has_hwrt_exts =
      vulkan_device_has_extension(exts, VK_KHR_DEFERRED_HOST_OPERATIONS_EXTENSION_NAME) &&
      vulkan_device_has_extension(exts, VK_KHR_ACCELERATION_STRUCTURE_EXTENSION_NAME) &&
      vulkan_device_has_extension(exts, VK_KHR_RAY_QUERY_EXTENSION_NAME);

  /* Query features2 chain. */
  void *feat_tail = nullptr;

  VkPhysicalDeviceRayQueryFeaturesKHR ray_query_feats{};
  ray_query_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_QUERY_FEATURES_KHR;
  VkPhysicalDeviceAccelerationStructureFeaturesKHR accel_struct_feats{};
  accel_struct_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_FEATURES_KHR;
  if (has_hwrt_exts) {
    ray_query_feats.pNext = feat_tail;
    accel_struct_feats.pNext = &ray_query_feats;
    feat_tail = &accel_struct_feats;
  }

  VkPhysicalDeviceShaderAtomicFloatFeaturesEXT atomic_float_feats{};
  atomic_float_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_ATOMIC_FLOAT_FEATURES_EXT;
  if (has_atomic_float_ext) {
    atomic_float_feats.pNext = feat_tail;
    feat_tail = &atomic_float_feats;
  }

  VkPhysicalDeviceVulkan13Features vk13_feats{};
  vk13_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES;
  vk13_feats.pNext = feat_tail;

  VkPhysicalDeviceVulkan12Features vk12_feats{};
  vk12_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES;
  vk12_feats.pNext = &vk13_feats;

  VkPhysicalDeviceVulkan11Features vk11_feats{};
  vk11_feats.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES;
  vk11_feats.pNext = &vk12_feats;

  VkPhysicalDeviceFeatures2 feats2{};
  feats2.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2;
  feats2.pNext = &vk11_feats;

  vkGetPhysicalDeviceFeatures2(phys, &feats2);

  if (!vk12_feats.bufferDeviceAddress) {
    out.unsupported_reason = "Missing bufferDeviceAddress";
    return out;
  }
  if (!vk12_feats.scalarBlockLayout) {
    out.unsupported_reason = "Missing scalarBlockLayout";
    return out;
  }
  if (!vk12_feats.timelineSemaphore) {
    out.unsupported_reason = "Missing timelineSemaphore";
    return out;
  }
  out.has_timeline_semaphore = true;
  if (!feats2.features.shaderInt64 || !feats2.features.shaderInt16) {
    out.unsupported_reason = "Missing shaderInt64 or shaderInt16";
    return out;
  }
  if (!vk12_feats.shaderInt8 || !vk12_feats.storageBuffer8BitAccess ||
      !vk11_feats.storageBuffer16BitAccess)
  {
    out.unsupported_reason = "Missing 8-bit/16-bit storage buffer access";
    return out;
  }

  /* Query subgroup size, compute limits, and acceleration structure properties. */
  if (props.limits.maxComputeWorkGroupInvocations < 256 ||
      props.limits.maxComputeWorkGroupSize[0] < 256)
  {
    out.unsupported_reason = "maxComputeWorkGroupInvocations/Size[0] < 256";
    return out;
  }

  VkPhysicalDeviceAccelerationStructurePropertiesKHR accel_props{};
  accel_props.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ACCELERATION_STRUCTURE_PROPERTIES_KHR;

  VkPhysicalDeviceSubgroupProperties subgroup_props{};
  subgroup_props.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_PROPERTIES;
  subgroup_props.pNext = has_hwrt_exts ? &accel_props : nullptr;

  VkPhysicalDeviceProperties2 props2{};
  props2.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2;
  props2.pNext = &subgroup_props;
  vkGetPhysicalDeviceProperties2(phys, &props2);

  const VkSubgroupFeatureFlags required_subgroup_ops =
      VK_SUBGROUP_FEATURE_BASIC_BIT | VK_SUBGROUP_FEATURE_ARITHMETIC_BIT |
      VK_SUBGROUP_FEATURE_BALLOT_BIT;
  if ((subgroup_props.supportedStages & VK_SHADER_STAGE_COMPUTE_BIT) == 0 ||
      (subgroup_props.supportedOperations & required_subgroup_ops) != required_subgroup_ops)
  {
    out.unsupported_reason = "Missing compute subgroup basic/arithmetic/ballot support";
    return out;
  }

  out.subgroup_size = subgroup_props.subgroupSize ? subgroup_props.subgroupSize : 32;
  if (has_hwrt_exts && accel_props.minAccelerationStructureScratchOffsetAlignment > 0) {
    out.min_as_scratch_alignment = accel_props.minAccelerationStructureScratchOffsetAlignment;
  }

  out.has_synchronization2 = (vk13_feats.synchronization2 == VK_TRUE);
  out.has_atomic_float_add = has_atomic_float_ext &&
                             (atomic_float_feats.shaderBufferFloat32AtomicAdd == VK_TRUE);
  out.has_bindless_textures = (vk12_feats.descriptorIndexing == VK_TRUE) &&
                              (vk12_feats.shaderSampledImageArrayNonUniformIndexing == VK_TRUE) &&
                              (vk12_feats.descriptorBindingSampledImageUpdateAfterBind == VK_TRUE) &&
                              (vk12_feats.descriptorBindingPartiallyBound == VK_TRUE) &&
                              (vk12_feats.runtimeDescriptorArray == VK_TRUE);
  out.has_hwrt = has_hwrt_exts && (accel_struct_feats.accelerationStructure == VK_TRUE) &&
                 (ray_query_feats.rayQuery == VK_TRUE);
  out.has_bindless_blas =
      out.has_hwrt && out.has_bindless_textures &&
      (accel_struct_feats.descriptorBindingAccelerationStructureUpdateAfterBind == VK_TRUE) &&
      (accel_props.maxPerStageDescriptorUpdateAfterBindAccelerationStructures >=
       1u + VULKAN_MAX_BINDLESS_BLAS) &&
      (accel_props.maxDescriptorSetUpdateAfterBindAccelerationStructures >=
       1u + VULKAN_MAX_BINDLESS_BLAS);

  /* Core precompiled SPIR-V shaders unconditionally require atomic float add,
   * bindless sampled image arrays, and VK_KHR_ray_query / VK_KHR_acceleration_structure. */
  if (!out.has_atomic_float_add) {
    out.unsupported_reason = "Missing VK_EXT_shader_atomic_float (shaderBufferFloat32AtomicAdd)";
    return out;
  }
  if (!out.has_bindless_textures) {
    out.unsupported_reason = "Missing Vulkan 1.2 descriptorIndexing / bindless sampled image support";
    return out;
  }
  if (!out.has_hwrt) {
    out.unsupported_reason = "Missing VK_KHR_acceleration_structure / VK_KHR_ray_query support";
    return out;
  }

  out.supported = true;
  return out;
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
