import Foundation
import Testing
@testable import AirStatKit

@Suite("Remote monitoring")
struct RemoteTests {
    @Test func addresses() throws {
        #expect(RemoteHost.normalize("  Mac-1.abc.ts.net ") == "mac-1.abc.ts.net")
        for name in ["host", "localhost", "127.0.0.1", "https://mac.abc.ts.net", "a.b.ts.net:443",
                     "a.b.ts.net/path", "a.b.ts.net.evil", "x@y.b.ts.net", "-a.b.ts.net",
                     "a..ts.net", "a?.b.ts.net", "a.💻.ts.net"] {
            #expect(RemoteHost.normalize(name) == nil)
        }
    }

    @Test func settings() throws {
        var settings = Settings.combined
        #expect(settings.remoteHosts.isEmpty)
        settings.remoteHosts = ["studio.one.ts.net", "STUDIO.one.ts.net", "unknown"]
            + (1...24).map { "server\($0).two.ts.net" }
        let clean = SettingsStore.sanitize(settings)
        #expect(clean.remoteHosts.count == RemoteHost.limit)
        #expect(clean.remoteHosts[1] == "server1.two.ts.net")
        #expect(try SettingsTOML.decode(SettingsTOML.encode(clean)).remoteHosts == clean.remoteHosts)
        #expect(throws: (any Error).self) {
            try SettingsTOML.decode(Data("remoteHosts = [\"localhost\"]".utf8))
        }
    }

    @Test func response() throws {
        let m = try RemoteReading.decode(Data(#"{"version":1,"os":"linux","cpu":0.5,"memory":0.2,"uptime":10}"#.utf8))
        #expect(m.cpu == 0.5 && m.disk == nil && m.os == .linux)
        for bad in [#"{"version":1,"os":"windows","cpu":1.5}"#,
                    #"{"version":2,"os":"darwin","disk":0.1}"#,
                    #"{"version":1,"os":"linux"}"#,
                    #"{"version":1,"os":"linux","memory":-1}"#,
                    String(repeating: " ", count: 4097)] {
            #expect(throws: (any Error).self) { try RemoteReading.decode(Data(bad.utf8)) }
        }
    }
}
