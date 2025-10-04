#pragma once
#ifndef ATOMIC_HELPERS_H
#define ATOMIC_HELPERS_H

#include <cuda_runtime.h>

// Atomic read for 64-bit values
__device__ inline uint64_t atomicRead64(const uint64_t* addr) {
    return __ldg(addr);  // Use read-only cache for better performance
}

// Atomic OR for 64-bit values
__device__ inline void atomicOr64(uint64_t* addr, uint64_t val) {
    atomicOr((unsigned long long*)addr, (unsigned long long)val);
}

// Atomic AND for 64-bit values  
__device__ inline void atomicAnd64(uint64_t* addr, uint64_t val) {
    atomicAnd((unsigned long long*)addr, (unsigned long long)val);
}

// Atomic XOR for 64-bit values
__device__ inline void atomicXor64(uint64_t* addr, uint64_t val) {
    atomicXor((unsigned long long*)addr, (unsigned long long)val);
}

// Atomic add for 64-bit values
__device__ inline uint64_t atomicAdd64(uint64_t* addr, uint64_t val) {
    return atomicAdd((unsigned long long*)addr, (unsigned long long)val);
}

#endif // ATOMIC_HELPERS_H