import Foundation
import Combine
import AppKit

enum BarMetric: String, CaseIterable, Identifiable, Codable {
    case cpu, gpu, temperature, ram, disk, network, energy, appIcon

    /// Metrics this Mac can show.
    static let available = allCases.filter { $0 != .energy || EnergyMonitor.isSupported }

    var id: String { rawValue }
    var label: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .temperature: return "Temp"
        case .ram: return "RAM"
        case .disk: return "Disk"
        case .network: return "Network"
        case .energy: return "Energy"
        case .appIcon: return "App icon"
        }
    }
    var icon: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "display"
        case .temperature: return "thermometer"
        case .ram: return "memorychip"
        case .disk: return "internaldrive"
        case .network: return "network"
        case .energy: return "bolt"
        case .appIcon: return "app.badge"
        }
    }
}

/// Sections of the dropdown, in display order.
enum DropdownSection: String, CaseIterable, Identifiable {
    case cpu, gpu, temperature, memory, network, disk, battery, energy, sound, processes

    /// Sections this Mac can show.
    static let available = allCases.filter {
        switch $0 {
        case .battery: return BatteryMonitor.isSupported
        case .energy: return EnergyMonitor.isSupported
        case .sound:
            if #available(macOS 14.4, *) { return true }
            return false
        default: return true
        }
    }

    var id: String { rawValue }
    var label: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .temperature: return "Temperature"
        case .memory: return "Memory"
        case .network: return "Network"
        case .disk: return "Disk"
        case .battery: return "Battery"
        case .energy: return "Energy"
        case .sound: return "Sound"
        case .processes: return "Top processes"
        }
    }
    var icon: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "display"
        case .temperature: return "thermometer"
        case .memory: return "memorychip"
        case .network: return "network"
        case .disk: return "internaldrive"
        case .battery: return "battery.100"
        case .energy: return "bolt"
        case .sound: return "speaker.wave.2"
        case .processes: return "list.bullet.rectangle"
        }
    }
}

@MainActor
final class DisplayPreferences: ObservableObject {
    private let key = "menubar.metrics"
    private let dockKey = "dock.icon"
    private let windowIconsKey = "dropdown.windowIcons"
    private let hiddenSectionsKey = "dropdown.hiddenSections"
    private static let order: [BarMetric] = [.cpu, .gpu, .temperature, .ram, .disk, .network, .energy, .appIcon]

    @Published private(set) var selected: [BarMetric] = [.cpu]

    /// Icons that open the main window instead of the dropdown.
    @Published private(set) var windowIcons: Set<BarMetric> = []
    @Published private(set) var hiddenSections: Set<DropdownSection> = []

    @Published var showDockIcon: Bool = false {
        didSet {
            guard oldValue != showDockIcon else { return }
            UserDefaults.standard.set(showDockIcon, forKey: dockKey)
            applyActivationPolicy()
        }
    }

    @Published var shareAnalytics: Bool = Analytics.isEnabled {
        didSet { UserDefaults.standard.set(shareAnalytics, forKey: Analytics.enabledKey) }
    }

    init() {
        load()
        windowIcons = Self.loadSet(windowIconsKey)
        hiddenSections = Self.loadSet(hiddenSectionsKey)
        showDockIcon = UserDefaults.standard.bool(forKey: dockKey)
    }

    func applyActivationPolicy() {
        NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
    }

    func toggle(_ metric: BarMetric) {
        if selected.contains(metric) {
            guard selected.count > 1 else { return }
            selected.removeAll { $0 == metric }
        } else {
            selected.append(metric)
            selected.sort { Self.order.firstIndex(of: $0)! < Self.order.firstIndex(of: $1)! }
        }
        save()
    }

    func isSelected(_ metric: BarMetric) -> Bool {
        selected.contains(metric)
    }

    func setOpensDropdown(_ opens: Bool, from metric: BarMetric) {
        if opens { windowIcons.remove(metric) } else { windowIcons.insert(metric) }
        UserDefaults.standard.set(windowIcons.map(\.rawValue), forKey: windowIconsKey)
    }

    func setShown(_ shown: Bool, _ section: DropdownSection) {
        if shown { hiddenSections.remove(section) } else { hiddenSections.insert(section) }
        UserDefaults.standard.set(hiddenSections.map(\.rawValue), forKey: hiddenSectionsKey)
    }

    private static func loadSet<T: RawRepresentable & Hashable>(_ key: String) -> Set<T> where T.RawValue == String {
        Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(T.init(rawValue:)))
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([BarMetric].self, from: data).filter(BarMetric.available.contains),
              !decoded.isEmpty else {
            return
        }
        selected = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(selected) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
