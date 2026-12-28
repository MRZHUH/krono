import AppKit
import Charts
import KronoCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

struct KronoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let engine: MonitorEngine
    @Environment(\.openWindow) private var openWindow

    init() {
        let dbURL = HistoryStore.defaultDatabaseURL()
        let store: HistoryStore
        do {
            store = try HistoryStore(databasePath: dbURL.path)
        } catch {
            let fallback = NSTemporaryDirectory() + "krono-history.sqlite"
            store = try! HistoryStore(databasePath: fallback)
        }
        self.engine = MonitorEngine(historyStore: store)
    }

    var body: some Scene {
        Window("Krono", id: "main") {
            MainView(engine: engine)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1120, height: 740)

        MenuBarExtra {
            MenuBarPopoverHost(engine: engine, openMainWindow: {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            })
        } label: {
            MenuBarLabelView(engine: engine)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabelView: View {
    @ObservedObject var engine: MonitorEngine

    var body: some View {
        let cpu = engine.latestSnapshot?.cpuTotal ?? 0
        let mem = engine.latestSnapshot?.memory.usedPercent ?? 0
        Text(String(format: "CPU %.0f%% · %.0f%%", cpu, mem))
            .monospacedDigit()
    }
}

private struct MenuBarPopoverHost: View {
    let engine: MonitorEngine
    let openMainWindow: () -> Void
    @State private var isVisible = false

    var body: some View {
        Group {
            if isVisible {
                MenuBarPopoverView(engine: engine, openMainWindow: openMainWindow)
            } else {
                Color.clear.frame(width: 350, height: 10)
            }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var engine: MonitorEngine
    let openMainWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection

            if let snap = engine.latestSnapshot {
                sparklineSection(snap)
                diskSpaceSection(snap)
                liveMetricsStrip(snap)
                selfOverheadPill(snap)
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在采集系统指标…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 80)
            }

            Divider()

            topProcessesSection

            Divider()

            HStack {
                Button("打开主窗口") {
                    openMainWindow()
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .frame(width: 350)
    }

    private var headerSection: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "record.circle.fill")
                    .foregroundStyle(engine.isLivePaused ? .yellow : .green)
                    .symbolEffect(.bounce, value: engine.isLivePaused)
                Text("Krono 监控中")
                    .font(.headline)
            }
            Spacer()
            Text("\(Int(engine.samplingInterval))s 采样")
                .font(.caption2.monospacedDigit().weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary.opacity(0.6), in: Capsule())
                .foregroundStyle(.secondary)
        }
    }

    private func sparklineSection(_ snap: SystemSnapshot) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "cpu")
                        .font(.caption)
                        .foregroundStyle(.blue)
                    Text("CPU")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(Formatters.percent(snap.cpuTotal))
                        .font(.callout.bold().monospacedDigit())
                        .foregroundStyle(.blue)
                }

                Text("用户 \(Formatters.percent(snap.cpuUser)) · 系统 \(Formatters.percent(snap.cpuSystem))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Chart(engine.recentSnapshots) { item in
                    AreaMark(
                        x: .value("时间", item.timestamp),
                        y: .value("CPU", item.cpuTotal)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.32), Color.blue.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    LineMark(
                        x: .value("时间", item.timestamp),
                        y: .value("CPU", item.cpuTotal)
                    )
                    .foregroundStyle(Color.blue)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: 0...100)
                .frame(height: 48)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "memorychip")
                        .font(.caption)
                        .foregroundStyle(.purple)
                    Text("内存")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(Formatters.percent(snap.memory.usedPercent))
                        .font(.callout.bold().monospacedDigit())
                        .foregroundStyle(.purple)
                }

                Text("\(Formatters.bytes(snap.memory.usedBytes)) / \(Formatters.bytes(snap.memory.totalBytes))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Chart(engine.recentSnapshots) { item in
                    AreaMark(
                        x: .value("时间", item.timestamp),
                        y: .value("内存", item.memory.usedPercent)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.purple.opacity(0.32), Color.purple.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    LineMark(
                        x: .value("时间", item.timestamp),
                        y: .value("内存", item.memory.usedPercent)
                    )
                    .foregroundStyle(Color.purple)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: 0...100)
                .frame(height: 48)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func diskSpaceSection(_ snap: SystemSnapshot) -> some View {
        let available = snap.disk.rootVolumeAvailableBytes
        let total = snap.disk.rootVolumeTotalBytes
        let purgeable = snap.disk.rootVolumePurgeableBytes
        let criticalLimit: UInt64 = 15 * 1024 * 1024 * 1024
        let warningLimit: UInt64 = 25 * 1024 * 1024 * 1024
        let purgeableHintLimit: UInt64 = 100 * 1024 * 1024
        let isCritical = available < criticalLimit
        let isWarning = available < warningLimit
        let barColor: Color = isCritical ? .red : (isWarning ? .orange : .cyan)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "internaldrive")
                    .font(.caption)
                    .foregroundStyle(barColor)
                Text("磁盘空间")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("可用 \(Formatters.bytes(available)) / \(Formatters.bytes(total))")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(isCritical ? .red : (isWarning ? .orange : .primary))
            }

            ProgressView(value: min(100, max(0, snap.disk.rootVolumeUsedPercent)), total: 100)
                .tint(barColor)

            if purgeable > purgeableHintLimit {
                HStack {
                    Text("含可清除 \(Formatters.bytes(purgeable))")
                    Spacer()
                    Text("已用 \(Formatters.percent(snap.disk.rootVolumeUsedPercent))")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private func liveMetricsStrip(_ snap: SystemSnapshot) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("GPU")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(snap.gpu.available ? Formatters.percent(snap.gpu.deviceUtilization) : "—")
                    .font(.callout.bold().monospacedDigit())
                    .foregroundStyle(.pink)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text("磁盘读写")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("读 \(Formatters.bytesPerSec(snap.disk.readBytesPerSec))")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                Text("写 \(Formatters.bytesPerSec(snap.disk.writeBytesPerSec))")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text("网络")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("↓ \(Formatters.bytesPerSec(snap.network.rxBytesPerSec))")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.green)
                    .lineLimit(1)
                Text("↑ \(Formatters.bytesPerSec(snap.network.txBytesPerSec))")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.teal)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func selfOverheadPill(_ snap: SystemSnapshot) -> some View {
        let metrics = snap.selfMetrics
        let healthy = metrics.cpuPercent <= 5.0 && metrics.memoryBytes <= 200 * 1024 * 1024
        let pillColor: Color = healthy ? .teal : .orange

        return HStack(spacing: 6) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.caption2)
            Text("自身 CPU \(Formatters.percent(metrics.cpuPercent)) · \(Formatters.bytes(metrics.memoryBytes)) · \(String(format: "%.1fms", metrics.sampleDurationMs))")
                .font(.caption2.monospacedDigit().weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(pillColor)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(pillColor.opacity(0.14), in: Capsule())
    }

    private var topProcessesSection: some View {
        let maxCpu = max(100.0, engine.topMenuProcesses.map(\.cpuPercent).max() ?? 100.0)

        return VStack(alignment: .leading, spacing: 6) {
            Text("当前最忙进程")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(engine.topMenuProcesses) { proc in
                let ratio = min(1.0, max(0.0, proc.cpuPercent / maxCpu))
                let barTint: Color = proc.cpuPercent > 80 ? .red : .orange

                HStack(spacing: 8) {
                    Text(proc.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.quaternary)
                        Capsule()
                            .fill(barTint)
                            .frame(width: max(3, 52 * ratio))
                    }
                    .frame(width: 52, height: 4)
                    .animation(.easeOut(duration: 0.25), value: proc.cpuPercent)

                    Text(Formatters.percent(proc.cpuPercent))
                        .monospacedDigit()
                        .foregroundStyle(barTint)
                        .frame(width: 46, alignment: .trailing)

                    Text(Formatters.bytes(proc.memoryBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .trailing)
                }
                .font(.caption)
            }
        }
    }
}
