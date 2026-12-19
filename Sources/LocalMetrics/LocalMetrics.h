#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <mach/mach.h>
#include <sys/mount.h>

// Caller owns both disjoint arrays of length words. On a length mismatch
// the positive core count is returned without writing either array.
int32_t airstats_ticks_v1(host_t host, uint32_t *last, uint32_t *delta, size_t length, bool reset);
int32_t airstats_vm_v1(host_t host, vm_statistics64_data_t *vm, uint64_t total);
bool airstats_root_v1(struct statfs *fs);
double airstats_uptime_v1(void);
typedef void (*AirPublish)(uint32_t metric, uint64_t total, uint64_t available);
void air_set_publisher(AirPublish publish);
