// Keep Mach structure layouts and element counts in the macOS SDK.
#include <mach/mach.h>
#include <sys/sysctl.h>
#include <time.h>

int air_cpu_ticks(uint64_t *busy, uint64_t *total) {
    // HOST_CPU_LOAD_INFO can return the same cached ticks for both ends of
    // a cold sample. Use the app's per-core source and sum before differencing.
    natural_t count = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t n = 0;
    mach_port_t host = mach_host_self();
    kern_return_t status = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &n);
    mach_port_deallocate(mach_task_self(), host);
    if (status != KERN_SUCCESS || !info) return 0;

    int valid = count > 0 && count <= n / CPU_STATE_MAX;
    if (valid) {
        uint64_t active = 0, idle = 0;
        for (natural_t i = 0; i < count; i++) {
            const integer_t *cpu = info + i * CPU_STATE_MAX;
            active += (uint32_t)cpu[CPU_STATE_USER];
            active += (uint32_t)cpu[CPU_STATE_NICE];
            active += (uint32_t)cpu[CPU_STATE_SYSTEM];
            idle += (uint32_t)cpu[CPU_STATE_IDLE];
        }
        *busy = active;
        *total = active + idle;
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, n * sizeof(*info));
    return valid;
}

int air_ram(uint64_t *total, uint64_t *available) {
    vm_statistics64_data_t v;
    mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    mach_port_t host = mach_host_self();
    kern_return_t status = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&v, &n);
    mach_port_deallocate(mach_task_self(), host);
    size_t len = sizeof(*total);
    if (status != KERN_SUCCESS || sysctlbyname("hw.memsize", total, &len, NULL, 0)) return 0;

    *available = ((uint64_t)v.free_count + v.inactive_count) * vm_kernel_page_size;
    return 1;
}

uint64_t air_seconds_up(void) {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1000000000;
}
