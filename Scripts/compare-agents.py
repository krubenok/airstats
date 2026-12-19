"""macOS process CPU and memory of two agents serving identical loopback requests.

Pass the Go baseline executable and the Rust release executable, in that order.
No tailnet required. Port 9473 must be free.
"""
import ctypes as c
import http.client
import json
import statistics
import subprocess
import sys
import time

lib = c.CDLL("/usr/lib/libproc.dylib", use_errno=True)
ratio = (c.c_uint32 * 2)()
if c.CDLL(None).mach_timebase_info(c.byref(ratio)):
    raise RuntimeError("mach_timebase_info")


def usage(pid):
    # rusage_info_v2 starts with a 16-byte UUID, then 18 uint64 fields.
    info = (c.c_uint64 * 20)()
    if lib.proc_pid_rusage(pid, 2, c.byref(info)):
        raise OSError(c.get_errno(), "proc_pid_rusage")
    cpu_us = (info[2] + info[3]) * ratio[0] / ratio[1] / 1000
    return cpu_us, info[8] / 2**20, info[9] / 2**20


def run(binary):
    process = subprocess.Popen([binary], stdout=subprocess.PIPE)
    conn = http.client.HTTPConnection("127.0.0.1", 9473, timeout=4)

    def request():
        conn.request("GET", "/v1/stats", headers={"X-AirStats": "1"})
        response = conn.getresponse()
        assert response.status == 200 and not response.will_close
        data = response.read()
        metric = json.loads(data)
        assert metric["version"] == 1 and metric["os"] == "darwin"
        assert all(0 <= metric[k] <= 1 for k in ("cpu", "memory", "disk"))
        assert metric["uptime"] > 0
        return data

    try:
        assert process.stdout.readline().startswith(b"Listening")
        time.sleep(0.2)
        cpu, rss, footprint = usage(process.pid)
        time.sleep(2)
        idle = usage(process.pid)[0] - cpu
        last = request()  # cold baseline
        time.sleep(0.05)
        initial = usage(process.pid)[0]
        for _ in range(4):
            time.sleep(2.1)
            current = request()
            assert current != last
            last = current
        time.sleep(0.05)
        busy, active_rss, active_footprint = usage(process.pid)
        for _ in range(5000):
            assert request() == last
        final = usage(process.pid)[0]
        return dict(idle_us=idle, idle_rss=rss, idle_footprint=footprint,
                    fresh_us=(busy-initial)/4, active_rss=active_rss,
                    active_footprint=active_footprint, cached_us=(final-busy)/5000)
    finally:
        conn.close()
        process.terminate()
        process.wait(timeout=5)


if __name__ == "__main__":
    go, rust = sys.argv[1:]
    samples = {"Go": [], "Rust": []}
    for index in range(4):
        order = [("Go", go), ("Rust", rust)]
        for name, path in order[::(-1)**index]:
            result = run(path)
            samples[name].append(result)
            print(name, json.dumps(result), flush=True)
    for name, rows in samples.items():
        print(name, "median", {k: round(statistics.median(row[k] for row in rows), 3)
                               for k in rows[0]})
