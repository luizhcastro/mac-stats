import SwiftUI

/// How much a Mac uses in a month, measured against fridges: they also stay on
/// all day, and people know what one costs to run.
enum EnergyLevel: CaseIterable {
    case low, moderate, high

    /// kWh a month of a one-door and a two-door frost-free fridge (Eletrobras figures).
    private static let smallFridge = 25.0
    private static let largeFridge = 57.0
    static let scaleEnd = 90.0

    init(monthlyKilowattHours: Double) {
        self = Self.allCases.last { monthlyKilowattHours >= $0.start } ?? .low
    }

    private var start: Double {
        switch self {
        case .low: return 0
        case .moderate: return Self.smallFridge
        case .high: return Self.largeFridge
        }
    }

    /// Share of the scale this level takes.
    var share: Double {
        switch self {
        case .low: return Self.smallFridge / Self.scaleEnd
        case .moderate: return (Self.largeFridge - Self.smallFridge) / Self.scaleEnd
        case .high: return (Self.scaleEnd - Self.largeFridge) / Self.scaleEnd
        }
    }

    var title: String {
        switch self {
        case .low: return "Low use"
        case .moderate: return "Moderate use"
        case .high: return "High use"
        }
    }

    var advice: String {
        switch self {
        case .low: return "Less than a small fridge. Nothing to worry about."
        case .moderate: return "About what a fridge uses. Fine for a busy Mac."
        case .high: return "More than a large fridge. Check Top processes."
        }
    }

    var color: Color {
        switch self {
        case .low: return .green
        case .moderate: return .yellow
        case .high: return .orange
        }
    }
}

/// Says whether the Mac's energy use is a lot, from its long-run average. The
/// last minute only adds a note, because short bursts barely change the bill.
struct EnergyVerdict: View {
    let averageWatts: Double?
    let watts: Double?

    var body: some View {
        if let averageWatts {
            let monthly = averageWatts * 24 * 30 / 1000
            let level = EnergyLevel(monthlyKilowattHours: monthly)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(level.title).fontWeight(.semibold)
                    Spacer()
                    Text("about \(Int(monthly.rounded())) kWh a month").monospacedDigit()
                }
                .font(.callout)
                scale(monthly: monthly, level: level)
                Text(level.advice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if level != .high, let watts, watts >= 2 * averageWatts {
                    Text(String(format: "Busy now: %.1f× its %.0f W average. Fine in bursts.", watts / averageWatts, averageWatts))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } else {
            Text("Needs a day of data to tell if this is a lot.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func scale(monthly: Double, level: EnergyLevel) -> some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(EnergyLevel.allCases, id: \.self) { step in
                    Capsule()
                        .fill(step.color)
                        .opacity(step == level ? 1 : 0.3)
                        .padding(.horizontal, 1)
                        .frame(width: geo.size.width * step.share)
                }
            }
            .frame(height: 5)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 3)
                    .offset(x: (geo.size.width - 3) * min(monthly / EnergyLevel.scaleEnd, 1))
            }
        }
        .frame(height: 11)
        .accessibilityHidden(true)
    }
}
