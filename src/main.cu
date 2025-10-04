#include <iostream>
#include <fstream>
#include <string>
#include <thread>
#include <chrono>
#include <atomic>
#include <csignal>
#include <vector>
#include <iomanip>
#include <openssl/sha.h>
#include <cstring>
#include <memory>
#include <random>
#include "cuda_miner.h"
#include "crypto/secp256k1_wrapper.h"
#include "crypto/hash_wrapper.h"
#include "crypto/address_generator.h"
#include "bloom/gpu_bloom.h"
#include "utils/memory_manager.h"
#include "profiling/nvtx_helpers.h"

// Global variables for signal handling and statistics
std::atomic<bool> running(true);
std::atomic<uint64_t> total_keys_processed(0);
std::atomic<uint64_t> total_matches_found(0);

// Sample display structure
struct SampleDisplay {
    std::string private_key;
    std::string address;
    std::string type;
    uint64_t timestamp;
};

std::vector<SampleDisplay> recent_samples;
std::mutex samples_mutex;

// Signal handler for graceful shutdown
void signal_handler(int signal) {
    std::cout << "\n⚠️ Received signal " << signal << ", shutting down gracefully..." << std::endl;
    running = false;
}

// Add live sample to display
void add_live_sample(const std::string& private_key, const std::string& address, const std::string& type) {
    std::lock_guard<std::mutex> lock(samples_mutex);
   
    SampleDisplay sample;
    sample.private_key = private_key;
    sample.address = address;
    sample.type = type;
    sample.timestamp = std::chrono::duration_cast<std::chrono::seconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
   
    recent_samples.push_back(sample);
   
    if (recent_samples.size() > 10) {
        recent_samples.erase(recent_samples.begin());
    }
}

// Get recent samples for display
std::vector<SampleDisplay> get_recent_samples(int count) {
    std::lock_guard<std::mutex> lock(samples_mutex);
    count = std::min(count, (int)recent_samples.size());
   
    std::vector<SampleDisplay> result;
    if (!recent_samples.empty()) {
        int start_idx = std::max(0, (int)recent_samples.size() - count);
        for (int i = start_idx; i < recent_samples.size(); i++) {
            result.push_back(recent_samples[i]);
        }
    }
    return result;
}

// Live reporter thread function
void live_reporter() {
    auto last_report_time = std::chrono::steady_clock::now();
    auto last_sample_time = std::chrono::steady_clock::now();
    uint64_t last_processed = 0;
   
    while (running) {
        std::this_thread::sleep_for(std::chrono::milliseconds(500));
       
        auto current_time = std::chrono::steady_clock::now();
        auto elapsed_report = std::chrono::duration_cast<std::chrono::seconds>(current_time - last_report_time).count();
        auto elapsed_sample = std::chrono::duration_cast<std::chrono::seconds>(current_time - last_sample_time).count();
       
        // General report every 10 seconds
        if (elapsed_report >= 10) {
            uint64_t processed = total_keys_processed.load();
            uint64_t matches = total_matches_found.load();
            uint64_t processed_since_last = processed - last_processed;
            double hashrate = (elapsed_report > 0) ? processed_since_last / elapsed_report : 0;
            
            std::cout << "\n" << std::string(80, '=') << "\n";
            std::cout << "📊 LIVE MINING REPORT - " 
                      << std::put_time(std::localtime((time_t*)&current_time), "%H:%M:%S") << "\n";
            std::cout << std::string(80, '-') << "\n";
            std::cout << "🔑 Total Keys Processed: " << std::setw(12) << processed << "\n";
            std::cout << "⚡ Current Speed: " << std::setw(15) << std::fixed << std::setprecision(2) 
                      << hashrate << " keys/sec\n";
            std::cout << "✅ Matches Found: " << std::setw(16) << matches << "\n";
            std::cout << std::string(80, '-') << "\n";
           
            last_report_time = current_time;
            last_processed = processed;
        }
       
        // Sample display every 30 seconds
        if (elapsed_sample >= 30) {
            auto samples = get_recent_samples(3);
            if (!samples.empty()) {
                std::cout << "🎯 RECENTLY GENERATED ADDRESSES (Last 30 sec):\n";
                std::cout << std::string(80, '-') << "\n";
                
                for (size_t i = 0; i < samples.size(); i++) {
                    std::cout << " Sample " << (i + 1) << ":\n";
                    std::cout << "   Type: " << std::setw(8) << samples[i].type << "\n";
                    std::cout << "   Private Key (HEX): " << samples[i].private_key << "\n";
                    std::cout << "   Address: " << samples[i].address << "\n";
                    std::cout << "   Timestamp: " 
                              << std::put_time(std::localtime((time_t*)&samples[i].timestamp), "%H:%M:%S") << "\n";
                    
                    if (i < samples.size() - 1) {
                        std::cout << std::string(40, '.') << "\n";
                    }
                }
            } else {
                std::cout << "🔄 Generating addresses...\n";
            }
            std::cout << std::string(80, '=') << "\n\n";
            
            last_sample_time = current_time;
        }
    }
}

// Save match to file
void save_match_to_file(const std::string& private_key, const std::string& address, const std::string& type, const std::string& output_file) {
    std::ofstream out_file(output_file, std::ios::app);
    if (!out_file.is_open()) {
        std::cerr << "❌ Failed to open output file: " << output_file << std::endl;
        return;
    }
   
    auto now = std::chrono::system_clock::now();
    auto time_t = std::chrono::system_clock::to_time_t(now);
   
    out_file << "🎉 MATCH FOUND [" << std::put_time(std::localtime(&time_t), "%Y-%m-%d %H:%M:%S") << "]\n";
    out_file << "Type: " << type << "\n";
    out_file << "Private Key (HEX): " << private_key << "\n";
    out_file << "Address: " << address << "\n";
    out_file << std::string(50, '=') << "\n\n";
    out_file.flush();
    out_file.close();
   
    std::cout << "\n💥💥💥 MATCH FOUND! 💥💥💥\n";
    std::cout << "Type: " << type << "\n";
    std::cout << "🔑 Private Key: " << private_key << "\n";
    std::cout << "🏠 Address: " << address << "\n";
    std::cout << "💾 Saved to: " << output_file << "\n\n";
}

// Load addresses from file
bool load_addresses_simple(const std::string& filename, std::vector<std::vector<uint8_t>>& binary_addresses) {
    std::ifstream file(filename);
    if (!file.is_open()) {
        std::cerr << "❌ Failed to open addresses file: " << filename << std::endl;
        return false;
    }
   
    std::string line;
    uint64_t count = 0;
   
    std::cout << "📖 Loading addresses from " << filename << "..." << std::endl;
   
    while (std::getline(file, line)) {
        if (!line.empty()) {
            line.erase(0, line.find_first_not_of(" \t\n\r\f\v"));
            line.erase(line.find_last_not_of(" \t\n\r\f\v") + 1);
           
            if (!line.empty()) {
                std::vector<uint8_t> decoded;
                if (AddressGenerator::base58_decode(line, decoded) && decoded.size() == 25) {
                    binary_addresses.push_back(decoded);
                    count++;
                }
            }
        }
    }
   
    file.close();
    std::cout << "✅ Loaded " << count << " valid addresses\n";
    return count > 0;
}

// Create bloom filter from addresses
BloomFilterGPU* create_simple_bloom(const std::vector<std::vector<uint8_t>>& binary_addresses) {
    if (binary_addresses.empty()) {
        std::cerr << "❌ No addresses to add to Bloom filter" << std::endl;
        return nullptr;
    }
   
    size_t bloom_size = gpu_bloom_estimate_size(binary_addresses.size(), 0.001);
    unsigned int num_hashes = gpu_bloom_estimate_hashes(bloom_size, binary_addresses.size());
   
    std::cout << "🔧 Creating Bloom filter for " << binary_addresses.size() << " addresses\n";
    std::cout << "   Size: " << bloom_size << " bits, Hashes: " << num_hashes << std::endl;
   
    BloomFilterGPU* bloom_filter = gpu_bloom_create(bloom_size, num_hashes);
    if (!bloom_filter) return nullptr;
   
    // Add addresses to bloom filter
    std::vector<uint8_t> h_batch_data;
    std::vector<size_t> h_lengths(binary_addresses.size(), 25);
    
    for (const auto& addr : binary_addresses) {
        h_batch_data.insert(h_batch_data.end(), addr.begin(), addr.end());
    }

    uint8_t* d_batch_data;
    size_t* d_lengths;
    
    cudaMalloc(&d_batch_data, h_batch_data.size());
    cudaMalloc(&d_lengths, h_lengths.size() * sizeof(size_t));
    
    cudaMemcpy(d_batch_data, h_batch_data.data(), h_batch_data.size(), cudaMemcpyHostToDevice);
    cudaMemcpy(d_lengths, h_lengths.data(), h_lengths.size() * sizeof(size_t), cudaMemcpyHostToDevice);

    cudaStream_t stream;
    cudaStreamCreate(&stream);
    
    gpu_bloom_add_batch_variable(bloom_filter, d_batch_data, d_lengths, binary_addresses.size(), stream);
    cudaStreamSynchronize(stream);

    cudaFree(d_batch_data);
    cudaFree(d_lengths);
    cudaStreamDestroy(stream);

    std::cout << "✅ Bloom filter created and populated successfully\n";
    return bloom_filter;
}

// Display usage information
void show_usage(const char* program_name) {
    std::cout << "Usage: " << program_name << " [OPTIONS]\n";
    std::cout << "Options:\n";
    std::cout << " --addresses <file>    File containing Bitcoin addresses to search for\n";
    std::cout << " --device <id>         GPU device ID (default: 0)\n";
    std::cout << " --batch <size>        Batch size (default: 50000)\n";
    std::cout << " --output <file>       Output file for found keys (default: outputs/found_keys.txt)\n";
    std::cout << " --mode <mode>         Search mode: random or sequential (default: random)\n";
    std::cout << " --start <value>       Start value for sequential mode (default: 1)\n";
    std::cout << " --help                Show this help message\n";
}

// Main application
int main(int argc, char** argv) {
    std::signal(SIGINT, signal_handler);
    std::signal(SIGTERM, signal_handler);
   
    std::string addresses_file;
    int device_id = 0;
    size_t batch_size = 50000;
    std::string output_file = "outputs/found_keys.txt";
    SearchMode search_mode = SEARCH_RANDOM;
    uint64_t start_value = 1;
   
    // Parse command line arguments
    for (int i = 1; i < argc; i++) {
        std::string arg = argv[i];
        if (arg == "--addresses" && i + 1 < argc) addresses_file = argv[++i];
        else if (arg == "--device" && i + 1 < argc) device_id = std::stoi(argv[++i]);
        else if (arg == "--batch" && i + 1 < argc) batch_size = std::stoull(argv[++i]);
        else if (arg == "--output" && i + 1 < argc) output_file = argv[++i];
        else if (arg == "--mode" && i + 1 < argc) {
            std::string mode = argv[++i];
            if (mode == "sequential") search_mode = SEARCH_SEQUENTIAL;
            else if (mode == "random") search_mode = SEARCH_RANDOM;
            else {
                std::cerr << "❌ Invalid search mode: " << mode << std::endl;
                return 1;
            }
        }
        else if (arg == "--start" && i + 1 < argc) start_value = std::stoull(argv[++i]);
        else if (arg == "--help") { show_usage(argv[0]); return 0; }
    }
   
    if (addresses_file.empty()) {
        std::cerr << "❌ Addresses file not specified\n";
        show_usage(argv[0]);
        return 1;
    }
   
    std::cout << "🚀 Bitcoin Miner CUDA - Advanced Mode\n";
    std::cout << " 📁 Addresses file: " << addresses_file << "\n";
    std::cout << " 🔧 GPU device: " << device_id << "\n";
    std::cout << " 📦 Batch size: " << batch_size << "\n";
    std::cout << " 💾 Output file: " << output_file << "\n";
    std::cout << " 🎯 Search mode: " << (search_mode == SEARCH_RANDOM ? "Random" : "Sequential") << "\n";
    if (search_mode == SEARCH_SEQUENTIAL) {
        std::cout << " 🔢 Start value: " << start_value << "\n";
    }
    std::cout << std::endl;
   
    // Create output directories
    system("mkdir -p outputs data");
   
    // Load target addresses
    std::vector<std::vector<uint8_t>> binary_addresses;
    if (!load_addresses_simple(addresses_file, binary_addresses)) return 1;
   
    // Create bloom filter
    BloomFilterGPU* bloom_filter = create_simple_bloom(binary_addresses);
    if (!bloom_filter) return 1;
   
    // Initialize miner
    CUDAMiner miner;
    if (!miner.initialize(device_id, batch_size * 4)) {
        gpu_bloom_free(bloom_filter);
        return 1;
    }
   
    // Upload bloom filter
    if (!miner.upload_bloom_filter(bloom_filter)) {
        miner.cleanup();
        gpu_bloom_free(bloom_filter);
        return 1;
    }
   
    // Set search mode
    miner.set_search_mode(search_mode);
   
    std::cout << "⛏️ Starting mining process (" 
              << (search_mode == SEARCH_RANDOM ? "Random" : "Sequential") 
              << " Mode)...\n\n";
   
    // Start reporter thread
    std::thread reporter(live_reporter);
   
    try {
        uint64_t sequential_counter = start_value;
        
        while (running) {
            std::vector<MiningResult> batch_results;
            
            if (search_mode == SEARCH_RANDOM) {
                batch_results = miner.mine_batch_random(batch_size);
            } else {
                batch_results = miner.mine_batch_sequential(sequential_counter, batch_size);
                sequential_counter += batch_size;
            }
            
            total_keys_processed += batch_size * 4;  // *4 for address types
            
            // Process results
            for (const auto& result : batch_results) {
                if (result.found) {
                    save_match_to_file(result.private_key_hex, result.address, result.type, output_file);
                    total_matches_found++;
                    add_live_sample(result.private_key_hex, result.address, result.type);
                }
            }
           
            // Add live samples for display
            auto samples = miner.get_live_samples(2);
            for (const auto& sample : samples) {
                add_live_sample(sample.private_key_hex, sample.address, sample.type);
            }
           
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
    } catch (const std::exception& e) {
        std::cerr << "❌ Exception: " << e.what() << std::endl;
        running = false;
    }
   
    // Cleanup
    running = false;
    if (reporter.joinable()) reporter.join();
   
    miner.cleanup();
    gpu_bloom_free(bloom_filter);
   
    std::cout << "\n✅ Mining completed\n";
    std::cout << " 🔑 Total Keys Processed: " << total_keys_processed.load() << "\n";
    std::cout << " ✅ Total Matches Found: " << total_matches_found.load() << "\n";
   
    return 0;
}