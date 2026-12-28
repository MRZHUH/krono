import Charts
import KronoCore
import SwiftUI

struct PerformanceView: View {
    @ObservedObject var engine: MonitorEngine
    @State private var selfSummary: SelfOverheadSummary?
    @State private var appearPulse: Int = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let snap = engine.latestSnapshot {
                    topSummaryBar(snap)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        cpuCard(snap)
                        memoryCard(snap)
                        diskCard(snap)
                        networkCard(snap)
                        gpuCard(snap)
                        systemStatusCard(snap)
                    }
                    selfOverheadCard(snap)
                } else {
                    ProgressView("正在读取系统指标…")
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(16)
        }
        .onAppear {
            appearPulse += 1
            refreshSelfSummary()
        }
        .onReceive(engine.$latestSnapshot) { _ in
            if selfSummary == nil { refreshSelfSummary() }
        }
    }

    private func cardHeader(_ title: String, systemImage: String, tint: Color = .primary) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: appearPulse)
            Text(title)
                .font(.headline)
        }
    }

    private func topSummaryBar(_ snap: SystemSnapshot) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(engine.cpuBrandString)
                    .font(.title3.bold())
                Text("\(engine.logicalCoreCount) 核心 · 内存 \(Formatters.bytes(snap.memory.totalBytes)) · 负载 \(String(format: "%.2f / %.2f / %.2f", snap.loadAvg.0, snap.loadAvg.1, snap.loadAvg.2))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("暂停刷新", isOn: $engine.isLivePaused)
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private func cpuCard(_ snap: SystemSnapshot) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    cardHeader("CPU", systemImage: "cpu", tint: .blue)
                    Spacer()
                    Text(Formatters.percent(snap.cpuTotal))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(.blue)
                }
                Text("用户 \(Formatters.percent(snap.cpuUser)) · 系统 \(Formatters.percent(snap.cpuSystem))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Chart(engine.recentSnapshots) { item in
                    AreaMark(x: .value("时间", item.timestamp), y: .value("CPU", item.cpuTotal))
                        .foregroundStyle(.blue.opacity(0.18))
                    LineMark(x: .value("时间", item.timestamp), y: .value("CPU", item.cpuTotal))
                        .foregroundStyle(.blue)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: 0...100)
                .frame(height: 95)

                if !snap.perCoreUsage.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: min(7, max(4, snap.perCoreUsage.count / 2))), spacing: 6) {
                        ForEach(Array(snap.perCoreUsage.enumerated()), id: \.offset) { idx, usage in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text("C\(idx)").font(.caption2).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(String(format: "%.0f%%", usage))
                                        .font(.caption2.monospacedDigit())
                                }
                                ProgressView(value: min(100, usage), total: 100)
                                    .tint(usage > 80 ? .red : .blue)
                            }
                        }
                    }
                }
            }
            .padding(6)
        }
    }

    private func memoryCard(_ snap: SystemSnapshot) -> some View {
        let pressureElevated = snap.memory.pressure != .normal
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    cardHeader("内存", systemImage: "memorychip", tint: .purple)
                    Spacer()
                    Text("\(Formatters.bytes(snap.memory.usedBytes)) / \(Formatters.bytes(snap.memory.totalBytes))")
                        .font(.callout.bold().monospacedDigit())
                        .foregroundStyle(.purple)
                }
                HStack {
                    HStack(spacing: 4) {
                        if pressureElevated {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(snap.memory.pressure == .critical ? .red : .orange)
                        }
                        Text("内存压力: \(snap.memory.pressure.label)")
                            .foregroundStyle(snap.memory.pressure == .normal ? .green : (snap.memory.pressure == .critical ? .red : .orange))
                    }
                    Spacer()
                    Text("Swap: \(Formatters.bytes(snap.memory.swapUsedBytes))")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.monospacedDigit())

                Chart(engine.recentSnapshots) { item in
                    AreaMark(x: .value("时间", item.timestamp), y: .value("内存", item.memory.usedPercent))
                        .foregroundStyle(.purple.opacity(0.18))
                    LineMark(x: .value("时间", item.timestamp), y: .value("内存", item.memory.usedPercent))
                        .foregroundStyle(.purple)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: 0...100)
                .frame(height: 95)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow {
                        Text("应用活跃").foregroundStyle(.secondary)
                        Text(Formatters.bytes(snap.memory.activeBytes))
                            .monospacedDigit()
                        Text("联动内存").foregroundStyle(.secondary)
                        Text(Formatters.bytes(snap.memory.wiredBytes))
                            .monospacedDigit()
                    }
                    GridRow {
                        Text("已压缩").foregroundStyle(.secondary)
                        Text(Formatters.bytes(snap.memory.compressedBytes))
                            .monospacedDigit()
                        Text("文件缓存").foregroundStyle(.secondary)
                        Text(Formatters.bytes(snap.memory.cachedBytes))
                            .monospacedDigit()
                    }
                }
                .font(.caption)
            }
            .padding(6)
        }
    }

    private func diskCard(_ snap: SystemSnapshot) -> some View {
        let available = snap.disk.rootVolumeAvailableBytes
        let criticalLimit: UInt64 = 15 * 1024 * 1024 * 1024
        let warningBadgeLimit: UInt64 = 20 * 1024 * 1024 * 1024
        let lowLimit: UInt64 = 25 * 1024 * 1024 * 1024
        let isCritical = available < criticalLimit
        let isWarningBadge = available < warningBadgeLimit
        let isLow = available < lowLimit
        let spaceColor: Color = isCritical ? .red : (isLow ? .orange : .indigo)

        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    cardHeader("磁盘空间与 I/O", systemImage: "internaldrive", tint: spaceColor)
                    Spacer()
                    HStack(spacing: 4) {
                        if isWarningBadge {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(isCritical ? .red : .orange)
                        }
                        Text("可用 \(Formatters.bytes(available))")
                            .font(.callout.bold().monospacedDigit())
                            .foregroundStyle(isCritical ? .red : (isLow ? .orange : .indigo))
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: min(100, max(0, snap.disk.rootVolumeUsedPercent)), total: 100)
                        .tint(spaceColor)

                    HStack(spacing: 10) {
                        Text("已用 \(Formatters.bytes(snap.disk.rootVolumeUsedBytes)) (\(Formatters.percent(snap.disk.rootVolumeUsedPercent)))")
                        if snap.disk.rootVolumePurgeableBytes > 0 {
                            Text("· 可清除缓存 \(Formatters.bytes(snap.disk.rootVolumePurgeableBytes))")
                        }
                        Spacer(minLength: 0)
                        Text("总 \(Formatters.bytes(snap.disk.rootVolumeTotalBytes))")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(8)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))

                HStack {
                    Text("读 \(Formatters.bytesPerSec(snap.disk.readBytesPerSec))")
                        .foregroundStyle(.orange)
                    Text("·")
                    Text("写 \(Formatters.bytesPerSec(snap.disk.writeBytesPerSec))")
                        .foregroundStyle(.red)
                    Spacer()
                    Text(String(format: "%.0f/%.0f IOPS", snap.disk.readOpsPerSec, snap.disk.writeOpsPerSec))
                        .foregroundStyle(.secondary)
                }
                .font(.caption.monospacedDigit())

                Chart(engine.recentSnapshots) { item in
                    LineMark(
                        x: .value("时间", item.timestamp),
                        y: .value("读", item.disk.readBytesPerSec / (1024 * 1024)),
                        series: .value("类型", "读")
                    )
                    .foregroundStyle(.orange)
                    LineMark(
                        x: .value("时间", item.timestamp),
                        y: .value("写", item.disk.writeBytesPerSec / (1024 * 1024)),
                        series: .value("类型", "写")
                    )
                    .foregroundStyle(.red)
                }
                .chartXAxis(.hidden)
                .chartYAxisLabel("MB/s")
                .frame(height: 95)
            }
            .padding(6)
        }
    }

    private func networkCard(_ snap: SystemSnapshot) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    cardHeader("网络流量", systemImage: "arrow.up.arrow.down.circle", tint: .green)
                    Spacer()
                }
                HStack {
                    Text("下行 \(Formatters.bytesPerSec(snap.network.rxBytesPerSec))")
                        .foregroundStyle(.green)
                    Text("·")
                    Text("上行 \(Formatters.bytesPerSec(snap.network.txBytesPerSec))")
                        .foregroundStyle(.teal)
                    Spacer()
                }
                .font(.caption.monospacedDigit())

                Chart(engine.recentSnapshots) { item in
                    LineMark(
                        x: .value("时间", item.timestamp),
                        y: .value("下行", item.network.rxBytesPerSec / (1024 * 1024)),
                        series: .value("方向", "下行")
                    )
                    .foregroundStyle(.green)
                    LineMark(
                        x: .value("时间", item.timestamp),
                        y: .value("上行", item.network.txBytesPerSec / (1024 * 1024)),
                        series: .value("方向", "上行")
                    )
                    .foregroundStyle(.teal)
                }
                .chartXAxis(.hidden)
                .chartYAxisLabel("MB/s")
                .frame(height: 95)
            }
            .padding(6)
        }
    }

    private func gpuCard(_ snap: SystemSnapshot) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    cardHeader("GPU", systemImage: "rectangle.3.group", tint: .pink)
                    Spacer()
                    Text(snap.gpu.available ? Formatters.percent(snap.gpu.deviceUtilization) : "不可用")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(.pink)
                }
                Text("\(snap.gpu.model) · 显存占用 \(Formatters.bytes(snap.gpu.inUseMemoryBytes))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Chart(engine.recentSnapshots) { item in
                    AreaMark(x: .value("时间", item.timestamp), y: .value("GPU", item.gpu.deviceUtilization))
                        .foregroundStyle(.pink.opacity(0.18))
                    LineMark(x: .value("时间", item.timestamp), y: .value("GPU", item.gpu.deviceUtilization))
                        .foregroundStyle(.pink)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: 0...100)
                .frame(height: 95)

                Text("渲染器 \(Formatters.percent(snap.gpu.rendererUtilization)) · Tiler \(Formatters.percent(snap.gpu.tilerUtilization))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        }
    }

    private func systemStatusCard(_ snap: SystemSnapshot) -> some View {
        let thermalElevated = snap.thermal != .nominal
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                cardHeader("温控与电源", systemImage: "thermometer.medium", tint: thermalElevated ? .orange : .teal)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Text("热状态").foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            if thermalElevated {
                                Image(systemName: "flame.fill")
                                    .foregroundStyle(snap.thermal == .critical ? .red : .orange)
                            }
                            Text(snap.thermal.label)
                                .foregroundStyle(snap.thermal == .nominal ? .green : (snap.thermal == .critical ? .red : .orange))
                        }
                    }
                    GridRow {
                        Text("电池").foregroundStyle(.secondary)
                        if snap.battery.present {
                            Text("\(snap.battery.percent)%（\(snap.battery.isCharging ? "充电中" : "使用电池")）")
                                .monospacedDigit()
                        } else {
                            Text("桌面供电 / 无电池")
                        }
                    }
                    GridRow {
                        Text("磁盘总容量").foregroundStyle(.secondary)
                        Text(Formatters.bytes(snap.disk.rootVolumeTotalBytes)).monospacedDigit()
                    }
                    GridRow {
                        Text("活动进程数").foregroundStyle(.secondary)
                        Text("\(engine.processes.count)")
                            .monospacedDigit()
                    }
                }
                .font(.callout)
                Spacer()
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func selfOverheadCard(_ snap: SystemSnapshot) -> some View {
        let m = snap.selfMetrics
        let healthy = m.cpuPercent <= 5.0 && m.memoryBytes <= 200 * 1024 * 1024
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    cardHeader("Krono 自身开销（防自我消耗监控）", systemImage: "gauge.with.dots.needle.33percent", tint: healthy ? .teal : .orange)
                    Spacer()
                    Text(healthy ? "轻量运行" : "开销偏高")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((healthy ? Color.green : Color.orange).opacity(0.18), in: Capsule())
                        .foregroundStyle(healthy ? .green : .orange)
                }

                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前 CPU").font(.caption).foregroundStyle(.secondary)
                        Text(Formatters.percent(m.cpuPercent))
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(.teal)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("物理内存占用").font(.caption).foregroundStyle(.secondary)
                        Text(Formatters.bytes(m.memoryBytes))
                            .font(.title3.bold().monospacedDigit())
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("单次采样耗时").font(.caption).foregroundStyle(.secondary)
                        Text(String(format: "%.1f ms", m.sampleDurationMs))
                            .font(.title3.bold().monospacedDigit())
                    }
                    if let s = selfSummary, s.sampleCount > 0 {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("24h 自身均值 / 峰值 CPU").font(.caption).foregroundStyle(.secondary)
                            Text("\(Formatters.percent(s.avgCpuPercent)) / \(Formatters.percent(s.maxCpuPercent))")
                                .font(.callout.bold().monospacedDigit())
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("24h 均值内存 / 库体积").font(.caption).foregroundStyle(.secondary)
                            Text("\(Formatters.bytes(s.avgMemoryBytes)) / \(Formatters.bytes(s.databaseSizeBytes))")
                                .font(.callout.bold().monospacedDigit())
                        }
                    }
                    Spacer()
                }

                Text("提示：关闭主窗口后保留菜单栏运行时，Krono 会停止刷新前端列表与图表，仅保持后台低频写入，可进一步降低自身 CPU 与内存。可在“历史回溯 -> 自身开销”查看长期曲线。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        }
    }

    private func refreshSelfSummary() {
        let store = engine.historyStore
        Task.detached(priority: .utility) {
            let summary = store.querySelfOverheadSummary(hours: 24)
            await MainActor.run {
                selfSummary = summary
            }
        }
    }
}
