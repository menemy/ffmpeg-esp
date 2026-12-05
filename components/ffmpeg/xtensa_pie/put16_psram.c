// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (c) 2026 Maksim Nagaev
#include <inttypes.h>
#include <stdint.h>
#include <stdbool.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "esp_heap_caps.h"
#include "esp_memory_utils.h"
#include "esp_rom_crc.h"
#include "libavcodec/h264qpel.h"

void bench_s3_put16(uint8_t *, const uint8_t *, ptrdiff_t);
void s3_put16_pair8(uint8_t *, const uint8_t *, ptrdiff_t);
void bench_ff_simd_ref_qpel(H264QpelContext *, int);
static qpel_mc_func scalar_put16;
static bool enabled;
static pthread_once_t probe_once = PTHREAD_ONCE_INIT;
static unsigned aligned16, aligned8, fallback;


static void put16_psram(uint8_t *dst, const uint8_t *src, ptrdiff_t stride)
{
    uintptr_t alignment = (uintptr_t)dst | (uintptr_t)src | (uintptr_t)stride;
    bool eligible = stride >= 16 && esp_ptr_external_ram(src) && esp_ptr_external_ram(dst);
    if (eligible && !(alignment & 15)) {
        ++aligned16;
        bench_s3_put16(dst, src, stride);
    } else if (eligible && !(alignment & 7)) {
        ++aligned8;
        s3_put16_pair8(dst, src, stride);
    } else {
        ++fallback;
        scalar_put16(dst, src, stride);
    }
}

void s3_put16_reset(void)
{
    aligned16 = aligned8 = fallback = 0;
}

void s3_put16_report(void)
{
    printf("PLAY PUT16 wide=%u pair=%u scalar=%u\n", aligned16, aligned8, fallback);
}

// Exercise the two PIE branches and scalar fallback against the pinned decoder.
// Compare every byte, including padding and guards, for varied strides and offsets.
static void probe_put16(void)
{
    enum { N = 64 + 16 * 64 };
    const unsigned caps = MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT;
    uint8_t *src = heap_caps_aligned_alloc(16,N,caps);
    uint8_t *dst = heap_caps_aligned_alloc(16,N,caps);
    uint8_t *expected = heap_caps_aligned_alloc(16,N,caps);
    uint32_t actual_crc=0, ref_crc=0;
    unsigned cases=0;
    static const int strides[] = {16, 24, 32, 48, 60, 64};
    H264QpelContext reference;
    bench_ff_simd_ref_qpel(&reference,8);
    scalar_put16=reference.put_h264_qpel_pixels_tab[0][0];
    if (!src || !dst || !expected) goto done;
    s3_put16_reset();
    for (unsigned i=0; i<N; ++i)
        src[i]=(uint8_t)((i * 131u) ^ (i >> 3));
    for (unsigned si=0; si<sizeof(strides)/sizeof(*strides); ++si) {
        for (unsigned so=0; so<16; ++so) {
            for (unsigned d=0; d<=8; d+=8) {
                memset(dst, 0xab, N);
                memset(expected, 0xab, N);
                scalar_put16(expected+16+d,src+16+so,strides[si]);
                put16_psram(dst+16+d,src+16+so,strides[si]);
                actual_crc=esp_rom_crc32_le(actual_crc,dst,N);
                ref_crc=esp_rom_crc32_le(ref_crc,expected,N);
                if (memcmp(dst,expected,N)) goto done;
                ++cases;
            }
        }
    }
    if (aligned16 && aligned8 && fallback && actual_crc == ref_crc)
        enabled=true;
done:
    printf("S3PUT16 cases=%u scalar_crc=%08" PRIx32 " kernel_crc=%08" PRIx32
           " enabled=%d\n",cases,ref_crc,actual_crc,enabled);
    free(src);
    free(dst);
    free(expected);
    s3_put16_reset();
}

void s3_install_put16(H264QpelContext *ctx)
{
    extern void s3_install_vtap(H264QpelContext *);
    s3_install_vtap(ctx);
    pthread_once(&probe_once,probe_put16);
    if (enabled)
        ctx->put_h264_qpel_pixels_tab[0][0]=put16_psram;
}
