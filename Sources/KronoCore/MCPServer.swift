import Darwin
import Foundation

public final class MCPServer: @unchecked Sendable {
    private let databasePath: String
    private let respectUserToggle: Bool

    public init(databasePath: String, respectUserToggle: Bool = true) {
        self.databasePath = databasePath
        self.respectUserToggle = respectUserToggle
    }

    public func runStdio() {
        setvbuf(stdout, nil, _IONBF, 0)
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if let response = handleMessage(trimmed) {
                fputs(response + "\n", stdout)
                fflush(stdout)
            }
        }
    }

    public func handleMessage(_ rawLine: String) -> String? {
        guard let data = rawLine.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return encodeJSON(Self.errorResponse(id: NSNull(), code: -32700, message: "Parse error"))
        }

        let id = obj["id"]
        guard let method = obj["method"] as? String else {
            if let id {
                return encodeJSON(Self.errorResponse(id: id, code: -32600, message: "Invalid Request"))
            }
            return nil
        }

        let params = obj["params"] as? [String: Any] ?? [:]

        // Notifications have no id and expect no response.
        if id == nil {
            return nil
        }
        let reqId = id!

        switch method {
        case "initialize":
            let requestedVersion = params["protocolVersion"] as? String
            let supported = ["2024-11-05", "2025-03-26", "2025-06-18"]
            let negotiated = requestedVersion.flatMap { supported.contains($0) ? $0 : nil } ?? "2024-11-05"
            let result: [String: Any] = [
                "protocolVersion": negotiated,
                "capabilities": [
                    "tools": [
                        "listChanged": false
                    ]
                ],
                "serverInfo": [
                    "name": "krono",
                    "version": "0.3.0"
                ],
                "instructions": "Read-only macOS task manager and historical performance monitor. Use investigate_lag or query_history to diagnose past slowdowns and disk space drops, and get_self_overhead to inspect Krono's own resource footprint."
            ]
            return encodeJSON(Self.successResponse(id: reqId, result: result))

        case "ping":
            return encodeJSON(Self.successResponse(id: reqId, result: [:]))

        case "tools/list":
            return encodeJSON(Self.successResponse(id: reqId, result: ["tools": Self.toolDefinitions()]))

        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return encodeJSON(Self.errorResponse(id: reqId, code: -32602, message: "Missing tool name"))
            }
            if respectUserToggle && !Self.isMCPEnabledInDefaults() {
                return encodeJSON(Self.successResponse(id: reqId, result: Self.toolTextResult(
                    text: "MCP 只读查询已在 Krono 设置中关闭。请打开 Krono -> 设置 -> 开启“允许本地 MCP 只读查询”。",
                    isError: true
                )))
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let callResult = executeTool(name: toolName, arguments: arguments)
            return encodeJSON(Self.successResponse(id: reqId, result: callResult))

        default:
            return encodeJSON(Self.errorResponse(id: reqId, code: -32601, message: "Method not found: \(method)"))
        }
    }

    private static func isMCPEnabledInDefaults() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "krono.mcpEnabled") == nil {
            return true
        }
        return defaults.bool(forKey: "krono.mcpEnabled")
    }

    private func executeTool(name: String, arguments: [String: Any]) -> [String: Any] {
        switch name {
        case "get_system_status":
            return toolGetSystemStatus()
        case "query_history":
            return toolQueryHistory(arguments: arguments)
        case "investigate_lag":
            return toolInvestigateLag(arguments: arguments)
        case "list_processes":
            return toolListProcesses(arguments: arguments)
        case "list_ports":
            return toolListPorts(arguments: arguments)
        case "find_file_holders":
            return toolFindFileHolders(arguments: arguments)
        case "get_self_overhead":
            return toolGetSelfOverhead(arguments: arguments)
        default:
            return Self.toolTextResult(text: "Unknown tool: \(name)", isError: true)
        }
    }

    private func toolGetSystemStatus() -> [String: Any] {
        let collector = SystemMetricsCollector()
        _ = collector.sample()
        _ = collector.sampleSelf()
        Thread.sleep(forTimeInterval: 0.25)
        let snap = collector.sample()
        let selfSnap = collector.sampleSelf()

        let payload: [String: Any] = [
            "timestamp_iso": Self.isoString(snap.timestamp),
            "cpu_brand": collector.cpuBrandString,
            "logical_cores": collector.logicalCoreCount,
            "cpu": [
                "total_percent": Self.round2(snap.cpuTotal),
                "user_percent": Self.round2(snap.cpuUser),
                "system_percent": Self.round2(snap.cpuSystem)
            ],
            "memory": [
                "used_bytes": snap.memory.usedBytes,
                "used_human": Formatters.bytes(snap.memory.usedBytes),
                "total_bytes": snap.memory.totalBytes,
                "total_human": Formatters.bytes(snap.memory.totalBytes),
                "used_percent": Self.round2(snap.memory.usedPercent),
                "swap_used_human": Formatters.bytes(snap.memory.swapUsedBytes),
                "pressure": snap.memory.pressure.label
            ],
            "disk": [
                "read_bytes_per_sec": Self.round2(snap.disk.readBytesPerSec),
                "write_bytes_per_sec": Self.round2(snap.disk.writeBytesPerSec),
                "read_human": Formatters.bytesPerSec(snap.disk.readBytesPerSec),
                "write_human": Formatters.bytesPerSec(snap.disk.writeBytesPerSec),
                "root_available_human": Formatters.bytes(snap.disk.rootVolumeAvailableBytes),
                "root_total_human": Formatters.bytes(snap.disk.rootVolumeTotalBytes),
                "root_used_percent": Self.round2(snap.disk.rootVolumeUsedPercent),
                "root_purgeable_human": Formatters.bytes(snap.disk.rootVolumePurgeableBytes)
            ],
            "network": [
                "rx_human": Formatters.bytesPerSec(snap.network.rxBytesPerSec),
                "tx_human": Formatters.bytesPerSec(snap.network.txBytesPerSec)
            ],
            "gpu": [
                "available": snap.gpu.available,
                "model": snap.gpu.model,
                "device_utilization_percent": Self.round2(snap.gpu.deviceUtilization),
                "in_use_memory_human": Formatters.bytes(snap.gpu.inUseMemoryBytes)
            ],
            "thermal": snap.thermal.label,
            "load_avg": [Self.round2(snap.loadAvg.0), Self.round2(snap.loadAvg.1), Self.round2(snap.loadAvg.2)],
            "battery": [
                "present": snap.battery.present,
                "percent": snap.battery.percent,
                "is_charging": snap.battery.isCharging
            ],
            "mcp_process_self_memory_human": Formatters.bytes(selfSnap.memoryBytes)
        ]
        return Self.toolJSONResult(payload)
    }

    private func toolQueryHistory(arguments: [String: Any]) -> [String: Any] {
        guard let store = try? HistoryStore(databasePath: databasePath) else {
            return Self.toolTextResult(text: "无法打开历史数据库: \(databasePath)", isError: true)
        }

        let result: HistoryQueryResult
        let rangeLabel: String
        if let startStr = arguments["start_iso"] as? String,
           let endStr = arguments["end_iso"] as? String,
           let startDate = Self.parseISO(startStr),
           let endDate = Self.parseISO(endStr),
           endDate > startDate {
            result = store.queryHistory(from: startDate, to: endDate, maxPoints: 180)
            rangeLabel = "\(startStr) .. \(endStr)"
        } else {
            let range = Self.parseRange(arguments["range"] as? String)
            result = store.queryHistory(range: range, maxPoints: 180)
            rangeLabel = range.rawValue
        }

        let points = result.points
        let cpuAvg = points.isEmpty ? 0 : points.map(\.cpuAvg).reduce(0, +) / Double(points.count)
        let cpuMax = points.map(\.cpuMax).max() ?? 0
        let memAvgPct = points.isEmpty ? 0 : points.map(\.memPercent).reduce(0, +) / Double(points.count)
        let memMaxBytes = points.map(\.memUsedBytes).max() ?? 0
        let diskMaxBps = points.map(\.diskTotalBytesPerSec).max() ?? 0
        let gpuMax = points.map(\.gpuMax).max() ?? 0
        let selfCpuAvg = points.isEmpty ? 0 : points.map(\.selfCpuAvg).reduce(0, +) / Double(points.count)
        let selfMemMax = points.map(\.selfMemMaxBytes).max() ?? 0

        let topSpikes: [[String: Any]] = points
            .sorted { $0.cpuMax > $1.cpuMax }
            .prefix(5)
            .map { pt in
                [
                    "timestamp_iso": Self.isoString(pt.timestamp),
                    "cpu_avg_percent": Self.round2(pt.cpuAvg),
                    "cpu_max_percent": Self.round2(pt.cpuMax),
                    "memory_percent": Self.round2(pt.memPercent),
                    "memory_used_human": Formatters.bytes(pt.memUsedBytes),
                    "disk_total_human": Formatters.bytesPerSec(pt.diskTotalBytesPerSec),
                    "gpu_max_percent": Self.round2(pt.gpuMax)
                ]
            }

        let gaps: [[String: Any]] = result.gaps.map { gap in
            [
                "start_iso": Self.isoString(gap.start),
                "end_iso": Self.isoString(gap.end),
                "duration_seconds": Int(gap.end.timeIntervalSince(gap.start))
            ]
        }

        var summary: [String: Any] = [
            "cpu_avg_percent": Self.round2(cpuAvg),
            "cpu_max_percent": Self.round2(cpuMax),
            "memory_avg_percent": Self.round2(memAvgPct),
            "memory_max_human": Formatters.bytes(memMaxBytes),
            "disk_peak_human": Formatters.bytesPerSec(diskMaxBps),
            "gpu_max_percent": Self.round2(gpuMax),
            "self_cpu_avg_percent": Self.round2(selfCpuAvg),
            "self_mem_max_human": Formatters.bytes(selfMemMax)
        ]
        let diskFreePoints = points.filter { $0.diskFreeBytes > 0 }
        if let diskFreeMin = diskFreePoints.map(\.diskFreeBytes).min(),
           let diskFreeLatest = diskFreePoints.last?.diskFreeBytes {
            summary["disk_free_min_human"] = Formatters.bytes(diskFreeMin)
            summary["disk_free_latest_human"] = Formatters.bytes(diskFreeLatest)
        }

        let payload: [String: Any] = [
            "range": rangeLabel,
            "data_source": result.usedRollup ? "1m_rollup" : "raw",
            "point_count": points.count,
            "summary": summary,
            "top_cpu_spikes": topSpikes,
            "gaps": gaps
        ]
        return Self.toolJSONResult(payload)
    }

    private func toolInvestigateLag(arguments: [String: Any]) -> [String: Any] {
        guard let store = try? HistoryStore(databasePath: databasePath) else {
            return Self.toolTextResult(text: "无法打开历史数据库: \(databasePath)", isError: true)
        }

        let metric = Self.parseMetric(arguments["metric"] as? String)
        let range = Self.parseRange(arguments["range"] as? String)
        let customWindow = arguments["window_seconds"] as? Double
        let windowSec = customWindow ?? range.selectionWindowSeconds

        if let tsStr = arguments["timestamp_iso"] as? String,
           let targetDate = Self.parseISO(tsStr) {
            let procs = store.queryTopProcesses(
                around: targetDate,
                windowSeconds: max(10, windowSec),
                sortMetric: metric,
                limit: 12
            )
            let payload: [String: Any] = [
                "mode": "exact_timestamp",
                "timestamp_iso": Self.isoString(targetDate),
                "window_seconds": Int(max(10, windowSec)),
                "metric": metric.rawValue,
                "top_processes": procs.map(Self.encodeHistoricalProcess)
            ]
            return Self.toolJSONResult(payload)
        }

        let history = store.queryHistory(range: range, maxPoints: 240)
        let spikeCount = min(5, max(1, (arguments["spike_count"] as? Int) ?? 3))

        let sortedPoints: [HistoryPoint]
        if metric == .diskSpace {
            let validPoints = history.points.filter { $0.diskFreeBytes > 0 }
            let minDropThreshold: UInt64 = 50 * 1024 * 1024
            var dropByID: [Int64: UInt64] = [:]
            if validPoints.count >= 2 {
                for idx in 1..<validPoints.count {
                    let prev = validPoints[idx - 1]
                    let cur = validPoints[idx]
                    if prev.segmentID == cur.segmentID && prev.diskFreeBytes > cur.diskFreeBytes {
                        let drop = prev.diskFreeBytes - cur.diskFreeBytes
                        if drop >= minDropThreshold {
                            dropByID[cur.id] = drop
                        }
                    }
                }
            }
            if !dropByID.isEmpty {
                sortedPoints = validPoints.sorted { lhs, rhs in
                    let lhsDrop = dropByID[lhs.id] ?? 0
                    let rhsDrop = dropByID[rhs.id] ?? 0
                    if lhsDrop != rhsDrop { return lhsDrop > rhsDrop }
                    return lhs.diskFreeBytes < rhs.diskFreeBytes
                }
            } else {
                sortedPoints = validPoints.sorted { $0.diskFreeBytes < $1.diskFreeBytes }
            }
        } else {
            sortedPoints = history.points.sorted { lhs, rhs in
                switch metric {
                case .cpu: return lhs.cpuMax > rhs.cpuMax
                case .memory: return lhs.memUsedBytes > rhs.memUsedBytes
                case .disk: return lhs.diskTotalBytesPerSec > rhs.diskTotalBytesPerSec
                case .diskSpace: return lhs.diskFreeBytes < rhs.diskFreeBytes
                case .network: return lhs.netTotalBytesPerSec > rhs.netTotalBytesPerSec
                case .gpu: return lhs.gpuMax > rhs.gpuMax
                case .selfOverhead: return lhs.selfCpuMax > rhs.selfCpuMax
                }
            }
        }

        // Pick well-separated peaks so we don't report 3 adjacent seconds of the same spike.
        let minSeparation = max(60.0, range.selectionWindowSeconds)
        var chosenPeaks: [HistoryPoint] = []
        for pt in sortedPoints {
            if chosenPeaks.allSatisfy({ abs($0.timestamp.timeIntervalSince(pt.timestamp)) >= minSeparation }) {
                chosenPeaks.append(pt)
                if chosenPeaks.count >= spikeCount { break }
            }
        }

        let findings: [[String: Any]] = chosenPeaks.map { pt in
            let culprits = store.queryTopProcesses(
                around: pt.timestamp,
                windowSeconds: windowSec,
                sortMetric: metric,
                limit: 8
            )
            var entry: [String: Any] = [
                "timestamp_iso": Self.isoString(pt.timestamp),
                "cpu_avg_percent": Self.round2(pt.cpuAvg),
                "cpu_max_percent": Self.round2(pt.cpuMax),
                "memory_used_human": Formatters.bytes(pt.memUsedBytes),
                "memory_percent": Self.round2(pt.memPercent),
                "disk_read_human": Formatters.bytesPerSec(pt.diskReadBytesPerSec),
                "disk_write_human": Formatters.bytesPerSec(pt.diskWriteBytesPerSec),
                "gpu_max_percent": Self.round2(pt.gpuMax),
                "top_processes": culprits.map(Self.encodeHistoricalProcess)
            ]
            if pt.diskFreeBytes > 0 {
                entry["disk_free_human"] = Formatters.bytes(pt.diskFreeBytes)
            }
            if pt.diskTotalBytes > 0 {
                entry["disk_used_percent"] = Self.round2(pt.diskUsedPercent)
            }
            return entry
        }

        let payload: [String: Any] = [
            "mode": "auto_spikes",
            "range": range.rawValue,
            "metric": metric.rawValue,
            "data_source": history.usedRollup ? "1m_rollup" : "raw",
            "point_count": history.points.count,
            "gap_count": history.gaps.count,
            "spikes": findings
        ]
        return Self.toolJSONResult(payload)
    }

    private func toolListProcesses(arguments: [String: Any]) -> [String: Any] {
        let collector = ProcessCollector()
        _ = collector.sample()
        Thread.sleep(forTimeInterval: 0.25)
        var list = collector.sample().filter { $0.metricsAccessible }

        if let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !query.isEmpty {
            list = list.filter {
                $0.name.lowercased().contains(query)
                    || $0.executablePath.lowercased().contains(query)
                    || "\($0.pid)".contains(query)
            }
        }

        let sortBy = (arguments["sort_by"] as? String)?.lowercased() ?? "cpu"
        list.sort { lhs, rhs in
            switch sortBy {
            case "memory", "mem":
                return lhs.memoryBytes > rhs.memoryBytes
            case "disk":
                return (lhs.diskReadBytesPerSec + lhs.diskWriteBytesPerSec) > (rhs.diskReadBytesPerSec + rhs.diskWriteBytesPerSec)
            default:
                if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
                return lhs.memoryBytes > rhs.memoryBytes
            }
        }

        let limit = min(100, max(1, (arguments["limit"] as? Int) ?? 20))
        let encoded: [[String: Any]] = list.prefix(limit).map { proc in
            [
                "pid": proc.pid,
                "ppid": proc.ppid,
                "name": proc.name,
                "cpu_percent": Self.round2(proc.cpuPercent),
                "memory_bytes": proc.memoryBytes,
                "memory_human": Formatters.bytes(proc.memoryBytes),
                "disk_read_human": Formatters.bytesPerSec(proc.diskReadBytesPerSec),
                "disk_write_human": Formatters.bytesPerSec(proc.diskWriteBytesPerSec),
                "threads": proc.threadCount,
                "path": proc.executablePath
            ]
        }

        return Self.toolJSONResult([
            "sort_by": sortBy,
            "count": encoded.count,
            "processes": encoded
        ])
    }

    private func toolListPorts(arguments: [String: Any]) -> [String: Any] {
        let filter = (arguments["filter"] as? String) ?? ""
        let limit = min(200, max(1, (arguments["limit"] as? Int) ?? 50))
        let conns = InspectorService.listPortConnections(filter: filter)
        let encoded: [[String: Any]] = conns.prefix(limit).map { c in
            [
                "pid": c.pid,
                "process": c.processName,
                "protocol": c.protocolName,
                "local": "\(c.localAddress):\(c.localPort)",
                "remote": c.remotePort > 0 ? "\(c.remoteAddress):\(c.remotePort)" : "",
                "state": c.state
            ]
        }
        return Self.toolJSONResult([
            "filter": filter,
            "total_matched": conns.count,
            "connections": encoded
        ])
    }

    private func toolFindFileHolders(arguments: [String: Any]) -> [String: Any] {
        guard let path = arguments["path"] as? String,
              !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return Self.toolTextResult(text: "Missing required parameter: path", isError: true)
        }
        let holders = InspectorService.findFileHolders(targetPath: path)
        let encoded: [[String: Any]] = holders.map { h in
            [
                "pid": h.pid,
                "process": h.processName,
                "fd": h.fd,
                "file_path": h.filePath,
                "executable_path": h.executablePath
            ]
        }
        return Self.toolJSONResult([
            "target_path": path,
            "count": encoded.count,
            "holders": encoded
        ])
    }

    private func toolGetSelfOverhead(arguments: [String: Any]) -> [String: Any] {
        guard let store = try? HistoryStore(databasePath: databasePath) else {
            return Self.toolTextResult(text: "无法打开历史数据库: \(databasePath)", isError: true)
        }
        let hours = min(720, max(1, (arguments["hours"] as? Int) ?? 24))
        let summary = store.querySelfOverheadSummary(hours: hours)
        let stats = store.stats()

        let health: String
        if summary.avgCpuPercent <= 3.0 && summary.avgMemoryBytes <= 180 * 1024 * 1024 {
            health = "healthy_lightweight"
        } else if summary.avgCpuPercent <= 8.0 && summary.avgMemoryBytes <= 350 * 1024 * 1024 {
            health = "moderate"
        } else {
            health = "high_overhead"
        }

        return Self.toolJSONResult([
            "window_hours": hours,
            "sample_count": summary.sampleCount,
            "avg_cpu_percent": Self.round2(summary.avgCpuPercent),
            "max_cpu_percent": Self.round2(summary.maxCpuPercent),
            "avg_memory_bytes": summary.avgMemoryBytes,
            "avg_memory_human": Formatters.bytes(summary.avgMemoryBytes),
            "max_memory_bytes": summary.maxMemoryBytes,
            "max_memory_human": Formatters.bytes(summary.maxMemoryBytes),
            "avg_sample_duration_ms": Self.round2(summary.avgSampleDurationMs),
            "database_size_bytes": stats.fileSizeBytes,
            "database_size_human": Formatters.bytes(stats.fileSizeBytes),
            "raw_sample_count": stats.rawSampleCount,
            "rollup_bucket_count": stats.rollupBucketCount,
            "health": health
        ])
    }

    private static func encodeHistoricalProcess(_ proc: HistoricalProcessSummary) -> [String: Any] {
        [
            "name": proc.name,
            "pid": proc.pid,
            "avg_cpu_percent": round2(proc.avgCpu),
            "max_cpu_percent": round2(proc.maxCpu),
            "avg_memory_human": Formatters.bytes(proc.avgMemoryBytes),
            "max_memory_human": Formatters.bytes(proc.maxMemoryBytes),
            "avg_disk_read_human": Formatters.bytesPerSec(proc.avgDiskReadBytesPerSec),
            "avg_disk_write_human": Formatters.bytesPerSec(proc.avgDiskWriteBytesPerSec),
            "samples": proc.sampleCount,
            "path": proc.executablePath
        ]
    }

    private static func parseRange(_ raw: String?) -> HistoryRange {
        switch (raw ?? "1h").lowercased() {
        case "15m", "15min": return .fifteenMinutes
        case "1h", "60m": return .oneHour
        case "6h": return .sixHours
        case "24h", "1d": return .twentyFourHours
        case "7d": return .sevenDays
        case "30d": return .thirtyDays
        default: return .oneHour
        }
    }

    private static func parseMetric(_ raw: String?) -> HistoryMetric {
        switch (raw ?? "cpu").lowercased() {
        case "memory", "mem": return .memory
        case "disk", "io": return .disk
        case "disk_space", "diskspace", "storage": return .diskSpace
        case "network", "net": return .network
        case "gpu": return .gpu
        case "self", "self_overhead": return .selfOverhead
        default: return .cpu
        }
    }

    private static func parseISO(_ value: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: value) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: value)
    }

    private static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func round2(_ value: Double) -> Double {
        (value * 100.0).rounded() / 100.0
    }

    private static func successResponse(id: Any, result: Any) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": message]
        ]
    }

    private static func toolTextResult(text: String, isError: Bool) -> [String: Any] {
        [
            "content": [["type": "text", "text": text]],
            "isError": isError
        ]
    }

    private static func toolJSONResult(_ payload: [String: Any]) -> [String: Any] {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return toolTextResult(text: "Failed to serialize JSON result", isError: true)
        }
        return toolTextResult(text: text, isError: false)
    }

    private func encodeJSON(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func toolDefinitions() -> [[String: Any]] {
        let ro: [String: Any] = [
            "readOnlyHint": true,
            "destructiveHint": false,
            "idempotentHint": true,
            "openWorldHint": false
        ]
        return [
            [
                "name": "get_system_status",
                "description": "Read current live macOS CPU, memory, swap, memory pressure, disk I/O, network, Apple Silicon GPU, thermal state, load average, and battery status.",
                "annotations": ro,
                "inputSchema": [
                    "type": "object",
                    "properties": [:],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "query_history",
                "description": "Query historical system performance metrics stored by Krono, including summary statistics, disk free space trends, top CPU spikes, sleep/offline gaps, and Krono's own overhead.",
                "annotations": ro,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "range": [
                            "type": "string",
                            "enum": ["15m", "1h", "6h", "24h", "7d", "30d"],
                            "description": "Preset lookback range (default: 1h). Ignored if start_iso and end_iso are provided."
                        ],
                        "start_iso": [
                            "type": "string",
                            "description": "Optional ISO-8601 start timestamp (e.g. 2026-12-27T14:00:00+08:00)."
                        ],
                        "end_iso": [
                            "type": "string",
                            "description": "Optional ISO-8601 end timestamp."
                        ]
                    ],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "investigate_lag",
                "description": "Diagnose past macOS slowdowns or disk space drops by finding the highest resource spikes or steepest disk free drops in a range (or inspecting a specific timestamp) and returning the busiest processes during each event.",
                "annotations": ro,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "range": [
                            "type": "string",
                            "enum": ["15m", "1h", "6h", "24h", "7d", "30d"],
                            "description": "Lookback range when searching for spikes (default: 1h)."
                        ],
                        "metric": [
                            "type": "string",
                            "enum": ["cpu", "memory", "disk", "disk_space", "network", "gpu", "self_overhead"],
                            "description": "Resource metric to inspect (default: cpu)."
                        ],
                        "timestamp_iso": [
                            "type": "string",
                            "description": "Optional exact ISO-8601 timestamp to inspect instead of auto-detecting spikes."
                        ],
                        "window_seconds": [
                            "type": "number",
                            "description": "Time window width in seconds around each inspected timestamp."
                        ],
                        "spike_count": [
                            "type": "integer",
                            "description": "Number of distinct spikes to analyze (1-5, default: 3)."
                        ]
                    ],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "list_processes",
                "description": "List live running macOS processes sorted by CPU, memory, or disk I/O.",
                "annotations": ro,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "sort_by": [
                            "type": "string",
                            "enum": ["cpu", "memory", "disk"],
                            "description": "Sort field (default: cpu)."
                        ],
                        "query": [
                            "type": "string",
                            "description": "Optional case-insensitive filter on process name, PID, or path."
                        ],
                        "limit": [
                            "type": "integer",
                            "description": "Max processes to return (1-100, default: 20)."
                        ]
                    ],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "list_ports",
                "description": "List open TCP/UDP listening ports and network connections owned by accessible processes.",
                "annotations": ro,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "filter": [
                            "type": "string",
                            "description": "Optional filter by port number, process name, IP, or state (e.g. LISTEN, 8080)."
                        ],
                        "limit": [
                            "type": "integer",
                            "description": "Max entries to return (1-200, default: 50)."
                        ]
                    ],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "find_file_holders",
                "description": "Find which processes currently hold open file descriptors on a given file or directory path.",
                "annotations": ro,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "path": [
                            "type": "string",
                            "description": "Absolute or ~-prefixed file or folder path."
                        ]
                    ],
                    "required": ["path"],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "get_self_overhead",
                "description": "Report Krono's own historical CPU usage, memory footprint, per-tick sampling duration, and SQLite database size.",
                "annotations": ro,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "hours": [
                            "type": "integer",
                            "description": "Lookback hours for self-overhead summary (default: 24)."
                        ]
                    ],
                    "additionalProperties": false
                ]
            ]
        ]
    }
}
