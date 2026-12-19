use crate::{used, Counters, Snapshot};
use std::fs::File;
use std::io::{BufRead, BufReader};

fn parse_cpu(line: &str) -> Option<Counters> {
    let mut fields = line.split_ascii_whitespace();
    if fields.next()? != "cpu" {
        return None;
    }
    let mut c = Counters::default();
    // Guest time is already included in user and nice. I/O wait is idle.
    for index in 0..8 {
        let ticks = fields.next()?.parse::<u64>().ok()?;
        c.total = c.total.checked_add(ticks)?;
        if index != 3 && index != 4 {
            c.busy = c.busy.checked_add(ticks)?;
        }
    }
    Some(c)
}

pub fn cpu() -> Option<Counters> {
    let mut line = String::new();
    BufReader::new(File::open("/proc/stat").ok()?)
        .read_line(&mut line)
        .ok()?;
    parse_cpu(&line)
}

fn ram(info: &str) -> Option<f64> {
    let field = |name| {
        info.lines().find_map(|line| {
            line.strip_prefix(name)?
                .split_ascii_whitespace()
                .next()?
                .parse()
                .ok()
        })
    };
    used(field("MemTotal:")?, field("MemAvailable:")?)
}

pub fn collect() -> Snapshot {
    let mut s = Snapshot::new("linux");
    s.memory = std::fs::read_to_string("/proc/meminfo")
        .ok()
        .and_then(|text| ram(&text));
    // Each syscall initializes its output buffer only on success.
    unsafe {
        let mut fs = std::mem::MaybeUninit::uninit();
        if libc::statfs(c"/".as_ptr(), fs.as_mut_ptr()) == 0 {
            let fs = fs.assume_init();
            s.disk = used(fs.f_blocks, fs.f_bavail);
        }
        let mut info = std::mem::MaybeUninit::uninit();
        if libc::sysinfo(info.as_mut_ptr()) == 0 {
            // libc uses signed uptime on glibc and unsigned on some musl targets.
            #[allow(clippy::useless_conversion)]
            let seconds = info.assume_init().uptime.try_into().ok();
            s.uptime = seconds;
        }
    }
    s
}

#[test]
fn proc_fields() {
    assert_eq!(
        parse_cpu("cpu 10 1 5 80 2 1 1 0 5 1"),
        Some(Counters {
            busy: 18,
            total: 100
        })
    );
    assert_eq!(parse_cpu("cpu 10 bad 5 80 2 1 1 0"), None);
    assert_eq!(ram("MemTotal: 100 kB\nMemAvailable: 25 kB"), Some(0.75));
    assert_eq!(ram("MemTotal: 100 kB"), None);
}
