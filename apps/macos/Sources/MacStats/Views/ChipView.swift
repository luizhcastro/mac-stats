import SwiftUI

/// The chip with every core lit by its load, and below it the apps that used
/// each kind of core.
struct CoreMap: View {
    let cores: [CoreUsage]
    let tiers: [CoreTier]
    var height: CGFloat = 132

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if cores.isEmpty {
                RoundedRectangle(cornerRadius: 5)
                    .fill(.quaternary)
                    .frame(height: height)
                    .skeleton()
            } else {
                ChipView(cores: cores)
                    .frame(height: height)
            }
            HStack(alignment: .top, spacing: 14) {
                if tiers.isEmpty {
                    CoreTierList(tier: Self.placeholder).skeleton()
                    CoreTierList(tier: Self.placeholder).skeleton()
                } else {
                    ForEach(tiers, id: \.cluster) { CoreTierList(tier: $0) }
                }
            }
        }
    }

    private static let placeholder = CoreTier(
        cluster: .performance, usage: 50,
        apps: (0..<3).map { .init(name: Skeleton.name($0), percent: 10) }, other: 10
    )
}

private struct CoreTierList: View {
    let tier: CoreTier

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            row(tier.cluster.label, tier.usage)
                .fontWeight(.semibold)
            // Always three rows, so the popover doesn't resize as apps come and go.
            ForEach(0..<3, id: \.self) { index in
                if index < tier.apps.count, tier.apps[index].percent >= 0.5 {
                    row(tier.apps[index].name, tier.apps[index].percent)
                } else {
                    row(" ", nil)
                }
            }
            row("Other", tier.other)
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
    }

    private func row(_ name: String, _ percent: Double?) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if let percent {
                Text(Fmt.percent(percent))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
    }
}

/// A line drawing of the chip: fast cores in tall cells under the chip's name,
/// the slower ones in two rows beside them. It stays dark in light mode, like a
/// photo would.
struct ChipView: View {
    let cores: [CoreUsage]

    private static let nameHeight: CGFloat = 30
    private static let ink = LinearGradient(
        colors: [Color(red: 0.47, green: 0.87, blue: 0.74), Color(red: 0.20, green: 0.56, blue: 0.80)],
        startPoint: .bottomLeading, endPoint: .topTrailing
    )

    var body: some View {
        let fast = cores.filter { $0.cluster != .efficiency }
        let slow = cores.filter { $0.cluster == .efficiency }
        // One gradient runs across the whole chip; the drawing is its mask.
        Self.ink
            .mask {
                HStack(spacing: 0) {
                    grid(fast, rows: fast.count > 6 ? 2 : 1)
                        .padding(.top, Self.nameHeight)
                    grid(slow, rows: 2)
                }
                .overlay(alignment: .topLeading) {
                    Text(CPUMonitor.chipName ?? "CPU")
                        .font(.system(size: 17, weight: .semibold))
                        .padding(.leading, 9)
                        .frame(height: Self.nameHeight)
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(lineWidth: 2.5)
                }
            }
            .background(Color(red: 0.02, green: 0.04, blue: 0.05), in: RoundedRectangle(cornerRadius: 5))
            .accessibilityElement()
            .accessibilityLabel("CPU cores")
            .accessibilityValue(cores.map { "\($0.cluster.label) \(Fmt.percent($0.usage))" }.joined(separator: ", "))
    }

    /// Row by row, so neighbours on screen have consecutive numbers.
    @ViewBuilder
    private func grid(_ cores: [CoreUsage], rows: Int) -> some View {
        let columns = (cores.count + rows - 1) / rows
        ForEach(0..<columns, id: \.self) { column in
            VStack(spacing: 0) {
                ForEach(Array(stride(from: column, to: cores.count, by: columns)), id: \.self) { index in
                    CoreCell(usage: cores[index].usage)
                }
            }
        }
    }
}

private struct CoreCell: View {
    let usage: Double

    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geo in
                Rectangle()
                    .opacity(0.6)
                    .frame(height: geo.size.height * min(max(usage, 0), 100) / 100)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            Circuit().stroke(lineWidth: 0.5).opacity(0.55)
            Rectangle().strokeBorder(lineWidth: 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Decorative traces inside a core.
private struct Circuit: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let die = rect.insetBy(dx: rect.width * 0.28, dy: rect.height * 0.22)
        path.addRect(die)
        path.addRect(die.insetBy(dx: die.width * 0.28, dy: die.height * 0.14))
        for x in [die.minX, die.midX, die.maxX] {
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: die.minY))
            path.move(to: CGPoint(x: x, y: die.maxY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        for step in 1...4 {
            let y = die.minY + die.height * CGFloat(step) / 5
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: die.minX, y: y))
            path.move(to: CGPoint(x: die.maxX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}
