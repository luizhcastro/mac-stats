import Foundation
import IOKit

/// Wall energy per day on Macs without a battery. The AppleSmartBattery driver
/// exists there too and keeps a wall-energy counter that restarts at boot.
final class EnergyMonitor {
    struct Day: Sendable, Equatable {
        var date: Date
        /// nil when nothing was recorded that day.
        var wattHours: Double?
    }

    struct Sample: Sendable {
        /// Oldest first, today last.
        var days: [Day]
        /// nil when recording started before `days` or hasn't produced a day yet.
        var recordingSince: Date?
        /// Average of the last minute; nil until the first one completes.
        var watts: Double?
        var bootWattHours: Double
        var bootAverageWatts: Double
        var hasReadings: Bool

        var totalWattHours: Double { days.reduce(0) { $0 + ($1.wattHours ?? 0) } }

        static let empty = Sample(days: [], recordingSince: nil, watts: nil, bootWattHours: 0, bootAverageWatts: 0, hasReadings: false)
    }

    private struct Counter: Codable {
        var microwattHours: UInt64
        /// Seconds that contributed energy; failed sensor reads don't.
        var sampledSeconds: UInt64
        var elapsedSeconds: UInt64

        static let zero = Counter(microwattHours: 0, sampledSeconds: 0, elapsedSeconds: 0)

        /// Average of the good reads, which stands in for the failed ones.
        var averageWatts: Double {
            guard sampledSeconds > 0 else { return 0 }
            return Double(microwattHours) / 1e6 * 3600 / Double(sampledSeconds)
        }

        var wattHours: Double { averageWatts * Double(elapsedSeconds) / 3600 }

        func since(_ previous: Counter) -> Counter? {
            guard let energy = SamplingMath.delta(current: microwattHours, previous: previous.microwattHours),
                  let sampled = SamplingMath.delta(current: sampledSeconds, previous: previous.sampledSeconds),
                  let elapsed = SamplingMath.delta(current: elapsedSeconds, previous: previous.elapsedSeconds)
            else { return nil }
            return Counter(microwattHours: energy, sampledSeconds: sampled, elapsedSeconds: elapsed)
        }
    }

    private struct Record: Codable {
        var counter: Counter
        var readAt: Date
        /// Watt-hours keyed by local day, "2026-12-22". About 30 bytes a day, so never trimmed.
        var days: [String: Double]
    }

    static let isSupported = readCounter() != nil
    static let visibleDays = 30
    private static let defaultsKey = "energy.history"

    private var record: Record? = UserDefaults.standard.data(forKey: EnergyMonitor.defaultsKey)
        .flatMap { try? JSONDecoder().decode(Record.self, from: $0) }

    private var watts: Double?

    func sample() -> Sample {
        guard let counter = Self.readCounter() else { return .empty }
        let now = Date()
        update(with: counter, at: now)

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let recorded = record?.days ?? [:]
        let days = (0..<Self.visibleDays).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map {
                Day(date: $0, wattHours: recorded[Self.key(for: $0)])
            }
        }
        return Sample(
            days: days,
            recordingSince: days.first { Self.key(for: $0.date) == recorded.keys.min() }?.date,
            watts: watts,
            bootWattHours: counter.wattHours,
            bootAverageWatts: counter.averageWatts,
            hasReadings: true
        )
    }

    private func update(with counter: Counter, at now: Date) {
        guard let previous = record else {
            // What was used before the first launch can't be split into days.
            save(Record(counter: counter, readAt: now, days: [:]))
            return
        }
        // The counter keeps running while the app is closed, but not across a reboot.
        let boot = Self.bootTime()
        let rebooted = previous.readAt < boot
        guard let used = counter.since(rebooted ? .zero : previous.counter) else {
            save(Record(counter: counter, readAt: now, days: previous.days))
            return
        }
        // The driver publishes about once a minute; wait for a window with good reads.
        guard used.sampledSeconds > 0 else { return }
        // A window that covers time with the app closed says nothing about now.
        watts = used.elapsedSeconds < 300 ? used.averageWatts : nil

        var days = previous.days
        for part in Self.split(used.wattHours, from: rebooted ? boot : previous.readAt, to: now, calendar: .current) {
            days[Self.key(for: part.day), default: 0] += part.wattHours
        }
        save(Record(counter: counter, readAt: now, days: days))
    }

    /// Spreads energy over the days of an interval in proportion to time, so a
    /// few days with the app closed don't all land on the day it reopens.
    static func split(
        _ wattHours: Double, from start: Date, to end: Date, calendar: Calendar
    ) -> [(day: Date, wattHours: Double)] {
        var parts: [(day: Date, wattHours: Double)] = []
        var cursor = start
        while cursor < end, let day = calendar.dateInterval(of: .day, for: cursor) {
            let stop = min(day.end, end)
            let share = stop.timeIntervalSince(cursor) / end.timeIntervalSince(start)
            parts.append((day.start, wattHours * share))
            cursor = stop
        }
        // Clock moved back since the last read.
        return parts.isEmpty ? [(calendar.startOfDay(for: end), wattHours)] : parts
    }

    private static func key(for day: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func save(_ new: Record) {
        record = new
        if let data = try? JSONEncoder().encode(new) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    private static func bootTime() -> Date {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &time, &size, nil, 0)
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec))
    }

    private static func readCounter() -> Counter? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        guard property("BatteryInstalled") as? Bool == false,
              let telemetry = property("PowerTelemetryData") as? [String: Any],
              let energy = telemetry["AccumulatedWallEnergyEstimate"] as? UInt64,
              let sampled = telemetry["SystemPowerInAccumulatorCount"] as? UInt64,
              let elapsed = telemetry["SystemLoadAccumulatorCount"] as? UInt64,
              energy > 0, sampled > 0, elapsed > 0
        else { return nil }
        return Counter(microwattHours: energy, sampledSeconds: sampled, elapsedSeconds: elapsed)
    }
}
