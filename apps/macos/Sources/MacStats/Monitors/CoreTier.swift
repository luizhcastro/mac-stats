import Foundation

/// One kind of core and the apps that kept it busy, in percent of its capacity.
/// macOS reports how long a process ran on each kind of core, but not on which
/// core, so this is as close as an app can be placed.
struct CoreTier: Sendable {
    struct App: Sendable, Equatable {
        var name: String
        var percent: Double
    }

    var cluster: CoreCluster
    var usage: Double
    var apps: [App]
    /// Time no listed process accounts for: the kernel, other users' processes
    /// and the ones that ended before a sample could see them.
    var other: Double

    /// `coreSamples` must cover the same interval as the process rates. Empty
    /// until processes have been sampled twice.
    static func tiers(
        coreSamples: [[CoreUsage]], processes: [ProcessMonitor.ProcStat], limit: Int
    ) -> [CoreTier] {
        let busy = processes.filter { $0.cpuPercent > 0 }
        guard let cores = coreSamples.last, !busy.isEmpty else { return [] }

        return [CoreCluster.performance, .efficiency, .unified].compactMap { cluster in
            let size = cores.filter { $0.cluster == cluster }.count
            guard size > 0 else { return nil }
            let samples = coreSamples.joined().filter { $0.cluster == cluster }
            let usage = samples.reduce(0) { $0 + $1.usage } / Double(samples.count)

            var byApp: [String: Double] = [:]
            for process in busy {
                let share: Double
                switch cluster {
                case .performance: share = process.fastCoreShare
                case .efficiency: share = 1 - process.fastCoreShare
                case .unified: share = 1
                }
                // cpuPercent is relative to every core, not to this kind.
                byApp[appName(process.name), default: 0] += process.cpuPercent * share * Double(cores.count) / Double(size)
            }
            let apps = byApp.map { App(name: $0.key, percent: $0.value) }
                .sorted { ($0.percent, $1.name) > ($1.percent, $0.name) }
            return CoreTier(
                cluster: cluster,
                usage: usage,
                apps: Array(apps.prefix(limit)),
                other: max(0, usage - byApp.values.reduce(0, +))
            )
        }
    }

    /// "Google Chrome Helper (Renderer)" counts as "Google Chrome".
    static func appName(_ process: String) -> String {
        guard let helper = process.range(of: " Helper"), helper.lowerBound > process.startIndex else { return process }
        return String(process[..<helper.lowerBound])
    }
}
