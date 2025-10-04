#pragma once

#ifndef GPU_BLOOM_H
#define GPU_BLOOM_H

#include <cstdint>
#include <cuda_runtime.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct BloomFilterGPU {
    uint64_t* data;
    size_t size;
    unsigned int num_hashes;
    uint64_t seed;
    size_t array_size;
} BloomFilterGPU;

// Hash function for use in other kernels
__device__ uint64_t gpu_murmurhash3_64(const void* key, int len, uint64_t seed);

// Bloom filter management
BloomFilterGPU* gpu_bloom_create(size_t size, unsigned int num_hashes);
void gpu_bloom_free(BloomFilterGPU* filter);

// Batch operations
cudaError_t gpu_bloom_add_batch(
    BloomFilterGPU* filter, 
    const uint8_t* data, 
    size_t data_len, 
    size_t batch_size,
    cudaStream_t stream
);

cudaError_t gpu_bloom_add_batch_variable(
    BloomFilterGPU* filter, 
    const uint8_t* batch_data,
    const size_t* data_lengths,
    size_t batch_size,
    cudaStream_t stream
);

cudaError_t gpu_bloom_check_batch(
    BloomFilterGPU* filter, 
    const uint8_t* data, 
    size_t data_len, 
    uint8_t* results,
    size_t batch_size,
    cudaStream_t stream
);

// Utility functions
size_t gpu_bloom_estimate_size(uint64_t expected_elements, double false_positive_rate);
unsigned int gpu_bloom_estimate_hashes(size_t size, uint64_t expected_elements);

#ifdef __cplusplus
}
#endif

#endif // GPU_BLOOM_H