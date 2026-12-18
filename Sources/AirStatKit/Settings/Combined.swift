import Foundation

extension Settings {
    public static var combined: Settings {
        var s = Settings()
        s.panel.startsWithOverview = true
        s.panel.showsHistoryChart = true
        s.general.updateInterval = 3
        s.general.launchAtLogin = false
        s.general.fetchesPublicIP = false
        s.menuBar.items = [
            .init(metric: .cpuUsage, style: .graph, showsCaption: false),
            .init(metric: .gpuUsage, style: .graph, showsCaption: false),
            .init(metric: .networkThroughput, style: .stackedPair, showsCaption: false)
        ]
        let pink = ThemeColor(red: 247/255, green: 79/255, blue: 158/255)
        s.theme.setColor(pink, for: .cpu)
        s.theme.setColor(pink, for: .gpu)
        return s
    }
}
