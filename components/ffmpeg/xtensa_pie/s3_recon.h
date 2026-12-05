// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (c) 2026 Maksim Nagaev
#ifndef S3_RECON_H
#define S3_RECON_H
#include <stddef.h>
#include <stdint.h>
extern int s3_use_simd;
extern int s3_profile;
extern unsigned s3_calls, s3_hits;
void s3_dc4(uint8_t *dst, ptrdiff_t stride, int dc);
void s3_dc8(uint8_t *dst, ptrdiff_t stride, int dc);
void s3_dc16(uint8_t *dst, ptrdiff_t stride, int dc, int size);
int s3_try_idct(uint8_t *, ptrdiff_t, int16_t *, int);

static inline int s3_reconstruct(uint8_t *dst, ptrdiff_t stride, int dc, int size)
{
    if (s3_profile) ++s3_calls;
    if (!s3_use_simd || dc < -128 || dc > 127) return 0;
    uintptr_t mask = size >= 16 ? 15 : size - 1;
    if (((uintptr_t)dst | (uintptr_t)stride) & mask) return 0;
    if (s3_profile) ++s3_hits;
    if (dc) {
        if (size == 4) s3_dc4(dst, stride, dc);
        else if (size == 8) s3_dc8(dst, stride, dc);
        else s3_dc16(dst, stride, dc, size);
    }
    return 1;
}
#endif
