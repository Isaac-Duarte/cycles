/* SPDX-FileCopyrightText: 2026 Blender Foundation
 *
 * SPDX-License-Identifier: Apache-2.0 */

#ifndef VULKAN_SHADERS_RNG_GLSL
#define VULKAN_SHADERS_RNG_GLSL

#include "params.glsl"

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

/* Cycles reversed-bit Owen scrambling (src/kernel/sample/util.h) */
uint owen_scramble_rev(uint n, uint seed)
{
  n ^= n * 0x3d20adeau;
  n += seed;
  n *= (seed >> 16u) | 1u;
  n ^= n * 0x05526c56u;
  n ^= n * 0x53a22864u;
  return n;
}

uint owen_scramble(uint x, uint seed)
{
  return bitfieldReverse(owen_scramble_rev(bitfieldReverse(x), seed));
}

uint hash_wang_seeded_uint(uint i, uint seed)
{
  i = (i ^ 61u) ^ seed;
  i += i << 3u;
  i ^= i >> 4u;
  i *= 0x27d4eb2du;
  return i;
}

float hash_wang_seeded_float(uint i, uint seed)
{
  return float(hash_wang_seeded_uint(i, seed) >> 8u) * (1.0 / 16777216.0);
}

uint hash_shuffle_uint(uint i, uint length, uint seed)
{
  i = i % length;
  uint mask = (1u << uint(findMSB(length - 1u) + 1)) - 1u;
  for (int guard = 0; guard < 16; ++guard) {
    i ^= seed;
    i *= 0xe170893du;
    i ^= seed >> 16u;
    i ^= (i & mask) >> 4u;
    i ^= seed >> 8u;
    i *= 0x0929eb3fu;
    i ^= seed >> 23u;
    i ^= (i & mask) >> 1u;
    i *= 1u | (seed >> 27u);
    i *= 0x6935fa69u;
    i ^= (i & mask) >> 11u;
    i *= 0x74dcb303u;
    i ^= (i & mask) >> 2u;
    i *= 0x9e501cc3u;
    i ^= (i & mask) >> 2u;
    i *= 0xc860a3dfu;
    i &= mask;
    i ^= i >> 5u;
    if (i < length) {
      break;
    }
  }
  return i % length;
}

uint tabulated_sobol_shuffled_sample_index(uint sample_idx, uint dimension, uint seed)
{
  uint sample_count = uint(params.data.integrator.tabulated_sobol_sequence_size);
  uint pattern_i = hash_shuffle_uint(dimension, NUM_TAB_SOBOL_PATTERNS, seed);
  uint sample_mask = sample_count - 1u;
  uint sample_shuffled = owen_scramble(sample_idx, hash_wang_seeded_uint(dimension, seed));
  sample_idx = (sample_idx & ~sample_mask) | (sample_shuffled & sample_mask);
  return ((pattern_i * sample_count) + sample_idx) % (sample_count * NUM_TAB_SOBOL_PATTERNS);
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

bool use_tabulated_sobol()
{
  return params.data.integrator.sampling_pattern == SAMPLING_PATTERN_TABULATED_SOBOL &&
         params.arrays.sample_pattern_lut != 0ul &&
         params.data.integrator.tabulated_sobol_sequence_size > 0;
}

float path_rng_1D(uint rng_pixel, uint sample_idx, uint dimension)
{
  if (use_tabulated_sobol()) {
    float sd = params.data.integrator.scrambling_distance;
    uint seed = (sd < 1.0) ? uint(params.data.integrator.seed) : rng_pixel;
    uint idx = tabulated_sobol_shuffled_sample_index(sample_idx, dimension, seed);
    float x = F32Buf(params.arrays.sample_pattern_lut).v[idx * NUM_TAB_SOBOL_DIMENSIONS];
    if (sd < 1.0) {
      x += hash_wang_seeded_float(dimension, rng_pixel) * sd;
      x -= floor(x);
    }
    return x;
  }
  uint mask = uint(params.data.integrator.sobol_index_mask);
  uint s_idx = (mask != 0u) ? (sample_idx & mask) : sample_idx;
  uint shuffled = owen_scramble_rev(s_idx, hash_uint2(dimension, rng_pixel));
  uint v = owen_scramble(bitfieldReverse(shuffled), hash_uint2(dimension ^ 0x9e3779b9u, rng_pixel));
  return uint_to_unit_float(v);
}

vec2 path_rng_2D(uint rng_pixel, uint sample_idx, uint dimension)
{
  if (use_tabulated_sobol()) {
    float sd = params.data.integrator.scrambling_distance;
    uint seed = (sd < 1.0) ? uint(params.data.integrator.seed) : rng_pixel;
    uint idx = tabulated_sobol_shuffled_sample_index(sample_idx, dimension, seed);
    F32Buf lut = F32Buf(params.arrays.sample_pattern_lut);
    vec2 xy = vec2(lut.v[idx * NUM_TAB_SOBOL_DIMENSIONS + 0u],
                   lut.v[idx * NUM_TAB_SOBOL_DIMENSIONS + 1u]);
    if (sd < 1.0) {
      xy.x += hash_wang_seeded_float(dimension, rng_pixel) * sd;
      xy.y += hash_wang_seeded_float(dimension, rng_pixel ^ 0xca0e1151u) * sd;
      xy -= floor(xy);
    }
    return xy;
  }
  uint mask = uint(params.data.integrator.sobol_index_mask);
  uint s_idx = (mask != 0u) ? (sample_idx & mask) : sample_idx;
  uint seed_base = hash_uint2(dimension, rng_pixel);
  uint shuffled = owen_scramble_rev(s_idx, seed_base);
  uint x = owen_scramble(bitfieldReverse(shuffled), hash_uint2(seed_base, 0x517cc1b7u));
  uint y = owen_scramble(sobol_dim1(shuffled), hash_uint2(seed_base, 0x27d4eb2fu));
  return vec2(uint_to_unit_float(x), uint_to_unit_float(y));
}

vec3 path_rng_3D(uint rng_pixel, uint sample_idx, uint dimension)
{
  if (use_tabulated_sobol()) {
    float sd = params.data.integrator.scrambling_distance;
    uint seed = (sd < 1.0) ? uint(params.data.integrator.seed) : rng_pixel;
    uint idx = tabulated_sobol_shuffled_sample_index(sample_idx, dimension, seed);
    F32Buf lut = F32Buf(params.arrays.sample_pattern_lut);
    vec3 xyz = vec3(lut.v[idx * NUM_TAB_SOBOL_DIMENSIONS + 0u],
                    lut.v[idx * NUM_TAB_SOBOL_DIMENSIONS + 1u],
                    lut.v[idx * NUM_TAB_SOBOL_DIMENSIONS + 2u]);
    if (sd < 1.0) {
      xyz.x += hash_wang_seeded_float(dimension, rng_pixel) * sd;
      xyz.y += hash_wang_seeded_float(dimension, rng_pixel ^ 0xca0e1151u) * sd;
      xyz.z += hash_wang_seeded_float(dimension, rng_pixel ^ 0xbf604c5au) * sd;
      xyz -= floor(xyz);
    }
    return xyz;
  }
  vec2 xy = path_rng_2D(rng_pixel, sample_idx, dimension);
  float z = path_rng_1D(rng_pixel, sample_idx, dimension + 2u);
  return vec3(xy, z);
}

bool sample_is_class_A(uint sample_idx)
{
  return (bitCount(sample_idx & 0xaaaaaaaau) & 1) != 0;
}

#endif /* VULKAN_SHADERS_RNG_GLSL */
