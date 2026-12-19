// Compiled into both the freestanding app object and the headless agent.
// Mach struct layouts stay in the SDK shim. One Mach allocation per read.
use core::ffi::c_void;

extern "C" {
    fn air_ticks(host: u32, info: &mut *mut i32, cores: &mut u32, size: &mut u32) -> i32;
    pub fn air_nanos_up() -> u64;
    pub fn air_root(fs: *mut c_void, total: &mut u64, available: &mut u64) -> i32;
    static mach_task_self_: u32;
    fn vm_deallocate(task: u32, addr: usize, len: usize) -> i32;
}

pub struct Ticks {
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

pub fn ticks(host: u32) -> Result<Ticks, i32> {
    let mut ptr = core::ptr::null_mut();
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
    pub fn values(&self) -> &[u32] {
        unsafe { core::slice::from_raw_parts(self.ptr.cast(), self.len as usize) }
    }
}
