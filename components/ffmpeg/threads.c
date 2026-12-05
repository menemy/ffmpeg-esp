// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Maksim Nagaev
// Adapted for the standalone component's two-worker configuration.
#include <errno.h>
#include "bench_ff_worker.h"
#include "esp_cpu.h"
#include "esp_heap_caps.h"
#include "esp_pthread.h"
#include "sdkconfig.h"

int bench_ff_create_worker(pthread_t *thread, void *(*start)(void *), void *arg, int core)
{
    esp_pthread_cfg_t saved;
    esp_err_t err = esp_pthread_get_cfg(&saved);
    if (err == ESP_ERR_NOT_FOUND)
        saved = esp_pthread_get_default_config();
    else if (err != ESP_OK)
        return err == ESP_ERR_NO_MEM ? ENOMEM : EINVAL;

    esp_pthread_cfg_t worker = saved;
    worker.stack_size = 48 * 1024;
#if CONFIG_FFMPEG_ESP_S31_H264
    worker.stack_alloc_caps = MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT;
#else
    worker.stack_alloc_caps = MALLOC_CAP_INTERNAL | MALLOC_CAP_8BIT;
#endif
#if CONFIG_FFMPEG_ESP_ALLOC_SIMD
    worker.stack_alloc_caps |= MALLOC_CAP_SIMD;
#endif
    worker.pin_to_core = core < 0 ? 1 - esp_cpu_get_core_id() : core % 2;
    worker.thread_name = worker.pin_to_core ? "ffmpeg-1" : "ffmpeg-0";
    worker.inherit_cfg = false;
    err = esp_pthread_set_cfg(&worker);
    if (err != ESP_OK)
        return err == ESP_ERR_NO_MEM ? ENOMEM : EINVAL;

    // IDF may return success even if its first pthread_setspecific failed.
    esp_pthread_cfg_t installed;
    if (esp_pthread_get_cfg(&installed) != ESP_OK)
        return ENOMEM;

    int rc = pthread_create(thread, NULL, start, arg);
    ESP_ERROR_CHECK(esp_pthread_set_cfg(&saved));
    return rc;
}
