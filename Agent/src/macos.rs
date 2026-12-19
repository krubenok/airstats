use crate::{used, Counters, Snapshot};
extern "C" {
    fn air_cpu_ticks(busy: &mut u64, total: &mut u64) -> i32;
    fn air_ram(total: &mut u64, available: &mut u64) -> i32;
    fn air_seconds_up() -> u64;
}

pub fn cpu() -> Option<Counters> {
    let mut c = Counters::default();
    // The Mach shim writes both counters on success and retains no pointers.
    (unsafe { air_cpu_ticks(&mut c.busy, &mut c.total) } != 0).then_some(c)
}

pub fn collect() -> Snapshot {
    let (mut total, mut available) = (0, 0);
    let mut s = Snapshot::new("darwin");
    unsafe {
        s.uptime = Some(air_seconds_up());
        if air_ram(&mut total, &mut available) != 0 {
            s.memory = used(total, available);
        }
        let mut fs = std::mem::MaybeUninit::uninit();
        if libc::statfs(c"/".as_ptr(), fs.as_mut_ptr()) == 0 {
            let fs = fs.assume_init();
            s.disk = used(fs.f_blocks, fs.f_bavail);
        }
    }
    s
}
