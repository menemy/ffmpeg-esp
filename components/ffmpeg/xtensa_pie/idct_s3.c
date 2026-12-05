/*
 * Dispatch the ESP32-S3 simple IDCT on supported buffers.
 * Copyright (c) 2026 Maksim Nagaev
 *
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */
#include <stddef.h>
#include <stdint.h>
#include "esp_memory_utils.h"

static inline bool wide_ram(const void *p)
{
    return esp_ptr_in_dram(p) || esp_ptr_external_ram(p);
}

extern const int16_t bench_mpeg2_s3_weights[144];
int bench_mpeg2_s3_kernel(uint8_t *, ptrdiff_t, int16_t *, int,
                              int16_t *, const int16_t *);

int s3_try_idct(uint8_t *dst, ptrdiff_t stride, int16_t *block, int add)
{
    _Alignas(16) int16_t tmp[72];
    const int16_t *weights = bench_mpeg2_s3_weights;
    if (((uintptr_t)block & 15) || (((uintptr_t)dst | (uintptr_t)stride) & 7) ||
        !stride || !wide_ram(block) || !wide_ram(block + 63) ||
        !wide_ram(tmp) || !wide_ram(tmp + 71) ||
        !wide_ram(weights) || !wide_ram(weights + 143))
        return 0;

    /* Aligned 8-byte rows cannot straddle an aligned bank boundary. */
    for (int y = 0; y < 8; ++y) {
        uint8_t *row = dst + y * (int64_t)stride;
        if (!wide_ram(row) || (uintptr_t)row - (uintptr_t)block < 128)
            return 0;
    }
    return bench_mpeg2_s3_kernel(dst, stride, block, add, tmp, weights);
}
