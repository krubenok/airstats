import Foundation
import Testing
@testable import AirStatKit

@Suite("Tailscale Serve")
struct TailscaleServeTests {
    static let host = "mac.example.ts.net"
    static let status = #"{"BackendState":"Running","Self":{"DNSName":"mac.example.ts.net.","ID":"node"}}"#
    static let active = #"{"TCP":{"9474":{"HTTPS":true}},"Web":{"mac.example.ts.net:9474":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:9473"}}}}}"#
    static let check = ["serve", "status", "--json"]

    // Each fake is used by a single synchronous perform() invocation.
    private final class Script: @unchecked Sendable {
        var steps: [([String], String)]
        init(_ steps: [([String], String)]) {
            self.steps = [(["status", "--json", "--peers=false"], status)] + steps
        }
        func perform(_ action: TailscaleServe.Action, owner: String? = nil) throws -> TailscaleServe.State {
            defer { #expect(steps.isEmpty) }
            return try TailscaleServe { [self] args in
                guard !steps.isEmpty else {
                    Issue.record("Unexpected CLI operation")
                    throw TailscaleServe.Failure.invalid
                }
                let (command, output) = steps.removeFirst()
                #expect(args == command)
                return Data(output.utf8)
            }.perform(action, owner: owner)
        }
    }

    @Test func createAndRemove() throws {
        let setup = ["serve", "--bg", "--https=9474", "http://127.0.0.1:9473"]
        #expect((["tailscale"] + setup).joined(separator: " ") == RemoteHost.serveCommand)
        let state = try Script([(Self.check, "{}"), (setup, ""), (Self.check, Self.active)]).perform(.enable)
        #expect(state.host == Self.host && state.configured && state.owner == "node")
        let stopped = try Script([(Self.check, Self.active), (setup + ["off"], ""), (Self.check, "{}")])
            .perform(.disable, owner: state.owner)
        #expect(!stopped.configured && stopped.owner == nil)
    }

    @Test func preserveManualAndOtherAccounts() throws {
        for action in [TailscaleServe.Action.enable, .inspect, .disable] {
            let state = try Script([(Self.check, Self.active)]).perform(action)
            #expect(state.configured && state.owner == nil)
        }
        #expect(throws: TailscaleServe.Failure.self) {
            try Script([]).perform(.disable, owner: "other")
        }
        let other = #"{"TCP":{"443":{"HTTPS":true}}}"#
        let state = try Script([(Self.check, other)]).perform(.disable, owner: "node")
        #expect(!state.configured && state.owner == nil)
    }

    @Test func refuseToOverwrite() {
        let cases = ["not json", #"{"unknown":true}"#, #"{"TCP":{"9474":{"HTTP":true}}}"#,
                     #"{"AllowFunnel":{"mac.example.ts.net:9474":true}}"#,
                     #"{"Foreground":{"session":{"TCP":{"9474":{"HTTPS":true}}}}}"#,
                     Self.active.replacingOccurrences(of: "9473", with: "9000"),
                     Self.active.replacingOccurrences(of: #""/":"#, with: #""/extra":{},"/":"#)]
        for config in cases {
            for action in [TailscaleServe.Action.enable, .disable] {
                #expect(throws: TailscaleServe.Failure.self) {
                    try Script([(Self.check, config)]).perform(action, owner: "node")
                }
            }
        }
    }

    @Test func approvalLinks() throws {
        let url = try #require(URL(string: "https://login.tailscale.com/f/serve?node=test"))
        let prompt = Data("To enable Serve, visit\n  \(url.absoluteString)\n".utf8)
        #expect(TailscaleServe.failure(output: prompt) == .approval(url))
        for other in ["http://login.tailscale.com/f/serve", "https://login.tailscale.com.example/f/serve",
                      "https://login.tailscale.com@evil.example/f/serve", "https://login.tailscale.com/admin"] {
            #expect(TailscaleServe.failure(output: Data(other.utf8)) == .command)
        }
    }

    @Test func requireVerification() {
        #expect(throws: TailscaleServe.Failure.unverified("node")) {
            try Script([(Self.check, "{}"), (TailscaleServe.setup, ""), (Self.check, "{}")]).perform(.enable)
        }
    }
}
