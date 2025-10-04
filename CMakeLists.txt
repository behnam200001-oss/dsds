cmake_minimum_required(VERSION 3.18)
project(AdvancedBitcoinMiner CUDA CXX C)

# Base configurations
set(CMAKE_CUDA_STANDARD 17)
set(CMAKE_CUDA_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_C_STANDARD 11)

# Optimization settings
set(CMAKE_CUDA_ARCHITECTURES "70;75;80;86")
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS} -O3 -Xptxas -O3,-v --use_fast_math -lineinfo --expt-relaxed-constexpr --expt-extended-lambda")
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -O3 -march=native -mtune=native")
set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -O3")

# NVCC specific settings
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS} -Xcompiler -fPIC -Xcompiler -fopenmp")
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS} -Xcudafe --diag_suppress=code_is_unreachable")
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS} -Xcudafe --diag_suppress=initialization_not_reachable")

# Macro definitions
add_compile_definitions(
    GPU_BLOOM_OPTIMIZED
    MULTI_GPU_SUPPORT
    ADVANCED_OPTIMIZATIONS
    NDEBUG
)

# Dependency finding
find_package(CUDAToolkit REQUIRED)
find_package(OpenSSL REQUIRED)
find_package(Threads REQUIRED)

# Third-party library management
include(FetchContent)

# secp256k1 library
FetchContent_Declare(
    secp256k1
    GIT_REPOSITORY https://github.com/bitcoin-core/secp256k1.git
    GIT_TAG master
)

# Google Test for tests
FetchContent_Declare(
    googletest
    GIT_REPOSITORY https://github.com/google/googletest.git
    GIT_TAG release-1.12.1
)

FetchContent_MakeAvailable(secp256k1 googletest)

# Compile secp256k1 as static library
add_library(secp256k1_lib STATIC
    ${secp256k1_SOURCE_DIR}/src/secp256k1.c
)

target_include_directories(secp256k1_lib
    PRIVATE
    ${secp256k1_SOURCE_DIR}
    ${secp256k1_SOURCE_DIR}/include
    ${secp256k1_SOURCE_DIR}/src
)

target_compile_definitions(secp256k1_lib
    PRIVATE
    -DUSE_NUM_NONE=1
    -DUSE_FIELD_INV_BUILTIN=1
    -DUSE_SCALAR_INV_BUILTIN=1
    -DHAVE_BUILTIN_EXPECT=1
    -DUSE_ECMULT_STATIC_PRECOMPUTATION=1
    -DUSE_ENDOMORPHISM=1
    -DENABLE_MODULE_RECOVERY=1
)

# Source files - categorized
file(GLOB_RECURSE CUDA_SOURCES
    "src/*.cu"
    "kernels/*.cu"
)

file(GLOB_RECURSE CPP_SOURCES
    "src/*.cpp"
)

file(GLOB_RECURSE C_SOURCES
    "src/*.c"
)

# Remove problematic files from CUDA sources list
list(FILTER CUDA_SOURCES EXCLUDE REGEX ".*config_manager\\.cu$")

# Add config_manager.cpp to C++ sources
list(APPEND CPP_SOURCES "src/config/config_manager.cpp")

# Debug information
message(STATUS "CUDA Sources: ${CUDA_SOURCES}")
message(STATUS "C++ Sources: ${CPP_SOURCES}")
message(STATUS "C Sources: ${C_SOURCES}")

# Calculate counts
list(LENGTH CUDA_SOURCES CUDA_SOURCES_COUNT)
list(LENGTH CPP_SOURCES CPP_SOURCES_COUNT)
list(LENGTH C_SOURCES C_SOURCES_COUNT)

# Main library
add_library(bitcoin_miner_cuda STATIC
    ${CUDA_SOURCES}
    ${CPP_SOURCES}
    ${C_SOURCES}
)

# Executable target
add_executable(advanced_bitcoin_miner
    src/main.cu
)

# Link with main library
target_link_libraries(advanced_bitcoin_miner
    PRIVATE
    bitcoin_miner_cuda
)

# Link external libraries
target_link_libraries(advanced_bitcoin_miner
    PRIVATE
    secp256k1_lib
    CUDA::cudart
    CUDA::cublas
    CUDA::curand
    OpenSSL::Crypto
    OpenSSL::SSL
    Threads::Threads
)

# Includes
target_include_directories(advanced_bitcoin_miner
    PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}/kernels
    ${CMAKE_CURRENT_SOURCE_DIR}/third_party/secp256k1/include
    ${CMAKE_CURRENT_SOURCE_DIR}/third_party/secp256k1/src
    ${secp256k1_SOURCE_DIR}/include
)

# Public includes for main library
target_include_directories(bitcoin_miner_cuda
    PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}/kernels
    ${CMAKE_CURRENT_SOURCE_DIR}/third_party/secp256k1/include
    ${CMAKE_CURRENT_SOURCE_DIR}/third_party/secp256k1/src
    ${secp256k1_SOURCE_DIR}/include
)

# CUDA specific settings
set_target_properties(advanced_bitcoin_miner PROPERTIES
    CUDA_RUNTIME_LIBRARY Shared
    CUDA_ARCHITECTURES "70;75;80;86"
)

set_target_properties(bitcoin_miner_cuda PROPERTIES
    CUDA_RUNTIME_LIBRARY Shared
    CUDA_ARCHITECTURES "70;75;80;86"
)

# Compiler settings for C++ files
target_compile_options(bitcoin_miner_cuda
    PRIVATE
    $<$<COMPILE_LANGUAGE:CXX>:-Wall -Wextra -Wpedantic>
)

# Tests (if tests directory exists)
if(EXISTS ${CMAKE_CURRENT_SOURCE_DIR}/tests AND IS_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/tests)
    enable_testing()
   
    # Create test executable
    add_executable(unit_tests
        tests/unit_tests/test_main.cpp
    )
   
    target_link_libraries(unit_tests
        PRIVATE
        bitcoin_miner_cuda
        gtest
        gtest_main
        Threads::Threads
    )
   
    target_include_directories(unit_tests
        PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/tests
    )
   
    add_test(NAME UnitTests COMMAND unit_tests)
endif()

# Installation
install(TARGETS advanced_bitcoin_miner
    RUNTIME DESTINATION bin
    LIBRARY DESTINATION lib
    ARCHIVE DESTINATION lib
)

# Create necessary directories
file(MAKE_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/outputs/logs)
file(MAKE_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/outputs/results)
file(MAKE_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/data/addresses)
file(MAKE_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/logs)

# Custom target for release build
add_custom_target(release_all
    COMMAND ${CMAKE_COMMAND} --build ${CMAKE_BINARY_DIR} --config Release
    COMMENT "Building release version"
)

# Custom target for debug build
add_custom_target(debug_all
    COMMAND ${CMAKE_COMMAND} --build ${CMAKE_BINARY_DIR} --config Debug
    COMMENT "Building debug version"
)

# Display project information at the end
message(STATUS "")
message(STATUS "Advanced Bitcoin Miner CUDA - Configuration Summary")
message(STATUS "===================================================")
message(STATUS "Build Type: ${CMAKE_BUILD_TYPE}")
message(STATUS "CUDA Architectures: ${CMAKE_CUDA_ARCHITECTURES}")
message(STATUS "C++ Standard: ${CMAKE_CXX_STANDARD}")
message(STATUS "CUDA Standard: ${CMAKE_CUDA_STANDARD}")
message(STATUS "CUDA Sources: ${CUDA_SOURCES_COUNT} files")
message(STATUS "C++ Sources: ${CPP_SOURCES_COUNT} files")
message(STATUS "C Sources: ${C_SOURCES_COUNT} files")
message(STATUS "Install Prefix: ${CMAKE_INSTALL_PREFIX}")
message(STATUS "Output Directory: ${CMAKE_CURRENT_BINARY_DIR}")
message(STATUS "===================================================")