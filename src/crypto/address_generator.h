#pragma once
#ifndef ADDRESS_GENERATOR_H
#define ADDRESS_GENERATOR_H

#include <cstdint>
#include <vector>
#include <string>
#include <cuda_runtime.h>

class AddressGenerator {
public:
    // Core address generation functions
    static std::string private_key_to_wif(const uint8_t* private_key, bool compressed = true, bool testnet = false);
    static std::string public_key_to_p2pkh(const uint8_t* public_key, size_t pubkey_len, bool testnet = false);
    static std::string public_key_to_p2sh(const uint8_t* public_key, bool testnet = false);
    static std::string public_key_to_bech32(const uint8_t* public_key, size_t pubkey_len, bool testnet = false);
    static std::string public_key_to_taproot(const uint8_t* public_key, size_t pubkey_len, bool testnet = false);
   
    // Validation functions
    static bool validate_bitcoin_address(const std::string& address);
    static bool validate_binary_address(const uint8_t* binary_address);
   
    // Encoding/decoding functions
    static bool base58_decode(const std::string& address, std::vector<uint8_t>& decoded_data);
    static std::string base58_encode(const std::vector<uint8_t>& data);
   
    // Utility functions
    static std::string bytes_to_hex(const uint8_t* data, size_t len);
    static void run_comprehensive_test();

    // Bech32 functions
    static std::string bech32_encode(const std::vector<uint8_t>& data, const std::string& prefix, int witness_version = 0);
    static bool bech32_decode(const std::string& address, std::vector<uint8_t>& decoded_data, std::string& prefix, int& witness_version);

    // Hash functions (for CPU fallback)
    static std::vector<uint8_t> sha256(const uint8_t* data, size_t len);
    static std::vector<uint8_t> ripemd160(const uint8_t* data, size_t len);
    static std::vector<uint8_t> double_sha256(const uint8_t* data, size_t len);
    static std::vector<uint8_t> hash160(const uint8_t* data, size_t len);

private:
    static const char* BASE58_CHARS;
    static std::map<char, int> create_base58_map();
};

#endif // ADDRESS_GENERATOR_H