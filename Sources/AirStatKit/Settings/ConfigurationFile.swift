import Foundation

/// The login item has no shell environment. A persistent selection and XDG
/// discovery work there too, without a launcher script or a running mise process.
public enum ConfigurationFile {
    public static let preference = "AirStatsConfigurationPath"

    public static func location(arguments: [String] = CommandLine.arguments,
                                environment: [String: String] = ProcessInfo.processInfo.environment,
                                selection: String? = UserDefaults.standard.string(forKey: preference),
                                home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let argument = arguments.dropFirst().first == "--config" ? arguments.dropFirst(2).first : nil
        if let path = [argument, environment["AIRSTATS_CONFIG"], selection].compactMap({ $0 }).first(where: { !$0.isEmpty }) {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        }
        return defaultURL(environment: environment, home: home)
    }

    public static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let base = environment["XDG_CONFIG_HOME"].flatMap {
            $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil
        } ?? home.appendingPathComponent(".config")
        return base.appendingPathComponent("airstats/config.toml")
    }

    static func seed(_ url: URL, with settings: Settings) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SettingsTOML.encode(settings).write(to: url, options: .withoutOverwriting)
    }

    public static func read(_ url: URL) throws -> (Data, Settings) {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: 1_048_577) ?? Data()
        return (data, try SettingsTOML.decode(data))
    }
}
