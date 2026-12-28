import KronoCore
import Charts
import SwiftUI

struct HistoryView: View {
    let engine: MonitorEngine
    let autoPinPeak: Bool

    @State private var selectedRange: HistoryRange
    @State private var selectedMetric: HistoryMetric

    init(
        engine: MonitorEngine,
        initialRange: HistoryRange = .oneHour,
        initialMetric: HistoryMetric = .cpu,
        autoPinPeak: Bool = false
    ) {
        self.engine = engine
        self.autoPinPeak = autoPinPeak
        _selectedRange = State(initialValue: initialRange)
        _selectedMetric = State(initialValue: initialMetric)
    }
    @State private var queryResult = HistoryQueryResult(points: [], gaps: [], usedRollup: false)
    @State private var pinnedDate: Date?
    @State private var hoverDate: Date?
    @State private var isFollowingLatest: Bool = true
    @State private var topProcesses: [HistoricalProcessSummary] = []
    @State private var peakTrigger: Int = 0
    @State private var refreshTrigger: Int = 0
    @State private var stepBackTrigger: Int = 0
    @State private var stepForwardTrigger: Int = 0
    @State private var latestTrigger: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerControls
            chartCard
            topProcessesCard
        }
        .padding(16)
        .onAppear {
            reloadHistory(preserveSelection: false)
        }
        .onChange(of: selectedRange) { _, _ in
            reloadHistory(preserveSelection: false)
        }
        .onChange(of: selectedMetric) { _, _ in
            reloadTopProcesses()
        }
        .onChange(of: pinnedDate) { _, _ in
            reloadTopProcesses()
        }
        .onReceive(engine.$latestSnapshot) { _ in
            if selectedRange == .fifteenMinutes || queryResult.points.count < 5 {
                reloadHistory(preserveSelection: true)
            }
        }
    }

    private var headerControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("时间范围", selection: $selectedRange) {
                    ForEach(HistoryRange.allCases) { range in
                        Text(range.rawValue).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 440)

                Spacer()

                HStack(spacing: 4) {
                    Button {
                        stepPinned(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .symbolEffect(.bounce, value: stepBackTrigger)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canStepBackward)
                    .help("上一采样点")

                    Button {
                        stepPinned(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .symbolEffect(.bounce, value: stepForwardTrigger)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canStepForward)
                    .help("下一采样点")
                }

                Button {
                    jumpToPeak()
                } label: {
                    Label(selectedMetric == .diskSpace ? "定位骤降" : "定位峰值", systemImage: "scope")
                        .symbolEffect(.bounce, value: peakTrigger)
                }
                .buttonStyle(.borderedProminent)
                .disabled(activePoints.isEmpty)

                Button {
                    jumpToLatest()
                } label: {
                    Label("回到最新", systemImage: "arrow.right.to.line")
                        .symbolEffect(.bounce, value: latestTrigger)
                }
                .buttonStyle(.bordered)
                .disabled(activePoints.isEmpty || isOnLatestPoint)

                Button {
                    refreshTrigger += 1
                    engine.triggerUIRefreshPulse()
                    reloadHistory(preserveSelection: true)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .rotationEffect(.degrees(Double(refreshTrigger) * 360))
                            .animation(.easeInOut(duration: 0.45), value: refreshTrigger)
                        Text("刷新")
                    }
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 10) {
                Picker("指标", selection: $selectedMetric) {
                    ForEach(HistoryMetric.allCases) { metric in
                        Text(metric.rawValue).tag(metric)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 660)

                Spacer()
            }
        }
    }

    private var chartCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(selectedMetric.rawValue) 历史趋势（\(selectedRange.rawValue)）")
                            .font(.headline)
                        Text("点击或拖动曲线锁定任意时刻，悬停可预览数值；灰色区块代表休眠或未运行间隙。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        if let hovered = hoverPoint, hovered.id != pinnedPoint?.id {
                            hoverPointBadge(hovered)
                                .transition(.opacity)
                        }
                        if let pinned = pinnedPoint {
                            pinnedPointBadge(pinned)
                        }
                    }
                    .animation(.easeOut(duration: 0.14), value: hoverPoint?.id)
                }

                if queryResult.points.isEmpty {
                    ContentUnavailableView(
                        "正在积累历史数据",
                        systemImage: "chart.xyaxis.line",
                        description: Text("Krono 正在后台持续采样，几秒后这里会出现可回溯的历史曲线。")
                    )
                    .frame(height: 240)
                } else if selectedMetric == .diskSpace && !hasDiskSpaceData {
                    ContentUnavailableView(
                        "尚无磁盘空间历史记录",
                        systemImage: "internaldrive",
                        description: Text("当前时间范围内的历史记录为升级前采集，新的采样将立即开始记录根卷可用空间，请稍后刷新查看。")
                    )
                    .frame(height: 240)
                } else {
                    let plottedPoints = chartPoints
                    let yLowerBound = yAxisDomain.lowerBound

                    Chart {
                        ForEach(queryResult.gaps) { gap in
                            RectangleMark(
                                xStart: .value("间隙开始", gap.start),
                                xEnd: .value("间隙结束", gap.end)
                            )
                            .foregroundStyle(.gray.opacity(0.14))
                        }

                        ForEach(plottedPoints) { point in
                            AreaMark(
                                x: .value("时间", point.timestamp),
                                yStart: .value("基线", yLowerBound),
                                yEnd: .value(selectedMetric.rawValue, point.value(for: selectedMetric)),
                                series: .value("分段", point.segmentID)
                            )
                            .foregroundStyle(metricColor.opacity(0.16))

                            LineMark(
                                x: .value("时间", point.timestamp),
                                y: .value(selectedMetric.rawValue, point.value(for: selectedMetric)),
                                series: .value("分段", point.segmentID)
                            )
                            .foregroundStyle(metricColor)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        }

                        if queryResult.usedRollup && (selectedMetric == .cpu || selectedMetric == .gpu) {
                            ForEach(plottedPoints) { point in
                                let peakVal = selectedMetric == .cpu ? point.cpuMax : point.gpuMax
                                LineMark(
                                    x: .value("时间", point.timestamp),
                                    y: .value("峰值", peakVal),
                                    series: .value("峰值分段", "peak-\(point.segmentID)")
                                )
                                .foregroundStyle(metricColor.opacity(0.45))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            }
                        }

                        if queryResult.usedRollup && selectedMetric == .selfOverhead {
                            ForEach(plottedPoints) { point in
                                LineMark(
                                    x: .value("时间", point.timestamp),
                                    y: .value("峰值", point.selfCpuMax),
                                    series: .value("峰值分段", "selfpeak-\(point.segmentID)")
                                )
                                .foregroundStyle(metricColor.opacity(0.45))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            }
                        }

                        if let hovered = hoverPoint, hovered.id != pinnedPoint?.id {
                            RuleMark(x: .value("悬停时刻", hovered.timestamp))
                                .foregroundStyle(.primary.opacity(0.35))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))

                            if selectedMetric != .diskSpace || hovered.diskTotalBytes > 0 {
                                PointMark(
                                    x: .value("悬停时刻", hovered.timestamp),
                                    y: .value(selectedMetric.rawValue, hovered.value(for: selectedMetric))
                                )
                                .symbolSize(48)
                                .foregroundStyle(metricColor.opacity(0.55))
                            }
                        }

                        if let pinned = pinnedPoint {
                            RuleMark(x: .value("锁定时刻", pinned.timestamp))
                                .foregroundStyle(metricColor.opacity(0.85))
                                .lineStyle(StrokeStyle(lineWidth: 2))

                            if selectedMetric != .diskSpace || pinned.diskTotalBytes > 0 {
                                PointMark(
                                    x: .value("锁定时刻", pinned.timestamp),
                                    y: .value(selectedMetric.rawValue, pinned.value(for: selectedMetric))
                                )
                                .symbol {
                                    ZStack {
                                        Circle()
                                            .fill(metricColor.opacity(0.24))
                                            .frame(width: 18, height: 18)
                                        Circle()
                                            .fill(metricColor)
                                            .frame(width: 10, height: 10)
                                            .overlay(
                                                Circle()
                                                    .stroke(Color.white, lineWidth: 2)
                                            )
                                    }
                                }
                            }
                        }
                    }
                    .chartYAxisLabel(yAxisUnit)
                    .chartYScale(domain: yAxisDomain)
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            updatePinnedDate(at: value.location, proxy: proxy, geo: geo)
                                        }
                                        .onEnded { value in
                                            updatePinnedDate(at: value.location, proxy: proxy, geo: geo)
                                        }
                                )
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location):
                                        updateHoverDate(at: location, proxy: proxy, geo: geo)
                                    case .ended:
                                        hoverDate = nil
                                    }
                                }
                        }
                    }
                    .frame(height: 240)
                }

                HStack(spacing: 16) {
                    Text("数据点: \(queryResult.points.count)")
                        .contentTransition(.numericText())
                    Text("数据源: \(queryResult.usedRollup ? "1 分钟聚合表" : "高精度原始表")")
                    if !queryResult.gaps.isEmpty {
                        Text("检测到 \(queryResult.gaps.count) 段休眠/中断间隙")
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(8)
        }
    }

    private var topProcessesCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("该时段最忙进程")
                        .font(.headline)
                    if let target = pinnedPoint?.timestamp ?? queryResult.points.last?.timestamp {
                        let half = selectedRange.selectionWindowSeconds / 2.0
                        let from = target.addingTimeInterval(-half)
                        let to = target.addingTimeInterval(half)
                        Text("\(Self.timeFormatter.string(from: from)) – \(Self.timeFormatter.string(from: to))")
                            .font(.caption.monospacedDigit())
                            .contentTransition(.numericText())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    Spacer()
                    Text(processSortSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if topProcesses.isEmpty {
                    Text("该时间窗口暂无进程采样记录（可能处于休眠或未运行间隙）。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140, alignment: .center)
                } else {
                    Table(topProcesses) {
                        TableColumn("进程") { proc in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(proc.name).fontWeight(.medium)
                                if !proc.executablePath.isEmpty {
                                    Text(proc.executablePath)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                        }
                        .width(min: 200, ideal: 280)

                        TableColumn("PID") { proc in
                            Text("\(proc.pid)").monospacedDigit()
                        }
                        .width(60)

                        TableColumn("平均 CPU") { proc in
                            Text(Formatters.percent(proc.avgCpu))
                                .monospacedDigit()
                                .foregroundStyle(proc.avgCpu >= 50 ? .red : .primary)
                        }
                        .width(78)

                        TableColumn("峰值 CPU") { proc in
                            Text(Formatters.percent(proc.maxCpu))
                                .monospacedDigit()
                                .foregroundStyle(proc.maxCpu >= 80 ? .orange : .secondary)
                        }
                        .width(78)

                        TableColumn("峰值内存") { proc in
                            Text(Formatters.bytes(proc.maxMemoryBytes))
                                .monospacedDigit()
                        }
                        .width(90)

                        TableColumn("磁盘读/写") { proc in
                            Text("\(Formatters.bytesPerSec(proc.avgDiskReadBytesPerSec)) / \(Formatters.bytesPerSec(proc.avgDiskWriteBytesPerSec))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .width(min: 140, ideal: 170)
                    }
                }
            }
            .padding(8)
        }
    }

    private func pinnedPointBadge(_ point: HistoryPoint) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 5) {
                    Label(isFollowingLatest ? "最新 · 已锁定" : "已锁定", systemImage: "pin.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(metricColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(metricColor.opacity(0.14), in: Capsule())
                    Text(Self.dateTimeFormatter.string(from: point.timestamp))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Text(metricReadingText(point))
                    .font(.callout.monospacedDigit().bold())
                    .foregroundStyle(metricColor)
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .animation(.easeOut(duration: 0.18), value: point.id)
    }

    private func hoverPointBadge(_ point: HistoryPoint) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 4) {
                Text("悬停预览")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
                Text(Self.timeFormatter.string(from: point.timestamp))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Text(metricReadingText(point))
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.primary.opacity(0.85))
                .contentTransition(.numericText())
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
        )
    }

    private func metricReadingText(_ point: HistoryPoint) -> String {
        switch selectedMetric {
        case .cpu:
            return "均值 \(Formatters.percent(point.cpuAvg)) · 峰值 \(Formatters.percent(point.cpuMax))"
        case .memory:
            return "\(Formatters.bytes(point.memUsedBytes)) (\(Formatters.percent(point.memPercent)))"
        case .disk:
            return "读 \(Formatters.bytesPerSec(point.diskReadBytesPerSec)) · 写 \(Formatters.bytesPerSec(point.diskWriteBytesPerSec))"
        case .diskSpace:
            if point.diskTotalBytes == 0 {
                return "暂无空间采样"
            }
            return "可用 \(Formatters.bytes(point.diskFreeBytes)) · 已用 \(Formatters.bytes(point.diskUsedBytes)) (\(Formatters.percent(point.diskUsedPercent)))"
        case .network:
            return "↓ \(Formatters.bytesPerSec(point.netRxBytesPerSec)) · ↑ \(Formatters.bytesPerSec(point.netTxBytesPerSec))"
        case .gpu:
            return "均值 \(Formatters.percent(point.gpuAvg)) · 峰值 \(Formatters.percent(point.gpuMax))"
        case .selfOverhead:
            return "自身 CPU \(Formatters.percent(point.selfCpuAvg)) · 内存 \(Formatters.bytes(point.selfMemAvgBytes)) · 采样 \(String(format: "%.1fms", point.selfSampleMsAvg))"
        }
    }

    private var processSortSubtitle: String {
        if selectedMetric == .diskSpace {
            return "按磁盘写入速率排序（定位空间变化时的写入大户）"
        }
        return "按 \(selectedMetric.rawValue) 排序"
    }

    private var metricColor: Color {
        switch selectedMetric {
        case .cpu: return .blue
        case .memory: return .purple
        case .disk: return .orange
        case .diskSpace: return .indigo
        case .network: return .green
        case .gpu: return .pink
        case .selfOverhead: return .teal
        }
    }

    private var yAxisUnit: String {
        switch selectedMetric {
        case .cpu, .memory, .gpu, .selfOverhead: return "%"
        case .disk, .network: return "MB/s"
        case .diskSpace: return "GB"
        }
    }

    private var yAxisDomain: ClosedRange<Double> {
        switch selectedMetric {
        case .cpu, .memory, .gpu:
            return 0...100
        case .selfOverhead:
            let maxVal = queryResult.points.map(\.selfCpuMax).max() ?? 5.0
            return 0...max(5.0, maxVal * 1.25)
        case .disk, .network:
            let maxVal = queryResult.points.map { $0.value(for: selectedMetric) }.max() ?? 1.0
            return 0...max(1.0, maxVal * 1.15)
        case .diskSpace:
            let freeValues = queryResult.points
                .filter { $0.diskFreeBytes > 0 }
                .map(\.diskFreeGB)
            guard let minGB = freeValues.min(), let maxGB = freeValues.max() else {
                return 0...100
            }
            let pad = max(1.0, (maxGB - minGB) * 0.25)
            let lower = max(0, minGB - pad)
            let upper = maxGB + pad
            return lower...max(lower + 1.0, upper)
        }
    }

    private var hasDiskSpaceData: Bool {
        queryResult.points.contains { $0.diskTotalBytes > 0 }
    }

    private var chartPoints: [HistoryPoint] {
        if selectedMetric == .diskSpace {
            return queryResult.points.filter { $0.diskTotalBytes > 0 }
        }
        return queryResult.points
    }

    private var activePoints: [HistoryPoint] {
        let pts = chartPoints
        return pts.isEmpty ? queryResult.points : pts
    }

    private var pinnedPoint: HistoryPoint? {
        if let pinnedDate {
            return nearestPoint(to: pinnedDate)
        }
        return activePoints.last
    }

    private var hoverPoint: HistoryPoint? {
        guard let hoverDate else { return nil }
        return nearestPoint(to: hoverDate)
    }

    private var pinnedIndex: Int? {
        guard let pinned = pinnedPoint else { return nil }
        return activePoints.firstIndex { $0.id == pinned.id }
    }

    private var canStepBackward: Bool {
        guard let idx = pinnedIndex else { return false }
        return idx > 0
    }

    private var canStepForward: Bool {
        guard let idx = pinnedIndex else { return false }
        return idx < activePoints.count - 1
    }

    private var isOnLatestPoint: Bool {
        guard let last = activePoints.last, let pinned = pinnedPoint else { return true }
        return pinned.id == last.id
    }

    private func nearestPoint(to target: Date) -> HistoryPoint? {
        let pts = activePoints
        guard !pts.isEmpty else { return nil }
        if pts.count == 1 { return pts[0] }
        var low = 0
        var high = pts.count - 1
        while low < high {
            let mid = (low + high) / 2
            if pts[mid].timestamp < target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == 0 { return pts[0] }
        let prev = pts[low - 1]
        let curr = pts[low]
        return abs(prev.timestamp.timeIntervalSince(target)) <= abs(curr.timestamp.timeIntervalSince(target))
            ? prev
            : curr
    }

    private func updatePinnedDate(at location: CGPoint, proxy: ChartProxy, geo: GeometryProxy) {
        guard let plotAnchor = proxy.plotFrame else { return }
        let plotRect = geo[plotAnchor]
        guard plotRect.width > 0 else { return }
        let clampedX = min(max(location.x - plotRect.origin.x, 0), plotRect.width)
        guard let rawDate = proxy.value(atX: clampedX, as: Date.self),
              let snapped = nearestPoint(to: rawDate) else { return }
        if pinnedDate != snapped.timestamp {
            pinnedDate = snapped.timestamp
        }
        isFollowingLatest = (snapped.timestamp == queryResult.points.last?.timestamp)
    }

    private func updateHoverDate(at location: CGPoint, proxy: ChartProxy, geo: GeometryProxy) {
        guard let plotAnchor = proxy.plotFrame else {
            hoverDate = nil
            return
        }
        let plotRect = geo[plotAnchor]
        guard plotRect.width > 0, plotRect.contains(location) else {
            hoverDate = nil
            return
        }
        let clampedX = min(max(location.x - plotRect.origin.x, 0), plotRect.width)
        guard let rawDate = proxy.value(atX: clampedX, as: Date.self),
              let snapped = nearestPoint(to: rawDate) else {
            hoverDate = nil
            return
        }
        if hoverDate != snapped.timestamp {
            hoverDate = snapped.timestamp
        }
    }

    private func stepPinned(by delta: Int) {
        guard let idx = pinnedIndex else { return }
        let nextIdx = idx + delta
        guard activePoints.indices.contains(nextIdx) else { return }
        pinnedDate = activePoints[nextIdx].timestamp
        isFollowingLatest = false
        if delta < 0 {
            stepBackTrigger += 1
        } else {
            stepForwardTrigger += 1
        }
    }

    private func jumpToLatest() {
        guard let last = activePoints.last else { return }
        pinnedDate = last.timestamp
        isFollowingLatest = true
        latestTrigger += 1
    }

    private func reloadHistory(preserveSelection: Bool) {
        let range = selectedRange
        let metric = selectedMetric
        let shouldPinPeak = autoPinPeak
        let interval = engine.samplingInterval
        let store = engine.historyStore
        let prevDate = pinnedDate
        let shouldFollowLatest = isFollowingLatest

        Task.detached(priority: .userInitiated) {
            let res = store.queryHistory(range: range, expectedSampleInterval: interval)
            let peakDate: Date? = (!preserveSelection && shouldPinPeak)
                ? store.findPeakTimestamp(in: range, metric: metric)
                : nil
            await MainActor.run {
                queryResult = res
                if !preserveSelection {
                    if let peakDate {
                        pinnedDate = peakDate
                        isFollowingLatest = (peakDate == res.points.last?.timestamp)
                    } else {
                        pinnedDate = res.points.last?.timestamp
                        isFollowingLatest = true
                    }
                    hoverDate = nil
                } else if shouldFollowLatest || prevDate == nil {
                    pinnedDate = res.points.last?.timestamp
                }
                reloadTopProcesses()
            }
        }
    }

    private func reloadTopProcesses() {
        guard let target = pinnedPoint?.timestamp ?? queryResult.points.last?.timestamp else {
            topProcesses = []
            return
        }
        let window = selectedRange.selectionWindowSeconds
        let metric = selectedMetric
        let store = engine.historyStore

        Task.detached(priority: .userInitiated) {
            let procs = store.queryTopProcesses(around: target, windowSeconds: window, sortMetric: metric, limit: 25)
            await MainActor.run {
                topProcesses = procs
            }
        }
    }

    private func jumpToPeak() {
        peakTrigger += 1
        let range = selectedRange
        let metric = selectedMetric
        let store = engine.historyStore
        Task.detached(priority: .userInitiated) {
            let peakDate = store.findPeakTimestamp(in: range, metric: metric)
            await MainActor.run {
                let targetDate: Date?
                if let peakDate {
                    targetDate = peakDate
                } else if metric == .diskSpace {
                    targetDate = chartPoints.min(by: { $0.diskFreeGB < $1.diskFreeGB })?.timestamp
                } else {
                    targetDate = nil
                }
                if let targetDate {
                    pinnedDate = targetDate
                    isFollowingLatest = (targetDate == queryResult.points.last?.timestamp)
                }
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()
}
