"""Usage: python3 Scripts/paired.py seconds AirStatsPID iStatMenuPID helperPID [daemonPID]"""
import ctypes as c
import csv
import time
import sys

lib = c.CDLL('/usr/lib/libSystem.B.dylib', use_errno=True)
scale = (c.c_uint32*2)()
lib.mach_timebase_info(c.byref(scale))
seconds, *pids = map(int, sys.argv[1:])
assert len(pids) in (3,4)

def read(pid):
    r = (c.c_uint64*20)()
    if lib.proc_pid_rusage(pid, 2, c.byref(r)):
        raise OSError(c.get_errno(), f"Cannot read PID {pid}")
    return ((r[2]+r[3])*scale[0]/scale[1]*1e-9, r[9]/1048576, r[4])

out = csv.writer(sys.stdout)
out.writerow(['seconds','air_cpu_pct','istat_cpu_pct','menu_cpu_pct','helper_cpu_pct','daemon_cpu_pct','air_MiB','istat_MiB','air_idle_wakes','istat_idle_wakes'])
t0 = last = time.monotonic()
prev = list(map(read,pids))
for i in range(1,seconds+1):
    time.sleep(max(0,t0+i-time.monotonic()))
    cur = list(map(read,pids))
    now = time.monotonic()
    cpu = [(x[0]-y[0])*100/(now-last) for x,y in zip(cur,prev)]
    wakes = [x[2]-y[2] for x,y in zip(cur,prev)]
    out.writerow([round(now-t0,5),cpu[0],sum(cpu[1:]),*cpu[1:],*([""] if len(cpu)==3 else []),cur[0][1],sum(x[1] for x in cur[1:]),wakes[0],sum(wakes[1:])])
    sys.stdout.flush()
    prev,last = cur,now
