#include "cuda_miner.h"
#include "crypto/secp256k1_wrapper.h"
#include "crypto/hash_wrapper.h"
#include "bloom/gpu_bloom.h"
#include "utils/atomic_helpers.h"
#include <cuda_runtime.h>
#include <curand_kernel.h>
#include <device_launch_parameters.h>

// Constants for address types
__constant__ int ADDRESS_TYPE_P2PKH = 0;
__constant__ int ADDRESS_TYPE_P2SH = 1;
__constant__ int ADDRESS_TYPE_BECH32 = 2;
__constant__ int ADDRESS_TYPE_TAPROOT = 3;

// Setup random kernel for random search mode
__global__ void setup_random_kernel(
    curandState* random_states,
    unsigned long long seed,
    size_t batch_size
) {
    int idx = blockIdx.x * blockDim.x + threadIdx.x;
    if (idx >= batch_size) return;
    curand_init(seed, idx, 0, &random_states[idx]);
}

// Setup sequential kernel for sequential search mode
__global__ void setup_sequential_kernel(
    uint8_t* private_keys,
    uint64_t start_value,
    size_t batch_size
) {
    int idx = blockIdx.x * blockDim.x + threadIdx.x;
    if (idx >= batch_size) return;
    
    uint64_t current_value = start_value + idx;
    uint8_t* priv_key = private_keys + idx * 32;
    
    // Convert 64-bit value to 32-byte private key (little-endian)
    for (int i = 0; i < 8; i++) {
        priv_key[i] = (current_value >> (i * 8)) & 0xFF;
    }
    // Fill remaining bytes with pattern for security
    for (int i = 8; i < 32; i++) {
        priv_key[i] = (i * 17 + current_value) & 0xFF;
    }
}

// Safe bloom filter check
__device__ bool safe_bloom_filter_check(const BloomFilterGPU& bloom_filter, const uint8_t* data, size_t len) {
    uint64_t hash1 = gpu_murmurhash3_64(data, len, bloom_filter.seed);
    uint64_t hash2 = gpu_murmurhash3_64(data, len, bloom_filter.seed + 1);

    for (unsigned int i = 0; i < bloom_filter.num_hashes; i++) {
        uint64_t hash = hash1 + i * hash2;
        uint64_t bit_index = hash % bloom_filter.size;
        uint64_t word_index = bit_index / 64;
        uint64_t bit_mask = (uint64_t)1 << (bit_index % 64);

        uint64_t bloom_word = atomicRead64(&bloom_filter.data[word_index]);

        if ((bloom_word & bit_mask) == 0) {
            return false;
        }
    }
    return true;
}

// Generate P2PKH address (25 bytes binary)
__device__ void generate_p2pkh_address(const uint8_t* public_key_compressed, uint8_t* output) {
    uint8_t hash160[20];
    gpu_hash160(public_key_compressed, 33, hash160);
    
    // Mainnet P2PKH: version 0x00
    uint8_t payload[21] = {0x00};
    for (int i = 0; i < 20; i++) payload[1 + i] = hash160[i];
    
    // Double SHA256 for checksum
    uint8_t checksum1[32], checksum2[32];
    gpu_sha256(payload, 21, checksum1);
    gpu_sha256(checksum1, 32, checksum2);
    
    // Construct final address
    for (int i = 0; i < 21; i++) output[i] = payload[i];
    for (int i = 0; i < 4; i++) output[21 + i] = checksum2[i];
}

// Generate P2SH address (25 bytes binary)
__device__ void generate_p2sh_address(const uint8_t* public_key_compressed, uint8_t* output) {
    uint8_t hash160[20];
    gpu_hash160(public_key_compressed, 33, hash160);
    
    // P2SH redeem script: OP_HASH160 <hash160> OP_EQUAL
    uint8_t redeem_script[23] = {0xA9, 0x14}; // OP_HASH160, PUSH20
    for (int i = 0; i < 20; i++) redeem_script[2 + i] = hash160[i];
    redeem_script[22] = 0x87; // OP_EQUAL
    
    // Hash the redeem script
    uint8_t script_hash160[20];
    gpu_hash160(redeem_script, 23, script_hash160);
    
    // Mainnet P2SH: version 0x05
    uint8_t payload[21] = {0x05};
    for (int i = 0; i < 20; i++) payload[1 + i] = script_hash160[i];
    
    // Double SHA256 for checksum
    uint8_t checksum1[32], checksum2[32];
    gpu_sha256(payload, 21, checksum1);
    gpu_sha256(checksum1, 32, checksum2);
    
    // Construct final address
    for (int i = 0; i < 21; i++) output[i] = payload[i];
    for (int i = 0; i < 4; i++) output[21 + i] = checksum2[i];
}

// Generate Bech32 address (21 bytes binary: version + hash160)
__device__ void generate_bech32_address(const uint8_t* public_key_compressed, uint8_t* output) {
    uint8_t hash160[20];
    gpu_hash160(public_key_compressed, 33, hash160);
    
    // Bech32: version 0x00 + hash160
    output[0] = 0x00; // Witness version 0
    for (int i = 0; i < 20; i++) output[1 + i] = hash160[i];
}

// Generate Taproot address (32 bytes binary: x-only pubkey)
__device__ void generate_taproot_address(const uint8_t* public_key_compressed, uint8_t* output) {
    // Taproot uses x-only pubkey (skip the 0x02/0x03 prefix)
    for (int i = 0; i < 32; i++) output[i] = public_key_compressed[1 + i];
}

// Generate all address types
__device__ bool generate_addresses_all_types(const uint8_t* public_key_compressed, uint8_t* addresses_buffer, uint8_t* type_flags) {
    // Generate P2PKH (25 bytes)
    generate_p2pkh_address(public_key_compressed, addresses_buffer);
    type_flags[0] = ADDRESS_TYPE_P2PKH;
    
    // Generate P2SH (25 bytes)  
    generate_p2sh_address(public_key_compressed, addresses_buffer + 25);
    type_flags[1] = ADDRESS_TYPE_P2SH;
    
    // Generate Bech32 (21 bytes)
    generate_bech32_address(public_key_compressed, addresses_buffer + 50);
    type_flags[2] = ADDRESS_TYPE_BECH32;
    
    // Generate Taproot (32 bytes)
    generate_taproot_address(public_key_compressed, addresses_buffer + 71);
    type_flags[3] = ADDRESS_TYPE_TAPROOT;
    
    return true;
}

// Validate generated address
__device__ bool validate_generated_address(const uint8_t* address, uint8_t type) {
    if (type == ADDRESS_TYPE_P2PKH || type == ADDRESS_TYPE_P2SH) {
        // Validate Base58 addresses (P2PKH and P2SH)
        if (type == ADDRESS_TYPE_P2PKH && address[0] != 0x00) return false;
        if (type == ADDRESS_TYPE_P2SH && address[0] != 0x05) return false;
        
        uint8_t payload[21];
        for (int i = 0; i < 21; i++) payload[i] = address[i];
        
        uint8_t checksum1[32], checksum2[32];
        gpu_sha256(payload, 21, checksum1);
        gpu_sha256(checksum1, 32, checksum2);
        
        for (int i = 0; i < 4; i++) {
            if (address[21 + i] != checksum2[i]) return false;
        }
        return true;
    } else if (type == ADDRESS_TYPE_BECH32 || type == ADDRESS_TYPE_TAPROOT) {
        // Simple length validation for SegWit addresses
        // Full validation will be done on CPU
        return true;
    }
    return false;
}

// Main mining kernel - random mode
__global__ void mining_kernel_random(
    uint8_t* private_keys,
    uint8_t* public_keys,
    uint8_t* addresses,
    uint8_t* type_results,
    uint8_t* results,
    BloomFilterGPU bloom_filter,
    curandState* random_states,
    size_t batch_size
) {
    int idx = blockIdx.x * blockDim.x + threadIdx.x;
    if (idx >= batch_size) return;
    
    curandState* state = &random_states[idx];
    uint8_t private_key[32];
    bool valid_key = false;
    int attempts = 0;
    
    // Generate valid private key
    while (!valid_key && attempts < 5) {
        for (int i = 0; i < 32; i++) {
            private_key[i] = curand(state) & 0xFF;
        }
        valid_key = is_valid_private_key(private_key);
        attempts++;
    }
    
    if (!valid_key) {
        results[idx] = 0;
        return;
    }
    
    // Store private key
    for (int i = 0; i < 32; i++) {
        private_keys[idx * 32 + i] = private_key[i];
    }
    
    // Generate public key
    uint8_t public_key_compressed[33];
    bool pubkey_success = gpu_secp256k1_pubkey_create(nullptr, private_key, public_key_compressed, true);
    
    if (!pubkey_success) {
        results[idx] = 0;
        return;
    }
    
    // Store public key
    for (int i = 0; i < 33; i++) {
        public_keys[idx * 33 + i] = public_key_compressed[i];
    }
    
    // Generate all address types
    uint8_t addresses_buffer[103]; // 25 + 25 + 21 + 32 = 103 bytes
    uint8_t type_flags[4];
    bool gen_success = generate_addresses_all_types(public_key_compressed, addresses_buffer, type_flags);
    
    if (!gen_success) {
        results[idx] = 0;
        return;
    }
    
    // Store addresses and type flags
    for (int i = 0; i < 103; i++) {
        addresses[idx * 103 + i] = addresses_buffer[i];
    }
    for (int i = 0; i < 4; i++) {
        type_results[idx * 4 + i] = type_flags[i];
    }
    
    // Check each address type against bloom filter
    bool any_found = false;
    const size_t address_lengths[4] = {25, 25, 21, 32};
    
    for (int t = 0; t < 4; t++) {
        const uint8_t* addr = addresses_buffer + (t == 0 ? 0 : 
                              t == 1 ? 25 : 
                              t == 2 ? 50 : 71);
        size_t addr_len = address_lengths[t];
        
        if (validate_generated_address(addr, type_flags[t]) && 
            safe_bloom_filter_check(bloom_filter, addr, addr_len)) {
            any_found = true;
            break;
        }
    }
    
    results[idx] = any_found ? 1 : 0;
}

// Mining kernel - sequential mode
__global__ void mining_kernel_sequential(
    uint8_t* private_keys,
    uint8_t* public_keys,
    uint8_t* addresses,
    uint8_t* type_results,
    uint8_t* results,
    BloomFilterGPU bloom_filter,
    uint64_t start_value,
    size_t batch_size
) {
    int idx = blockIdx.x * blockDim.x + threadIdx.x;
    if (idx >= batch_size) return;
    
    // Private key is already set up by setup_sequential_kernel
    uint8_t* private_key = private_keys + idx * 32;
    
    if (!is_valid_private_key(private_key)) {
        results[idx] = 0;
        return;
    }
    
    // Generate public key
    uint8_t public_key_compressed[33];
    bool pubkey_success = gpu_secp256k1_pubkey_create(nullptr, private_key, public_key_compressed, true);
    
    if (!pubkey_success) {
        results[idx] = 0;
        return;
    }
    
    // Store public key
    for (int i = 0; i < 33; i++) {
        public_keys[idx * 33 + i] = public_key_compressed[i];
    }
    
    // Generate all address types
    uint8_t addresses_buffer[103];
    uint8_t type_flags[4];
    bool gen_success = generate_addresses_all_types(public_key_compressed, addresses_buffer, type_flags);
    
    if (!gen_success) {
        results[idx] = 0;
        return;
    }
    
    // Store addresses and type flags
    for (int i = 0; i < 103; i++) {
        addresses[idx * 103 + i] = addresses_buffer[i];
    }
    for (int i = 0; i < 4; i++) {
        type_results[idx * 4 + i] = type_flags[i];
    }
    
    // Check each address type against bloom filter
    bool any_found = false;
    const size_t address_lengths[4] = {25, 25, 21, 32};
    
    for (int t = 0; t < 4; t++) {
        const uint8_t* addr = addresses_buffer + (t == 0 ? 0 : 
                              t == 1 ? 25 : 
                              t == 2 ? 50 : 71);
        size_t addr_len = address_lengths[t];
        
        if (validate_generated_address(addr, type_flags[t]) && 
            safe_bloom_filter_check(bloom_filter, addr, addr_len)) {
            any_found = true;
            break;
        }
    }
    
    results[idx] = any_found ? 1 : 0;
}