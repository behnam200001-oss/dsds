#pragma once
#ifndef CUDA_MINER_H
#define CUDA_MINER_H

#include "common/mining_types.h"
#include <vector>
#include <string>
#include <cstdint>
#include <atomic>
#include <memory>

// Forward declarations
struct BloomFilterGPU;
class Secp256k1Context;

class CUDAMiner {
public:
    CUDAMiner();
    ~CUDAMiner();
    
    // Initialization and configuration
    bool initialize(int device_id = 0, size_t max_batch_size = 1000000);
    bool upload_bloom_filter(BloomFilterGPU* bloom_filter);
    void cleanup();
    
    // Mining operations
    std::vector<MiningResult> mine_batch_random(int batch_size);
    std::vector<MiningResult> mine_batch_sequential(uint64_t start_value, int batch_size);
    
    // System information
    uint64_t get_total_processed() const { return total_processed; }
    double get_hashrate() const { return current_hashrate; }
    size_t get_batch_capacity() const { return current_capacity; }
    std::string get_gpu_info() const;
    
    // Live monitoring
    std::vector<LiveSample> get_live_samples(int count = 3);
    static void debug_test_key_consistency();
    
    // Search mode control
    void set_search_mode(SearchMode mode) { current_search_mode = mode; }
    SearchMode get_search_mode() const { return current_search_mode; }

private:
    class CUDAMinerImpl;
    std::unique_ptr<CUDAMinerImpl> impl;

    std::atomic<uint64_t> total_processed;
    std::atomic<double> current_hashrate;
    size_t current_capacity;
    SearchMode current_search_mode;
};

// GPU memory management utilities
cudaError_t allocate_gpu_memory(void** ptr, size_t size, const char* tag = "");
cudaError_t free_gpu_memory(void* ptr, const char* tag = "");
cudaError_t copy_to_device(void* dst, const void* src, size_t size);
cudaError_t copy_to_host(void* dst, const void* src, size_t size);

#endif // CUDA_MINER_H