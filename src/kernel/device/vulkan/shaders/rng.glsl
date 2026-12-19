/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_RNG_GLSL
#define VULKAN_SHADERS_RNG_GLSL

#include "common.glsl"

/* --------------------------------------------------------------------
 * Hashing & Owen-Scrambled Sobol RNG (Burley 2020, matching Cycles)
 */

uint hash_uint(uint kx)
{
  uint a = 0xdeadbeefu + 4u + 13u;
  uint b = a;
  uint c = a;
  a += kx;
  c ^= b; c -= ((b << 14u) | (b >> 18u));
  a ^= c; a -= ((c << 11u) | (c >> 21u));
  b ^= a; b -= ((a << 25u) | (a >> 7u));
  c ^= b; c -= ((b << 16u) | (b >> 16u));
  a ^= c; a -= ((c << 4u) | (c >> 28u));
  b ^= a; b -= ((a << 14u) | (a >> 18u));
  c ^= b; c -= ((b << 24u) | (b >> 8u));
  return c;
}

uint hash_uint2(uint kx, uint ky)
{
  uint a = 0xdeadbeefu + 8u + 13u;
  uint b = a;
  uint c = a;
  b += ky;
  a += kx;
  c ^= b; c -= ((b << 14u) | (b >> 18u));
  a ^= c; a -= ((c << 11u) | (c >> 21u));
  b ^= a; b -= ((a << 25u) | (a >> 7u));
  c ^= b; c -= ((b << 16u) | (b >> 16u));
  a ^= c; a -= ((c << 4u) | (c >> 28u));
  b ^= a; b -= ((a << 14u) | (a >> 18u));
  c ^= b; c -= ((b << 24u) | (b >> 8u));
  return c;
}

uint hash_uint3(uint kx, uint ky, uint kz)
{
  uint a = 0xdeadbeefu + 12u + 13u;
  uint b = a;
  uint c = a;
  c += kz;
  b += ky;
  a += kx;
  c ^= b; c -= ((b << 14u) | (b >> 18u));
  a ^= c; a -= ((c << 11u) | (c >> 21u));
  b ^= a; b -= ((a << 25u) | (a >> 7u));
  c ^= b; c -= ((b << 16u) | (b >> 16u));
  a ^= c; a -= ((c << 4u) | (c >> 28u));
  b ^= a; b -= ((a << 14u) | (a >> 18u));
  c ^= b; c -= ((b << 24u) | (b >> 8u));
  return c;
}

uint hash_uint4(uint kx, uint ky, uint kz, uint kw)
{
  uint a = 0xdeadbeefu + 16u + 13u;
  uint b = a;
  uint c = a;
  a += kx;
  b += ky;
  c += kz;
  /* Jenkins mix(a, b, c) */
  a -= c; a ^= ((c << 4u) | (c >> 28u)); c += b;
  b -= a; b ^= ((a << 6u) | (a >> 26u)); a += c;
  c -= b; c ^= ((b << 8u) | (b >> 24u)); b += a;
  a -= c; a ^= ((c << 16u) | (c >> 16u)); c += b;
  b -= a; b ^= ((a << 19u) | (a >> 13u)); a += c;
  c -= b; c ^= ((b << 4u) | (b >> 28u)); b += a;
  /* final(a + kw, b, c) */
  a += kw;
  c ^= b; c -= ((b << 14u) | (b >> 18u));
  a ^= c; a -= ((c << 11u) | (c >> 21u));
  b ^= a; b -= ((a << 25u) | (a >> 7u));
  c ^= b; c -= ((b << 16u) | (b >> 16u));
  a ^= c; a -= ((c << 4u) | (c >> 28u));
  b ^= a; b -= ((a << 14u) | (a >> 18u));
  c ^= b; c -= ((b << 24u) | (b >> 8u));
  return c;
}

float hash_uint_to_float(uint kx)
{
  return float(hash_uint(kx)) * (1.0 / 4294967295.0);
}

float hash_uint2_to_float(uint kx, uint ky)
{
  return float(hash_uint2(kx, ky)) * (1.0 / 4294967295.0);
}

float hash_float_to_float(float k)
{
  return hash_uint_to_float(floatBitsToUint(k));
}

float hash_float2_to_float(vec2 k)
{
  return hash_uint2_to_float(floatBitsToUint(k.x), floatBitsToUint(k.y));
}

uint hash_iqnt2d(uint x, uint y)
{
  uint qx = 1103515245u * ((x >> 1u) ^ y);
  uint qy = 1103515245u * ((y >> 1u) ^ x);
  uint n = 1103515245u * (qx ^ (qy >> 3u));
  return n ^ (n >> 16u);
}

/* Laine-Karras permutation for Owen scrambling */
uint owen_scramble_rev(uint x, uint seed)
{
  x += seed;
  x ^= x * 0x6c50b47cu;
  x ^= x * 0xb82f1e52u;
  x ^= x * 0xc7afe638u;
  x ^= x * 0x8d22f6e6u;
  return x;
}

uint owen_scramble(uint x, uint seed)
{
  return bitfieldReverse(owen_scramble_rev(bitfieldReverse(x), seed));
}

/* Sobol 2nd dimension direction numbers (1st dimension is Van der Corput = bitfieldReverse(i)) */
uint sobol_dim1(uint index)
{
  uint result = 0u;
  uint dir = 0x80000000u;
  while (index != 0u) {
    if ((index & 1u) != 0u) {
      result ^= dir;
    }
    dir ^= (dir >> 1u);
    index >>= 1u;
  }
  return result;
}

float uint_to_unit_float(uint v)
{
  /* Maps uint32 to [0, 1) strictly below 1.0 */
  return float(v >> 8u) * (1.0 / 16777216.0);
}

uint path_rng_pixel_init(uint x, uint y, uint seed)
{
  return hash_iqnt2d(x, y) ^ seed;
}

float path_rng_1D(uint rng_pixel, uint sample_idx, uint dimension)
{
  uint shuffled = owen_scramble_rev(sample_idx, hash_uint2(dimension, rng_pixel));
  uint v = owen_scramble(bitfieldReverse(shuffled), hash_uint2(dimension ^ 0x9e3779b9u, rng_pixel));
  return uint_to_unit_float(v);
}

vec2 path_rng_2D(uint rng_pixel, uint sample_idx, uint dimension)
{
  uint seed_base = hash_uint2(dimension, rng_pixel);
  uint shuffled = owen_scramble_rev(sample_idx, seed_base);
  uint x = owen_scramble(bitfieldReverse(shuffled), hash_uint2(seed_base, 0x517cc1b7u));
  uint y = owen_scramble(sobol_dim1(shuffled), hash_uint2(seed_base, 0x27d4eb2fu));
  return vec2(uint_to_unit_float(x), uint_to_unit_float(y));
}

vec3 path_rng_3D(uint rng_pixel, uint sample_idx, uint dimension)
{
  vec2 xy = path_rng_2D(rng_pixel, sample_idx, dimension);
  float z = path_rng_1D(rng_pixel, sample_idx, dimension + 2u);
  return vec3(xy, z);
}

bool sample_is_class_A(uint sample_idx)
{
  return (bitCount(sample_idx & 0xaaaaaaaau) & 1) != 0;
}

#endif /* VULKAN_SHADERS_RNG_GLSL */
