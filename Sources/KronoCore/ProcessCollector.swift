import Darwin
import Foundation

public final class ProcessCollector: @unchecked Sendable {
    private struct ProcessKey: Hashable {
        let pid: Int32
        let startSec: Int64
    }

    private struct PreviousSample {
        let cpuNanos: UInt64
        let diskReadBytes: UInt64
        let diskWriteBytes: UInt64
        let timestamp: TimeInterval
    }

    private struct CachedIdentity {
        let path: String
        let displayName: String
    }

    private var previousSamples: [ProcessKey: PreviousSample] = [:]
    private var identityCache: [ProcessKey: CachedIdentity] = [:]
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(info.numer > 0 ? info.numer : 1)
        self.timebaseDenom = UInt64(info.denom > 0 ? info.denom : 1)
    }

    public func resetDeltas() {
        previousSamples.removeAll(keepingCapacity: true)
    }

    public func sample(now: Date = Date()) -> [ProcessSample] {
        let nowEpoch = now.timeIntervalSince1970
        let pids = Self.listAllPids()
        var results: [ProcessSample] = []
        results.reserveCapacity(pids.count)

        var nextPrevious: [ProcessKey: PreviousSample] = [:]
        nextPrevious.reserveCapacity(pids.count)
        var aliveKeys = Set<ProcessKey>(minimumCapacity: pids.count)

        for pid in pids where pid > 0 {
            var bsdInfo = proc_bsdinfo()
            let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
            let gotBsd = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize)
            guard gotBsd == bsdSize else { continue }

            let startSec = Int64(bsdInfo.pbi_start_tvsec)
            let startTime = TimeInterval(bsdInfo.pbi_start_tvsec) + TimeInterval(bsdInfo.pbi_start_tvusec) / 1_000_000.0
            let key = ProcessKey(pid: pid, startSec: startSec)
            aliveKeys.insert(key)

            let path: String
            let displayName: String
            if let cached = identityCache[key] {
                path = cached.path
                displayName = cached.displayName
            } else {
                let resolved = Self.resolvePath(pid: pid)
                let bsdName = Self.extractName(from: bsdInfo)
                let resolvedName: String
                if !resolved.isEmpty {
                    let base = resolved.split(separator: "/").last.map(String.init) ?? ""
                    resolvedName = base.isEmpty ? bsdName : base
                } else {
                    resolvedName = bsdName
                }
                identityCache[key] = CachedIdentity(path: resolved, displayName: resolvedName)
                path = resolved
                displayName = resolvedName
            }

            var cpuNanos: UInt64 = 0
            var memoryBytes: UInt64 = 0
            var diskReadTotal: UInt64 = 0
            var diskWriteTotal: UInt64 = 0
            var threadCount: Int32 = 0
            var metricsAccessible = false

            var rusage = rusage_info_v4()
            let rusageResult: Int32 = withUnsafeMutableBytes(of: &rusage) { rawBuf in
                guard let base = rawBuf.baseAddress else { return -1 }
                return proc_pid_rusage(
                    pid,
                    RUSAGE_INFO_V4,
                    base.assumingMemoryBound(to: rusage_info_t?.self)
                )
            }

            if rusageResult == 0 {
                metricsAccessible = true
                let totalTicks = rusage.ri_user_time &+ rusage.ri_system_time
                cpuNanos = ticksToNanos(totalTicks)
                memoryBytes = rusage.ri_phys_footprint > 0 ? rusage.ri_phys_footprint : rusage.ri_resident_size
                diskReadTotal = rusage.ri_diskio_bytesread
                diskWriteTotal = rusage.ri_diskio_byteswritten
            } else {
                var taskInfo = proc_taskinfo()
                let taskSize = Int32(MemoryLayout<proc_taskinfo>.stride)
                if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskSize) == taskSize {
                    threadCount = taskInfo.pti_threadnum
                    metricsAccessible = true
                    let totalTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
                    cpuNanos = ticksToNanos(totalTicks)
                    memoryBytes = taskInfo.pti_resident_size
                }
            }

            var cpuPercent = 0.0
            var diskReadRate = 0.0
            var diskWriteRate = 0.0

            if metricsAccessible {
                if let prev = previousSamples[key] {
                    let dt = nowEpoch - prev.timestamp
                    if dt > 0.05 {
                        if cpuNanos >= prev.cpuNanos {
                            let deltaNanos = Double(cpuNanos - prev.cpuNanos)
                            cpuPercent = (deltaNanos / (dt * 1_000_000_000.0)) * 100.0
                        }
                        if diskReadTotal >= prev.diskReadBytes {
                            diskReadRate = Double(diskReadTotal - prev.diskReadBytes) / dt
                        }
                        if diskWriteTotal >= prev.diskWriteBytes {
                            diskWriteRate = Double(diskWriteTotal - prev.diskWriteBytes) / dt
                        }
                    }
                }
                nextPrevious[key] = PreviousSample(
                    cpuNanos: cpuNanos,
                    diskReadBytes: diskReadTotal,
                    diskWriteBytes: diskWriteTotal,
                    timestamp: nowEpoch
                )
            }

            results.append(ProcessSample(
                pid: pid,
                ppid: Int32(bsdInfo.pbi_ppid),
                uid: bsdInfo.pbi_uid,
                name: displayName,
                executablePath: path,
                cpuPercent: cpuPercent,
                memoryBytes: memoryBytes,
                diskReadBytesPerSec: diskReadRate,
                diskWriteBytesPerSec: diskWriteRate,
                threadCount: threadCount,
                startTime: startTime,
                metricsAccessible: metricsAccessible
            ))
        }

        previousSamples = nextPrevious
        if identityCache.count > aliveKeys.count + 200 {
            identityCache = identityCache.filter { aliveKeys.contains($0.key) }
        }

        return results
    }

    public static func buildTree(from processes: [ProcessSample]) -> [ProcessTreeNode] {
        let byPid = Dictionary(uniqueKeysWithValues: processes.map { ($0.pid, $0) })
        var childrenByParent: [Int32: [ProcessSample]] = [:]
        var roots: [ProcessSample] = []

        for proc in processes {
            if proc.ppid == 0 || proc.ppid == proc.pid || byPid[proc.ppid] == nil {
                roots.append(proc)
            } else {
                childrenByParent[proc.ppid, default: []].append(proc)
            }
        }

        let sortRule: (ProcessSample, ProcessSample) -> Bool = { lhs, rhs in
            if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
            if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
            return lhs.pid < rhs.pid
        }
        roots.sort(by: sortRule)

        var output: [ProcessTreeNode] = []
        output.reserveCapacity(processes.count)
        var visited = Set<Int32>()

        func walk(_ proc: ProcessSample, depth: Int) {
            guard visited.insert(proc.pid).inserted else { return }
            let children = (childrenByParent[proc.pid] ?? []).sorted(by: sortRule)
            output.append(ProcessTreeNode(process: proc, depth: depth, childCount: children.count))
            for child in children {
                walk(child, depth: depth + 1)
            }
        }

        for root in roots {
            walk(root, depth: 0)
        }
        return output
    }

    @discardableResult
    public static func terminate(pid: Int32, force: Bool) -> Int32 {
        kill(pid, force ? SIGKILL : SIGTERM)
    }

    public static func listAllPids() -> [pid_t] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }
        let capacity = Int(estimated) + 128
        var pids = [pid_t](repeating: 0, count: capacity)
        let byteSize = Int32(capacity * MemoryLayout<pid_t>.stride)
        let actualCount = proc_listallpids(&pids, byteSize)
        guard actualCount > 0 else { return [] }
        return Array(pids.prefix(Int(actualCount)))
    }

    public static func resolvePath(pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        let bytes = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func extractName(from bsdInfo: proc_bsdinfo) -> String {
        let name = withUnsafeBytes(of: bsdInfo.pbi_name) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        if !name.isEmpty { return name }
        return withUnsafeBytes(of: bsdInfo.pbi_comm) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    private func ticksToNanos(_ ticks: UInt64) -> UInt64 {
        if timebaseNumer == timebaseDenom { return ticks }
        let (high, low) = ticks.multipliedFullWidth(by: timebaseNumer)
        if high == 0 {
            return low / timebaseDenom
        }
        return (ticks / timebaseDenom) &* timebaseNumer
    }
}
