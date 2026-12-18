import CryptoKit
import Foundation
import TOML

/// Use the same Codable model as the local JSON store, with named shortcut
/// bindings and the current desktopWidget spelling for hand-edited documents.
public enum SettingsTOML {
    private typealias Table = [String: TOMLValue]

    public struct Invalid: LocalizedError {
        let reason: String
        public var errorDescription: String? { reason }
        public init(_ reason: String) { self.reason = reason }
    }

    private static func document(_ settings: Settings) throws -> Table {
        var table = try JSONDecoder().decode(Table.self, from: JSONEncoder().encode(settings))
        table["desktopWidget"] = table.removeValue(forKey: "overlay")
        // JSON represents dictionaries with enum keys as alternating keys and values.
        var bindings: Table = [:]
        for (action, binding) in settings.shortcuts.bindings {
            bindings[action.rawValue] = try JSONDecoder().decode(TOMLValue.self, from: JSONEncoder().encode(binding))
        }
        table["shortcuts"] = .table(["bindings": .table(bindings)])
        if case .table(var panel) = table["panel"] {
            panel["collapsedModules"] = .array(settings.panel.collapsedModules.map(\.rawValue).sorted().map(TOMLValue.string))
            table["panel"] = .table(panel)
        }
        return table
    }

    public static func encode(_ settings: Settings) throws -> Data {
        let encoder = TOMLEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(TOMLValue.table(document(settings)))
    }

    public static func decode(_ data: Data) throws -> Settings {
        guard data.count <= 1_048_576 else { throw Invalid("Configuration exceeds 1 MiB.") }
        let input = try TOMLDecoder().decode(Table.self, from: data)
        guard !input.isEmpty else { throw Invalid("The configuration is empty.") }
        var merged = try document(.combined)
        for (key, value) in input {
            if case .table(let defaults) = merged[key], case .table(let fields) = value {
                merged[key] = .table(defaults.merging(fields) { _, incoming in incoming })
            } else {
                merged[key] = value
            }
        }
        merged["overlay"] = merged.removeValue(forKey: "desktopWidget")
        if case .table(let shortcuts) = merged["shortcuts"], case .table(let bindings) = shortcuts["bindings"] {
            let pairs = bindings.flatMap { [TOMLValue.string($0.key), $0.value] }
            merged["shortcuts"] = .table(["bindings": .array(pairs)])
        }
        let json = try JSONEncoder().encode(merged)
        var result = SettingsStore.sanitize(try JSONDecoder().decode(Settings.self, from: json))
        // Missing IDs must survive a reload, including repeated metrics and
        // inherited defaults. Explicit UUIDs always take precedence.
        assignIDs(&result.menuBar.items, from: input["menuBar"], key: "items",
                  metric: { $0.metric.rawValue }, id: \.id)
        assignIDs(&result.notifications.rules, from: input["notifications"], key: "rules",
                  metric: { $0.metric.rawValue }, id: \.id)
        guard result.schemaVersion == Settings.currentSchemaVersion else { throw Invalid("Unsupported schemaVersion.") }
        guard Set(result.menuBar.items.map(\.id)).count == result.menuBar.items.count,
              Set(result.notifications.rules.map(\.id)).count == result.notifications.rules.count else {
            throw Invalid("Duplicate id in menuBar.items or notifications.rules.")
        }
        for key in result.theme.metrics.keys where CollectorID(rawValue: key) == nil {
            throw Invalid("Unknown collector at theme.metrics.\(key).")
        }
        // The legacy decoder repairs old JSON. In a managed file, surface typos
        // and values that would otherwise silently revert to a default.
        try check(.table(input), against: .table(document(result)), path: "")
        return result
    }

    private static func assignIDs<Row>(_ rows: inout [Row], from section: TOMLValue?, key: String,
                                       metric: (Row) -> String, id: WritableKeyPath<Row, UUID>) {
        var supplied: [TOMLValue] = []
        if case .table(let fields) = section, case .array(let values) = fields[key] { supplied = values }
        var counts: [String: Int] = [:]
        for index in rows.indices {
            let name = metric(rows[index])
            let occurrence = counts[name, default: 0]
            counts[name] = occurrence + 1
            if index < supplied.count, case .table(let row) = supplied[index], row["id"] != nil { continue }
            let seed = "AirStats.\(key).\(name).\(occurrence)"
            var bytes = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
            bytes[6] = (bytes[6] & 0x0f) | 0x80 // Custom UUID version 8.
            bytes[8] = (bytes[8] & 0x3f) | 0x80
            rows[index][keyPath: id] = bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        }
    }

    private static func check(_ input: TOMLValue, against actual: TOMLValue, path: String) throws {
        if input == actual { return }
        switch (input, actual) {
        case let (.table(fields), .table(output)):
            for (key, value) in fields {
                let name = path.isEmpty ? key : "\(path).\(key)"
                guard let decoded = output[key] else { throw Invalid("Unknown or invalid setting \(name).") }
                try check(value, against: decoded, path: name)
            }
        case let (.array(values), .array(output)):
            if path == "panel.collapsedModules" {
                guard values.count == output.count, output.allSatisfy(values.contains) else {
                    throw Invalid("Invalid \(path). At most one module can be expanded.")
                }
                return
            }
            // Missing notification metrics acquire disabled default rules.
            guard values.count == output.count || (path == "notifications.rules" && values.count < output.count) else {
                throw Invalid("Invalid list at \(path).")
            }
            for (index, value) in values.enumerated() {
                try check(value, against: output[index], path: "\(path)[\(index)]")
            }
        case let (.float(value), .integer(number)) where value == Double(number): return
        case let (.string(value), .string(id)) where path.hasSuffix(".id") && value.uppercased() == id: return
        default: throw Invalid("Invalid value at \(path).")
        }
    }
}
