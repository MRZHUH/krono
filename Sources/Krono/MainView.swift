import KronoCore
import SwiftUI

enum NavigationSection: String, CaseIterable, Identifiable {
    case history = "历史回溯"
    case performance = "实时性能"
    case processes = "进程"
    case inspector = "端口与文件"
    case settings = "设置"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .history: return "clock.arrow.circlepath"
        case .performance: return "waveform.path.ecg"
        case .processes: return "list.bullet.rectangle"
        case .inspector: return "network"
        case .settings: return "gearshape"
        }
    }
}

struct MainView: View {
    let engine: MonitorEngine
    let initialHistoryRange: HistoryRange
    let initialHistoryMetric: HistoryMetric
    let autoPinHistoryPeak: Bool
    @State private var selection: NavigationSection

    init(
        engine: MonitorEngine,
        initialSelection: NavigationSection = .history,
        initialHistoryRange: HistoryRange = .oneHour,
        initialHistoryMetric: HistoryMetric = .cpu,
        autoPinHistoryPeak: Bool = false
    ) {
        self.engine = engine
        self.initialHistoryRange = initialHistoryRange
        self.initialHistoryMetric = initialHistoryMetric
        self.autoPinHistoryPeak = autoPinHistoryPeak
        _selection = State(initialValue: initialSelection)
    }
    @State private var iconTriggers: [NavigationSection: Int] = [:]
    @State private var hoveredSection: NavigationSection?
    @State private var openingWaveTask: Task<Void, Never>?

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(NavigationSection.allCases, selection: $selection) { section in
                    Label {
                        Text(section.rawValue)
                    } icon: {
                        sidebarIcon(for: section)
                    }
                    .contentShape(Rectangle())
                    .onHover { isHovering in
                        if isHovering {
                            hoveredSection = section
                        } else if hoveredSection == section {
                            hoveredSection = nil
                        }
                    }
                    .tag(section)
                }
                .listStyle(.sidebar)

                Divider()

                SidebarLiveCard(engine: engine)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 195, max: 230)
        } detail: {
            Group {
                switch selection {
                case .history:
                    HistoryView(
                        engine: engine,
                        initialRange: initialHistoryRange,
                        initialMetric: initialHistoryMetric,
                        autoPinPeak: autoPinHistoryPeak
                    )
                case .performance:
                    PerformanceView(engine: engine)
                case .processes:
                    ProcessesView(engine: engine)
                case .inspector:
                    InspectorView(engine: engine)
                case .settings:
                    SettingsView(engine: engine)
                }
            }
            .animation(.easeOut(duration: 0.16), value: selection)
        }
        .onAppear {
            engine.isMainWindowVisible = true
            playOpeningWave()
        }
        .onDisappear {
            engine.isMainWindowVisible = false
            openingWaveTask?.cancel()
            openingWaveTask = nil
        }
        .onChange(of: selection) { _, newSection in
            iconTriggers[newSection, default: 0] += 1
        }
        .onReceive(engine.$uiRefreshPulse.dropFirst()) { _ in
            iconTriggers[selection, default: 0] += 1
        }
    }

    @ViewBuilder
    private func sidebarIcon(for section: NavigationSection) -> some View {
        let trigger = iconTriggers[section, default: 0]
        let isHovered = hoveredSection == section

        Group {
            switch section {
            case .history:
                Image(systemName: section.icon)
                    .symbolEffect(.bounce.byLayer, value: trigger)
            case .performance:
                Image(systemName: section.icon)
                    .symbolEffect(.variableColor.iterative, value: trigger)
                    .symbolEffect(.bounce, value: trigger)
            case .processes:
                Image(systemName: section.icon)
                    .symbolEffect(.bounce.up, value: trigger)
            case .inspector:
                Image(systemName: section.icon)
                    .symbolEffect(.bounce.byLayer, value: trigger)
            case .settings:
                Image(systemName: section.icon)
                    .symbolEffect(.bounce, value: trigger)
                    .rotationEffect(.degrees(Double(trigger) * 90))
                    .animation(.spring(response: 0.42, dampingFraction: 0.68), value: trigger)
            }
        }
        .scaleEffect(isHovered ? 1.08 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hoveredSection)
    }

    private func playOpeningWave() {
        openingWaveTask?.cancel()
        openingWaveTask = Task { @MainActor in
            for section in NavigationSection.allCases {
                try? await Task.sleep(for: .milliseconds(60))
                if Task.isCancelled { return }
                iconTriggers[section, default: 0] += 1
            }
        }
    }
}

private struct SidebarLiveCard: View {
    @ObservedObject var engine: MonitorEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(engine.isLivePaused ? Color.yellow : Color.green)
                    .symbolEffect(.bounce, value: engine.isLivePaused)
                Text(engine.isLivePaused ? "界面已暂停刷新" : "后台持续记录中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let snap = engine.latestSnapshot {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("CPU \(Formatters.percent(snap.cpuTotal))")
                        Spacer()
                        Text("内存 \(Formatters.percent(snap.memory.usedPercent))")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                    let diskFreeGB = Double(snap.disk.rootVolumeAvailableBytes) / (1024.0 * 1024.0 * 1024.0)
                    let diskColor: Color = {
                        if diskFreeGB < 15.0 { return .red }
                        if diskFreeGB < 25.0 { return .orange }
                        return .secondary
                    }()
                    HStack(spacing: 4) {
                        Image(systemName: "internaldrive")
                            .font(.system(size: 9))
                            .foregroundStyle(diskColor)
                        Text(snap.disk.rootVolumeTotalBytes > 0
                            ? "可用 \(String(format: "%.1f GB", diskFreeGB))"
                            : "可用 —")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(diskColor)
                            .lineLimit(1)
                    }

                    let selfOk = snap.selfMetrics.cpuPercent <= 5.0 && snap.selfMetrics.memoryBytes <= 200 * 1024 * 1024
                    HStack(spacing: 4) {
                        Circle()
                            .fill(selfOk ? Color.teal : Color.orange)
                            .frame(width: 6, height: 6)
                        Text("自身 \(Formatters.percent(snap.selfMetrics.cpuPercent)) · \(Formatters.bytes(snap.selfMetrics.memoryBytes))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(12)
    }
}
