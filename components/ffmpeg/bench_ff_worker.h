// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Maksim Nagaev
#pragma once
#include <pthread.h>

// A negative core puts a lone slice worker opposite the participating caller.
int bench_ff_create_worker(pthread_t *thread, void *(*start)(void *), void *arg, int core);
