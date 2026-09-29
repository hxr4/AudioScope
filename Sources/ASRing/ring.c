/* Copyright © 2026 Harinarayanan R. All rights reserved. */

#include "ASRing.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct as_ring {
    float *buffer;
    size_t capacity;
    size_t mask;
    _Atomic size_t head;
    _Atomic size_t tail;
    _Atomic uint64_t dropped;
};

static size_t as_next_pow2(size_t value) {
    size_t result = 1;
    while (result < value) {
        result <<= 1;
    }
    return result;
}

as_ring *as_ring_create(size_t capacity_samples) {
    as_ring *ring = calloc(1, sizeof(as_ring));
    if (ring == NULL) {
        return NULL;
    }
    ring->capacity = as_next_pow2(capacity_samples < 2 ? 2 : capacity_samples);
    ring->mask = ring->capacity - 1;
    ring->buffer = calloc(ring->capacity, sizeof(float));
    if (ring->buffer == NULL) {
        free(ring);
        return NULL;
    }
    atomic_init(&ring->head, 0);
    atomic_init(&ring->tail, 0);
    atomic_init(&ring->dropped, 0);
    return ring;
}

void as_ring_destroy(as_ring *ring) {
    if (ring == NULL) {
        return;
    }
    free(ring->buffer);
    free(ring);
}

size_t as_ring_write(as_ring *ring, const float *source, size_t count) {
    size_t head = atomic_load_explicit(&ring->head, memory_order_relaxed);
    size_t tail = atomic_load_explicit(&ring->tail, memory_order_acquire);
    size_t space = ring->capacity - (head - tail);
    if (count == 0) {
        return 0;
    }
    if (count > space) {
        atomic_fetch_add_explicit(&ring->dropped, count, memory_order_relaxed);
        return 0;
    }
    size_t index = head & ring->mask;
    size_t first = ring->capacity - index;
    if (first > count) {
        first = count;
    }
    memcpy(ring->buffer + index, source, first * sizeof(float));
    if (count > first) {
        memcpy(ring->buffer, source + first, (count - first) * sizeof(float));
    }
    atomic_store_explicit(&ring->head, head + count, memory_order_release);
    return count;
}

size_t as_ring_read(as_ring *ring, float *destination, size_t count) {
    size_t tail = atomic_load_explicit(&ring->tail, memory_order_relaxed);
    size_t head = atomic_load_explicit(&ring->head, memory_order_acquire);
    size_t available = head - tail;
    size_t n = count < available ? count : available;
    if (n == 0) {
        return 0;
    }
    size_t index = tail & ring->mask;
    size_t first = ring->capacity - index;
    if (first > n) {
        first = n;
    }
    memcpy(destination, ring->buffer + index, first * sizeof(float));
    if (n > first) {
        memcpy(destination + first, ring->buffer, (n - first) * sizeof(float));
    }
    atomic_store_explicit(&ring->tail, tail + n, memory_order_release);
    return n;
}

size_t as_ring_available(as_ring *ring) {
    size_t head = atomic_load_explicit(&ring->head, memory_order_acquire);
    size_t tail = atomic_load_explicit(&ring->tail, memory_order_relaxed);
    return head - tail;
}

uint64_t as_ring_dropped(as_ring *ring) {
    return atomic_load_explicit(&ring->dropped, memory_order_relaxed);
}

void as_ring_reset(as_ring *ring) {
    size_t head = atomic_load_explicit(&ring->head, memory_order_acquire);
    atomic_store_explicit(&ring->tail, head, memory_order_release);
    atomic_store_explicit(&ring->dropped, 0, memory_order_relaxed);
}
