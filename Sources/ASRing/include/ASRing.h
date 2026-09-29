/* Copyright © 2026 Harinarayanan R. All rights reserved. */

#ifndef ASRING_H
#define ASRING_H

#include <stddef.h>
#include <stdint.h>

typedef struct as_ring as_ring;

as_ring *as_ring_create(size_t capacity_samples);
void as_ring_destroy(as_ring *ring);
size_t as_ring_write(as_ring *ring, const float *source, size_t count);
size_t as_ring_read(as_ring *ring, float *destination, size_t count);
size_t as_ring_available(as_ring *ring);
uint64_t as_ring_dropped(as_ring *ring);
void as_ring_reset(as_ring *ring);

#endif
