// SPDX-License-Identifier: LGPL-2.1-or-later
#define _GNU_SOURCE
#include <pthread.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#define CONFIG_IDF_TARGET_ESP32P4 1
static uintptr_t dram_low = 0x1000, dram_high = 0x2000;
static uintptr_t extram_low = 0x4000, extram_high = 0x5000;
static _Alignas(16) uint8_t planes[2][16 * 16];
#define SOC_DRAM_LOW dram_low
#define SOC_DRAM_HIGH dram_high
#define SOC_EXTRAM_LOW extram_low
#define SOC_EXTRAM_HIGH extram_high
#include "riscv_pie/simd.h"

static int scalar_calls, pie_calls;
#define BENCH_FF_VP9_PIE_LPF 1
#include "vp9_pie/init.c"

static void scalar_edge(LF_ARGS) { ++scalar_calls; }
static void scalar_motion(MC_ARGS) { ++scalar_calls; }

const int16_t ff_vp9_subpel_filters[3][16][8] = {0};
#define STUB_FILTER(name) \
    void name(const uint8_t *s, ptrdiff_t ss, uint8_t *d, ptrdiff_t ds, \
              const int16_t *k, int w, int h, int avg) { ++pie_calls; }
STUB_FILTER(ff_pie_hfilter)
STUB_FILTER(ff_pie_vfilter4)
STUB_FILTER(ff_pie_vfilter8)
STUB_FILTER(ff_pie_vfilter16)

void ff_pie_vp9_lf_transpose(uint8_t *tile) {}

int ff_pie_vp9_lf8(const uint8_t *src, uint8_t *dst, int e, int i, int h, int width)
{
    ++pie_calls;
    return 0;
}

int main(void)
{
    for (uintptr_t address = 0; address <= 0x5000; ++address) {
        bool expected = address / 0x1000 == 1 || address / 0x1000 == 4;
        if (bench_pie_wide_ram((const void *)address) != expected) return EXIT_FAILURE;
    }
    // Only the second plane fits the synthetic external RAM window.
    extram_low = (uintptr_t)planes[1];
    extram_high = extram_low + sizeof(planes[1]);
    reference.loop_filter_8[2][1] = scalar_edge;
    reference.mc[2][0][0][0][1] = scalar_motion;
    pthread_attr_t attr;
    void *base;
    size_t size;
    if (pthread_getattr_np(pthread_self(), &attr) || pthread_attr_getstack(&attr, &base, &size))
        return EXIT_FAILURE;
    pthread_attr_destroy(&attr);
    for (int stack = 0; stack <= 1; ++stack) {
        // Move the synthetic DRAM window over the actual running thread's stack.
        dram_low = stack ? (uintptr_t)base : 0x1000;
        dram_high = stack ? dram_low + size : 0x2000;
        if (bench_pie_stack_ok() != (bool)stack) return EXIT_FAILURE;
        for (int plane = 0; plane <= 1; ++plane) {
            scalar_calls = pie_calls = 0;
            lf8_21(planes[plane] + 8 * 16, 16, 4, 4, 4);
            if (pie_calls != (stack && plane) || scalar_calls != !(stack && plane))
                return EXIT_FAILURE;
            for (int source = 0; source <= 1; ++source) {
                scalar_calls = pie_calls = 0;
                motion(planes[plane], 16, planes[source], 16, 1, 0, 1, 2, 0, 0);
                bool vector = stack && plane && source;
                if (pie_calls != vector || scalar_calls != !vector) return EXIT_FAILURE;
            }
        }
    }
    return EXIT_SUCCESS;
}
