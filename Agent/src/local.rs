//! Compiled directly with rustc --emit=obj. No heap, runtime or HTTP code.
#![no_std]
mod readers;
use core::ffi::c_void;
use readers::{air_nanos_up, air_root, ticks};

extern "C" {
    fn air_vm(host: u32, vm: *mut c_void, available: &mut u64) -> i32;
    fn air_publish(metric: u32, total: u64, available: u64);
}

// Swift owns the baseline and the output. Darwin CPU states are ordered
// user, system, idle, nice. Both buffers contain four u32 values per core.
// A positive result is the number of cores, a negative one a Mach error.
#[no_mangle]
unsafe extern "C" fn airstats_ticks_v1(
    host: u32,
    last: *mut u32,
    delta: *mut u32,
    len: usize,
    reset: bool,
) -> i32 {
    let t = match ticks(host) {
        Ok(t) => t,
        Err(code) => {
            air_publish(0, 0, 0);
            return -code;
        }
    };
    let count = (t.values().len() / 4) as i32;
    if len != t.values().len() || last.is_null() || delta.is_null() {
        air_publish(0, 0, 0);
        return count;
    }
    // The kernel allocation length is checked in readers::ticks. Both
    // app buffers have the same verified length. Avoid bounds panic paths.
    let values = t.values();
    if reset {
        core::ptr::copy_nonoverlapping(values.as_ptr(), last, len);
        air_publish(0, 0, 0);
        return count;
    }
    let mut total = 0u64;
    let mut idle = 0u64;
    for (i, new) in values.iter().enumerate() {
        let diff = new.wrapping_sub(*last.add(i));
        *last.add(i) = *new;
        *delta.add(i) = diff;
        total += diff as u64;
        if i % 4 == 2 {
            idle += diff as u64;
        }
    }
    air_publish(0, total, idle);
    count
}

// vm points to a caller-owned Darwin vm_statistics64_data_t.
#[no_mangle]
unsafe extern "C" fn airstats_vm_v1(host: u32, vm: *mut c_void, total: u64) -> i32 {
    let mut available = 0;
    let ok = air_vm(host, vm, &mut available);
    air_publish(1, if ok != 0 { total } else { 0 }, available);
    ok
}

#[no_mangle]
unsafe extern "C" fn airstats_root_v1(fs: *mut c_void) -> bool {
    let (mut total, mut available) = (0, 0);
    let ok = air_root(fs, &mut total, &mut available);
    air_publish(2, total, available);
    ok != 0
}

#[no_mangle]
unsafe extern "C" fn airstats_uptime_v1() -> f64 {
    air_nanos_up() as f64 / 1_000_000_000.0
}
