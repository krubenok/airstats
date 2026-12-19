// Keep Mach structure layouts and element counts in the macOS SDK.
#include <mach/mach.h>
#include <sys/sysctl.h>
#include <time.h>

// Return the single Mach allocation to the caller for per-core processing.
int air_ticks(host_t host, processor_info_array_t *info, natural_t *count,
              mach_msg_type_number_t *n) {
    return host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, count, info, n);
}

int air_vm(host_t host, vm_statistics64_data_t *v, uint64_t *available) {
    mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)v, &n) != KERN_SUCCESS)
        return 0;
    *available = ((uint64_t)v->free_count + v->inactive_count) * vm_kernel_page_size;
    return 1;
}

int air_ram(uint64_t *total, uint64_t *available) {
    vm_statistics64_data_t v;
    mach_port_t host = mach_host_self();
    int ok = air_vm(host, &v, available);
    mach_port_deallocate(mach_task_self(), host);
    size_t len = sizeof(*total);
    return ok && sysctlbyname("hw.memsize", total, &len, NULL, 0) == 0;
}

uint64_t air_nanos_up(void) {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC);
}

#include <sys/mount.h>

int air_root(struct statfs *fs, uint64_t *total, uint64_t *available) {
    if (statfs("/", fs) != 0) return 0;
    *total = fs->f_blocks;
    *available = fs->f_bavail;
    return 1;
}

#ifdef AIR_LOCAL
#include <stdatomic.h>
#include "LocalMetrics.h"

// The app keeps its server image mapped even after the listener stops.
// One outstanding publication is safe while stop races a local sample.
static _Atomic(AirPublish) publisher;
void air_set_publisher(AirPublish publish) {
    atomic_store(&publisher, publish);
}
void air_publish(uint32_t metric, uint64_t total, uint64_t available) {
    AirPublish publish = atomic_load(&publisher);
    if (publish) publish(metric, total, available);
}
#endif
