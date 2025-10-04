#pragma once
#ifndef MINER_CONFIG_H
#define MINER_CONFIG_H

#include <string>
#include <cstdint>

struct MinerConfig {
    // GPU Configuration
    int device_id = 0;
    size_t max_batch_size = 1000000;
    size_t batch_size = 50000;
    
    // Search Configuration
    bool enable_random_search = true;
    bool enable_sequential_search = true;
    uint64_t sequential_start = 1;
    uint64_t sequential_end = 0xFFFFFFFFFFFFFFFF;
    
    // Address Configuration
    bool enable_p2pkh = true;
    bool enable_p2sh = true;
    bool enable_bech32 = false;  // Note: Bech32 requires additional implementation
    bool enable_taproot = false; // Note: Taproot requires additional implementation
    
    // Performance Configuration
    int threads_per_block = 256;
    bool enable_profiling = false;
    bool enable_memory_pool = true;
    
    // Output Configuration
    std::string output_directory = "outputs";
    std::string log_directory = "logs";
    std::string result_file = "found_keys.txt";
    
    // Bloom Filter Configuration
    size_t bloom_filter_size = 10000000;
    unsigned int bloom_filter_hashes = 7;
    double bloom_false_positive_rate = 0.001;
};

// Global configuration instance
extern MinerConfig g_config;

#endif // MINER_CONFIG_H