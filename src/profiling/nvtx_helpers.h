#pragma once

#ifndef NVTX_HELPERS_H
#define NVTX_HELPERS_H

#include <nvtx3/nvToolsExt.h>

#ifdef __cplusplus
extern "C" {
#endif

// Helper functions for NVTX profiling
void nvtx_start_range(const char* name, uint32_t color);
void nvtx_end_range();

// Functions for marking
void nvtx_mark(const char* message, uint32_t color);

// Default colors
#define NVTX_COLOR_RED      0xFF0000FF
#define NVTX_COLOR_GREEN    0x00FF00FF
#define NVTX_COLOR_BLUE     0x0000FFFF
#define NVTX_COLOR_YELLOW   0xFFFF00FF
#define NVTX_COLOR_PURPLE   0xFF00FFFF
#define NVTX_COLOR_CYAN     0x00FFFFFF
#define NVTX_COLOR_ORANGE   0xFF8000FF

#ifdef __cplusplus
}
#endif

#endif // NVTX_HELPERS_H