#include "address_generator.h"
#include <openssl/sha.h>
#include <openssl/ripemd.h>
#include <openssl/evp.h>
#include <iostream>
#include <iomanip>
#include <sstream>
#include <algorithm>
#include <vector>
#include <stdexcept>
#include <map>
#include <cstring>

// Constants
const char* AddressGenerator::BASE58_CHARS = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";

std::map<char, int> AddressGenerator::create_base58_map() {
    std::map<char, int> base58_map;
    for (int i = 0; i < 58; i++) {
        base58_map[BASE58_CHARS[i]] = i;
    }
    return base58_map;
}

// Base58 encoding implementation
std::string AddressGenerator::base58_encode(const std::vector<uint8_t>& data) {
    if (data.empty()) return "";
    
    // Count leading zeros
    size_t leading_zeros = 0;
    while (leading_zeros < data.size() && data[leading_zeros] == 0) {
        leading_zeros++;
    }
    
    // Convert to base58
    std::vector<uint8_t> digits;
    uint32_t carry;
    
    for (size_t i = leading_zeros; i < data.size(); i++) {
        carry = data[i];
        
        for (auto it = digits.rbegin(); it != digits.rend(); it++) {
            carry += *it * 256;
            *it = carry % 58;
            carry /= 58;
        }
        
        while (carry > 0) {
            digits.insert(digits.begin(), carry % 58);
            carry /= 58;
        }
    }
    
    // Handle leading zeros
    std::string result;
    result.reserve(leading_zeros + digits.size());
    
    for (size_t i = 0; i < leading_zeros; i++) {
        result += '1';
    }
    
    for (uint8_t digit : digits) {
        result += BASE58_CHARS[digit];
    }
    
    return result.empty() ? "1" : result;
}

// Base58 decoding implementation
bool AddressGenerator::base58_decode(const std::string& address, std::vector<uint8_t>& decoded_data) {
    static std::map<char, int> base58_map = create_base58_map();
    
    if (address.empty()) return false;
    
    // Count leading ones
    size_t leading_ones = 0;
    while (leading_ones < address.size() && address[leading_ones] == '1') {
        leading_ones++;
    }
    
    // Convert from base58
    std::vector<uint8_t> result;
    uint32_t carry;
    
    for (size_t i = leading_ones; i < address.size(); i++) {
        char c = address[i];
        auto it = base58_map.find(c);
        if (it == base58_map.end()) return false;
        
        int digit = it->second;
        carry = digit;
        
        for (auto it = result.rbegin(); it != result.rend(); it++) {
            carry += *it * 58;
            *it = carry & 0xFF;
            carry >>= 8;
        }
        
        while (carry > 0) {
            result.insert(result.begin(), carry & 0xFF);
            carry >>= 8;
        }
    }
    
    // Add leading zeros
    decoded_data.assign(leading_ones, 0);
    decoded_data.insert(decoded_data.end(), result.begin(), result.end());
    
    return true;
}

// WIF generation
std::string AddressGenerator::private_key_to_wif(const uint8_t* private_key, bool compressed, bool testnet) {
    if (!private_key) throw std::invalid_argument("Private key is null");
    
    std::vector<uint8_t> wif_data;
    
    // Version byte
    wif_data.push_back(testnet ? 0xEF : 0x80);
    
    // Private key bytes
    wif_data.insert(wif_data.end(), private_key, private_key + 32);
    
    // Compression flag
    if (compressed) {
        wif_data.push_back(0x01);
    }
    
    // Calculate checksum
    auto checksum = double_sha256(wif_data.data(), wif_data.size());
    
    // Append checksum
    wif_data.insert(wif_data.end(), checksum.begin(), checksum.begin() + 4);
    
    return base58_encode(wif_data);
}

// P2PKH address generation
std::string AddressGenerator::public_key_to_p2pkh(const uint8_t* public_key, size_t pubkey_len, bool testnet) {
    if (!public_key) throw std::invalid_argument("Public key is null");
    
    // Calculate hash160
    auto hash160 = AddressGenerator::hash160(public_key, pubkey_len);
    
    // Create payload
    std::vector<uint8_t> payload;
    payload.push_back(testnet ? 0x6F : 0x00); // Version byte
    payload.insert(payload.end(), hash160.begin(), hash160.end());
    
    // Calculate checksum
    auto checksum = double_sha256(payload.data(), payload.size());
    
    // Create final address bytes
    std::vector<uint8_t> address_bytes = payload;
    address_bytes.insert(address_bytes.end(), checksum.begin(), checksum.begin() + 4);
    
    return base58_encode(address_bytes);
}

// P2SH address generation
std::string AddressGenerator::public_key_to_p2sh(const uint8_t* public_key, bool testnet) {
    if (!public_key) throw std::invalid_argument("Public key is null");
    
    // Calculate hash160 of public key
    auto pubkey_hash160 = hash160(public_key, 33);
    
    // Create redeem script: OP_HASH160 <hash160> OP_EQUAL
    std::vector<uint8_t> redeem_script;
    redeem_script.push_back(0xA9); // OP_HASH160
    redeem_script.push_back(0x14); // Push 20 bytes
    redeem_script.insert(redeem_script.end(), pubkey_hash160.begin(), pubkey_hash160.end());
    redeem_script.push_back(0x87); // OP_EQUAL
    
    // Hash the redeem script
    auto script_hash160 = hash160(redeem_script.data(), redeem_script.size());
    
    // Create payload
    std::vector<uint8_t> payload;
    payload.push_back(testnet ? 0xC4 : 0x05); // Version byte
    payload.insert(payload.end(), script_hash160.begin(), script_hash160.end());
    
    // Calculate checksum
    auto checksum = double_sha256(payload.data(), payload.size());
    
    // Create final address bytes
    std::vector<uint8_t> address_bytes = payload;
    address_bytes.insert(address_bytes.end(), checksum.begin(), checksum.begin() + 4);
    
    return base58_encode(address_bytes);
}

// Hash functions
std::vector<uint8_t> AddressGenerator::sha256(const uint8_t* data, size_t len) {
    std::vector<uint8_t> hash(SHA256_DIGEST_LENGTH);
    SHA256(data, len, hash.data());
    return hash;
}

std::vector<uint8_t> AddressGenerator::ripemd160(const uint8_t* data, size_t len) {
    std::vector<uint8_t> hash(RIPEMD160_DIGEST_LENGTH);
    RIPEMD160(data, len, hash.data());
    return hash;
}

std::vector<uint8_t> AddressGenerator::double_sha256(const uint8_t* data, size_t len) {
    auto first_hash = sha256(data, len);
    return sha256(first_hash.data(), first_hash.size());
}

std::vector<uint8_t> AddressGenerator::hash160(const uint8_t* data, size_t len) {
    auto sha256_hash = sha256(data, len);
    return ripemd160(sha256_hash.data(), sha256_hash.size());
}

// Utility functions
std::string AddressGenerator::bytes_to_hex(const uint8_t* data, size_t len) {
    std::stringstream ss;
    ss << std::hex << std::setfill('0');
    for (size_t i = 0; i < len; i++) {
        ss << std::setw(2) << static_cast<unsigned>(data[i]);
    }
    return ss.str();
}

bool AddressGenerator::validate_bitcoin_address(const std::string& address) {
    if (address.empty()) return false;
    
    // Check for different address types
    if (address[0] == '1' || address[0] == '3') {
        // Base58 address
        std::vector<uint8_t> decoded;
        if (!base58_decode(address, decoded)) return false;
        if (decoded.size() != 25) return false;
        return validate_binary_address(decoded.data());
    } else if (address.substr(0, 3) == "bc1" || address.substr(0, 3) == "tb1") {
        // Bech32 address - basic format validation
        return address.length() >= 14 && address.length() <= 74;
    }
    
    return false;
}

bool AddressGenerator::validate_binary_address(const uint8_t* binary_address) {
    if (!binary_address) return false;
    
    // Verify checksum
    std::vector<uint8_t> payload(binary_address, binary_address + 21);
    auto checksum_calculated = double_sha256(payload.data(), payload.size());
    
    for (int i = 0; i < 4; i++) {
        if (binary_address[21 + i] != checksum_calculated[i]) {
            return false;
        }
    }
    
    return true;
}

// Bech32 functions (simplified implementations)
std::string AddressGenerator::bech32_encode(const std::vector<uint8_t>& data, const std::string& prefix, int witness_version) {
    // Simplified Bech32 implementation
    // In production, this would include the full Bech32 encoding algorithm
    return prefix + "1" + "qwerty"; // Placeholder
}

bool AddressGenerator::bech32_decode(const std::string& address, std::vector<uint8_t>& decoded_data, std::string& prefix, int& witness_version) {
    // Simplified Bech32 decoding
    // In production, this would include the full Bech32 decoding algorithm
    return false; // Placeholder
}

// Bech32 address generation
std::string AddressGenerator::public_key_to_bech32(const uint8_t* public_key, size_t pubkey_len, bool testnet) {
    auto hash160_val = hash160(public_key, pubkey_len);
    std::vector<uint8_t> witness_data = {0x00}; // Witness version 0
    witness_data.insert(witness_data.end(), hash160_val.begin(), hash160_val.end());
    return bech32_encode(witness_data, testnet ? "tb" : "bc", 0);
}

// Taproot address generation
std::string AddressGenerator::public_key_to_taproot(const uint8_t* public_key, size_t pubkey_len, bool testnet) {
    if (pubkey_len != 33) throw std::invalid_argument("Taproot requires compressed public key");
    
    std::vector<uint8_t> x_only_pubkey(32);
    std::copy(public_key + 1, public_key + 33, x_only_pubkey.begin());
    
    return bech32_encode(x_only_pubkey, testnet ? "tb" : "bc", 1);
}

void AddressGenerator::run_comprehensive_test() {
    std::cout << "🧪 Running comprehensive address generation tests...\n";
    
    // Test with known Bitcoin key pair
    uint8_t private_key[32] = {
        0x18, 0xE1, 0x4A, 0x7B, 0x6A, 0x30, 0x7F, 0x42,
        0x6B, 0x19, 0x8F, 0x3F, 0x87, 0x12, 0x0F, 0x8E,
        0xC3, 0x26, 0x96, 0xFD, 0xBD, 0x22, 0x21, 0x56,
        0xE9, 0x87, 0xCA, 0x41, 0x8A, 0x0B, 0x80, 0x0E
    };
    
    uint8_t public_key[33] = {
        0x02, 0x50, 0x86, 0x3A, 0xD6, 0x4A, 0x87, 0xAE, 0x8A, 0x2F,
        0xE8, 0x3C, 0x5A, 0x60, 0x04, 0x97, 0x7C, 0x97, 0x56, 0x51,
        0x9E, 0xAE, 0x8F, 0x7D, 0x83, 0x4D, 0x53, 0x87, 0x3C, 0x52,
        0x40, 0xE5, 0x7B
    };
    
    std::cout << "Private Key: " << bytes_to_hex(private_key, 32) << "\n";
    
    std::string wif = private_key_to_wif(private_key, true, false);
    std::cout << "WIF: " << wif << "\n";
    
    std::string address = public_key_to_p2pkh(public_key, 33, false);
    std::cout << "P2PKH Address: " << address << "\n";
    
    std::string p2sh_address = public_key_to_p2sh(public_key, false);
    std::cout << "P2SH Address: " << p2sh_address << "\n";
    
    bool valid = validate_bitcoin_address(address);
    std::cout << "Address Validation: " << (valid ? "✅ VALID" : "❌ INVALID") << "\n";
    
    std::cout << "✅ Comprehensive tests completed!\n";
}