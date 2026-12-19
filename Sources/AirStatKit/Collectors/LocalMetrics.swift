import Foundation

/// The packaged app uses the same Mach readers as the Rust endpoint. SwiftPM
/// tests and tools without the packaged library retain the native fallback.
struct LocalMetrics: Sendable {
    typealias Ticks = @convention(c) (UInt32, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?, Int, Bool) -> Int32
    typealias VM = @convention(c) (UInt32, UnsafeMutableRawPointer, UInt64) -> Int32
    typealias Root = @convention(c) (UnsafeMutableRawPointer) -> Bool
    typealias Uptime = @convention(c) () -> Double

    let ticks: Ticks
    let vm: VM
    let root: Root
    let uptime: Uptime

    init?(handle: UnsafeMutableRawPointer) {
        guard let ticks = dlsym(handle, "airstats_ticks_v1"),
              let vm = dlsym(handle, "airstats_vm_v1"),
              let root = dlsym(handle, "airstats_root_v1"),
              let uptime = dlsym(handle, "airstats_uptime_v1") else { return nil }
        self.ticks = unsafeBitCast(ticks, to: Ticks.self)
        self.vm = unsafeBitCast(vm, to: VM.self)
        self.root = unsafeBitCast(root, to: Root.self)
        self.uptime = unsafeBitCast(uptime, to: Uptime.self)
    }
}
