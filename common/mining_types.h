#pragma once
#ifndef MINING_TYPES_H
#define MINING_TYPES_H

#include <string>
#include <cstdint>
#include <vector>

// Search modes
enum SearchMode {
    SEARCH_RANDOM = 0,     // Pure random private key generation
    SEARCH_SEQUENTIAL = 1  // Sequential private key scanning
};

// Mining results structure
struct MiningResult {
    bool found;
    std::string private_key_hex;
    std::string private_key_wif;
    std::string address;
    std::string type;  // "P2PKH", "P2SH", "Bech32", "Taproot"
    uint64_t timestamp;
};

// Live sample for reporting
struct LiveSample {
    std::string private_key_hex;
    std::string private_key_wif;
    std::string address;
    std::string type;
    uint64_t timestamp;
};

// GPU Bloom filter structure
struct BloomFilterGPU {
    uint64_t* data;
    size_t size;
    unsigned int num_hashes;
    uint64_t seed;
    size_t array_size;
};

// Command line arguments
struct MinerArguments {
    std::string addresses_file;
    int device_id;
    size_t batch_size;
    std::string output_file;
    SearchMode search_mode;
    uint64_t start_range;  // For sequential mode
    uint64_t end_range;    // For sequential mode
};

#endif // MINING_TYPES_H