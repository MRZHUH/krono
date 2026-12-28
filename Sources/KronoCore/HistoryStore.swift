import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum HistoryStoreError: Error, LocalizedError {
    case openFailed(String)
    case executeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "无法打开历史数据库: \(msg)"
        case .executeFailed(let msg): return "数据库操作失败: \(msg)"
        }
    }
}

public final class HistoryStore: @unchecked Sendable {
    public let databasePath: String
    private let queue = DispatchQueue(label: "com.krono.history-store", qos: .utility)
    private var db: OpaquePointer?

    public static func defaultDatabaseURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("Krono", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.sqlite")
    }

    public init(databasePath: String) throws {
        self.databasePath = databasePath
        let parentDir = URL(fileURLWithPath: databasePath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(databasePath, &handle, flags, nil) != SQLITE_OK {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(handle)
            throw HistoryStoreError.openFailed(message)
        }
        self.db = handle
        try configureAndMigrate()
    }

    deinit {
        queue.sync {
            if let db {
                sqlite3_close_v2(db)
                self.db = nil
            }
        }
    }

    private func configureAndMigrate() throws {
        try queue.sync {
            try exec("""
                PRAGMA journal_mode = WAL;
                PRAGMA synchronous = NORMAL;
                PRAGMA busy_timeout = 3000;
                PRAGMA auto_vacuum = INCREMENTAL;

                CREATE TABLE IF NOT EXISTS system_samples (
                    ts INTEGER PRIMARY KEY,
                    cpu_total REAL NOT NULL,
                    cpu_user REAL NOT NULL,
                    cpu_sys REAL NOT NULL,
                    mem_used INTEGER NOT NULL,
                    mem_total INTEGER NOT NULL,
                    swap_used INTEGER NOT NULL,
                    mem_pressure INTEGER NOT NULL,
                    disk_read REAL NOT NULL,
                    disk_write REAL NOT NULL,
                    net_rx REAL NOT NULL,
                    net_tx REAL NOT NULL,
                    gpu_util REAL NOT NULL,
                    gpu_mem INTEGER NOT NULL,
                    thermal INTEGER NOT NULL,
                    load1 REAL NOT NULL,
                    self_cpu REAL NOT NULL DEFAULT 0,
                    self_mem INTEGER NOT NULL DEFAULT 0,
                    self_sample_ms REAL NOT NULL DEFAULT 0,
                    disk_free INTEGER NOT NULL DEFAULT 0,
                    disk_total INTEGER NOT NULL DEFAULT 0
                );

                CREATE TABLE IF NOT EXISTS process_samples (
                    ts INTEGER NOT NULL,
                    pid INTEGER NOT NULL,
                    start_ts INTEGER NOT NULL,
                    name TEXT NOT NULL,
                    path TEXT NOT NULL,
                    cpu REAL NOT NULL,
                    mem INTEGER NOT NULL,
                    disk_read REAL NOT NULL,
                    disk_write REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_process_samples_ts ON process_samples(ts);

                CREATE TABLE IF NOT EXISTS system_rollups_1m (
                    bucket_ts INTEGER PRIMARY KEY,
                    avg_cpu REAL NOT NULL,
                    max_cpu REAL NOT NULL,
                    avg_mem INTEGER NOT NULL,
                    mem_total INTEGER NOT NULL,
                    avg_disk_read REAL NOT NULL,
                    avg_disk_write REAL NOT NULL,
                    avg_net_rx REAL NOT NULL,
                    avg_net_tx REAL NOT NULL,
                    avg_gpu REAL NOT NULL,
                    max_gpu REAL NOT NULL,
                    avg_self_cpu REAL NOT NULL DEFAULT 0,
                    max_self_cpu REAL NOT NULL DEFAULT 0,
                    avg_self_mem INTEGER NOT NULL DEFAULT 0,
                    max_self_mem INTEGER NOT NULL DEFAULT 0,
                    avg_self_sample_ms REAL NOT NULL DEFAULT 0,
                    sample_count INTEGER NOT NULL,
                    avg_disk_free INTEGER NOT NULL DEFAULT 0,
                    min_disk_free INTEGER NOT NULL DEFAULT 0,
                    disk_total INTEGER NOT NULL DEFAULT 0
                );

                CREATE TABLE IF NOT EXISTS process_rollups_1m (
                    bucket_ts INTEGER NOT NULL,
                    name TEXT NOT NULL,
                    pid INTEGER NOT NULL,
                    path TEXT NOT NULL,
                    avg_cpu REAL NOT NULL,
                    max_cpu REAL NOT NULL,
                    avg_mem INTEGER NOT NULL,
                    max_mem INTEGER NOT NULL,
                    avg_disk_read REAL NOT NULL,
                    avg_disk_write REAL NOT NULL,
                    sample_count INTEGER NOT NULL,
                    PRIMARY KEY (bucket_ts, name, pid)
                );
                CREATE INDEX IF NOT EXISTS idx_process_rollups_ts ON process_rollups_1m(bucket_ts);
            """)

            let migrations = [
                "ALTER TABLE system_samples ADD COLUMN self_cpu REAL NOT NULL DEFAULT 0;",
                "ALTER TABLE system_samples ADD COLUMN self_mem INTEGER NOT NULL DEFAULT 0;",
                "ALTER TABLE system_samples ADD COLUMN self_sample_ms REAL NOT NULL DEFAULT 0;",
                "ALTER TABLE system_rollups_1m ADD COLUMN avg_self_cpu REAL NOT NULL DEFAULT 0;",
                "ALTER TABLE system_rollups_1m ADD COLUMN max_self_cpu REAL NOT NULL DEFAULT 0;",
                "ALTER TABLE system_rollups_1m ADD COLUMN avg_self_mem INTEGER NOT NULL DEFAULT 0;",
                "ALTER TABLE system_rollups_1m ADD COLUMN max_self_mem INTEGER NOT NULL DEFAULT 0;",
                "ALTER TABLE system_rollups_1m ADD COLUMN avg_self_sample_ms REAL NOT NULL DEFAULT 0;",
                "ALTER TABLE system_samples ADD COLUMN disk_free INTEGER NOT NULL DEFAULT 0;",
                "ALTER TABLE system_samples ADD COLUMN disk_total INTEGER NOT NULL DEFAULT 0;",
                "ALTER TABLE system_rollups_1m ADD COLUMN avg_disk_free INTEGER NOT NULL DEFAULT 0;",
                "ALTER TABLE system_rollups_1m ADD COLUMN min_disk_free INTEGER NOT NULL DEFAULT 0;",
                "ALTER TABLE system_rollups_1m ADD COLUMN disk_total INTEGER NOT NULL DEFAULT 0;"
            ]
            for sql in migrations {
                _ = try? exec(sql)
            }
        }
    }

    public func record(snapshot: SystemSnapshot, processes: [ProcessSample]) {
        let ts = Int64(snapshot.timestamp.timeIntervalSince1970)
        let selected = Self.selectNotableProcesses(processes)

        queue.sync {
            guard let db else { return }
            _ = try? exec("BEGIN IMMEDIATE;")

            let sysSQL = """
                INSERT OR REPLACE INTO system_samples
                (ts, cpu_total, cpu_user, cpu_sys, mem_used, mem_total, swap_used, mem_pressure,
                 disk_read, disk_write, net_rx, net_tx, gpu_util, gpu_mem, thermal, load1,
                 self_cpu, self_mem, self_sample_ms, disk_free, disk_total)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sysSQL, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt, 1, ts)
                sqlite3_bind_double(stmt, 2, snapshot.cpuTotal)
                sqlite3_bind_double(stmt, 3, snapshot.cpuUser)
                sqlite3_bind_double(stmt, 4, snapshot.cpuSystem)
                sqlite3_bind_int64(stmt, 5, Int64(snapshot.memory.usedBytes))
                sqlite3_bind_int64(stmt, 6, Int64(snapshot.memory.totalBytes))
                sqlite3_bind_int64(stmt, 7, Int64(snapshot.memory.swapUsedBytes))
                sqlite3_bind_int(stmt, 8, Int32(snapshot.memory.pressure.rawValue))
                sqlite3_bind_double(stmt, 9, snapshot.disk.readBytesPerSec)
                sqlite3_bind_double(stmt, 10, snapshot.disk.writeBytesPerSec)
                sqlite3_bind_double(stmt, 11, snapshot.network.rxBytesPerSec)
                sqlite3_bind_double(stmt, 12, snapshot.network.txBytesPerSec)
                sqlite3_bind_double(stmt, 13, snapshot.gpu.deviceUtilization)
                sqlite3_bind_int64(stmt, 14, Int64(snapshot.gpu.inUseMemoryBytes))
                sqlite3_bind_int(stmt, 15, Int32(snapshot.thermal.rawValue))
                sqlite3_bind_double(stmt, 16, snapshot.loadAvg.0)
                sqlite3_bind_double(stmt, 17, snapshot.selfMetrics.cpuPercent)
                sqlite3_bind_int64(stmt, 18, Int64(snapshot.selfMetrics.memoryBytes))
                sqlite3_bind_double(stmt, 19, snapshot.selfMetrics.sampleDurationMs)
                sqlite3_bind_int64(stmt, 20, Int64(snapshot.disk.rootVolumeAvailableBytes))
                sqlite3_bind_int64(stmt, 21, Int64(snapshot.disk.rootVolumeTotalBytes))
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }

            let procSQL = """
                INSERT INTO process_samples
                (ts, pid, start_ts, name, path, cpu, mem, disk_read, disk_write)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            var procStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, procSQL, -1, &procStmt, nil) == SQLITE_OK {
                for proc in selected {
                    sqlite3_reset(procStmt)
                    sqlite3_clear_bindings(procStmt)
                    sqlite3_bind_int64(procStmt, 1, ts)
                    sqlite3_bind_int(procStmt, 2, proc.pid)
                    sqlite3_bind_int64(procStmt, 3, Int64(proc.startTime))
                    sqlite3_bind_text(procStmt, 4, proc.name, -1, sqliteTransient)
                    sqlite3_bind_text(procStmt, 5, proc.executablePath, -1, sqliteTransient)
                    sqlite3_bind_double(procStmt, 6, proc.cpuPercent)
                    sqlite3_bind_int64(procStmt, 7, Int64(proc.memoryBytes))
                    sqlite3_bind_double(procStmt, 8, proc.diskReadBytesPerSec)
                    sqlite3_bind_double(procStmt, 9, proc.diskWriteBytesPerSec)
                    sqlite3_step(procStmt)
                }
                sqlite3_finalize(procStmt)
            }

            _ = try? exec("COMMIT;")
        }
    }

    public func rollupAndPrune(
        now: Date = Date(),
        rawRetentionHours: Int = 24,
        rollupRetentionDays: Int = 30
    ) {
        let nowTs = Int64(now.timeIntervalSince1970)
        let completedMinuteCutoff = (nowTs / 60) * 60
        let rawExpireCutoff = nowTs - Int64(max(1, rawRetentionHours) * 3600)
        let rollupExpireCutoff = nowTs - Int64(max(1, rollupRetentionDays) * 86400)

        queue.sync {
            _ = try? exec("BEGIN IMMEDIATE;")

            _ = try? exec("""
                INSERT OR REPLACE INTO system_rollups_1m
                (bucket_ts, avg_cpu, max_cpu, avg_mem, mem_total, avg_disk_read, avg_disk_write,
                 avg_net_rx, avg_net_tx, avg_gpu, max_gpu,
                 avg_self_cpu, max_self_cpu, avg_self_mem, max_self_mem, avg_self_sample_ms, sample_count,
                 avg_disk_free, min_disk_free, disk_total)
                SELECT
                    (ts / 60) * 60 AS bucket_ts,
                    AVG(cpu_total),
                    MAX(cpu_total),
                    CAST(AVG(mem_used) AS INTEGER),
                    MAX(mem_total),
                    AVG(disk_read),
                    AVG(disk_write),
                    AVG(net_rx),
                    AVG(net_tx),
                    AVG(gpu_util),
                    MAX(gpu_util),
                    AVG(self_cpu),
                    MAX(self_cpu),
                    CAST(AVG(self_mem) AS INTEGER),
                    MAX(self_mem),
                    AVG(self_sample_ms),
                    COUNT(*),
                    CAST(AVG(disk_free) AS INTEGER),
                    MIN(disk_free),
                    MAX(disk_total)
                FROM system_samples
                WHERE ts < \(completedMinuteCutoff)
                GROUP BY bucket_ts;
            """)

            _ = try? exec("""
                INSERT OR REPLACE INTO process_rollups_1m
                (bucket_ts, name, pid, path, avg_cpu, max_cpu, avg_mem, max_mem,
                 avg_disk_read, avg_disk_write, sample_count)
                SELECT
                    (ts / 60) * 60 AS bucket_ts,
                    name,
                    pid,
                    MAX(path),
                    AVG(cpu),
                    MAX(cpu),
                    CAST(AVG(mem) AS INTEGER),
                    MAX(mem),
                    AVG(disk_read),
                    AVG(disk_write),
                    COUNT(*)
                FROM process_samples
                WHERE ts < \(completedMinuteCutoff)
                GROUP BY bucket_ts, name, pid;
            """)

            _ = try? exec("DELETE FROM system_samples WHERE ts < \(rawExpireCutoff);")
            _ = try? exec("DELETE FROM process_samples WHERE ts < \(rawExpireCutoff);")
            _ = try? exec("DELETE FROM system_rollups_1m WHERE bucket_ts < \(rollupExpireCutoff);")
            _ = try? exec("DELETE FROM process_rollups_1m WHERE bucket_ts < \(rollupExpireCutoff);")
            _ = try? exec("COMMIT;")
            _ = try? exec("PRAGMA incremental_vacuum(200);")
            _ = try? exec("PRAGMA wal_checkpoint(PASSIVE);")
        }
    }

    public func queryHistory(
        range: HistoryRange,
        now: Date = Date(),
        expectedSampleInterval: TimeInterval = 3.0,
        maxPoints: Int = 360
    ) -> HistoryQueryResult {
        let endTs = Int64(now.timeIntervalSince1970)
        let startTs = endTs - Int64(range.durationSeconds)
        return queryHistory(
            startTs: startTs,
            endTs: endTs,
            preferRollup: range.useRollupTable,
            expectedSampleInterval: expectedSampleInterval,
            maxPoints: maxPoints
        )
    }

    public func queryHistory(
        from startDate: Date,
        to endDate: Date,
        expectedSampleInterval: TimeInterval = 3.0,
        maxPoints: Int = 360
    ) -> HistoryQueryResult {
        let startTs = Int64(startDate.timeIntervalSince1970)
        let endTs = Int64(endDate.timeIntervalSince1970)
        let preferRollup = (endTs - startTs) > (6 * 3600)
        return queryHistory(
            startTs: startTs,
            endTs: endTs,
            preferRollup: preferRollup,
            expectedSampleInterval: expectedSampleInterval,
            maxPoints: maxPoints
        )
    }

    private func queryHistory(
        startTs: Int64,
        endTs: Int64,
        preferRollup: Bool,
        expectedSampleInterval: TimeInterval,
        maxPoints: Int
    ) -> HistoryQueryResult {
        let durationSeconds = max(60, endTs - startTs)

        return queue.sync {
            guard let db else {
                return HistoryQueryResult(points: [], gaps: [], usedRollup: false)
            }

            var useRollup = preferRollup
            if useRollup {
                let rollupCount = scalarInt(
                    db: db,
                    sql: "SELECT COUNT(*) FROM system_rollups_1m WHERE bucket_ts >= \(startTs) AND bucket_ts <= \(endTs);"
                )
                if rollupCount == 0 {
                    useRollup = false
                }
            }

            let bucketWidth: Int64
            if useRollup {
                bucketWidth = max(60, durationSeconds / Int64(max(60, maxPoints)))
            } else {
                let ideal = durationSeconds / Int64(max(60, maxPoints))
                bucketWidth = ideal <= Int64(expectedSampleInterval) ? 1 : ideal
            }

            let sql: String
            if useRollup {
                sql = """
                    SELECT
                        (bucket_ts / \(bucketWidth)) * \(bucketWidth) AS b,
                        AVG(avg_cpu),
                        MAX(max_cpu),
                        CAST(AVG(avg_mem) AS INTEGER),
                        MAX(mem_total),
                        AVG(avg_disk_read),
                        AVG(avg_disk_write),
                        AVG(avg_net_rx),
                        AVG(avg_net_tx),
                        AVG(avg_gpu),
                        MAX(max_gpu),
                        AVG(avg_self_cpu),
                        MAX(max_self_cpu),
                        CAST(AVG(avg_self_mem) AS INTEGER),
                        MAX(max_self_mem),
                        AVG(avg_self_sample_ms),
                        SUM(sample_count),
                        CAST(AVG(avg_disk_free) AS INTEGER),
                        MAX(disk_total)
                    FROM system_rollups_1m
                    WHERE bucket_ts >= \(startTs) AND bucket_ts <= \(endTs)
                    GROUP BY b
                    ORDER BY b ASC;
                """
            } else if bucketWidth <= 1 {
                sql = """
                    SELECT
                        ts,
                        cpu_total,
                        cpu_total,
                        mem_used,
                        mem_total,
                        disk_read,
                        disk_write,
                        net_rx,
                        net_tx,
                        gpu_util,
                        gpu_util,
                        self_cpu,
                        self_cpu,
                        self_mem,
                        self_mem,
                        self_sample_ms,
                        1,
                        disk_free,
                        disk_total
                    FROM system_samples
                    WHERE ts >= \(startTs) AND ts <= \(endTs)
                    ORDER BY ts ASC;
                """
            } else {
                sql = """
                    SELECT
                        (ts / \(bucketWidth)) * \(bucketWidth) AS b,
                        AVG(cpu_total),
                        MAX(cpu_total),
                        CAST(AVG(mem_used) AS INTEGER),
                        MAX(mem_total),
                        AVG(disk_read),
                        AVG(disk_write),
                        AVG(net_rx),
                        AVG(net_tx),
                        AVG(gpu_util),
                        MAX(gpu_util),
                        AVG(self_cpu),
                        MAX(self_cpu),
                        CAST(AVG(self_mem) AS INTEGER),
                        MAX(self_mem),
                        AVG(self_sample_ms),
                        COUNT(*),
                        CAST(AVG(disk_free) AS INTEGER),
                        MAX(disk_total)
                    FROM system_samples
                    WHERE ts >= \(startTs) AND ts <= \(endTs)
                    GROUP BY b
                    ORDER BY b ASC;
                """
            }

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                return HistoryQueryResult(points: [], gaps: [], usedRollup: useRollup)
            }
            defer { sqlite3_finalize(stmt) }

            let gapThreshold: Int64
            if useRollup {
                gapThreshold = max(bucketWidth * 3, 300)
            } else {
                gapThreshold = max(bucketWidth * 3, Int64(max(expectedSampleInterval * 4.0, 20.0)))
            }

            var points: [HistoryPoint] = []
            var gaps: [HistoryGap] = []
            var segmentID = 0
            var lastTs: Int64?

            while sqlite3_step(stmt) == SQLITE_ROW {
                let ts = sqlite3_column_int64(stmt, 0)
                if let prev = lastTs, ts - prev > gapThreshold {
                    segmentID += 1
                    gaps.append(HistoryGap(
                        start: Date(timeIntervalSince1970: TimeInterval(prev)),
                        end: Date(timeIntervalSince1970: TimeInterval(ts))
                    ))
                }
                lastTs = ts

                points.append(HistoryPoint(
                    id: ts,
                    timestamp: Date(timeIntervalSince1970: TimeInterval(ts)),
                    segmentID: segmentID,
                    cpuAvg: sqlite3_column_double(stmt, 1),
                    cpuMax: sqlite3_column_double(stmt, 2),
                    memUsedBytes: UInt64(max(0, sqlite3_column_int64(stmt, 3))),
                    memTotalBytes: UInt64(max(0, sqlite3_column_int64(stmt, 4))),
                    diskReadBytesPerSec: sqlite3_column_double(stmt, 5),
                    diskWriteBytesPerSec: sqlite3_column_double(stmt, 6),
                    netRxBytesPerSec: sqlite3_column_double(stmt, 7),
                    netTxBytesPerSec: sqlite3_column_double(stmt, 8),
                    gpuAvg: sqlite3_column_double(stmt, 9),
                    gpuMax: sqlite3_column_double(stmt, 10),
                    selfCpuAvg: sqlite3_column_double(stmt, 11),
                    selfCpuMax: sqlite3_column_double(stmt, 12),
                    selfMemAvgBytes: UInt64(max(0, sqlite3_column_int64(stmt, 13))),
                    selfMemMaxBytes: UInt64(max(0, sqlite3_column_int64(stmt, 14))),
                    selfSampleMsAvg: sqlite3_column_double(stmt, 15),
                    sampleCount: Int(sqlite3_column_int(stmt, 16)),
                    diskFreeBytes: UInt64(max(0, sqlite3_column_int64(stmt, 17))),
                    diskTotalBytes: UInt64(max(0, sqlite3_column_int64(stmt, 18)))
                ))
            }

            return HistoryQueryResult(points: points, gaps: gaps, usedRollup: useRollup)
        }
    }

    public func queryTopProcesses(
        around centerDate: Date,
        windowSeconds: TimeInterval,
        sortMetric: HistoryMetric = .cpu,
        limit: Int = 20
    ) -> [HistoricalProcessSummary] {
        let half = max(5.0, windowSeconds / 2.0)
        let startTs = Int64(centerDate.timeIntervalSince1970 - half)
        let endTs = Int64(centerDate.timeIntervalSince1970 + half)

        return queue.sync {
            guard let db else { return [] }

            let rawCount = scalarInt(
                db: db,
                sql: "SELECT COUNT(*) FROM process_samples WHERE ts >= \(startTs) AND ts <= \(endTs);"
            )

            let orderClause: String
            switch sortMetric {
            case .cpu, .gpu, .network:
                orderClause = "ORDER BY avg_cpu DESC, max_cpu DESC, avg_mem DESC"
            case .memory:
                orderClause = "ORDER BY max_mem DESC, avg_mem DESC, avg_cpu DESC"
            case .disk:
                orderClause = "ORDER BY (avg_disk_read + avg_disk_write) DESC, avg_cpu DESC"
            case .diskSpace:
                orderClause = "ORDER BY avg_disk_write DESC, (avg_disk_read + avg_disk_write) DESC, avg_cpu DESC"
            case .selfOverhead:
                orderClause = "ORDER BY avg_cpu DESC, max_mem DESC"
            }

            let sql: String
            if rawCount > 0 {
                sql = """
                    SELECT
                        name,
                        pid,
                        MAX(path),
                        AVG(cpu) AS avg_cpu,
                        MAX(cpu) AS max_cpu,
                        CAST(AVG(mem) AS INTEGER) AS avg_mem,
                        MAX(mem) AS max_mem,
                        AVG(disk_read) AS avg_disk_read,
                        AVG(disk_write) AS avg_disk_write,
                        COUNT(*) AS cnt
                    FROM process_samples
                    WHERE ts >= \(startTs) AND ts <= \(endTs)
                    GROUP BY name, pid
                    \(orderClause)
                    LIMIT \(limit);
                """
            } else {
                let bucketStart = (startTs / 60) * 60
                let bucketEnd = ((endTs / 60) + 1) * 60
                sql = """
                    SELECT
                        name,
                        pid,
                        MAX(path),
                        AVG(avg_cpu) AS avg_cpu,
                        MAX(max_cpu) AS max_cpu,
                        CAST(AVG(avg_mem) AS INTEGER) AS avg_mem,
                        MAX(max_mem) AS max_mem,
                        AVG(avg_disk_read) AS avg_disk_read,
                        AVG(avg_disk_write) AS avg_disk_write,
                        SUM(sample_count) AS cnt
                    FROM process_rollups_1m
                    WHERE bucket_ts >= \(bucketStart) AND bucket_ts <= \(bucketEnd)
                    GROUP BY name, pid
                    \(orderClause)
                    LIMIT \(limit);
                """
            }

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            var items: [HistoricalProcessSummary] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let name = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                let pid = sqlite3_column_int(stmt, 1)
                let path = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                items.append(HistoricalProcessSummary(
                    name: name,
                    pid: pid,
                    executablePath: path,
                    avgCpu: sqlite3_column_double(stmt, 3),
                    maxCpu: sqlite3_column_double(stmt, 4),
                    avgMemoryBytes: UInt64(max(0, sqlite3_column_int64(stmt, 5))),
                    maxMemoryBytes: UInt64(max(0, sqlite3_column_int64(stmt, 6))),
                    avgDiskReadBytesPerSec: sqlite3_column_double(stmt, 7),
                    avgDiskWriteBytesPerSec: sqlite3_column_double(stmt, 8),
                    sampleCount: Int(sqlite3_column_int(stmt, 9))
                ))
            }
            return items
        }
    }

    public func findPeakTimestamp(in range: HistoryRange, metric: HistoryMetric, now: Date = Date()) -> Date? {
        let result = queryHistory(range: range, now: now)
        if metric == .diskSpace {
            let valid = result.points.filter { $0.diskFreeBytes > 0 && $0.diskTotalBytes > 0 }
            guard !valid.isEmpty else { return nil }
            let minDropThreshold: UInt64 = 50 * 1024 * 1024
            var steepestDrop: UInt64 = 0
            var steepestTimestamp: Date?
            if valid.count >= 2 {
                for idx in 1..<valid.count {
                    let prev = valid[idx - 1]
                    let cur = valid[idx]
                    if prev.segmentID == cur.segmentID && prev.diskFreeBytes > cur.diskFreeBytes {
                        let drop = prev.diskFreeBytes - cur.diskFreeBytes
                        if drop >= minDropThreshold && drop > steepestDrop {
                            steepestDrop = drop
                            steepestTimestamp = cur.timestamp
                        }
                    }
                }
            }
            if let steepestTimestamp {
                return steepestTimestamp
            }
            return valid.min(by: { $0.diskFreeBytes < $1.diskFreeBytes })?.timestamp
        }
        guard let peak = result.points.max(by: { lhs, rhs in
            switch metric {
            case .cpu: return lhs.cpuMax < rhs.cpuMax
            case .memory: return lhs.memUsedBytes < rhs.memUsedBytes
            case .disk: return lhs.diskTotalBytesPerSec < rhs.diskTotalBytesPerSec
            case .diskSpace: return lhs.diskFreeBytes > rhs.diskFreeBytes
            case .network: return lhs.netTotalBytesPerSec < rhs.netTotalBytesPerSec
            case .gpu: return lhs.gpuMax < rhs.gpuMax
            case .selfOverhead: return lhs.selfCpuMax < rhs.selfCpuMax
            }
        }) else {
            return nil
        }
        return peak.timestamp
    }

    public func querySelfOverheadSummary(hours: Int = 24, now: Date = Date()) -> SelfOverheadSummary {
        let endTs = Int64(now.timeIntervalSince1970)
        let startTs = endTs - Int64(max(1, hours) * 3600)
        return queue.sync {
            let sizeBytes = Self.totalDatabaseFileSize(at: databasePath)
            guard let db else {
                return SelfOverheadSummary(
                    windowHours: hours,
                    sampleCount: 0,
                    avgCpuPercent: 0,
                    maxCpuPercent: 0,
                    avgMemoryBytes: 0,
                    maxMemoryBytes: 0,
                    avgSampleDurationMs: 0,
                    databaseSizeBytes: sizeBytes
                )
            }

            let sql: String
            let rawCount = scalarInt(
                db: db,
                sql: "SELECT COUNT(*) FROM system_samples WHERE ts >= \(startTs) AND ts <= \(endTs) AND self_mem > 0;"
            )
            if rawCount > 0 {
                sql = """
                    SELECT
                        COUNT(*),
                        COALESCE(AVG(self_cpu), 0),
                        COALESCE(MAX(self_cpu), 0),
                        CAST(COALESCE(AVG(self_mem), 0) AS INTEGER),
                        COALESCE(MAX(self_mem), 0),
                        COALESCE(AVG(self_sample_ms), 0)
                    FROM system_samples
                    WHERE ts >= \(startTs) AND ts <= \(endTs) AND self_mem > 0;
                """
            } else {
                sql = """
                    SELECT
                        COALESCE(SUM(sample_count), 0),
                        COALESCE(AVG(avg_self_cpu), 0),
                        COALESCE(MAX(max_self_cpu), 0),
                        CAST(COALESCE(AVG(avg_self_mem), 0) AS INTEGER),
                        COALESCE(MAX(max_self_mem), 0),
                        COALESCE(AVG(avg_self_sample_ms), 0)
                    FROM system_rollups_1m
                    WHERE bucket_ts >= \(startTs) AND bucket_ts <= \(endTs) AND max_self_mem > 0;
                """
            }

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                return SelfOverheadSummary(
                    windowHours: hours,
                    sampleCount: 0,
                    avgCpuPercent: 0,
                    maxCpuPercent: 0,
                    avgMemoryBytes: 0,
                    maxMemoryBytes: 0,
                    avgSampleDurationMs: 0,
                    databaseSizeBytes: sizeBytes
                )
            }
            defer { sqlite3_finalize(stmt) }

            if sqlite3_step(stmt) == SQLITE_ROW {
                return SelfOverheadSummary(
                    windowHours: hours,
                    sampleCount: Int(sqlite3_column_int64(stmt, 0)),
                    avgCpuPercent: sqlite3_column_double(stmt, 1),
                    maxCpuPercent: sqlite3_column_double(stmt, 2),
                    avgMemoryBytes: UInt64(max(0, sqlite3_column_int64(stmt, 3))),
                    maxMemoryBytes: UInt64(max(0, sqlite3_column_int64(stmt, 4))),
                    avgSampleDurationMs: sqlite3_column_double(stmt, 5),
                    databaseSizeBytes: sizeBytes
                )
            }

            return SelfOverheadSummary(
                windowHours: hours,
                sampleCount: 0,
                avgCpuPercent: 0,
                maxCpuPercent: 0,
                avgMemoryBytes: 0,
                maxMemoryBytes: 0,
                avgSampleDurationMs: 0,
                databaseSizeBytes: sizeBytes
            )
        }
    }

    public func stats() -> HistoryDatabaseStats {
        queue.sync {
            let sizeBytes = Self.totalDatabaseFileSize(at: databasePath)
            guard let db else {
                return HistoryDatabaseStats(
                    filePath: databasePath,
                    fileSizeBytes: sizeBytes,
                    rawSampleCount: 0,
                    rollupBucketCount: 0,
                    earliestTimestamp: nil,
                    latestTimestamp: nil
                )
            }

            let rawCount = scalarInt(db: db, sql: "SELECT COUNT(*) FROM system_samples;")
            let rollupCount = scalarInt(db: db, sql: "SELECT COUNT(*) FROM system_rollups_1m;")
            let minRaw = scalarOptionalInt64(db: db, sql: "SELECT MIN(ts) FROM system_samples;")
            let minRollup = scalarOptionalInt64(db: db, sql: "SELECT MIN(bucket_ts) FROM system_rollups_1m;")
            let maxRaw = scalarOptionalInt64(db: db, sql: "SELECT MAX(ts) FROM system_samples;")
            let maxRollup = scalarOptionalInt64(db: db, sql: "SELECT MAX(bucket_ts) FROM system_rollups_1m;")

            let earliest = [minRaw, minRollup].compactMap { $0 }.min().map { Date(timeIntervalSince1970: TimeInterval($0)) }
            let latest = [maxRaw, maxRollup].compactMap { $0 }.max().map { Date(timeIntervalSince1970: TimeInterval($0)) }

            return HistoryDatabaseStats(
                filePath: databasePath,
                fileSizeBytes: sizeBytes,
                rawSampleCount: rawCount,
                rollupBucketCount: rollupCount,
                earliestTimestamp: earliest,
                latestTimestamp: latest
            )
        }
    }

    public func compact() {
        queue.sync {
            _ = try? exec("PRAGMA wal_checkpoint(TRUNCATE);")
            _ = try? exec("VACUUM;")
        }
    }

    public func clearAll() {
        queue.sync {
            _ = try? exec("""
                DELETE FROM system_samples;
                DELETE FROM process_samples;
                DELETE FROM system_rollups_1m;
                DELETE FROM process_rollups_1m;
            """)
            _ = try? exec("PRAGMA wal_checkpoint(TRUNCATE);")
            _ = try? exec("VACUUM;")
        }
    }

    private static func selectNotableProcesses(_ processes: [ProcessSample]) -> [ProcessSample] {
        let accessible = processes.filter { $0.metricsAccessible }
        var selectedById: [String: ProcessSample] = [:]

        for proc in accessible.sorted(by: { $0.cpuPercent > $1.cpuPercent }).prefix(12) {
            if proc.cpuPercent >= 0.2 || selectedById.count < 6 {
                selectedById[proc.id] = proc
            }
        }
        for proc in accessible.sorted(by: { $0.memoryBytes > $1.memoryBytes }).prefix(8) {
            selectedById[proc.id] = proc
        }
        for proc in accessible.sorted(by: {
            ($0.diskReadBytesPerSec + $0.diskWriteBytesPerSec) > ($1.diskReadBytesPerSec + $1.diskWriteBytesPerSec)
        }).prefix(6) {
            if proc.diskReadBytesPerSec + proc.diskWriteBytesPerSec > 10_240 {
                selectedById[proc.id] = proc
            }
        }

        return Array(selectedById.values)
    }

    private static func totalDatabaseFileSize(at path: String) -> UInt64 {
        let fm = FileManager.default
        let paths = [path, path + "-wal", path + "-shm"]
        var total: UInt64 = 0
        for file in paths {
            if let attrs = try? fm.attributesOfItem(atPath: file),
               let size = attrs[.size] as? NSNumber {
                total += size.uint64Value
            }
        }
        return total
    }

    private func exec(_ sql: String) throws {
        guard let db else { return }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "unknown sqlite error"
            sqlite3_free(errMsg)
            throw HistoryStoreError.executeFailed(msg)
        }
    }

    private func scalarInt(db: OpaquePointer, sql: String) -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return 0
    }

    private func scalarOptionalInt64(db: OpaquePointer, sql: String) -> Int64? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW, sqlite3_column_type(stmt, 0) != SQLITE_NULL {
            return sqlite3_column_int64(stmt, 0)
        }
        return nil
    }
}
