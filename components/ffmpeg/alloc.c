// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Maksim Nagaev
// Adapted to the standalone component allocator settings.
#define _POSIX_C_SOURCE 200112L
#include <errno.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef ESP_PLATFORM
#include "sdkconfig.h"
#include "esp_heap_caps.h"
#endif

#if CONFIG_FFMPEG_ESP_ALLOC_THRESHOLD || CONFIG_FFMPEG_ESP_ALLOC_SIMD

// realloc must preserve alignment even when the new size selects another heap.
typedef struct {
    void *base;
    size_t size;
    size_t alignment;
} block_t;

static void *allocate(size_t bytes, size_t request)
{
#if defined(ESP_PLATFORM) && CONFIG_FFMPEG_ESP_ALLOC_SIMD
    (void)request;
    return heap_caps_malloc(bytes, MALLOC_CAP_SIMD);
#elif defined(ESP_PLATFORM)
    unsigned first = MALLOC_CAP_INTERNAL, second = MALLOC_CAP_SPIRAM;
    if (request >= CONFIG_FFMPEG_ESP_ALLOC_THRESHOLD_BYTES) {
        first = MALLOC_CAP_SPIRAM;
        second = MALLOC_CAP_INTERNAL;
    }
    return heap_caps_malloc_prefer(bytes, 2, first | MALLOC_CAP_8BIT, second | MALLOC_CAP_8BIT);
#else
    (void)request;
    return malloc(bytes);
#endif
}

int bench_ff_posix_memalign(void **out, size_t alignment, size_t size)
{
    if (alignment < sizeof(void *) || (alignment & (alignment - 1)))
        return EINVAL;
    size_t overhead = sizeof(block_t) + alignment - 1;
    if (size > SIZE_MAX - overhead)
        return ENOMEM;
    void *base = allocate(size + overhead, size);
    if (!base)
        return ENOMEM;
    uintptr_t address = ((uintptr_t)base + overhead) & ~(uintptr_t)(alignment - 1);
    block_t *block = (block_t *)address - 1;
    *block = (block_t){ .base = base, .size = size, .alignment = alignment };
    *out = (void *)address;
    return 0;
}

void *bench_ff_memalign(size_t alignment, size_t size)
{
    void *ptr = NULL;
    if (alignment && alignment < sizeof(void *) && !(alignment & (alignment - 1)))
        alignment = sizeof(void *);
    bench_ff_posix_memalign(&ptr, alignment, size);
    return ptr;
}

void *bench_ff_malloc(size_t size)
{
    // Match the widest FFmpeg SIMD alignment for unqualified allocations.
    return bench_ff_memalign(64, size);
}

void bench_ff_free(void *ptr)
{
    if (ptr)
        free(((block_t *)ptr - 1)->base);
}

void *bench_ff_realloc(void *ptr, size_t size)
{
    if (!ptr)
        return bench_ff_malloc(size);
    if (!size) {
        bench_ff_free(ptr);
        return NULL;
    }
    const block_t *old = (block_t *)ptr - 1;
    void *next = bench_ff_memalign(old->alignment, size);
    if (next) {
        memcpy(next, ptr, size < old->size ? size : old->size);
        bench_ff_free(ptr);
    }
    return next;
}

#else

void *bench_ff_malloc(size_t bytes) { return malloc(bytes); }
void *bench_ff_realloc(void *ptr, size_t bytes) { return realloc(ptr, bytes); }
void bench_ff_free(void *ptr) { free(ptr); }

int bench_ff_posix_memalign(void **ptr, size_t alignment, size_t bytes)
{
    return posix_memalign(ptr, alignment, bytes);
}

void *bench_ff_memalign(size_t alignment, size_t bytes)
{
    void *ptr;
    return bench_ff_posix_memalign(&ptr, alignment, bytes) == 0 ? ptr : NULL;
}

#endif
