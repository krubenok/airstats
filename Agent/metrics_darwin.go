package main

/*
#include <mach/mach.h>
#include <sys/sysctl.h>
#include <time.h>
static int cpu_ticks(uint64_t *busy, uint64_t *total) {
 host_cpu_load_info_data_t c;
 mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT;
 mach_port_t host = mach_host_self();
 kern_return_t status = host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&c, &n);
 mach_port_deallocate(mach_task_self(), host);
 if (status != KERN_SUCCESS) return 0;
 *busy = (uint64_t)c.cpu_ticks[CPU_STATE_USER]+c.cpu_ticks[CPU_STATE_NICE]+c.cpu_ticks[CPU_STATE_SYSTEM];
 *total = *busy+c.cpu_ticks[CPU_STATE_IDLE];
 return 1;
}
static int ram(uint64_t *total, uint64_t *available) {
 vm_statistics64_data_t v;
 mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
 mach_port_t host = mach_host_self();
 kern_return_t status = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&v, &n);
 mach_port_deallocate(mach_task_self(), host);
 size_t len = sizeof(*total);
 if(status!=KERN_SUCCESS || sysctlbyname("hw.memsize",total,&len,NULL,0)) return 0;
 *available = ((uint64_t)v.free_count + v.inactive_count) * vm_kernel_page_size;
 return 1;
}
static uint64_t seconds_up(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC)/1000000000; }
*/
import "C"
import "syscall"

func cpu() counters {
	var busy, total C.uint64_t
	if C.cpu_ticks(&busy, &total) == 0 {
		return counters{}
	}
	return counters{uint64(busy), uint64(total)}
}
func collect() snapshot {
	up := uint64(C.seconds_up())
	m := snapshot{Uptime: &up}
	var total, available C.uint64_t
	if C.ram(&total, &available) != 0 {
		m.Memory = used(uint64(total), uint64(available))
	}
	var fs syscall.Statfs_t
	if syscall.Statfs("/", &fs) == nil {
		m.Disk = used(fs.Blocks, fs.Bavail)
	}
	return m
}
