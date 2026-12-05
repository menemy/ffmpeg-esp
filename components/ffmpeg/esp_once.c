// SPDX-License-Identifier: LGPL-2.1-or-later
#include "esp_once.h"
#ifdef ESP_PLATFORM
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#else
#include <time.h>
#endif

enum { UNSTARTED, RUNNING, COMPLETE };

int esp_thread_once(EspOnce *once, void (*initialize)(void))
{
    if (__atomic_load_n(&once->state, __ATOMIC_ACQUIRE) == COMPLETE)
        return 0;
    unsigned expected = UNSTARTED;
    if (__atomic_compare_exchange_n(&once->state, &expected, RUNNING, 0,
                                    __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        initialize();
        __atomic_store_n(&once->state, COMPLETE, __ATOMIC_RELEASE);
    } else {
        while (__atomic_load_n(&once->state, __ATOMIC_ACQUIRE) != COMPLETE) {
#ifdef ESP_PLATFORM
            vTaskDelay(1);
#else
            const struct timespec tick = {0, 1000000};
            nanosleep(&tick, NULL);
#endif
        }
    }
    return 0;
}
