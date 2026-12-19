/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifdef WITH_VULKAN

#  include "device/device.h"

#  include "bvh/vulkan.h"

CCL_NAMESPACE_BEGIN

BVHVulkan::BVHVulkan(const BVHParams &params_,
                     const vector<Geometry *> &geometry_,
                     const vector<Object *> &objects_,
                     Device *device_)
    : BVH(params_, geometry_, objects_), device(device_)
{
}

BVHVulkan::~BVHVulkan()
{
  if (device) {
    device->release_bvh(this);
  }
}

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
