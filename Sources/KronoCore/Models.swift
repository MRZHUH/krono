import Foundation

public enum MemoryPressureLevel: Int, Codable, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4
    case unknown = 0

    public var label: String {
        switch self {
        case .normal: return "正常"
        case .warning: return "偏高"
        case .critical: return "紧张"
        case .unknown: return "未知"
        }
    }
}

public enum ThermalLevel: Int, Codable, Sendable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public var label: String {
        switch self {
        case .nominal: return "正常"
        case .fair: return "微热"
        case .serious: return "较热"
        case .critical: return "过热降频"
        }
    }
}

public struct MemoryInfo: Sendable, Equatable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let activeBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let cachedBytes: UInt64
    public let swapUsedBytes: UInt64
    public let swapTotalBytes: UInt64
    public let pressure: MemoryPressureLevel

    public var usedPercent: Double {
        guard totalBytes > 0 else { return 0 }
        return (Double(usedBytes) / Double(totalBytes)) * 100.0
    }

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        activeBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        cachedBytes: UInt64,
        swapUsedBytes: UInt64,
        swapTotalBytes: UInt64,
        pressure: MemoryPressureLevel
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.activeBytes = activeBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedBytes = cachedBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.pressure = pressure
    }
}

public struct DiskIOInfo: Sendable, Equatable {
    public let readBytesPerSec: Double
    public let writeBytesPerSec: Double
    public let readOpsPerSec: Double
    public let writeOpsPerSec: Double
    public let rootVolumeTotalBytes: UInt64
    public let rootVolumeAvailableBytes: UInt64
    public let rootVolumePurgeableBytes: UInt64

    public var rootVolumeUsedBytes: UInt64 {
        rootVolumeTotalBytes > rootVolumeAvailableBytes ? rootVolumeTotalBytes - rootVolumeAvailableBytes : 0
    }

    public var rootVolumeUsedPercent: Double {
        guard rootVolumeTotalBytes > 0 else { return 0 }
        return (Double(rootVolumeUsedBytes) / Double(rootVolumeTotalBytes)) * 100.0
    }

    public init(
        readBytesPerSec: Double,
        writeBytesPerSec: Double,
        readOpsPerSec: Double,
        writeOpsPerSec: Double,
        rootVolumeTotalBytes: UInt64,
        rootVolumeAvailableBytes: UInt64,
        rootVolumePurgeableBytes: UInt64 = 0
    ) {
        self.readBytesPerSec = readBytesPerSec
        self.writeBytesPerSec = writeBytesPerSec
        self.readOpsPerSec = readOpsPerSec
        self.writeOpsPerSec = writeOpsPerSec
        self.rootVolumeTotalBytes = rootVolumeTotalBytes
        self.rootVolumeAvailableBytes = rootVolumeAvailableBytes
        self.rootVolumePurgeableBytes = rootVolumePurgeableBytes
    }
}

public struct NetworkIOInfo: Sendable, Equatable {
    public let rxBytesPerSec: Double
    public let txBytesPerSec: Double

    public init(rxBytesPerSec: Double, txBytesPerSec: Double) {
        self.rxBytesPerSec = rxBytesPerSec
        self.txBytesPerSec = txBytesPerSec
    }
}

public struct GPUInfo: Sendable, Equatable {
    public let model: String
    public let deviceUtilization: Double
    public let rendererUtilization: Double
    public let tilerUtilization: Double
    public let inUseMemoryBytes: UInt64
    public let available: Bool

    public init(
        model: String,
        deviceUtilization: Double,
        rendererUtilization: Double,
        tilerUtilization: Double,
        inUseMemoryBytes: UInt64,
        available: Bool
    ) {
        self.model = model
        self.deviceUtilization = deviceUtilization
        self.rendererUtilization = rendererUtilization
        self.tilerUtilization = tilerUtilization
        self.inUseMemoryBytes = inUseMemoryBytes
        self.available = available
    }
}

public struct BatteryInfo: Sendable, Equatable {
    public let present: Bool
    public let percent: Int
    public let isCharging: Bool

    public init(present: Bool, percent: Int, isCharging: Bool) {
        self.present = present
        self.percent = percent
        self.isCharging = isCharging
    }
}

public struct SelfMetrics: Sendable, Equatable {
    public let pid: Int32
    public let cpuPercent: Double
    public let memoryBytes: UInt64
    public let residentBytes: UInt64
    public let sampleDurationMs: Double

    public static let zero = SelfMetrics(
        pid: 0,
        cpuPercent: 0,
        memoryBytes: 0,
        residentBytes: 0,
        sampleDurationMs: 0
    )

    public init(
        pid: Int32,
        cpuPercent: Double,
        memoryBytes: UInt64,
        residentBytes: UInt64,
        sampleDurationMs: Double
    ) {
        self.pid = pid
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.residentBytes = residentBytes
        self.sampleDurationMs = sampleDurationMs
    }
}

public struct SelfOverheadSummary: Sendable, Equatable {
    public let windowHours: Int
    public let sampleCount: Int
    public let avgCpuPercent: Double
    public let maxCpuPercent: Double
    public let avgMemoryBytes: UInt64
    public let maxMemoryBytes: UInt64
    public let avgSampleDurationMs: Double
    public let databaseSizeBytes: UInt64

    public init(
        windowHours: Int,
        sampleCount: Int,
        avgCpuPercent: Double,
        maxCpuPercent: Double,
        avgMemoryBytes: UInt64,
        maxMemoryBytes: UInt64,
        avgSampleDurationMs: Double,
        databaseSizeBytes: UInt64
    ) {
        self.windowHours = windowHours
        self.sampleCount = sampleCount
        self.avgCpuPercent = avgCpuPercent
        self.maxCpuPercent = maxCpuPercent
        self.avgMemoryBytes = avgMemoryBytes
        self.maxMemoryBytes = maxMemoryBytes
        self.avgSampleDurationMs = avgSampleDurationMs
        self.databaseSizeBytes = databaseSizeBytes
    }
}

public struct SystemSnapshot: Identifiable, Sendable {
    public let id: TimeInterval
    public let timestamp: Date
    public let cpuTotal: Double
    public let cpuUser: Double
    public let cpuSystem: Double
    public let perCoreUsage: [Double]
    public let memory: MemoryInfo
    public let disk: DiskIOInfo
    public let network: NetworkIOInfo
    public let gpu: GPUInfo
    public let thermal: ThermalLevel
    public let loadAvg: (Double, Double, Double)
    public let battery: BatteryInfo
    public let selfMetrics: SelfMetrics

    public init(
        timestamp: Date,
        cpuTotal: Double,
        cpuUser: Double,
        cpuSystem: Double,
        perCoreUsage: [Double],
        memory: MemoryInfo,
        disk: DiskIOInfo,
        network: NetworkIOInfo,
        gpu: GPUInfo,
        thermal: ThermalLevel,
        loadAvg: (Double, Double, Double),
        battery: BatteryInfo,
        selfMetrics: SelfMetrics = .zero
    ) {
        self.id = timestamp.timeIntervalSince1970
        self.timestamp = timestamp
        self.cpuTotal = cpuTotal
        self.cpuUser = cpuUser
        self.cpuSystem = cpuSystem
        self.perCoreUsage = perCoreUsage
        self.memory = memory
        self.disk = disk
        self.network = network
        self.gpu = gpu
        self.thermal = thermal
        self.loadAvg = loadAvg
        self.battery = battery
        self.selfMetrics = selfMetrics
    }

    public func withSelfMetrics(_ metrics: SelfMetrics) -> SystemSnapshot {
        SystemSnapshot(
            timestamp: timestamp,
            cpuTotal: cpuTotal,
            cpuUser: cpuUser,
            cpuSystem: cpuSystem,
            perCoreUsage: perCoreUsage,
            memory: memory,
            disk: disk,
            network: network,
            gpu: gpu,
            thermal: thermal,
            loadAvg: loadAvg,
            battery: battery,
            selfMetrics: metrics
        )
    }
}

public struct ProcessSample: Identifiable, Sendable, Equatable {
    public var id: String { "\(pid)-\(Int64(startTime))" }
    public let pid: Int32
    public let ppid: Int32
    public let uid: UInt32
    public let name: String
    public let executablePath: String
    public let cpuPercent: Double
    public let memoryBytes: UInt64
    public let diskReadBytesPerSec: Double
    public let diskWriteBytesPerSec: Double
    public let threadCount: Int32
    public let startTime: TimeInterval
    public let metricsAccessible: Bool

    public init(
        pid: Int32,
        ppid: Int32,
        uid: UInt32,
        name: String,
        executablePath: String,
        cpuPercent: Double,
        memoryBytes: UInt64,
        diskReadBytesPerSec: Double,
        diskWriteBytesPerSec: Double,
        threadCount: Int32,
        startTime: TimeInterval,
        metricsAccessible: Bool
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.executablePath = executablePath
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.diskReadBytesPerSec = diskReadBytesPerSec
        self.diskWriteBytesPerSec = diskWriteBytesPerSec
        self.threadCount = threadCount
        self.startTime = startTime
        self.metricsAccessible = metricsAccessible
    }
}

public struct ProcessTreeNode: Identifiable, Sendable {
    public var id: String { process.id }
    public let process: ProcessSample
    public let depth: Int
    public let childCount: Int
}

public enum HistoryMetric: String, CaseIterable, Identifiable, Sendable {
    case cpu = "CPU"
    case memory = "内存"
    case disk = "磁盘 I/O"
    case diskSpace = "磁盘空间"
    case network = "网络"
    case gpu = "GPU"
    case selfOverhead = "自身开销"

    public var id: String { rawValue }
}

public enum HistoryRange: String, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes = "15 分钟"
    case oneHour = "1 小时"
    case sixHours = "6 小时"
    case twentyFourHours = "24 小时"
    case sevenDays = "7 天"
    case thirtyDays = "30 天"

    public var id: String { rawValue }

    public var durationSeconds: TimeInterval {
        switch self {
        case .fifteenMinutes: return 15 * 60
        case .oneHour: return 60 * 60
        case .sixHours: return 6 * 60 * 60
        case .twentyFourHours: return 24 * 60 * 60
        case .sevenDays: return 7 * 24 * 60 * 60
        case .thirtyDays: return 30 * 24 * 60 * 60
        }
    }

    public var selectionWindowSeconds: TimeInterval {
        switch self {
        case .fifteenMinutes: return 15
        case .oneHour: return 30
        case .sixHours: return 90
        case .twentyFourHours: return 180
        case .sevenDays: return 600
        case .thirtyDays: return 1800
        }
    }

    public var useRollupTable: Bool {
        switch self {
        case .fifteenMinutes, .oneHour, .sixHours:
            return false
        case .twentyFourHours, .sevenDays, .thirtyDays:
            return true
        }
    }
}

public struct HistoryPoint: Identifiable, Sendable {
    public let id: Int64
    public let timestamp: Date
    public let segmentID: Int
    public let cpuAvg: Double
    public let cpuMax: Double
    public let memUsedBytes: UInt64
    public let memTotalBytes: UInt64
    public let diskReadBytesPerSec: Double
    public let diskWriteBytesPerSec: Double
    public let netRxBytesPerSec: Double
    public let netTxBytesPerSec: Double
    public let gpuAvg: Double
    public let gpuMax: Double
    public let selfCpuAvg: Double
    public let selfCpuMax: Double
    public let selfMemAvgBytes: UInt64
    public let selfMemMaxBytes: UInt64
    public let selfSampleMsAvg: Double
    public let sampleCount: Int
    public let diskFreeBytes: UInt64
    public let diskTotalBytes: UInt64

    public init(
        id: Int64,
        timestamp: Date,
        segmentID: Int,
        cpuAvg: Double,
        cpuMax: Double,
        memUsedBytes: UInt64,
        memTotalBytes: UInt64,
        diskReadBytesPerSec: Double,
        diskWriteBytesPerSec: Double,
        netRxBytesPerSec: Double,
        netTxBytesPerSec: Double,
        gpuAvg: Double,
        gpuMax: Double,
        selfCpuAvg: Double,
        selfCpuMax: Double,
        selfMemAvgBytes: UInt64,
        selfMemMaxBytes: UInt64,
        selfSampleMsAvg: Double,
        sampleCount: Int,
        diskFreeBytes: UInt64 = 0,
        diskTotalBytes: UInt64 = 0
    ) {
        self.id = id
        self.timestamp = timestamp
        self.segmentID = segmentID
        self.cpuAvg = cpuAvg
        self.cpuMax = cpuMax
        self.memUsedBytes = memUsedBytes
        self.memTotalBytes = memTotalBytes
        self.diskReadBytesPerSec = diskReadBytesPerSec
        self.diskWriteBytesPerSec = diskWriteBytesPerSec
        self.netRxBytesPerSec = netRxBytesPerSec
        self.netTxBytesPerSec = netTxBytesPerSec
        self.gpuAvg = gpuAvg
        self.gpuMax = gpuMax
        self.selfCpuAvg = selfCpuAvg
        self.selfCpuMax = selfCpuMax
        self.selfMemAvgBytes = selfMemAvgBytes
        self.selfMemMaxBytes = selfMemMaxBytes
        self.selfSampleMsAvg = selfSampleMsAvg
        self.sampleCount = sampleCount
        self.diskFreeBytes = diskFreeBytes
        self.diskTotalBytes = diskTotalBytes
    }

    public var memPercent: Double {
        guard memTotalBytes > 0 else { return 0 }
        return (Double(memUsedBytes) / Double(memTotalBytes)) * 100.0
    }

    public var diskTotalBytesPerSec: Double {
        diskReadBytesPerSec + diskWriteBytesPerSec
    }

    public var diskUsedBytes: UInt64 {
        diskTotalBytes > diskFreeBytes ? diskTotalBytes - diskFreeBytes : 0
    }

    public var diskUsedPercent: Double {
        guard diskTotalBytes > 0 else { return 0 }
        return (Double(diskUsedBytes) / Double(diskTotalBytes)) * 100.0
    }

    public var diskFreeGB: Double {
        Double(diskFreeBytes) / (1024.0 * 1024.0 * 1024.0)
    }

    public var netTotalBytesPerSec: Double {
        netRxBytesPerSec + netTxBytesPerSec
    }

    public func value(for metric: HistoryMetric) -> Double {
        switch metric {
        case .cpu: return cpuAvg
        case .memory: return memPercent
        case .disk: return diskTotalBytesPerSec / (1024 * 1024)
        case .diskSpace: return diskFreeGB
        case .network: return netTotalBytesPerSec / (1024 * 1024)
        case .gpu: return gpuAvg
        case .selfOverhead: return selfCpuAvg
        }
    }
}

public struct HistoryGap: Identifiable, Sendable {
    public var id: String { "\(Int64(start.timeIntervalSince1970))-\(Int64(end.timeIntervalSince1970))" }
    public let start: Date
    public let end: Date
}

public struct HistoryQueryResult: Sendable {
    public let points: [HistoryPoint]
    public let gaps: [HistoryGap]
    public let usedRollup: Bool

    public init(points: [HistoryPoint], gaps: [HistoryGap], usedRollup: Bool) {
        self.points = points
        self.gaps = gaps
        self.usedRollup = usedRollup
    }
}

public struct HistoricalProcessSummary: Identifiable, Sendable {
    public var id: String { "\(name)-\(pid)" }
    public let name: String
    public let pid: Int32
    public let executablePath: String
    public let avgCpu: Double
    public let maxCpu: Double
    public let avgMemoryBytes: UInt64
    public let maxMemoryBytes: UInt64
    public let avgDiskReadBytesPerSec: Double
    public let avgDiskWriteBytesPerSec: Double
    public let sampleCount: Int
}

public struct HistoryDatabaseStats: Sendable {
    public let filePath: String
    public let fileSizeBytes: UInt64
    public let rawSampleCount: Int
    public let rollupBucketCount: Int
    public let earliestTimestamp: Date?
    public let latestTimestamp: Date?
}

public struct PortConnection: Identifiable, Sendable {
    public var id: String { "\(pid)-\(protocolName)-\(localAddress):\(localPort)-\(remoteAddress):\(remotePort)-\(state)" }
    public let pid: Int32
    public let processName: String
    public let protocolName: String
    public let localAddress: String
    public let localPort: UInt16
    public let remoteAddress: String
    public let remotePort: UInt16
    public let state: String
}

public struct FileHolder: Identifiable, Sendable {
    public var id: String { "\(pid)-\(fd)-\(filePath)" }
    public let pid: Int32
    public let processName: String
    public let executablePath: String
    public let filePath: String
    public let fd: Int32
}

public struct DiskHotspotItem: Identifiable, Sendable {
    public var id: String { path }
    public let label: String
    public let path: String
    public let sizeBytes: UInt64
    public let exists: Bool

    public init(label: String, path: String, sizeBytes: UInt64, exists: Bool) {
        self.label = label
        self.path = path
        self.sizeBytes = sizeBytes
        self.exists = exists
    }
}

public enum Formatters {
    public static func bytes(_ value: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var scaled = Double(value)
        var index = 0
        while scaled >= 1024 && index < units.count - 1 {
            scaled /= 1024
            index += 1
        }
        if index == 0 {
            return "\(value) B"
        }
        return String(format: "%.1f %@", scaled, units[index])
    }

    public static func bytesPerSec(_ value: Double) -> String {
        let safe = max(0, value)
        if safe < 1024 {
            return String(format: "%.0f B/s", safe)
        } else if safe < 1024 * 1024 {
            return String(format: "%.1f KB/s", safe / 1024)
        } else if safe < 1024 * 1024 * 1024 {
            return String(format: "%.2f MB/s", safe / (1024 * 1024))
        } else {
            return String(format: "%.2f GB/s", safe / (1024 * 1024 * 1024))
        }
    }

    public static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", max(0, value))
    }
}
