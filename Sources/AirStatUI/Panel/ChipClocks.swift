import ClockProbe

struct ChipClocks: Sendable {
    var cpu: Double?
    var gpu: Double?
}

actor ClockSampler {
    private var reader: OpaquePointer?
    deinit { clock_reader_destroy(reader) }

    func read() async -> ChipClocks {
        let first = reader == nil
        if first { reader = clock_reader_create() }
        var cpu = 0.0, gpu = 0.0
        clock_reader_sample(reader, &cpu, &gpu)
        if first {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { clock_reader_sample(reader, &cpu, &gpu) }
        }
        return ChipClocks(cpu: cpu > 0 ? cpu : nil, gpu: gpu > 0 ? gpu : nil)
    }
}
