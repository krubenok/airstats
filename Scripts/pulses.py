"""Sample status CPU bursts on the same wall clock as Instruments."""
import csv
import ctypes as c
import subprocess
import sys
import time

def pid(name):
    result = subprocess.run(['pgrep', '-x', name], capture_output=True, text=True)
    return int(result.stdout.strip() or 0)

def check(mode):
    pair = pid('AirStats'), pid('iStat Menus Menubar')
    assert tuple(map(bool, pair)) == {'air': (True, False), 'neither': (False, False),
                                     'istat': (False, True)}[mode]
    return max(pair)

mode, seconds = sys.argv[1:]
target = check(mode)
lib = c.CDLL('/usr/lib/libSystem.B.dylib')
scale = (c.c_uint32 * 2)()
lib.mach_timebase_info(c.byref(scale))
r = (c.c_uint64 * 20)()
def cpu_ms():
    if not target:
        return 0
    if lib.proc_pid_rusage(target, 2, c.byref(r)) != 0:
        raise RuntimeError('Cannot read process CPU time')
    return (r[2]+r[3])*scale[0]/scale[1]/1e6

out = csv.writer(sys.stdout)
out.writerow(['epoch', 'cpu_delta_ms'])
last = cpu_ms()
start = time.monotonic()
out.writerow([time.time(), 0])
while time.monotonic() - start < int(seconds):
    time.sleep(.010)
    current = cpu_ms()
    out.writerow([time.time(), round(current-last, 6)])
    last = current
assert target == check(mode)
