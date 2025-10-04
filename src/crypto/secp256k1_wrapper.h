#pragma once
#ifndef SECP256K1_WRAPPER_H
#define SECP256K1_WRAPPER_H

#include <cstdint>
#include <cuda_runtime.h>

#ifdef __cplusplus
extern "C" {
#endif

// Optimized structure for GPU
typedef struct {
    int device_id;
    void* d_context;
} Secp256k1Context;

// Management functions
Secp256k1Context* secp256k1_init(int device_id);
void secp256k1_free(Secp256k1Context* context);

// Computational functions on GPU
__device__ bool gpu_secp256k1_pubkey_create(
    const void* context,
    const uint8_t* private_key, 
    uint8_t* public_key, 
    bool compressed
);

// Private key validation function
__device__ bool is_valid_private_key(const uint8_t* private_key);

// Batch functions for optimization
cudaError_t gpu_secp256k1_batch_pubkey_create(
    const Secp256k1Context* context,
    const uint8_t* private_keys,
    uint8_t* public_keys,
    bool compressed,
    size_t batch_size,
    cudaStream_t stream
);

#ifdef __cplusplus
}
#endif

#endif // SECP256K1_WRAPPER_H