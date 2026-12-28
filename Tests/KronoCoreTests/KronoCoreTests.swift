import KronoCore
import Darwin
import Foundation
import XCTest

final class KronoCoreTests: XCTestCase {
    func testSystemMetricsCollectorReturnsValidSnapshot() {
        let collector = SystemMetricsCollector()
        _ = collector.sample()
        Thread.sleep(forTimeInterval: 0.12)
        let snap = collector.sample()

        XCTAssertGreaterThan(snap.memory.totalBytes, 0)
        XCTAssertGreaterThan(snap.memory.usedBytes, 0)
        XCTAssertLessThanOrEqual(snap.memory.usedBytes, snap.memory.totalBytes)
        XCTAssertGreaterThanOrEqual(snap.cpuTotal, 0)
        XCTAssertLessThanOrEqual(snap.cpuTotal, 100.0)
        XCTAssertEqual(snap.perCoreUsage.count, collector.logicalCoreCount)
        XCTAssertGreaterThan(snap.disk.rootVolumeTotalBytes, 0)

        _ = collector.sampleSelf()
        Thread.sleep(forTimeInterval: 0.08)
        let selfSnap = collector.sampleSelf(sampleDurationMs: 4.2)
        XCTAssertEqual(selfSnap.pid, getpid())
        XCTAssertGreaterThan(selfSnap.memoryBytes, 0)
        XCTAssertEqual(selfSnap.sampleDurationMs, 4.2, accuracy: 0.01)
    }

    func testProcessCollectorFindsCurrentProcess() {
        let collector = ProcessCollector()
        _ = collector.sample()
        Thread.sleep(forTimeInterval: 0.08)
        let list = collector.sample()

        let myPid = getpid()
        guard let current = list.first(where: { $0.pid == myPid }) else {
            XCTFail("Expected ProcessCollector to include current process \(myPid)")
            return
        }
        XCTAssertTrue(current.metricsAccessible)
        XCTAssertGreaterThan(current.memoryBytes, 0)
        XCTAssertFalse(current.name.isEmpty)

        let tree = ProcessCollector.buildTree(from: list)
        XCTAssertEqual(tree.count, list.count)
    }

    func testInspectorDetectsOpenFileAndListeningSocket() throws {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("krono-file-lock-test-\(UUID().uuidString).txt")
        try "hello".write(to: tmpURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let handle = try FileHandle(forReadingFrom: tmpURL)
        defer { try? handle.close() }

        let holders = InspectorService.findFileHolders(targetPath: tmpURL.path)
        let myPid = getpid()
        XCTAssertTrue(
            holders.contains(where: { $0.pid == myPid }),
            "Expected current PID \(myPid) to be listed as holding \(tmpURL.path)"
        )

        let sockFd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(sockFd, 0)
        defer { close(sockFd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sockFd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bindRes, 0)
        XCTAssertEqual(listen(sockFd, 1), 0)

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(sockFd, $0, &boundLen)
            }
        }
        XCTAssertEqual(nameRes, 0)
        let port = UInt16(bigEndian: boundAddr.sin_port)
        XCTAssertGreaterThan(port, 0)

        let conns = InspectorService.listPortConnections(filter: "\(port)")
        XCTAssertTrue(
            conns.contains(where: { $0.pid == myPid && $0.localPort == port && $0.state == "LISTEN" }),
            "Expected listening socket on port \(port) for PID \(myPid)"
        )
    }

    func testHistoryStoreRecordsDetectsGapsRollsUpAndFindsPeaks() throws {
        let dbURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("krono-history-test-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: dbURL)
            try? FileManager.default.removeItem(atPath: dbURL.path + "-wal")
            try? FileManager.default.removeItem(atPath: dbURL.path + "-shm")
        }

        let store = try HistoryStore(databasePath: dbURL.path)
        let base = Date(timeIntervalSince1970: 1_760_000_000)

        func makeSnapshot(
            offsetSec: TimeInterval,
            cpu: Double,
            memUsed: UInt64,
            diskFree: UInt64 = 100_000_000_000
        ) -> SystemSnapshot {
            SystemSnapshot(
                timestamp: base.addingTimeInterval(offsetSec),
                cpuTotal: cpu,
                cpuUser: cpu * 0.7,
                cpuSystem: cpu * 0.3,
                perCoreUsage: [cpu],
                memory: MemoryInfo(
                    totalBytes: 16 * 1024 * 1024 * 1024,
                    usedBytes: memUsed,
                    activeBytes: memUsed / 2,
                    wiredBytes: memUsed / 4,
                    compressedBytes: memUsed / 4,
                    cachedBytes: 1024 * 1024 * 1024,
                    swapUsedBytes: 0,
                    swapTotalBytes: 0,
                    pressure: .normal
                ),
                disk: DiskIOInfo(
                    readBytesPerSec: 1_048_576,
                    writeBytesPerSec: 524_288,
                    readOpsPerSec: 10,
                    writeOpsPerSec: 5,
                    rootVolumeTotalBytes: 500_000_000_000,
                    rootVolumeAvailableBytes: diskFree
                ),
                network: NetworkIOInfo(rxBytesPerSec: 50_000, txBytesPerSec: 10_000),
                gpu: GPUInfo(
                    model: "Apple Test GPU",
                    deviceUtilization: cpu / 2.0,
                    rendererUtilization: cpu / 2.0,
                    tilerUtilization: 5,
                    inUseMemoryBytes: 512 * 1024 * 1024,
                    available: true
                ),
                thermal: .nominal,
                loadAvg: (1.0, 1.0, 1.0),
                battery: BatteryInfo(present: true, percent: 85, isCharging: true),
                selfMetrics: SelfMetrics(
                    pid: 9999,
                    cpuPercent: 0.8,
                    memoryBytes: 42 * 1024 * 1024,
                    residentBytes: 48 * 1024 * 1024,
                    sampleDurationMs: 6.5
                )
            )
        }

        let heavyProc = ProcessSample(
            pid: 4242,
            ppid: 1,
            uid: 501,
            name: "HeavyBuild",
            executablePath: "/usr/local/bin/HeavyBuild",
            cpuPercent: 92.5,
            memoryBytes: 2_500_000_000,
            diskReadBytesPerSec: 20_000_000,
            diskWriteBytesPerSec: 15_000_000,
            threadCount: 16,
            startTime: base.timeIntervalSince1970 - 100,
            metricsAccessible: true
        )
        let idleProc = ProcessSample(
            pid: 1001,
            ppid: 1,
            uid: 501,
            name: "IdleHelper",
            executablePath: "/usr/bin/IdleHelper",
            cpuPercent: 1.5,
            memoryBytes: 120_000_000,
            diskReadBytesPerSec: 0,
            diskWriteBytesPerSec: 0,
            threadCount: 2,
            startTime: base.timeIntervalSince1970 - 500,
            metricsAccessible: true
        )

        store.record(snapshot: makeSnapshot(offsetSec: 0, cpu: 15, memUsed: 4_000_000_000), processes: [idleProc])
        store.record(snapshot: makeSnapshot(offsetSec: 0, cpu: 15, memUsed: 4_000_000_000, diskFree: 100_000_000_000), processes: [idleProc])
        store.record(snapshot: makeSnapshot(offsetSec: 3, cpu: 88, memUsed: 8_000_000_000, diskFree: 95_000_000_000), processes: [heavyProc, idleProc])
        store.record(snapshot: makeSnapshot(offsetSec: 300, cpu: 20, memUsed: 5_000_000_000, diskFree: 96_000_000_000), processes: [idleProc])

        let now = base.addingTimeInterval(360)
        let history = store.queryHistory(range: .fifteenMinutes, now: now, expectedSampleInterval: 3.0)
        XCTAssertEqual(history.points.count, 3)
        XCTAssertEqual(history.gaps.count, 1)
        XCTAssertEqual(history.points[0].segmentID, 0)
        XCTAssertEqual(history.points[2].segmentID, 1)
        XCTAssertEqual(history.points[0].diskFreeBytes, 100_000_000_000)
        XCTAssertEqual(history.points[0].diskTotalBytes, 500_000_000_000)
        XCTAssertEqual(history.points[1].diskFreeBytes, 95_000_000_000)
        XCTAssertEqual(history.points[1].diskTotalBytes, 500_000_000_000)

        let peak = store.findPeakTimestamp(in: .fifteenMinutes, metric: .cpu, now: now)
        XCTAssertEqual(peak, base.addingTimeInterval(3))

        let diskSpacePeak = store.findPeakTimestamp(in: .fifteenMinutes, metric: .diskSpace, now: now)
        XCTAssertEqual(diskSpacePeak, base.addingTimeInterval(3))

        let topAtSpike = store.queryTopProcesses(around: base.addingTimeInterval(3), windowSeconds: 10, sortMetric: .cpu)
        XCTAssertEqual(topAtSpike.first?.name, "HeavyBuild")
        XCTAssertEqual(topAtSpike.first?.pid, 4242)

        let topAtDiskDrop = store.queryTopProcesses(around: base.addingTimeInterval(3), windowSeconds: 10, sortMetric: .diskSpace)
        XCTAssertEqual(topAtDiskDrop.first?.name, "HeavyBuild")

        store.rollupAndPrune(now: base.addingTimeInterval(600), rawRetentionHours: 24, rollupRetentionDays: 30)
        let stats = store.stats()
        XCTAssertEqual(stats.rawSampleCount, 3)
        XCTAssertGreaterThanOrEqual(stats.rollupBucketCount, 2)

        let rollupHistory = store.queryHistory(range: .twentyFourHours, now: base.addingTimeInterval(600))
        XCTAssertTrue(rollupHistory.usedRollup)
        XCTAssertFalse(rollupHistory.points.isEmpty)
        XCTAssertTrue(rollupHistory.points.allSatisfy { $0.diskFreeBytes > 0 && $0.diskTotalBytes == 500_000_000_000 })

        let selfSummary = store.querySelfOverheadSummary(hours: 24, now: base.addingTimeInterval(600))
        XCTAssertEqual(selfSummary.sampleCount, 3)
        XCTAssertEqual(selfSummary.avgCpuPercent, 0.8, accuracy: 0.05)
        XCTAssertEqual(selfSummary.avgMemoryBytes, 42 * 1024 * 1024)
    }

    func testReadOnlyMCPServerProtocolAndTools() throws {
        let dbURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("krono-mcp-test-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: dbURL)
            try? FileManager.default.removeItem(atPath: dbURL.path + "-wal")
            try? FileManager.default.removeItem(atPath: dbURL.path + "-shm")
        }

        let store = try HistoryStore(databasePath: dbURL.path)
        let now = Date()
        let snap = SystemSnapshot(
            timestamp: now.addingTimeInterval(-30),
            cpuTotal: 91.5,
            cpuUser: 70,
            cpuSystem: 21.5,
            perCoreUsage: [91.5],
            memory: MemoryInfo(
                totalBytes: 16 * 1024 * 1024 * 1024,
                usedBytes: 12 * 1024 * 1024 * 1024,
                activeBytes: 6 * 1024 * 1024 * 1024,
                wiredBytes: 3 * 1024 * 1024 * 1024,
                compressedBytes: 3 * 1024 * 1024 * 1024,
                cachedBytes: 1024 * 1024 * 1024,
                swapUsedBytes: 0,
                swapTotalBytes: 0,
                pressure: .warning
            ),
            disk: DiskIOInfo(
                readBytesPerSec: 10_000_000,
                writeBytesPerSec: 5_000_000,
                readOpsPerSec: 100,
                writeOpsPerSec: 50,
                rootVolumeTotalBytes: 500_000_000_000,
                rootVolumeAvailableBytes: 50_000_000_000
            ),
            network: NetworkIOInfo(rxBytesPerSec: 1024, txBytesPerSec: 1024),
            gpu: GPUInfo(model: "TestGPU", deviceUtilization: 30, rendererUtilization: 30, tilerUtilization: 10, inUseMemoryBytes: 0, available: true),
            thermal: .fair,
            loadAvg: (4.2, 3.1, 2.0),
            battery: BatteryInfo(present: true, percent: 70, isCharging: false),
            selfMetrics: SelfMetrics(pid: 123, cpuPercent: 0.6, memoryBytes: 50 * 1024 * 1024, residentBytes: 55 * 1024 * 1024, sampleDurationMs: 5.0)
        )
        let culprit = ProcessSample(
            pid: 7777,
            ppid: 1,
            uid: 501,
            name: "RunawayCompiler",
            executablePath: "/usr/bin/RunawayCompiler",
            cpuPercent: 95.0,
            memoryBytes: 3_000_000_000,
            diskReadBytesPerSec: 0,
            diskWriteBytesPerSec: 0,
            threadCount: 8,
            startTime: now.timeIntervalSince1970 - 120,
            metricsAccessible: true
        )
        store.record(snapshot: snap, processes: [culprit])

        let server = MCPServer(databasePath: dbURL.path, respectUserToggle: false)

        let initReply = server.handleMessage(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}"#)
        XCTAssertNotNil(initReply)
        XCTAssertTrue(initReply!.contains("\"name\":\"krono\""))

        let listReply = server.handleMessage(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#)
        XCTAssertNotNil(listReply)
        XCTAssertTrue(listReply!.contains("investigate_lag"))
        XCTAssertTrue(listReply!.contains("get_self_overhead"))
        XCTAssertTrue(listReply!.contains("disk_space"))

        let lagReply = server.handleMessage(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"investigate_lag","arguments":{"range":"15m","metric":"cpu"}}}"#)
        XCTAssertNotNil(lagReply)
        XCTAssertTrue(lagReply!.contains("RunawayCompiler"))

        let selfReply = server.handleMessage(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_self_overhead","arguments":{"hours":24}}}"#)
        XCTAssertNotNil(selfReply)
        XCTAssertTrue(selfReply!.contains("healthy_lightweight"))
    }
}
