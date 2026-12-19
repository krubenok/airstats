import Testing
import SwiftUI
import AppKit
@testable import AirStatKit
@testable import AirStatUI

@MainActor
@Suite("Panel core rows")
struct PanelCoreRowTests {
    @Test("The inspector fits both clusters, including the full percentage",
          arguments: [6, 8, 10, 12, 16, 24, 32, 128])
    func wideClusterFits(count: Int) {
        let loads = Array(repeating: CPULoad(user: 1, system: 0, idle: 0), count: count)
        let host = NSHostingView(rootView: VStack {
            PanelCoreRow(label: "4 E-cores", loads: Array(loads.prefix(4)), busy: 0.81,
                         tint: .red, widestCluster: count)
            PanelCoreRow(label: "\(count) P-cores", loads: loads, busy: 1,
                         tint: .red, widestCluster: count)
        }.insetTile().padding(9))
        host.sizingOptions = [.intrinsicContentSize]
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width <= DashboardCard.cpu.width)
        for width: CGFloat in [0, 105, 192, 208, 240] {
            let slot = CoreGrid.clusterSlot(width: width, count: count)
            #expect(slot * CGFloat(count) <= width + 0.001)
            #expect(slot == min(28, width / CGFloat(count)))
        }
    }
}
