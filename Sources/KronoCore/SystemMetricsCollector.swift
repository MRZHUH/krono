import Darwin
import Foundation
import IOKit
import IOKit.ps

public final class SystemMetricsCollector: @unchecked Sendable {
    private struct CoreTicks {
        let user: UInt32
        let system: UInt32
        let idle: UInt32
        let nice: UInt32
    }

    private struct DiskTotals {
        let readBytes: UInt64
        let writeBytes: UInt64
        let readOps: UInt64
        let writeOps: UInt64
        let timestamp: TimeInterval
    }

    private struct NetTotals {
        let rxBytes: UInt64
        let txBytes: UInt64
        let timestamp: TimeInterval
    }

    private var previousCoreTicks: [CoreTicks] = []
    private var previousDiskTotals: DiskTotals?
    private var previousNetTotals: NetTotals?
    private var previousSelfCpuNanos: UInt64?
    private var previousSelfTimestamp: TimeInterval?
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64
    private let totalMemoryBytes: UInt64
    private let vmPageSize: UInt64
    public let cpuBrandString: String
    public let logicalCoreCount: Int

    public init() {
        var tbInfo = mach_timebase_info_data_t()
        mach_timebase_info(&tbInfo)
        self.timebaseNumer = UInt64(tbInfo.numer > 0 ? tbInfo.numer : 1)
        self.timebaseDenom = UInt64(tbInfo.denom > 0 ? tbInfo.denom : 1)

        var memSize: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &memSize, &size, nil, 0)
        self.totalMemoryBytes = memSize

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        self.vmPageSize = UInt64(pageSize > 0 ? pageSize : 4096)

        self.cpuBrandString = Self.readSysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        self.logicalCoreCount = ProcessInfo.processInfo.processorCount
    }

    public func resetDeltas() {
        previousCoreTicks = []
        previousDiskTotals = nil
        previousNetTotals = nil
        previousSelfCpuNanos = nil
        previousSelfTimestamp = nil
    }

    public func sampleSelf(now: Date = Date(), sampleDurationMs: Double = 0) -> SelfMetrics {
        let pid = getpid()
        let nowEpoch = now.timeIntervalSince1970
        var rusage = rusage_info_v4()
        let result: Int32 = withUnsafeMutableBytes(of: &rusage) { rawBuf in
            guard let base = rawBuf.baseAddress else { return -1 }
            return proc_pid_rusage(
                pid,
                RUSAGE_INFO_V4,
                base.assumingMemoryBound(to: rusage_info_t?.self)
            )
        }
        guard result == 0 else {
            return SelfMetrics(
                pid: pid,
                cpuPercent: 0,
                memoryBytes: 0,
                residentBytes: 0,
                sampleDurationMs: sampleDurationMs
            )
        }

        let totalTicks = rusage.ri_user_time &+ rusage.ri_system_time
        let cpuNanos: UInt64
        if timebaseNumer == timebaseDenom {
            cpuNanos = totalTicks
        } else {
            let (high, low) = totalTicks.multipliedFullWidth(by: timebaseNumer)
            cpuNanos = high == 0 ? (low / timebaseDenom) : ((totalTicks / timebaseDenom) &* timebaseNumer)
        }

        var cpuPct = 0.0
        if let prevNanos = previousSelfCpuNanos, let prevTs = previousSelfTimestamp {
            let dt = nowEpoch - prevTs
            if dt > 0.05 && cpuNanos >= prevNanos {
                cpuPct = (Double(cpuNanos - prevNanos) / (dt * 1_000_000_000.0)) * 100.0
            }
        }
        previousSelfCpuNanos = cpuNanos
        previousSelfTimestamp = nowEpoch

        let footprint = rusage.ri_phys_footprint > 0 ? rusage.ri_phys_footprint : rusage.ri_resident_size
        return SelfMetrics(
            pid: pid,
            cpuPercent: cpuPct,
            memoryBytes: footprint,
            residentBytes: rusage.ri_resident_size,
            sampleDurationMs: sampleDurationMs
        )
    }

    public func sample(now: Date = Date()) -> SystemSnapshot {
        let cpu = sampleCPU()
        let memory = sampleMemory()
        let disk = sampleDisk(now: now.timeIntervalSince1970)
        let network = sampleNetwork(now: now.timeIntervalSince1970)
        let gpu = sampleGPU()
        let thermal = sampleThermal()
        let load = sampleLoadAverage()
        let battery = sampleBattery()

        return SystemSnapshot(
            timestamp: now,
            cpuTotal: cpu.total,
            cpuUser: cpu.user,
            cpuSystem: cpu.system,
            perCoreUsage: cpu.perCore,
            memory: memory,
            disk: disk,
            network: network,
            gpu: gpu,
            thermal: thermal,
            loadAvg: load,
            battery: battery
        )
    }

    private func sampleCPU() -> (total: Double, user: Double, system: Double, perCore: [Double]) {
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfo,
            &numCpuInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo else {
            return (0, 0, 0, [])
        }
        defer {
            let byteCount = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), byteCount)
        }

        let coreCount = Int(cpuCount)
        var currentTicks: [CoreTicks] = []
        currentTicks.reserveCapacity(coreCount)

        for core in 0..<coreCount {
            let base = core * Int(CPU_STATE_MAX)
            currentTicks.append(CoreTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            ))
        }

        defer { previousCoreTicks = currentTicks }

        guard previousCoreTicks.count == currentTicks.count else {
            return (0, 0, 0, Array(repeating: 0, count: coreCount))
        }

        var totalUser: UInt64 = 0
        var totalSys: UInt64 = 0
        var totalIdle: UInt64 = 0
        var perCore: [Double] = []
        perCore.reserveCapacity(coreCount)

        for idx in 0..<coreCount {
            let prev = previousCoreTicks[idx]
            let curr = currentTicks[idx]
            let dUser = UInt64(curr.user &- prev.user) + UInt64(curr.nice &- prev.nice)
            let dSys = UInt64(curr.system &- prev.system)
            let dIdle = UInt64(curr.idle &- prev.idle)
            let coreTotal = dUser + dSys + dIdle

            totalUser += dUser
            totalSys += dSys
            totalIdle += dIdle

            if coreTotal > 0 {
                perCore.append(min(100.0, Double(dUser + dSys) / Double(coreTotal) * 100.0))
            } else {
                perCore.append(0)
            }
        }

        let grandTotal = totalUser + totalSys + totalIdle
        guard grandTotal > 0 else {
            return (0, 0, 0, perCore)
        }
        let userPct = Double(totalUser) / Double(grandTotal) * 100.0
        let sysPct = Double(totalSys) / Double(grandTotal) * 100.0
        let totalPct = min(100.0, userPct + sysPct)
        return (totalPct, userPct, sysPct, perCore)
    }

    private func sampleMemory() -> MemoryInfo {
        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        var activeBytes: UInt64 = 0
        var wiredBytes: UInt64 = 0
        var compressedBytes: UInt64 = 0
        var cachedBytes: UInt64 = 0
        var usedBytes: UInt64 = 0

        if kr == KERN_SUCCESS {
            let internalPages = UInt64(vmStats.internal_page_count)
            let purgeablePages = UInt64(vmStats.purgeable_count)
            let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0
            let wiredPages = UInt64(vmStats.wire_count)
            let compressedPages = UInt64(vmStats.compressor_page_count)
            let externalPages = UInt64(vmStats.external_page_count)

            activeBytes = appPages * vmPageSize
            wiredBytes = wiredPages * vmPageSize
            compressedBytes = compressedPages * vmPageSize
            cachedBytes = (externalPages + purgeablePages) * vmPageSize
            usedBytes = min(totalMemoryBytes, activeBytes + wiredBytes + compressedBytes)
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        var swapUsed: UInt64 = 0
        var swapTotal: UInt64 = 0
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            swapUsed = swap.xsu_used
            swapTotal = swap.xsu_total
        }

        var pressureRaw: Int32 = 0
        var pressureSize = MemoryLayout<Int32>.size
        var pressure = MemoryPressureLevel.unknown
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureRaw, &pressureSize, nil, 0) == 0 {
            pressure = MemoryPressureLevel(rawValue: Int(pressureRaw)) ?? .unknown
        }

        return MemoryInfo(
            totalBytes: totalMemoryBytes,
            usedBytes: usedBytes,
            activeBytes: activeBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            cachedBytes: cachedBytes,
            swapUsedBytes: swapUsed,
            swapTotalBytes: swapTotal,
            pressure: pressure
        )
    }

    private func sampleDisk(now: TimeInterval) -> DiskIOInfo {
        var totalReadBytes: UInt64 = 0
        var totalWriteBytes: UInt64 = 0
        var totalReadOps: UInt64 = 0
        var totalWriteOps: UInt64 = 0

        var iterator: io_iterator_t = 0
        if let matching = IOServiceMatching("IOBlockStorageDriver"),
           IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            var entry = IOIteratorNext(iterator)
            while entry != 0 {
                defer {
                    IOObjectRelease(entry)
                    entry = IOIteratorNext(iterator)
                }
                var propertiesRef: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(entry, &propertiesRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                   let dict = propertiesRef?.takeRetainedValue() as? [String: Any],
                   let stats = dict["Statistics"] as? [String: Any] {
                    totalReadBytes &+= (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                    totalWriteBytes &+= (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
                    totalReadOps &+= (stats["Operations (Read)"] as? NSNumber)?.uint64Value ?? 0
                    totalWriteOps &+= (stats["Operations (Write)"] as? NSNumber)?.uint64Value ?? 0
                }
            }
        }

        let current = DiskTotals(
            readBytes: totalReadBytes,
            writeBytes: totalWriteBytes,
            readOps: totalReadOps,
            writeOps: totalWriteOps,
            timestamp: now
        )
        var readBps = 0.0
        var writeBps = 0.0
        var readOps = 0.0
        var writeOps = 0.0

        if let prev = previousDiskTotals {
            let dt = now - prev.timestamp
            if dt > 0.05 {
                if current.readBytes >= prev.readBytes {
                    readBps = Double(current.readBytes - prev.readBytes) / dt
                }
                if current.writeBytes >= prev.writeBytes {
                    writeBps = Double(current.writeBytes - prev.writeBytes) / dt
                }
                if current.readOps >= prev.readOps {
                    readOps = Double(current.readOps - prev.readOps) / dt
                }
                if current.writeOps >= prev.writeOps {
                    writeOps = Double(current.writeOps - prev.writeOps) / dt
                }
            }
        }
        previousDiskTotals = current

        let rootURL = URL(fileURLWithPath: "/")
        let capacityValues = try? rootURL.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ])
        var volTotal = UInt64(max(0, capacityValues?.volumeTotalCapacity ?? 0))
        var volAvail: UInt64 = 0
        if let important = capacityValues?.volumeAvailableCapacityForImportantUsage, important > 0 {
            volAvail = UInt64(important)
        } else if let plain = capacityValues?.volumeAvailableCapacity, plain > 0 {
            volAvail = UInt64(plain)
        }
        var strictAvail = UInt64(max(0, capacityValues?.volumeAvailableCapacity ?? 0))
        if volTotal == 0 || volAvail == 0 {
            var fs = statfs()
            if statfs("/", &fs) == 0 {
                let blockSize = UInt64(fs.f_bsize)
                if volTotal == 0 {
                    volTotal = UInt64(fs.f_blocks) * blockSize
                }
                let fsAvail = UInt64(fs.f_bavail) * blockSize
                if volAvail == 0 {
                    volAvail = fsAvail
                }
                if strictAvail == 0 {
                    strictAvail = fsAvail
                }
            }
        }
        let purgeable = volAvail > strictAvail ? (volAvail - strictAvail) : 0

        return DiskIOInfo(
            readBytesPerSec: readBps,
            writeBytesPerSec: writeBps,
            readOpsPerSec: readOps,
            writeOpsPerSec: writeOps,
            rootVolumeTotalBytes: volTotal,
            rootVolumeAvailableBytes: volAvail,
            rootVolumePurgeableBytes: purgeable
        )
    }

    private func sampleNetwork(now: TimeInterval) -> NetworkIOInfo {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        var rxTotal: UInt64 = 0
        var txTotal: UInt64 = 0

        if getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr {
            defer { freeifaddrs(first) }
            var cursor: UnsafeMutablePointer<ifaddrs>? = first
            while let curr = cursor {
                let flags = curr.pointee.ifa_flags
                let isUp = (flags & UInt32(IFF_UP)) != 0
                let isLoopback = (flags & UInt32(IFF_LOOPBACK)) != 0
                if isUp, !isLoopback,
                   let addr = curr.pointee.ifa_addr,
                   addr.pointee.sa_family == UInt8(AF_LINK),
                   let data = curr.pointee.ifa_data {
                    let ifData = data.assumingMemoryBound(to: if_data.self).pointee
                    rxTotal &+= UInt64(ifData.ifi_ibytes)
                    txTotal &+= UInt64(ifData.ifi_obytes)
                }
                cursor = curr.pointee.ifa_next
            }
        }

        let current = NetTotals(rxBytes: rxTotal, txBytes: txTotal, timestamp: now)
        var rxBps = 0.0
        var txBps = 0.0
        if let prev = previousNetTotals {
            let dt = now - prev.timestamp
            if dt > 0.05 {
                if current.rxBytes >= prev.rxBytes {
                    rxBps = Double(current.rxBytes - prev.rxBytes) / dt
                }
                if current.txBytes >= prev.txBytes {
                    txBps = Double(current.txBytes - prev.txBytes) / dt
                }
            }
        }
        previousNetTotals = current

        return NetworkIOInfo(rxBytesPerSec: rxBps, txBytesPerSec: txBps)
    }

    private func sampleGPU() -> GPUInfo {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return GPUInfo(
                model: "不可用",
                deviceUtilization: 0,
                rendererUtilization: 0,
                tilerUtilization: 0,
                inUseMemoryBytes: 0,
                available: false
            )
        }
        defer { IOObjectRelease(iterator) }

        var bestModel = "Apple GPU"
        var deviceUtil = 0.0
        var rendererUtil = 0.0
        var tilerUtil = 0.0
        var inUseMem: UInt64 = 0
        var found = false

        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            var propertiesRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &propertiesRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propertiesRef?.takeRetainedValue() as? [String: Any] else {
                continue
            }
            if let model = dict["model"] as? String, !model.isEmpty {
                bestModel = model
            }
            if let perf = dict["PerformanceStatistics"] as? [String: Any] {
                let dev = (perf["Device Utilization %"] as? NSNumber)?.doubleValue ?? 0
                let rend = (perf["Renderer Utilization %"] as? NSNumber)?.doubleValue ?? 0
                let tiler = (perf["Tiler Utilization %"] as? NSNumber)?.doubleValue ?? 0
                let mem = (perf["In use system memory"] as? NSNumber)?.uint64Value ?? 0
                deviceUtil = max(deviceUtil, dev)
                rendererUtil = max(rendererUtil, rend)
                tilerUtil = max(tilerUtil, tiler)
                inUseMem = max(inUseMem, mem)
                found = true
            }
        }

        return GPUInfo(
            model: bestModel,
            deviceUtilization: min(100.0, max(0, deviceUtil)),
            rendererUtilization: min(100.0, max(0, rendererUtil)),
            tilerUtilization: min(100.0, max(0, tilerUtil)),
            inUseMemoryBytes: inUseMem,
            available: found
        )
    }

    private func sampleThermal() -> ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    private func sampleLoadAverage() -> (Double, Double, Double) {
        var loads: [Double] = [0, 0, 0]
        if getloadavg(&loads, 3) == 3 {
            return (loads[0], loads[1], loads[2])
        }
        return (0, 0, 0)
    }

    private func sampleBattery() -> BatteryInfo {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return BatteryInfo(present: false, percent: 0, isCharging: false)
        }
        for source in list {
            if let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
               let current = desc[kIOPSCurrentCapacityKey] as? Int,
               let maxCap = desc[kIOPSMaxCapacityKey] as? Int,
               maxCap > 0 {
                let pct = min(100, max(0, Int(round(Double(current) / Double(maxCap) * 100.0))))
                let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
                return BatteryInfo(present: true, percent: pct, isCharging: charging)
            }
        }
        return BatteryInfo(present: false, percent: 0, isCharging: false)
    }

    private static func readSysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
