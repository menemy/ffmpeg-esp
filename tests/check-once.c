// SPDX-License-Identifier: LGPL-2.1-or-later
#include <pthread.h>
#include "esp_once.h"
#include <assert.h>
#include <unistd.h>

static EspOnce once = ESP_ONCE_INIT;
static int calls, ready;
static void init(void) {
    ++calls;
    usleep(25000);
    ready = 1;
}
static void *caller(void *unused) {
    (void)unused;
    esp_thread_once(&once, init);
    assert(ready && calls == 1);
    return NULL;
}
int main(void) {
    pthread_t threads[16];
    for (int i = 0; i < 16; i++) assert(!pthread_create(&threads[i], NULL, caller, NULL));
    for (int i = 0; i < 16; i++) assert(!pthread_join(threads[i], NULL));
}
