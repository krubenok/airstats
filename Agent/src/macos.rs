use crate::{used, Counters, Snapshot};
use std::ffi::c_void;
use std::sync::Mutex;

extern "C" {
    fn air_ticks(host: u32, info: &mut *mut i32, cores: &mut u32, size: &mut u32) -> i32;
    fn air_vm(host: u32, vm: *mut c_void, available: &mut u64) -> i32;
    fn air_ram(total: &mut u64, available: &mut u64) -> i32;
    fn air_nanos_up() -> u64;
    fn mach_host_self() -> u32;
    static mach_task_self_: u32;
    fn mach_port_deallocate(task: u32, port: u32) -> i32;
    fn vm_deallocate(task: u32, addr: usize, len: usize) -> i32;
}

fn now() -> u64 {
    unsafe { air_nanos_up() }
}

#[derive(Clone, Copy)]
struct Reading {
    at: u64,
    value: f64,
}

impl Reading {
    fn new(value: f64) -> Self {
        Self { at: now(), value }
    }

    fn fresh(self, at: u64, seconds: u64) -> Option<f64> {
        (at.saturating_sub(self.at) < seconds * 1_000_000_000).then_some(self.value)
    }
}

// Only the three public fractions leave the sampling queue. Bound freshness
// independently because Swift schedules VM, CPU and mounted volumes separately.
#[derive(Default)]
struct Local {
    cpu: Option<Reading>,
    memory: Option<Reading>,
    disk: Option<Reading>,
}

static LOCAL: Mutex<Local> = Mutex::new(Local {
    cpu: None,
    memory: None,
    disk: None,
});

fn local() -> std::sync::MutexGuard<'static, Local> {
    LOCAL.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn clear_local() {
    *local() = Local::default();
}

pub fn local_cpu() -> Option<f64> {
    local().cpu.and_then(|v| v.fresh(now(), 4))
}

struct Ticks {
    ptr: *mut i32,
    len: u32,
}

impl Drop for Ticks {
    fn drop(&mut self) {
        unsafe {
            vm_deallocate(mach_task_self_, self.ptr as usize, self.len as usize * 4);
        }
    }
}

fn ticks(host: u32) -> Result<Ticks, i32> {
    let mut ptr = std::ptr::null_mut();
    let (mut count, mut len) = (0, 0);
    let result = unsafe { air_ticks(host, &mut ptr, &mut count, &mut len) };
    if result != 0 {
        return Err(result);
    }
    if ptr.is_null() {
        return Err(5);
    }
    let t = Ticks { ptr, len };
    if count == 0 || count.checked_mul(4) != Some(len) {
        return Err(5);
    }
    Ok(t)
}

impl Ticks {
    fn values(&self) -> &[u32] {
        unsafe { std::slice::from_raw_parts(self.ptr.cast(), self.len as usize) }
    }
}

pub fn cpu() -> Option<Counters> {
    let host = unsafe { mach_host_self() };
    let result = ticks(host);
    unsafe {
        mach_port_deallocate(mach_task_self_, host);
    }
    let t = result.ok()?;
    let mut c = Counters::default();
    for core in t.values().as_chunks::<4>().0 {
        let busy = core[0] as u64 + core[1] as u64 + core[3] as u64;
        c.busy += busy;
        c.total += busy + core[2] as u64;
    }
    Some(c)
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
            local().cpu = None;
            return -code;
        }
    };
    let count = (t.len / 4) as i32;
    if len != t.len as usize || last.is_null() || delta.is_null() {
        local().cpu = None;
        return count;
    }
    let previous = std::slice::from_raw_parts_mut(last, len);
    if reset {
        previous.copy_from_slice(t.values());
        local().cpu = None;
        return count;
    }
    let output = std::slice::from_raw_parts_mut(delta, len);
    let mut total = 0u64;
    let mut idle = 0u64;
    for (i, ((old, new), out)) in previous.iter_mut().zip(t.values()).zip(output).enumerate() {
        *out = new.wrapping_sub(*old);
        *old = *new;
        total += *out as u64;
        if i % 4 == 2 {
            idle += *out as u64;
        }
    }
    local().cpu = used(total, idle).map(Reading::new);
    count
}

// vm points to a caller-owned Darwin vm_statistics64_data_t.
#[no_mangle]
unsafe extern "C" fn airstats_vm_v1(host: u32, vm: *mut c_void, total: u64) -> i32 {
    let mut available = 0;
    let ok = air_vm(host, vm, &mut available);
    local().memory = if ok != 0 {
        used(total, available).map(Reading::new)
    } else {
        None
    };
    ok
}

fn root(fs: &mut libc::statfs) -> bool {
    unsafe { libc::statfs(c"/".as_ptr(), fs) == 0 }
}

#[no_mangle]
extern "C" fn airstats_root_v1(fs: &mut libc::statfs) -> bool {
    let ok = root(fs);
    local().disk = if ok {
        used(fs.f_blocks, fs.f_bavail).map(Reading::new)
    } else {
        None
    };
    ok
}

#[no_mangle]
extern "C" fn airstats_uptime_v1() -> f64 {
    now() as f64 / 1_000_000_000.0
}

pub fn collect() -> Snapshot {
    let at = now();
    let mut s = Snapshot::new("darwin");
    s.uptime = Some(at / 1_000_000_000);
    {
        let local = local();
        s.memory = local.memory.and_then(|v| v.fresh(at, 4));
        s.disk = local.disk.and_then(|v| v.fresh(at, 15));
    }
    if s.memory.is_none() {
        let (mut total, mut available) = (0, 0);
        if unsafe { air_ram(&mut total, &mut available) } != 0 {
            s.memory = used(total, available);
        }
    }
    if s.disk.is_none() {
        let mut fs = unsafe { std::mem::zeroed() };
        if root(&mut fs) {
            s.disk = used(fs.f_blocks, fs.f_bavail);
        }
    }
    s
}

#[test]
fn freshness_is_bounded_per_metric() {
    let reading = Reading { at: 1, value: 0.25 };
    assert_eq!(reading.fresh(4_000_000_000, 4), Some(0.25));
    assert_eq!(reading.fresh(4_000_000_001, 4), None);
    assert_eq!(reading.fresh(4_000_000_001, 15), Some(0.25));
    assert_eq!(reading.fresh(15_000_000_001, 15), None);
}
