/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#include "device/vulkan/device.h"
#include "device/device.h"

#include "util/log.h"
#include "util/path.h"
#include "util/set.h"
#include "util/string.h"

#include <cstdlib>
#include <cstring>

#ifdef WITH_VULKAN
#  include "device/vulkan/device_impl.h"
#  include "device/vulkan/util.h"
#endif

CCL_NAMESPACE_BEGIN

bool device_vulkan_init()
{
#ifdef WITH_VULKAN
  static const bool result = []() {
    VkInstance instance = VK_NULL_HANDLE;
    const VkResult vk_res = vulkan_create_instance(instance);
    if (vk_res != VK_SUCCESS) {
      LOG_WARNING << "Vulkan initialization failed: " << vk_result_string(vk_res);
      return false;
    }

    uint32_t device_count = 0;
    const VkResult enum_res = vkEnumeratePhysicalDevices(instance, &device_count, nullptr);
    vkDestroyInstance(instance, nullptr);

    if (enum_res != VK_SUCCESS || device_count == 0) {
      LOG_INFO << "Vulkan: No physical devices found.";
      return false;
    }
    return true;
  }();
  return result;
#else
  return false;
#endif
}

unique_ptr<Device> device_vulkan_create(const DeviceInfo &info,
                                        Stats &stats,
                                        Profiler &profiler,
                                        const bool headless)
{
#ifdef WITH_VULKAN
  return make_unique<VulkanDevice>(info, stats, profiler, headless);
#else
  (void)info;
  (void)stats;
  (void)profiler;
  (void)headless;
  LOG_FATAL << "Request to create Vulkan device without compiled-in support.";
  return nullptr;
#endif
}

void device_vulkan_info(vector<DeviceInfo> &devices)
{
#ifdef WITH_VULKAN
  VkInstance instance = VK_NULL_HANDLE;
  if (vulkan_create_instance(instance) != VK_SUCCESS) {
    return;
  }

  uint32_t device_count = 0;
  if (vkEnumeratePhysicalDevices(instance, &device_count, nullptr) != VK_SUCCESS ||
      device_count == 0)
  {
    vkDestroyInstance(instance, nullptr);
    return;
  }

  vector<VkPhysicalDevice> phys_devices(device_count);
  const VkResult enum_res = vkEnumeratePhysicalDevices(
      instance, &device_count, phys_devices.data());
  if (enum_res != VK_SUCCESS && enum_res != VK_INCOMPLETE) {
    vkDestroyInstance(instance, nullptr);
    return;
  }
  phys_devices.resize(device_count);

  const string shader_dir = VulkanDeviceKernels::resolve_shader_dir();
  const bool has_mnee_shader = path_exists(
      path_join(shader_dir, "integrator_intersect_mnee.spv"));

  set<string> unique_ids;
  for (uint32_t i = 0; i < device_count; i++) {
    VkPhysicalDevice phys = phys_devices[i];
    VkPhysicalDeviceIDProperties id_props{};
    id_props.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES;
    VkPhysicalDeviceProperties2 props2{};
    props2.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2;
    props2.pNext = &id_props;
    vkGetPhysicalDeviceProperties2(phys, &props2);
    const VkPhysicalDeviceProperties &props = props2.properties;

    const VulkanPhysicalDeviceSupport support = vulkan_check_physical_device(phys);
    if (!support.supported) {
      LOG_INFO << "Vulkan: Skipping device \"" << props.deviceName
               << "\": " << support.unsupported_reason;
      continue;
    }

    string id = string_printf(
        "VULKAN_%04x_%04x_%u", props.vendorID, props.deviceID, i);
    if (unique_ids.contains(id)) {
      id += string_printf("_ID_%u", i);
    }
    unique_ids.insert(id);

    /* Enable hardware ray tracing by default whenever VK_KHR_acceleration_structure and
     * VK_KHR_ray_query are supported; allow CYCLES_VULKAN_HWRT=0 to force BVH2. */
    bool use_hwrt = support.has_hwrt;
    if (support.has_hwrt) {
      if (const char *env_hwrt = getenv("CYCLES_VULKAN_HWRT")) {
        if (env_hwrt[0] != '\0') {
          use_hwrt = (atoi(env_hwrt) != 0);
        }
      }
    }

    DeviceInfo info;
    info.type = DEVICE_VULKAN;
    info.description = string_remove_trademark(string(props.deviceName));
    info.id = id;
    info.num = static_cast<int>(i);
    info.display_device = false;
    info.has_nanovdb = false;
    info.has_mnee_ = has_mnee_shader;
    info.has_osl = false;
    info.has_guiding = false;
    info.has_gpu_queue = true;
    info.use_hardware_raytracing = use_hwrt;
    info.denoisers = DENOISER_NONE;
    memcpy(info.vulkan_uuid, id_props.deviceUUID, sizeof(info.vulkan_uuid));
    info.has_vulkan_uuid = true;

    devices.push_back(info);

    LOG_INFO << "Added Vulkan device \"" << info.description << "\" (Vulkan "
             << VK_API_VERSION_MAJOR(props.apiVersion) << "."
             << VK_API_VERSION_MINOR(props.apiVersion) << "."
             << VK_API_VERSION_PATCH(props.apiVersion)
             << ", subgroup=" << support.subgroup_size
             << ", atomic_float=" << (support.has_atomic_float_add ? "yes" : "no")
             << ", hwrt=" << (support.has_hwrt ? "yes" : "no")
             << ") with id \"" << info.id << "\".";
  }

  vkDestroyInstance(instance, nullptr);
#else
  (void)devices;
#endif
}

string device_vulkan_capabilities()
{
#ifdef WITH_VULKAN
  VkInstance instance = VK_NULL_HANDLE;
  if (vulkan_create_instance(instance) != VK_SUCCESS) {
    return "";
  }

  uint32_t device_count = 0;
  if (vkEnumeratePhysicalDevices(instance, &device_count, nullptr) != VK_SUCCESS ||
      device_count == 0)
  {
    vkDestroyInstance(instance, nullptr);
    return "";
  }
  vector<VkPhysicalDevice> phys_devices(device_count);
  const VkResult enum_res = vkEnumeratePhysicalDevices(
      instance, &device_count, phys_devices.data());
  if (enum_res != VK_SUCCESS && enum_res != VK_INCOMPLETE) {
    vkDestroyInstance(instance, nullptr);
    return "";
  }
  phys_devices.resize(device_count);

  string capabilities;
  for (uint32_t i = 0; i < device_count; i++) {
    VkPhysicalDeviceProperties props{};
    vkGetPhysicalDeviceProperties(phys_devices[i], &props);
    const VulkanPhysicalDeviceSupport support = vulkan_check_physical_device(phys_devices[i]);
    if (!support.supported) {
      continue;
    }

    capabilities += string_printf("\t%s (Vulkan %u.%u.%u, subgroup %u, atomic_float %s)\n",
                                  props.deviceName,
                                  VK_API_VERSION_MAJOR(props.apiVersion),
                                  VK_API_VERSION_MINOR(props.apiVersion),
                                  VK_API_VERSION_PATCH(props.apiVersion),
                                  support.subgroup_size,
                                  support.has_atomic_float_add ? "yes" : "no");
  }

  vkDestroyInstance(instance, nullptr);
  return capabilities;
#else
  return "";
#endif
}

CCL_NAMESPACE_END
