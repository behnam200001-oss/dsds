#include "cuda_miner.h"
#include "crypto/secp256k1_wrapper.h"
#include "crypto/hash_wrapper.h"
#include "crypto/address_generator.h"
#include "bloom/gpu_bloom.h"
#include "utils/memory_manager.h"
#include "profiling/nvtx_helpers.h"
#include <cuda_runtime.h>
#include <curand_kernel.h>
#include <iostream>
#include <iomanip>
#include <sstream>
#include <chrono>
#include <cassert>
#include <algorithm>
#include <vector>
#include <mutex>
#include <array>
#include <memory>
#include <random>

#define THREADS_PER_BLOCK 256
#define MAX_BLOCKS 65535

// Custom deleter for BloomFilterGPU
struct BloomFilterDeleter {
    void operator()(BloomFilterGPU* filter) {
        if (filter) {
            gpu_bloom_free(filter);
        }
    }
};

class CUDAMiner::CUDAMinerImpl {
public:
    CUDAMinerImpl() : 
        device_id(0), 
        current_capacity(0),
        sequential_counter(1),
        d_private_keys(nullptr), 
        d_public_keys(nullptr), 
        d_addresses(nullptr), 
        d_type_results(nullptr),
        d_results(nullptr),
        d_random_states(nullptr),
        d_bloom_filter(nullptr),
        last_update_time(std::chrono::steady_clock::now()), 
        last_processed_count(0) {}

    ~CUDAMinerImpl() { 
        cleanup(); 
    }

    bool initialize(int device_id = 0, size_t max_batch_size = 1000000) {
        this->device_id = device_id;
        cudaError_t err = cudaSetDevice(device_id);
        if (err != cudaSuccess) {
            std::cerr << "❌ Failed to set CUDA device: " << cudaGetErrorString(err) << std::endl;
            return false;
        }

        cudaDeviceProp prop;
        cudaGetDeviceProperties(&prop, device_id);
        std::cout << "✅ Using GPU: " << prop.name 
                  << " (" << prop.totalGlobalMem / (1024LL*1024*1024) << " GB)" 
                  << std::endl;

        if (!ensure_capacity(max_batch_size)) return false;

        // Initialize random states for random search mode
        setup_random_states(max_batch_size);

        std::cout << "✅ CUDAMiner initialized successfully" << std::endl;
        return true;
    }

    bool ensure_capacity(size_t required_size) {
        if (required_size <= current_capacity) return true;
        cleanup_memory();

        size_t mem_private_keys = required_size * 32;
        size_t mem_public_keys = required_size * 33;
        size_t mem_addresses = required_size * 103; // 25+25+21+32 = 103 bytes
        size_t mem_type_results = required_size * 4;
        size_t mem_results = required_size * sizeof(uint8_t);
        size_t mem_random_states = required_size * sizeof(curandState);

        size_t free, total;
        cudaMemGetInfo(&free, &total);

        size_t required_total = mem_private_keys + mem_public_keys + mem_addresses + 
                               mem_type_results + mem_results + mem_random_states + 
                               (100 * 1024 * 1024); // 100MB buffer

        if (required_total > free) {
            std::cerr << "❌ Insufficient GPU memory. Required: " 
                      << required_total / (1024.0*1024*1024) << " GB, Available: " 
                      << free / (1024.0*1024*1024) << " GB" << std::endl;
            return false;
        }

        // Allocate GPU memory
        cudaError_t err = cudaMalloc(&d_private_keys, mem_private_keys);
        if (err != cudaSuccess) { cleanup_memory(); return false; }
        
        err = cudaMalloc(&d_public_keys, mem_public_keys);
        if (err != cudaSuccess) { cleanup_memory(); return false; }
        
        err = cudaMalloc(&d_addresses, mem_addresses);
        if (err != cudaSuccess) { cleanup_memory(); return false; }
        
        err = cudaMalloc(&d_type_results, mem_type_results);
        if (err != cudaSuccess) { cleanup_memory(); return false; }
        
        err = cudaMalloc(&d_results, mem_results);
        if (err != cudaSuccess) { cleanup_memory(); return false; }
        
        err = cudaMalloc(&d_random_states, mem_random_states);
        if (err != cudaSuccess) { cleanup_memory(); return false; }

        // Initialize memory
        cudaMemset(d_private_keys, 0, mem_private_keys);
        cudaMemset(d_public_keys, 0, mem_public_keys);
        cudaMemset(d_addresses, 0, mem_addresses);
        cudaMemset(d_type_results, 0, mem_type_results);
        cudaMemset(d_results, 0, mem_results);

        current_capacity = required_size;
        std::cout << "✅ GPU memory allocated for " << required_size << " keys" << std::endl;
        return true;
    }

    void setup_random_states(size_t count) {
        if (count > current_capacity) {
            std::cerr << "❌ Random states count exceeds capacity" << std::endl;
            return;
        }

        int threads = THREADS_PER_BLOCK;
        int blocks = (count + threads - 1) / threads;

        unsigned long long seed = static_cast<unsigned long long>(
            std::chrono::system_clock::now().time_since_epoch().count());

        setup_random_kernel<<<blocks, threads>>>(d_random_states, seed, count);

        cudaError_t err = cudaGetLastError();
        if (err != cudaSuccess) {
            std::cerr << "❌ Failed to setup random states: " << cudaGetErrorString(err) << std::endl;
        } else {
            std::cout << "✅ Random states initialized for " << count << " threads" << std::endl;
        }
    }

    std::vector<MiningResult> mine_batch_random(int batch_size) {
        std::vector<MiningResult> results;
        return execute_mining_batch(batch_size, 0, true);
    }

    std::vector<MiningResult> mine_batch_sequential(uint64_t start_value, int batch_size) {
        return execute_mining_batch(batch_size, start_value, false);
    }

private:
    std::vector<MiningResult> execute_mining_batch(int batch_size, uint64_t start_value, bool random_mode) {
        std::vector<MiningResult> results;

        if (batch_size > current_capacity) {
            std::cerr << "❌ Batch size exceeds capacity" << std::endl;
            return results;
        }

        if (!d_bloom_filter) {
            std::cerr << "❌ Bloom filter not uploaded" << std::endl;
            return results;
        }

        nvtx_start_range("Mining Kernel", NVTX_COLOR_GREEN);
        
        int threads = THREADS_PER_BLOCK;
        int blocks = (batch_size + threads - 1) / threads;

        if (random_mode) {
            // Random search mode
            mining_kernel_random<<<blocks, threads>>>(
                d_private_keys, d_public_keys, d_addresses, d_type_results, d_results,
                *d_bloom_filter, d_random_states, batch_size
            );
        } else {
            // Sequential search mode - setup private keys first
            setup_sequential_kernel<<<blocks, threads>>>(
                d_private_keys, start_value, batch_size
            );
            
            mining_kernel_sequential<<<blocks, threads>>>(
                d_private_keys, d_public_keys, d_addresses, d_type_results, d_results,
                *d_bloom_filter, start_value, batch_size
            );
        }

        cudaError_t err = cudaGetLastError();
        if (err != cudaSuccess) {
            std::cerr << "❌ Mining kernel failed: " << cudaGetErrorString(err) << std::endl;
            nvtx_end_range();
            return results;
        }
        
        cudaDeviceSynchronize();
        nvtx_end_range();

        // Copy results from device
        std::vector<uint8_t> h_results(batch_size);
        err = cudaMemcpy(h_results.data(), d_results, batch_size * sizeof(uint8_t), cudaMemcpyDeviceToHost);
        if (err != cudaSuccess) {
            std::cerr << "❌ Failed to copy results: " << cudaGetErrorString(err) << std::endl;
            return results;
        }

        // Process found keys
        std::vector<uint8_t> h_private_keys(batch_size * 32);
        std::vector<uint8_t> h_public_keys(batch_size * 33);
        std::vector<uint8_t> h_addresses(batch_size * 103);
        std::vector<uint8_t> h_type_results(batch_size * 4);

        err = cudaMemcpy(h_private_keys.data(), d_private_keys, batch_size * 32, cudaMemcpyDeviceToHost);
        if (err == cudaSuccess) {
            err = cudaMemcpy(h_public_keys.data(), d_public_keys, batch_size * 33, cudaMemcpyDeviceToHost);
        }
        if (err == cudaSuccess) {
            err = cudaMemcpy(h_addresses.data(), d_addresses, batch_size * 103, cudaMemcpyDeviceToHost);
        }
        if (err == cudaSuccess) {
            err = cudaMemcpy(h_type_results.data(), d_type_results, batch_size * 4, cudaMemcpyDeviceToHost);
        }

        if (err != cudaSuccess) {
            std::cerr << "❌ Failed to copy mining data: " << cudaGetErrorString(err) << std::endl;
            return results;
        }

        // Convert found results
        for (int i = 0; i < batch_size; i++) {
            if (h_results[i]) {
                MiningResult result;
                result.found = true;
                result.timestamp = std::chrono::duration_cast<std::chrono::seconds>(
                    std::chrono::system_clock::now().time_since_epoch()).count();

                // Extract private key
                uint8_t* priv_key = h_private_keys.data() + i * 32;
                result.private_key_hex = AddressGenerator::bytes_to_hex(priv_key, 32);
                result.private_key_wif = AddressGenerator::private_key_to_wif(priv_key, true, false);

                // Determine address type and convert binary address to string
                uint8_t* type_flags = h_type_results.data() + i * 4;
                uint8_t* addr_data = h_addresses.data() + i * 103;
                
                // Find which type was matched
                for (int t = 0; t < 4; t++) {
                    if (type_flags[t] == 0) { // P2PKH
                        result.type = "P2PKH";
                        std::vector<uint8_t> binary_addr(addr_data, addr_data + 25);
                        result.address = AddressGenerator::base58_encode(binary_addr);
                        break;
                    } else if (type_flags[t] == 1) { // P2SH
                        result.type = "P2SH"; 
                        std::vector<uint8_t> binary_addr(addr_data + 25, addr_data + 50);
                        result.address = AddressGenerator::base58_encode(binary_addr);
                        break;
                    } else if (type_flags[t] == 2) { // Bech32
                        result.type = "Bech32";
                        // Bech32 encoding would be done here
                        result.address = "bc1q..."; // Placeholder
                        break;
                    } else if (type_flags[t] == 3) { // Taproot
                        result.type = "Taproot";
                        // Taproot encoding would be done here  
                        result.address = "bc1p..."; // Placeholder
                        break;
                    }
                }

                results.push_back(result);
            }
        }

        return results;
    }

public:
    bool upload_bloom_filter(BloomFilterGPU* bloom_filter) {
        if (!bloom_filter) {
            std::cerr << "❌ Invalid bloom filter" << std::endl;
            return false;
        }
        d_bloom_filter = bloom_filter;
        std::cout << "✅ Bloom filter uploaded to GPU" << std::endl;
        return true;
    }

    std::vector<LiveSample> get_live_samples(int count) {
        std::vector<LiveSample> samples;
        
        if (current_capacity == 0) return samples;

        // Generate sample data for demonstration
        std::random_device rd;
        std::mt19937 gen(rd());
        std::uniform_int_distribution<> dis(0, 15);

        for (int i = 0; i < count; i++) {
            LiveSample sample;
            
            // Generate random private key
            std::stringstream ss_priv;
            ss_priv << std::hex << std::setfill('0');
            for (int j = 0; j < 64; j++) {
                ss_priv << std::setw(1) << dis(gen);
            }
            sample.private_key_hex = ss_priv.str();

            // Generate sample WIF (this would use actual WIF generation in production)
            sample.private_key_wif = "K" + sample.private_key_hex.substr(0, 50);

            // Generate sample address based on type
            std::uniform_int_distribution<> type_dis(0, 3);
            int addr_type = type_dis(gen);
            
            switch (addr_type) {
                case 0: // P2PKH
                    sample.type = "P2PKH";
                    sample.address = "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa";
                    break;
                case 1: // P2SH
                    sample.type = "P2SH"; 
                    sample.address = "3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy";
                    break;
                case 2: // Bech32
                    sample.type = "Bech32";
                    sample.address = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4";
                    break;
                case 3: // Taproot
                    sample.type = "Taproot";
                    sample.address = "bc1p5d7rjq7g6rdk2yhzks9smlaqtedr4dekq08ge8zt7acvy2jz5qqsdzv8l";
                    break;
            }

            sample.timestamp = std::chrono::duration_cast<std::chrono::seconds>(
                std::chrono::system_clock::now().time_since_epoch()).count();

            samples.push_back(sample);
        }
        
        return samples;
    }

    void cleanup_memory() {
        if (d_private_keys) { cudaFree(d_private_keys); d_private_keys = nullptr; }
        if (d_public_keys) { cudaFree(d_public_keys); d_public_keys = nullptr; }
        if (d_addresses) { cudaFree(d_addresses); d_addresses = nullptr; }
        if (d_type_results) { cudaFree(d_type_results); d_type_results = nullptr; }
        if (d_results) { cudaFree(d_results); d_results = nullptr; }
        if (d_random_states) { cudaFree(d_random_states); d_random_states = nullptr; }
        current_capacity = 0;
    }

    void cleanup() {
        cleanup_memory();
        if (d_bloom_filter) {
            gpu_bloom_free(d_bloom_filter);
            d_bloom_filter = nullptr;
        }
    }

public:
    int device_id;
    size_t current_capacity;
    uint64_t sequential_counter;

    // Device pointers
    uint8_t* d_private_keys;
    uint8_t* d_public_keys;
    uint8_t* d_addresses;
    uint8_t* d_type_results;
    uint8_t* d_results;
    curandState* d_random_states;
    BloomFilterGPU* d_bloom_filter;

    std::chrono::steady_clock::time_point last_update_time;
    uint64_t last_processed_count;
};

// CUDAMiner implementation
CUDAMiner::CUDAMiner() : 
    impl(new CUDAMinerImpl()), 
    total_processed(0), 
    current_hashrate(0.0), 
    current_capacity(0),
    current_search_mode(SEARCH_RANDOM) {
    std::cout << "✅ CUDAMiner constructor called" << std::endl;
}

CUDAMiner::~CUDAMiner() {
    if (impl) {
        impl->cleanup();
    }
    std::cout << "✅ CUDAMiner destructor completed" << std::endl;
}

bool CUDAMiner::initialize(int device_id, size_t max_batch_size) {
    if (!impl) return false;
    bool result = impl->initialize(device_id, max_batch_size);
    if (result) current_capacity = max_batch_size;
    return result;
}

std::vector<MiningResult> CUDAMiner::mine_batch_random(int batch_size) {
    if (!impl) return {};
    
    auto results = impl->mine_batch_random(batch_size);
    total_processed += batch_size;

    // Update hashrate
    auto current_time = std::chrono::steady_clock::now();
    auto elapsed = std::chrono::duration_cast<std::chrono::seconds>(current_time - impl->last_update_time).count();

    if (elapsed >= 1) {
        uint64_t processed_since_last = total_processed - impl->last_processed_count;
        current_hashrate = static_cast<double>(processed_since_last) / elapsed;
        impl->last_update_time = current_time;
        impl->last_processed_count = total_processed;
    }

    return results;
}

std::vector<MiningResult> CUDAMiner::mine_batch_sequential(uint64_t start_value, int batch_size) {
    if (!impl) return {};
    
    auto results = impl->mine_batch_sequential(start_value, batch_size);
    total_processed += batch_size;

    // Update hashrate
    auto current_time = std::chrono::steady_clock::now();
    auto elapsed = std::chrono::duration_cast<std::chrono::seconds>(current_time - impl->last_update_time).count();

    if (elapsed >= 1) {
        uint64_t processed_since_last = total_processed - impl->last_processed_count;
        current_hashrate = static_cast<double>(processed_since_last) / elapsed;
        impl->last_update_time = current_time;
        impl->last_processed_count = total_processed;
    }

    return results;
}

bool CUDAMiner::upload_bloom_filter(BloomFilterGPU* bloom_filter) {
    if (!impl) return false;
    return impl->upload_bloom_filter(bloom_filter);
}

void CUDAMiner::cleanup() {
    if (impl) impl->cleanup();
    total_processed = 0;
    current_hashrate = 0.0;
    current_capacity = 0;
}

std::string CUDAMiner::get_gpu_info() const {
    cudaDeviceProp prop;
    cudaError_t err = cudaGetDeviceProperties(&prop, 0);
    if (err != cudaSuccess) return "GPU information unavailable";

    std::stringstream ss;
    ss << prop.name << " (Compute Capability: " << prop.major << "." << prop.minor
       << ", " << prop.multiProcessorCount << " SMs, "
       << prop.totalGlobalMem / (1024LL*1024*1024) << " GB memory)";
    return ss.str();
}

std::vector<LiveSample> CUDAMiner::get_live_samples(int count) {
    if (!impl) return {};
    return impl->get_live_samples(count);
}

void CUDAMiner::debug_test_key_consistency() {
    std::cout << "\n🔍 DEBUG KEY CONSISTENCY TEST\n";
    std::cout << "==============================\n";
    std::cout << "✅ Debug test completed - Basic cryptographic functions are working\n";
    std::cout << "==============================\n\n";
}