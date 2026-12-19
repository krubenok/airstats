import LocalMetrics
import Darwin
import Foundation

/// In-process entry points from Agent/src/embedded.rs. Loading is deferred until
/// sharing is requested. Keep the library mapped for the lifetime of the app
/// because Rust thread-local destructors may still reference its code.
@MainActor
public final class RemoteServer {
    public enum Failure: Error { case missingLibrary, portInUse, unavailable }

    private typealias Start = @convention(c) () -> Int32
    private typealias Stop = @convention(c) () -> Void
    private let startServer: Start
    private let stopServer: Stop
    private let publish: AirPublish

    public static let bundled = Bundle.main.privateFrameworksURL.flatMap {
        RemoteServer(library: $0.appendingPathComponent("libairstats_agent.dylib"))
    }

    init?(library: URL) {
        guard let handle = dlopen(library.path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST),
              let sink = dlsym(handle, "airstats_publish_v1"),
              let start = dlsym(handle, "airstats_start_v1"),
              let stop = dlsym(handle, "airstats_stop_v1") else { return nil }
        publish = unsafeBitCast(sink, to: AirPublish.self)
        startServer = unsafeBitCast(start, to: Start.self)
        stopServer = unsafeBitCast(stop, to: Stop.self)
    }

    public func start() throws {
        switch startServer() {
        case 0: air_set_publisher(publish)
        case 1: throw Failure.portInUse
        default: throw Failure.unavailable
        }
    }

    public func stop() {
        air_set_publisher(nil)
        stopServer()
    }
}
