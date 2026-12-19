use crate::{used, Counters, Snapshot};
use windows_sys::Win32::{
    Foundation::FILETIME,
    Storage::FileSystem::GetDiskFreeSpaceExW,
    System::{
        SystemInformation::{
            GetTickCount64, GetWindowsDirectoryW, GlobalMemoryStatusEx, MEMORYSTATUSEX,
        },
        Threading::GetSystemTimes,
    },
};

fn ticks(t: FILETIME) -> u64 {
    (u64::from(t.dwHighDateTime) << 32) | u64::from(t.dwLowDateTime)
}

pub fn cpu() -> Option<Counters> {
    let (mut idle, mut kernel, mut user) = (
        FILETIME::default(),
        FILETIME::default(),
        FILETIME::default(),
    );
    // GetSystemTimes includes idle time in kernel time.
    if unsafe { GetSystemTimes(&mut idle, &mut kernel, &mut user) } == 0 {
        return None;
    }
    let total = ticks(kernel).checked_add(ticks(user))?;
    Some(Counters {
        busy: total.checked_sub(ticks(idle))?,
        total,
    })
}

pub fn collect() -> Snapshot {
    let mut s = Snapshot::new("windows");
    let mut state = MEMORYSTATUSEX {
        dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32,
        ..Default::default()
    };
    let mut dir = [0u16; 260];
    // Only pass a complete, NUL-terminated Windows directory to the volume API.
    unsafe {
        s.uptime = Some(GetTickCount64() / 1000);
        if GlobalMemoryStatusEx(&mut state) != 0 {
            s.memory = used(state.ullTotalPhys, state.ullAvailPhys);
        }
        let n = GetWindowsDirectoryW(dir.as_mut_ptr(), dir.len() as u32) as usize;
        let (mut available, mut total) = (0, 0);
        if (1..dir.len()).contains(&n)
            && GetDiskFreeSpaceExW(
                dir.as_ptr(),
                &mut available,
                &mut total,
                std::ptr::null_mut(),
            ) != 0
        {
            s.disk = used(total, available);
        }
    }
    s
}
