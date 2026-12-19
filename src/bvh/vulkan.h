/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#pragma once

#ifdef WITH_VULKAN

#  include "bvh/bvh.h"
#  include "bvh/params.h"

CCL_NAMESPACE_BEGIN

class Device;

class BVHVulkan : public BVH {
 public:
  Device *device = nullptr;

  BVHVulkan(const BVHParams &params,
            const vector<Geometry *> &geometry,
            const vector<Object *> &objects,
            Device *device);
  ~BVHVulkan() override;
};

CCL_NAMESPACE_END

#endif /* WITH_VULKAN */
