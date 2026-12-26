import Foundation

/// Serialise expensive CacheDelete requests away from both the main actor and
/// the sampling queue. Reopening the inspector can reuse a recent estimate.
public actor PurgeableSpace {
    public static let shared = PurgeableSpace()
    private var cache: [String: (path: String, bytes: UInt64, expiry: ContinuousClock.Instant)] = [:]
    private let read: (URL) -> UInt64?

    init(read: @escaping (URL) -> UInt64? = PurgeableSpace.measure) {
        self.read = read
    }

    public func bytes(for volume: VolumeInfo) -> UInt64? {
        guard !Task.isCancelled else { return nil }
        let now = ContinuousClock.now
        cache = cache.filter { $0.value.expiry > now }
        if let hit = cache[volume.id], hit.path == volume.path { return hit.bytes }
        guard let bytes = read(URL(fileURLWithPath: volume.path, isDirectory: true)) else { return nil }
        cache[volume.id] = (volume.path, bytes, now.advanced(by: .seconds(60)))
        return bytes
    }

    private static func measure(_ url: URL) -> UInt64? {
        guard let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ]), let important = values.volumeAvailableCapacityForImportantUsage,
           let free = values.volumeAvailableCapacity, free >= 0 else { return nil }
        return important > free ? UInt64(important - Int64(free)) : 0
    }
}
