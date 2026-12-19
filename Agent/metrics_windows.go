package main

import (
	"syscall"
	"unsafe"
)

var (
	kernel     = syscall.NewLazyDLL("kernel32.dll")
	times      = kernel.NewProc("GetSystemTimes")
	memory     = kernel.NewProc("GlobalMemoryStatusEx")
	uptime     = kernel.NewProc("GetTickCount64")
	space      = kernel.NewProc("GetDiskFreeSpaceExW")
	windowsDir = kernel.NewProc("GetWindowsDirectoryW")
)

func cpu() counters {
	var idle, k, user uint64
	ok, _, _ := times.Call(uintptr(unsafe.Pointer(&idle)), uintptr(unsafe.Pointer(&k)), uintptr(unsafe.Pointer(&user)))
	if ok == 0 || k < idle {
		return counters{}
	}
	return counters{k - idle + user, k + user}
}

func collect() snapshot {
	var m snapshot
	var state struct {
		Size, Load       uint32
		Total, Available uint64
		Remaining        [5]uint64
	}
	state.Size = uint32(unsafe.Sizeof(state))
	if ok, _, _ := memory.Call(uintptr(unsafe.Pointer(&state))); ok != 0 {
		m.Memory = used(state.Total, state.Available)
	}
	var dir [260]uint16
	if n, _, _ := windowsDir.Call(uintptr(unsafe.Pointer(&dir[0])), uintptr(len(dir))); n > 0 && n < uintptr(len(dir)) {
		var avail, total uint64
		if ok, _, _ := space.Call(uintptr(unsafe.Pointer(&dir[0])), uintptr(unsafe.Pointer(&avail)), uintptr(unsafe.Pointer(&total)), 0); ok != 0 {
			m.Disk = used(total, avail)
		}
	}
	ticks, _, _ := uptime.Call()
	up := uint64(ticks) / 1000
	m.Uptime = &up
	return m
}
