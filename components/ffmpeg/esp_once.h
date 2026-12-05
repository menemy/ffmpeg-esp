// SPDX-License-Identifier: LGPL-2.1-or-later
#pragma once
typedef struct EspOnce { unsigned state; } EspOnce;
#define ESP_ONCE_INIT { 0 }
int esp_thread_once(EspOnce *once, void (*initialize)(void));
