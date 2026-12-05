// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (c) 2026 Maksim Nagaev
#include <inttypes.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "esp_memory_utils.h"
#include "esp_rom_crc.h"
#include "esp_heap_caps.h"
#include "libavcodec/h264qpel.h"

void bench_ff_simd_ref_qpel(H264QpelContext *, int);
void s3_vtap8(uint8_t *, const uint8_t *, ptrdiff_t, ptrdiff_t, int, int);
static qpel_mc_func scalar[2][3];
static bool enabled;
static pthread_once_t once=PTHREAD_ONCE_INIT;
static unsigned direct, staged, fallback;


static void vertical(uint8_t *dst, const uint8_t *src, ptrdiff_t stride, unsigned w, unsigned phase)
{
    _Alignas(16) uint8_t taps[21*16];
    if (stride < (ptrdiff_t)w || (((uintptr_t)dst | (uintptr_t)stride) & 7) ||
        !esp_ptr_external_ram(dst)) {
        ++fallback;
        scalar[w==8][phase-1](dst,src,stride);
        return;
    }
    const uint8_t *first=src-2*stride;
    ptrdiff_t ss=stride;
    if (((uintptr_t)first & 7) || !esp_ptr_external_ram(first)) {
        // Read exactly the six-tap footprint, including emulated edges.
        {
            for (unsigned y=0; y<w+5; ++y) {
                if (w==16) memcpy(taps+y*16,first+y*stride,16);
                else memcpy(taps+y*8,first+y*stride,8);
            }
        }
        first=taps;
        ss=w;
        ++staged;
    } else {
        ++direct;
    }
    for (unsigned x=0; x<w; x+=8)
        s3_vtap8(dst+x,first+x,stride,ss,w,phase);
}

#define WRAPPER(w,p) static void put_##w##_##p(uint8_t *d,const uint8_t *s,ptrdiff_t stride) \
    { vertical(d,s,stride,w,p); }
WRAPPER(16,1)
WRAPPER(16,2)
WRAPPER(16,3)
WRAPPER(8,1)
WRAPPER(8,2)
WRAPPER(8,3)
static const qpel_mc_func kernel[2][3]={
    {put_16_1,put_16_2,put_16_3},{put_8_1,put_8_2,put_8_3}
};

void s3_vtap_reset(void) { direct=staged=fallback=0; }
void s3_vtap_report(void)
{
    printf("PLAY VTAP direct=%u staged=%u scalar=%u\n",direct,staged,fallback);
}

static void probe(void)
{
    enum { N=32+21*64 };
    const unsigned caps=MALLOC_CAP_SPIRAM|MALLOC_CAP_8BIT;
    uint8_t *source=heap_caps_aligned_alloc(16,N,caps);
    uint8_t *actual=heap_caps_aligned_alloc(16,N,caps);
    uint8_t *expected=heap_caps_aligned_alloc(16,N,caps);
    uint32_t a=0,b=0;
    unsigned cases=0;
    H264QpelContext ref;
    bench_ff_simd_ref_qpel(&ref,8);
    if (!source || !actual || !expected) goto done;
    const int strides[]={24,36,64};
    for (int si=0; si<3; ++si) {
        int stride=strides[si];
        for (unsigned i=0; i<N; ++i)
            source[i]=(i/stride)%11<6 ? (uint8_t)(((i/stride)%3)==1 ? 255 : 0)
                                         : (uint8_t)(i*97u+(i>>4));
        for (unsigned width=0; width<2; ++width)
            for (unsigned phase=0; phase<3; ++phase) {
                scalar[width][phase]=ref.put_h264_qpel_pixels_tab[width][4*(phase+1)];
                for (unsigned so=0; so<8; ++so) {
                    const uint8_t *src=source+16+so+2*stride;
                    memset(actual,0xa5,N);
                    memset(expected,0xa5,N);
                    scalar[width][phase](expected+16,src,stride);
                    kernel[width][phase](actual+16,src,stride);
                    a=esp_rom_crc32_le(a,expected,N);
                    b=esp_rom_crc32_le(b,actual,N);
                    if (memcmp(actual,expected,N)) goto done;
                    ++cases;
                }
            }
    }
    enabled=a==b && direct && staged && fallback;
done:
    printf("S3VTAP cases=%u scalar_crc=%08" PRIx32 " kernel_crc=%08" PRIx32 " enabled=%d\n",
           cases,a,b,enabled);
    heap_caps_free(source);
    heap_caps_free(actual);
    heap_caps_free(expected);
    s3_vtap_reset();
}

void s3_install_vtap(H264QpelContext *ctx)
{
    pthread_once(&once,probe);
    if (!enabled) return;
    for (unsigned w=0; w<2; ++w)
        for (unsigned p=0; p<3; ++p)
            ctx->put_h264_qpel_pixels_tab[w][4*(p+1)]=kernel[w][p];
}
