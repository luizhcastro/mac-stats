import Foundation
import Darwin
import IOKit

enum CoreCluster: UInt8, Sendable {
    /// The fastest cores, the slower ones, and chips that have a single kind.
    case performance, efficiency, unified

    /// Apple's own name: an M5 Pro has "Super" and "Performance" cores.
    var label: String {
        switch self {
        case .performance: return Self.fastName
        case .efficiency: return Self.slowName
        case .unified: return "Cores"
        }
    }

    private static let fastName = CPUMonitor.sysctlString("hw.perflevel0.name") ?? "Performance"
    private static let slowName = CPUMonitor.sysctlString("hw.perflevel1.name") ?? "Efficiency"
}

struct CoreUsage: Sendable {
    var coreId: Int
    var usage: Double
    var cluster: CoreCluster
}

struct LoadAverage: Sendable {
    var one: Double
    var five: Double
    var fifteen: Double
    static let zero = LoadAverage(one: 0, five: 0, fifteen: 0)
}

final class CPUMonitor {
    struct Sample: Sendable {
        var usage: Double
        var user: Double
        var system: Double
        var idle: Double
        var cores: [CoreUsage]
        var loadAverage: LoadAverage
        var frequencyMHz: Int?

        static let empty = Sample(
            usage: 0, user: 0, system: 0, idle: 0,
            cores: [], loadAverage: .zero, frequencyMHz: nil
        )
    }

    private let host = mach_host_self()
    private var previousLoad: host_cpu_load_info?
    private var previousCoreTicks: [(user: UInt32, sys: UInt32, idle: UInt32, nice: UInt32)] = []
    private let coreClusters: [CoreCluster]
    private let nominalFrequencyMHz: Int?

    init() {
        var logical: Int32 = 0
        var lsize = MemoryLayout<Int32>.size
        sysctlbyname("hw.logicalcpu", &logical, &lsize, nil, 0)
        let total = Int(max(logical, 1))

        coreClusters = Self.clusters(count: total)

        var freq: UInt64 = 0
        var fsize = MemoryLayout<UInt64>.size
        if sysctlbyname("hw.cpufrequency", &freq, &fsize, nil, 0) == 0 && freq > 0 {
            self.nominalFrequencyMHz = Int(freq / 1_000_000)
        } else {
            self.nominalFrequencyMHz = nil
        }
    }

    /// "Apple M5 Pro".
    static let brand = sysctlString("machdep.cpu.brand_string")

    /// "M5 Pro". nil on Intel, whose brand string is a whole sentence.
    static let chipName = brand.flatMap {
        $0.hasPrefix("Apple ") ? String($0.dropFirst(6)) : nil
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Reads each core's kind from the device tree, because the numbering
    /// doesn't put the fast cores first: on an M5 Pro they are the last five.
    private static func clusters(count: Int) -> [CoreCluster] {
        let unified = [CoreCluster](repeating: .unified, count: count)
        var fastCount: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.logicalcpu", &fastCount, &size, nil, 0) == 0, fastCount < count else { return unified }

        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != 0 else { return unified }
        defer { IOObjectRelease(cpus) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &iterator) == KERN_SUCCESS else { return unified }
        defer { IOObjectRelease(iterator) }

        var clusters = unified
        while case let cpu = IOIteratorNext(iterator), cpu != 0 {
            defer { IOObjectRelease(cpu) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(cpu, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let id = property("logical-cpu-id") as? Int, clusters.indices.contains(id),
                  let type = property("cluster-type") as? Data else { continue }
            clusters[id] = type.first == UInt8(ascii: "P") ? .performance : .efficiency
        }
        return clusters.filter { $0 == .performance }.count == Int(fastCount) ? clusters : unified
    }

    func sample(includeCores: Bool = true) -> Sample {
        let aggregate = sampleAggregate()
        let cores = includeCores ? sampleCores() : []

        // Stack buffer: this runs every tick in the always-on tier.
        let load = withUnsafeTemporaryAllocation(of: Double.self, capacity: 3) { loads in
            getloadavg(loads.baseAddress, 3) == 3
                ? LoadAverage(one: loads[0], five: loads[1], fifteen: loads[2])
                : LoadAverage.zero
        }

        return Sample(
            usage: aggregate.usage,
            user: aggregate.user,
            system: aggregate.system,
            idle: aggregate.idle,
            cores: cores,
            loadAverage: load,
            frequencyMHz: nominalFrequencyMHz
        )
    }

    private func sampleAggregate() -> (usage: Double, user: Double, system: Double, idle: Double) {
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        var load = host_cpu_load_info()
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0, 0, 0) }
        defer { previousLoad = load }
        guard let prev = previousLoad else { return (0, 0, 0, 0) }

        let user = Double(load.cpu_ticks.0 &- prev.cpu_ticks.0)
        let sys = Double(load.cpu_ticks.1 &- prev.cpu_ticks.1)
        let idle = Double(load.cpu_ticks.2 &- prev.cpu_ticks.2)
        let nice = Double(load.cpu_ticks.3 &- prev.cpu_ticks.3)
        let total = user + sys + idle + nice
        guard total > 0 else { return (0, 0, 0, 0) }
        return (
            (user + sys + nice) / total * 100,
            (user + nice) / total * 100,
            sys / total * 100,
            idle / total * 100
        )
    }

    private func sampleCores() -> [CoreUsage] {
        var processorCount: natural_t = 0
        var infoCount: mach_msg_type_number_t = 0
        var info: processor_info_array_t? = nil
        let kr = host_processor_info(
            host,
            PROCESSOR_CPU_LOAD_INFO,
            &processorCount,
            &info,
            &infoCount
        )
        guard kr == KERN_SUCCESS, let info, processorCount > 0 else { return [] }
        defer {
            let bytes = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), bytes)
        }

        let count = Int(processorCount)
        if previousCoreTicks.count != count {
            previousCoreTicks = Array(repeating: (0, 0, 0, 0), count: count)
        }
        let needsBaseline = previousCoreTicks.allSatisfy { $0.user == 0 && $0.sys == 0 && $0.idle == 0 && $0.nice == 0 }

        var cores: [CoreUsage] = []
        cores.reserveCapacity(count)
        let buf = info.withMemoryRebound(to: processor_cpu_load_info_data_t.self, capacity: count) { ptr in
            UnsafeBufferPointer(start: ptr, count: count)
        }
        for i in 0..<count {
            let cur = buf[i]
            let user = cur.cpu_ticks.0
            let sys = cur.cpu_ticks.1
            let idle = cur.cpu_ticks.2
            let nice = cur.cpu_ticks.3
            let prev = previousCoreTicks[i]

            let dUser = Double(user &- prev.user)
            let dSys = Double(sys &- prev.sys)
            let dIdle = Double(idle &- prev.idle)
            let dNice = Double(nice &- prev.nice)
            let total = dUser + dSys + dIdle + dNice

            let usage: Double
            if needsBaseline || total <= 0 {
                usage = 0
            } else {
                usage = max(0, min(100, (dUser + dSys + dNice) / total * 100))
            }

            let cluster = i < coreClusters.count ? coreClusters[i] : .unified
            cores.append(CoreUsage(coreId: i, usage: usage, cluster: cluster))
            previousCoreTicks[i] = (user, sys, idle, nice)
        }
        return cores
    }
}
