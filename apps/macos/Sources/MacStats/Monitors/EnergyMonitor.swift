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
        /// Averages count the time asleep.
        var bootAverageWatts: Double
        /// Over the recorded days or since startup, whichever is longer; nil under a day.
        var averageWatts: Double?
        var hasReadings: Bool

        var totalWattHours: Double { days.reduce(0) { $0 + ($1.wattHours ?? 0) } }

        static let empty = Sample(days: [], recordingSince: nil, watts: nil, bootWattHours: 0, bootAverageWatts: 0, averageWatts: nil, hasReadings: false)
    }

    private struct Counter: Codable {
        var microwattHours: UInt64
        /// Seconds that contributed energy; failed sensor reads don't.
        var sampledSeconds: UInt64
        var awakeSeconds: UInt64

        static let zero = Counter(microwattHours: 0, sampledSeconds: 0, awakeSeconds: 0)

        /// Average of the good reads, which stands in for the failed ones.
        var averageWatts: Double {
            guard sampledSeconds > 0 else { return 0 }
            return Double(microwattHours) / 1e6 * 3600 / Double(sampledSeconds)
        }

        var wattHours: Double { averageWatts * Double(max(awakeSeconds, sampledSeconds)) / 3600 }

        func since(_ previous: Counter) -> Counter? {
            guard let energy = SamplingMath.delta(current: microwattHours, previous: previous.microwattHours),
                  let sampled = SamplingMath.delta(current: sampledSeconds, previous: previous.sampledSeconds)
            else { return nil }
            let awake = SamplingMath.delta(current: awakeSeconds, previous: previous.awakeSeconds) ?? 0
            return Counter(microwattHours: energy, sampledSeconds: sampled, awakeSeconds: awake)
        }
    }

    private struct Record: Codable {
        var counter: Counter
        var readAt: Date
        /// Watt-hours keyed by local day, "2026-12-22". About 30 bytes a day, so never trimmed.
        var days: [String: Double]
    }

    /// Looks for the counter, not its value: it can still be zero right after boot.
    static let isSupported = readTelemetry()?["AccumulatedWallEnergyEstimate"] != nil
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
        let recordingSince = days.first { Self.key(for: $0.date) == recorded.keys.min() }?.date
        let bootHours = max(now.timeIntervalSince(Self.bootTime()), 1) / 3600
        let bootAverage = counter.wattHours / bootHours
        // The first recorded day and today are partial.
        let fullDays = days.dropLast().compactMap(\.wattHours).dropFirst(recordingSince == nil ? 0 : 1)
        let recordedHours = Double(fullDays.count * 24)
        let average = recordedHours > bootHours ? fullDays.reduce(0, +) / recordedHours : bootAverage
        return Sample(
            days: days,
            recordingSince: recordingSince,
            watts: watts,
            bootWattHours: counter.wattHours,
            bootAverageWatts: bootAverage,
            averageWatts: max(recordedHours, bootHours) < 24 ? nil : average,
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
        let baseline = rebooted ? .zero : previous.counter
        guard let used = counter.since(baseline) else {
            save(Record(counter: counter, readAt: now, days: previous.days))
            return
        }
        // The driver publishes about once a minute; wait for a window with good reads.
        guard used.sampledSeconds > 0 else { return }
        // A window that covers time with the app closed says nothing about now.
        watts = used.awakeSeconds < 300 ? used.averageWatts : nil

        var days = previous.days
        for part in Self.split(used.wattHours, from: rebooted ? boot : previous.readAt, to: now, calendar: .current) {
            days[Self.key(for: part.day), default: 0] += part.wattHours
        }
        // Right after waking, the driver's seconds don't include the sleep yet, so
        // awake time drops. Lowering the baseline would bill the sleep as awake.
        var next = counter
        next.awakeSeconds = max(counter.awakeSeconds, baseline.awakeSeconds)
        save(Record(counter: next, readAt: now, days: days))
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

    private static func readTelemetry() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        guard property("BatteryInstalled") as? Bool == false else { return nil }
        return property("PowerTelemetryData") as? [String: Any]
    }

    private static func readCounter() -> Counter? {
        guard let telemetry = readTelemetry(),
              let energy = telemetry["AccumulatedWallEnergyEstimate"] as? UInt64,
              let sampled = telemetry["SystemPowerInAccumulatorCount"] as? UInt64,
              let elapsed = telemetry["SystemLoadAccumulatorCount"] as? UInt64,
              energy > 0, sampled > 0, elapsed > 0
        else { return nil }
        // The driver's seconds include sleep, when the Mac draws next to nothing.
        let uptime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let asleep = (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - uptime) / 1_000_000_000
        return Counter(microwattHours: energy, sampledSeconds: sampled, awakeSeconds: elapsed > asleep ? elapsed - asleep : 0)
    }
}
