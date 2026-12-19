import SwiftUI
import AppKit
import AirStatKit

struct NotificationsPane: View {
    let settings: SettingsStore
    let engine: MetricsEngine?
    /// Absent in the offscreen renderer, which cannot touch `UNUserNotificationCenter`.
    var authority: NotificationAuthority?

    private var availability: MetricAvailability {
        MetricAvailability(snapshot: SettingsPreview.snapshot(engine))
    }

    /// Option lists rather than free entry: the model clamps both, and a picker
    /// makes the units unambiguous where a bare number would not.
    private static let sustainedOptions: [TimeInterval] = [0, 10, 30, 60, 120, 300, 600]
    private static let cooldownOptions: [TimeInterval] = [60, 300, 900, 1800, 3600, 21600, 86400]

    private var rules: [ThresholdRule] { settings.settings.notifications.rules }
    private var isEnabled: Bool { settings.settings.notifications.isEnabled }

    var body: some View {
        Form {
            Section {
                Toggle("Notify me about these conditions",
                       isOn: settings.binding(\.notifications.isEnabled, onChange: askIfNeeded))
                permissionNotice
            }

            Section {
                ForEach(rules) { rule in
                    ruleRows(rule)
                }
            } header: {
                Text("Rules")
            }
            .disabled(!isEnabled)

        }
        .settingsFormStyle()
    }

    // MARK: Permission

    /// What macOS has actually granted, which is the difference between a rule that
    /// will fire and one that is switched on and silent.
    ///
    /// Nothing is said until the user has asked for notifications: a permission
    /// warning on a feature nobody turned on is noise, and the grant is not requested
    /// until then either.
    @ViewBuilder
    private var permissionNotice: some View {
        if isEnabled, let authority {
            switch authority.state {
            case .granted, .undetermined:
                EmptyView()
            case .requesting:
                SettingsFootnote("Waiting for your answer to the macOS permission prompt.")
            case .unavailable:
                VStack(alignment: .leading, spacing: Design.Space.s) {
                    SettingsCaution("macOS is not allowing AirStats to send notifications, "
                                    + "so these rules cannot alert you.")
                    Button("Open Notification Settings…") { openSystemNotificationSettings() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Asked here rather than at the first threshold crossing, which could be days
    /// later and out of any context the user could judge it in. Switching this on is
    /// the moment they said they want notifications.
    private func askIfNeeded(_ enabled: Bool) {
        guard enabled else { return }
        authority?.request("AirStats alerts you when a metric crosses a threshold you set.")
    }

    private func openSystemNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        else { return }
        NSWorkspace.shared.open(url)
    }

    /// Timing controls appear only for a rule that is on, so seven rules do not
    /// present twenty-one pickers the user has no reason to look at.
    @ViewBuilder
    private func ruleRows(_ rule: ThresholdRule) -> some View {
        let unavailable = availability.note(for: rule.metric)

        HStack(spacing: Design.Space.m) {
            Text(rule.metric.label)
            Spacer(minLength: Design.Space.m)
            if let unavailable {
                UnavailableBadge(reason: unavailable)
            } else {
                thresholdControl(rule)
            }
            Toggle(rule.metric.label, isOn: enabledBinding(rule))
                .labelsHidden()
                .accessibilityValue(unavailable ?? accessibilityValue(rule))
        }
        .disabled(!isEnabled || unavailable != nil)

        if rule.isEnabled, unavailable == nil {
            VStack(alignment: .leading, spacing: Design.Space.m) {
                Picker("Only after it holds for", selection: sustainedBinding(rule)) {
                    ForEach(SettingsLabels.options(Self.sustainedOptions, including: rule.sustainedFor), id: \.self) { seconds in
                        Text(SettingsLabels.duration(seconds)).tag(seconds)
                    }
                }
                Picker("Minimum time between alerts", selection: cooldownBinding(rule)) {
                    ForEach(SettingsLabels.options(Self.cooldownOptions, including: rule.cooldown), id: \.self) { seconds in
                        Text(SettingsLabels.duration(seconds)).tag(seconds)
                    }
                }
                SettingsFootnote(summary(rule))
            }
            .padding(.leading, Design.Space.xl)
            .disabled(!isEnabled)
        }
    }

    /// Thermal pressure is a four-level system state, not a measurement, so it gets
    /// the levels by name instead of a number with no unit.
    @ViewBuilder
    private func thresholdControl(_ rule: ThresholdRule) -> some View {
        if rule.metric == .thermalPressure {
            Picker("", selection: thresholdBinding(rule)) {
                ForEach(ThermalPressure.allLevels, id: \.self) { level in
                    Text(level.label).tag(Double(level.rawValue))
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("\(rule.metric.label) level")
        } else {
            HStack(spacing: Design.Space.xs) {
                TextField("", value: thresholdBinding(rule), format: .number.precision(.fractionLength(0)))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 56)
                    .accessibilityLabel("\(rule.metric.label) threshold in \(unitName(rule.metric))")
                Stepper("", value: thresholdBinding(rule), in: range(for: rule.metric), step: 1)
                    .labelsHidden()
                    .accessibilityLabel("Adjust \(rule.metric.label) threshold in \(unitName(rule.metric))")
                Text(rule.metric == .cpuTemperature ? temperatureUnit.suffix : rule.metric.unitSuffix)
                    .foregroundStyle(Design.Palette.secondaryText)
            }
        }
    }

    private var temperatureUnit: TemperatureUnit { settings.settings.general.temperatureUnit }

    private func displayedValue(_ rule: ThresholdRule) -> Double {
        rule.metric == .cpuTemperature ? temperatureUnit.displayThreshold(rule.threshold) : rule.threshold
    }

    private func summary(_ rule: ThresholdRule) -> String {
        let value = rule.metric == .thermalPressure
            ? (ThermalPressure(rawValue: Int(rule.threshold))?.label ?? "\(Int(rule.threshold))")
            : "\(Int(displayedValue(rule).rounded()))\(rule.metric == .cpuTemperature ? temperatureUnit.suffix : rule.metric.unitSuffix)"
        let sustained = rule.sustainedFor <= 0
            ? "as soon as it happens"
            : "after \(SettingsLabels.duration(rule.sustainedFor)) of it holding"
        let repeatPolicy = rule.metric.notifiesOncePerEpisode
            ? "Alerts once until the condition clears."
            : "Waits \(SettingsLabels.duration(rule.cooldown)) before repeating."
        return "Notifies \(sustained) at \(value). \(repeatPolicy) Keeps the \(rule.metric.requiredSource.label) collector running."
    }

    private func accessibilityValue(_ rule: ThresholdRule) -> String {
        rule.isEnabled ? "On, threshold \(Int(displayedValue(rule).rounded())) \(unitName(rule.metric))" : "Off"
    }

    private func unitName(_ metric: ThresholdMetric) -> String {
        switch metric {
        case .cpuUsage, .gpuUsage, .memoryPressure, .batteryLow, .batteryFull, .batteryHealth: return "percent"
        case .diskFree: return "gigabytes"
        case .cpuTemperature: return temperatureUnit == .fahrenheit ? "degrees Fahrenheit" : "degrees Celsius"
        case .thermalPressure: return "level"
        }
    }

    private func range(for metric: ThresholdMetric) -> ClosedRange<Double> {
        switch metric {
        case .cpuUsage, .gpuUsage, .memoryPressure, .batteryLow, .batteryFull, .batteryHealth: return 1...100
        case .diskFree: return 1...500
        case .cpuTemperature: return temperatureUnit.displayThreshold(40)...temperatureUnit.displayThreshold(110)
        case .thermalPressure: return 0...3
        }
    }

    // MARK: Bindings

    private func mutate(_ rule: ThresholdRule, _ body: @escaping (inout ThresholdRule) -> Void) {
        settings.update { s in
            guard let index = s.notifications.rules.firstIndex(where: { $0.id == rule.id }) else { return }
            body(&s.notifications.rules[index])
        }
    }

    private func enabledBinding(_ rule: ThresholdRule) -> Binding<Bool> {
        Binding(get: { rule.isEnabled },
                set: { isOn in mutate(rule) { $0.isEnabled = isOn } })
    }

    private func thresholdBinding(_ rule: ThresholdRule) -> Binding<Double> {
        let bounds = range(for: rule.metric)
        return Binding(get: { displayedValue(rule) },
                       set: { value in
                           let bounded = min(max(value, bounds.lowerBound), bounds.upperBound)
                           let stored = rule.metric == .cpuTemperature ? temperatureUnit.storedThreshold(bounded) : bounded
                           mutate(rule) { $0.threshold = stored }
                       })
    }

    private func sustainedBinding(_ rule: ThresholdRule) -> Binding<TimeInterval> {
        Binding(get: { rule.sustainedFor },
                set: { value in mutate(rule) { $0.sustainedFor = value } })
    }

    private func cooldownBinding(_ rule: ThresholdRule) -> Binding<TimeInterval> {
        Binding(get: { rule.cooldown },
                set: { value in mutate(rule) { $0.cooldown = value } })
    }
}

private extension ThermalPressure {
    /// `ThermalPressure` is not `CaseIterable` in the Kit and that file is a
    /// contract, so the levels are enumerated here rather than changing it.
    static var allLevels: [ThermalPressure] { [.nominal, .fair, .serious, .critical] }
}
