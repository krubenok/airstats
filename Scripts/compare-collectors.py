"""Interleave two macOS CollectorBench drivers, measuring only the host process."""
from pathlib import Path
from runpy import run_path
import http.client
import json
import statistics
import subprocess
import sys
import time

usage = run_path(str(Path(__file__).with_name("compare-agents.py")))["usage"]


def trial(exe, flags, loops, realtime):
    with subprocess.Popen([exe, *flags], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
        def send(command):
            print(command, file=p.stdin, flush=True)
            return p.stdout.readline().strip()

        try:
            ready = p.stdout.readline().strip()
            assert ready == "ready"
            start, _, _ = usage(p.pid)

            def refresh():
                local_cpu = float(send("tick"))
                conn = http.client.HTTPConnection("127.0.0.1", 9473, timeout=4)
                request_start = time.monotonic()
                conn.request("GET", "/v1/stats", headers={"X-AirStats": "1"})
                data = json.loads(conn.getresponse().read())
                latency = (time.monotonic() - request_start) * 1000
                assert all(0 <= data[k] <= 1 for k in ("cpu", "memory", "disk"))
                assert abs(local_cpu - data["cpu"]) < 1e-9
                conn.close()
                return latency

            if "--sharing" in flags:
                time.sleep(0.2)
                latency = refresh()
            else:
                latency = 0
            if realtime:
                after_first = usage(p.pid)[0]
                for _ in range(loops - 1):
                    time.sleep(1)
                    float(send("tick"))
                before_last = usage(p.pid)[0]
                time.sleep(1)
                refresh()
            else:
                result = send(str(loops))
                assert result == "done"
            cpu, rss, footprint = usage(p.pid)
            row = [(cpu - start) / (loops + int("--sharing" in flags)), rss, footprint, latency]
            if realtime:
                row.extend([(before_last - after_first) / (loops - 1),
                            (after_first - start + cpu - before_last) / 2])
            return row
        finally:
            p.stdin.close()
            p.wait(timeout=4)


if __name__ == "__main__":
    a, b = sys.argv[1:3]
    n = int(sys.argv[3]) if len(sys.argv) > 3 else 6
    realtime = "--realtime" in sys.argv
    cases = [["--sharing"]] if realtime else [["--menu"], [], ["--sharing"]]
    loops = 10 if realtime else 45
    print("Columns: CPU µs/sample, RSS MiB, footprint MiB, first request ms")
    if realtime:
        print("Extra columns: CPU µs per local-only tick, CPU µs per tick including HTTP")
    for flags in cases:
        results = {a: [], b: []}
        for i in range(n):
            for exe in [a, b][::(-1)**i]:
                row = trial(exe, flags, loops, realtime)
                results[exe].append(row)
                print(flags, exe, row, flush=True)
        for exe, rows in results.items():
            print("median", flags, exe, list(map(statistics.median, zip(*rows))), flush=True)
