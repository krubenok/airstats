package main

import (
	"bufio"
	"os"
	"strconv"
	"strings"
	"syscall"
)

func cpu() counters {
	f, err := os.Open("/proc/stat")
	if err != nil {
		return counters{}
	}
	defer f.Close()
	line, err := bufio.NewReader(f).ReadString('\n')
	if err != nil {
		return counters{}
	}
	return parseCPU(line)
}

func parseCPU(line string) counters {
	fields := strings.Fields(line)
	if len(fields) < 9 || fields[0] != "cpu" {
		return counters{}
	}
	var c counters
	// Guest time is already counted in user/nice. Treat iowait as idle.
	for i, x := range fields[1:9] {
		v, err := strconv.ParseUint(x, 10, 64)
		if err != nil {
			return counters{}
		}
		c.total += v
		if i != 3 && i != 4 {
			c.busy += v
		}
	}
	return c
}

func collect() snapshot {
	var m snapshot
	if b, err := os.ReadFile("/proc/meminfo"); err == nil {
		var total, avail uint64
		for _, line := range strings.Split(string(b), "\n") {
			if !strings.HasPrefix(line, "MemTotal:") && !strings.HasPrefix(line, "MemAvailable:") {
				continue
			}
			fields := strings.Fields(line)
			if len(fields) < 2 {
				break
			}
			n, e := strconv.ParseUint(fields[1], 10, 64)
			if e != nil {
				break
			}
			if fields[0] == "MemTotal:" {
				total = n
			} else {
				avail = n
				m.Memory = used(total, avail)
				break
			}
		}
	}
	var fs syscall.Statfs_t
	if syscall.Statfs("/", &fs) == nil {
		m.Disk = used(fs.Blocks, fs.Bavail)
	}
	var info syscall.Sysinfo_t
	if syscall.Sysinfo(&info) == nil && info.Uptime >= 0 {
		up := uint64(info.Uptime)
		m.Uptime = &up
	}
	return m
}
