#pragma once

#ifndef MEMORY_MANAGER_H
#define MEMORY_MANAGER_H

#include <cuda_runtime.h>
#include <unordered_map>
#include <string>
#include <vector>
#include <mutex>
#include <algorithm>
#include <iostream>

#ifdef __cplusplus
extern "C" {
#endif

// Optimized memory management for GPU
class MemoryManager {
public:
    static MemoryManager& getInstance();
    
    // Memory allocation with reuse capability
    void* allocate(size_t size, const std::string& tag = "");
    void deallocate(void* ptr, const std::string& tag = "");
    
    // Unified memory management
    void* allocateUnified(size_t size, const std::string& tag = "");
    
    // Optimized data transfer
    cudaError_t copyToDevice(void* dst, const void* src, size_t size, cudaStream_t stream = 0);
    cudaError_t copyToHost(void* dst, const void* src, size_t size, cudaStream_t stream = 0);
    
    // Preallocated memory management
    void* getPreallocated(size_t size, const std::string& tag = "");
    void returnPreallocated(void* ptr, const std::string& tag = "");
    
    // Memory status reporting
    void printMemoryUsage();
    void clearCache();
    
private:
    MemoryManager() = default;
    ~MemoryManager();
    
    // Non-copyable
    MemoryManager(const MemoryManager&) = delete;
    MemoryManager& operator=(const MemoryManager&) = delete;
    
    std::unordered_map<std::string, std::vector<void*>> memory_pool;
    std::mutex pool_mutex;
};

#ifdef __cplusplus
}
#endif

#endif // MEMORY_MANAGER_H