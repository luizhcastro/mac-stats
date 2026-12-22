import SwiftUI

struct MenuBarPrefsView: View {
    @ObservedObject var prefs: DisplayPreferences

    var body: some View {
        CheckboxGrid(title: "Show in menu bar") {
            ForEach(BarMetric.available) { metric in
                CheckboxCell(label: metric.label, icon: metric.icon, isOn: Binding(
                    get: { prefs.isSelected(metric) },
                    set: { _ in prefs.toggle(metric) }
                ))
                .disabled(prefs.isSelected(metric) && prefs.selected.count == 1)
            }
        }
    }
}

struct DropdownPrefsView: View {
    @ObservedObject var prefs: DisplayPreferences

    var body: some View {
        CheckboxGrid(title: "Open when clicking") {
            ForEach(prefs.selected) { metric in
                CheckboxCell(label: metric.label, icon: metric.icon, isOn: Binding(
                    get: { !prefs.windowIcons.contains(metric) },
                    set: { prefs.setOpensDropdown($0, from: metric) }
                ))
            }
        }
        Text("Icons left unchecked open the main window instead.")
            .font(.caption)
            .foregroundStyle(.secondary)
        CheckboxGrid(title: "Show in dropdown") {
            ForEach(DropdownSection.available) { section in
                CheckboxCell(label: section.label, icon: section.icon, isOn: Binding(
                    get: { !prefs.hiddenSections.contains(section) },
                    set: { prefs.setShown($0, section) }
                ))
            }
        }
    }
}

private struct CheckboxGrid<Cells: View>: View {
    let title: String
    @ViewBuilder let cells: Cells

    private let columns = Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) { cells }
        }
    }
}

private struct CheckboxCell: View {
    let label: String
    let icon: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Label(label, systemImage: icon)
                .font(.caption)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .toggleStyle(.checkbox)
    }
}
