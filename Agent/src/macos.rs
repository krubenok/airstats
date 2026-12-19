use crate::{used, Counters, Snapshot};
use std::sync::Mutex;

#[path = "readers.rs"]
mod readers;
use readers::{air_nanos_up, air_root, ticks};

extern "C" {
    fn air_ram(total: &mut u64, available: &mut u64) -> i32;
    fn mach_host_self() -> u32;
    static mach_task_self_: u32;
    fn mach_port_deallocate(task: u32, port: u32) -> i32;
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

// A zero denominator clears a missing reading or a reset baseline.
#[no_mangle]
extern "C" fn airstats_publish_v1(metric: u32, total: u64, available: u64) {
    let reading = used(total, available).map(Reading::new);
    let mut cache = local();
    match metric {
        0 => cache.cpu = reading,
        1 => cache.memory = reading,
        2 => cache.disk = reading,
        _ => {}
    }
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
        let mut fs = std::mem::MaybeUninit::<libc::statfs>::uninit();
        let (mut total, mut available) = (0, 0);
        if unsafe { air_root(fs.as_mut_ptr().cast(), &mut total, &mut available) } != 0 {
            s.disk = used(total, available);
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
