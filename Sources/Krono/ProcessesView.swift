import AppKit
import KronoCore
import SwiftUI

private enum ProcessSortKey: String, CaseIterable, Identifiable {
    case cpu = "CPU"
    case memory = "内存"
    case disk = "磁盘"
    case pid = "PID"
    case name = "名称"

    var id: String { rawValue }
}

struct ProcessesView: View {
    @ObservedObject var engine: MonitorEngine

    @State private var searchText = ""
    @State private var sortKey: ProcessSortKey = .cpu
    @State private var treeMode = false
    @State private var selectedProcessID: String?
    @State private var pendingTerminate: (proc: ProcessSample, force: Bool)?
    @State private var actionFeedback: String?
    @State private var treeToggleTrigger: Int = 0
    @State private var pauseToggleTrigger: Int = 0
    @State private var refreshTrigger: Int = 0
    @State private var finderTrigger: Int = 0
    @State private var terminateTrigger: Int = 0
    @State private var forceKillTrigger: Int = 0

    private var filteredFlat: [ProcessSample] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = engine.processes.filter { proc in
            if q.isEmpty { return true }
            return proc.name.lowercased().contains(q)
                || proc.executablePath.lowercased().contains(q)
                || "\(proc.pid)".contains(q)
        }
        return filtered.sorted { lhs, rhs in
            switch sortKey {
            case .cpu:
                if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
                return lhs.memoryBytes > rhs.memoryBytes
            case .memory:
                if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
                return lhs.cpuPercent > rhs.cpuPercent
            case .disk:
                let l = lhs.diskReadBytesPerSec + lhs.diskWriteBytesPerSec
                let r = rhs.diskReadBytesPerSec + rhs.diskWriteBytesPerSec
                if l != r { return l > r }
                return lhs.cpuPercent > rhs.cpuPercent
            case .pid:
                return lhs.pid < rhs.pid
            case .name:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    private var treeNodes: [ProcessTreeNode] {
        ProcessCollector.buildTree(from: filteredFlat)
    }

    private var selectedProcess: ProcessSample? {
        guard let id = selectedProcessID else { return nil }
        return engine.processes.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                TextField("搜索进程名、PID 或路径…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 300)

                if !treeMode {
                    Picker("排序", selection: $sortKey) {
                        ForEach(ProcessSortKey.allCases) { key in
                            Text(key.rawValue).tag(key)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 300)
                }

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        treeMode.toggle()
                    }
                    treeToggleTrigger += 1
                } label: {
                    Label(treeMode ? "进程树" : "平铺", systemImage: treeMode ? "list.bullet.indent" : "list.bullet")
                        .symbolEffect(.bounce, value: treeToggleTrigger)
                }
                .buttonStyle(.bordered)
                .tint(treeMode ? Color.accentColor : nil)
                .help(treeMode ? "切换回平铺进程列表" : "按父子关系展开进程树")

                Button {
                    let wasPaused = engine.isLivePaused
                    engine.isLivePaused.toggle()
                    pauseToggleTrigger += 1
                    if wasPaused {
                        engine.triggerUIRefreshPulse()
                    }
                } label: {
                    Label(
                        engine.isLivePaused ? "已暂停" : "暂停刷新",
                        systemImage: engine.isLivePaused ? "play.fill" : "pause.fill"
                    )
                    .symbolEffect(.bounce, value: pauseToggleTrigger)
                }
                .buttonStyle(.bordered)
                .tint(engine.isLivePaused ? Color.orange : nil)

                Button {
                    refreshTrigger += 1
                    if engine.isLivePaused {
                        engine.isLivePaused = false
                        pauseToggleTrigger += 1
                    }
                    engine.triggerUIRefreshPulse()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                        .symbolEffect(.bounce, value: refreshTrigger)
                }
                .buttonStyle(.bordered)
                .help("触发界面刷新")

                Spacer()

                HStack(spacing: 8) {
                    if let snap = engine.latestSnapshot {
                        Text("CPU \(Formatters.percent(snap.cpuTotal))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.quaternary.opacity(0.7), in: Capsule())

                        Text("内存 \(Formatters.bytes(snap.memory.usedBytes))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.quaternary.opacity(0.7), in: Capsule())
                    }

                    Text("共 \(filteredFlat.count) 个进程")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.7), in: Capsule())
                }
            }

            if treeMode {
                Table(treeNodes, selection: $selectedProcessID) {
                    TableColumn("进程树") { node in
                        HStack(spacing: 4) {
                            if node.depth > 0 {
                                Color.clear.frame(width: CGFloat(min(node.depth, 8) * 14), height: 1)
                                Text("└").foregroundStyle(.tertiary)
                            }
                            Text(node.process.name).fontWeight(node.depth == 0 ? .medium : .regular)
                            if node.childCount > 0 {
                                Text("(\(node.childCount))").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .width(min: 220, ideal: 280)

                    TableColumn("PID") { node in
                        Text("\(node.process.pid)").monospacedDigit()
                    }
                    .width(64)

                    TableColumn("CPU") { node in
                        Text(node.process.metricsAccessible ? Formatters.percent(node.process.cpuPercent) : "受限")
                            .monospacedDigit()
                            .foregroundStyle(node.process.cpuPercent >= 50 ? .orange : .primary)
                    }
                    .width(76)

                    TableColumn("内存") { node in
                        Text(node.process.metricsAccessible ? Formatters.bytes(node.process.memoryBytes) : "—")
                            .monospacedDigit()
                    }
                    .width(92)

                    TableColumn("磁盘 R/W") { node in
                        Text("\(Formatters.bytesPerSec(node.process.diskReadBytesPerSec)) / \(Formatters.bytesPerSec(node.process.diskWriteBytesPerSec))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 140, ideal: 170)
                }
            } else {
                Table(filteredFlat, selection: $selectedProcessID) {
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
                    .width(min: 220, ideal: 300)

                    TableColumn("PID") { proc in
                        Text("\(proc.pid)").monospacedDigit()
                    }
                    .width(64)

                    TableColumn("CPU") { proc in
                        Text(proc.metricsAccessible ? Formatters.percent(proc.cpuPercent) : "受限")
                            .monospacedDigit()
                            .foregroundStyle(proc.cpuPercent >= 50 ? .orange : .primary)
                    }
                    .width(76)

                    TableColumn("内存") { proc in
                        Text(proc.metricsAccessible ? Formatters.bytes(proc.memoryBytes) : "—")
                            .monospacedDigit()
                    }
                    .width(92)

                    TableColumn("磁盘 R/W") { proc in
                        Text("\(Formatters.bytesPerSec(proc.diskReadBytesPerSec)) / \(Formatters.bytesPerSec(proc.diskWriteBytesPerSec))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 140, ideal: 170)

                    TableColumn("线程") { proc in
                        Text(proc.threadCount > 0 ? "\(proc.threadCount)" : "—")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(56)
                }
            }

            HStack(spacing: 10) {
                if let proc = selectedProcess {
                    Text("已选中: \(proc.name) (PID \(proc.pid))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer()

                    if !proc.executablePath.isEmpty {
                        Button {
                            finderTrigger += 1
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: proc.executablePath)])
                        } label: {
                            Label("在 Finder 中显示", systemImage: "folder")
                                .symbolEffect(.bounce, value: finderTrigger)
                        }
                        .buttonStyle(.bordered)
                    }

                    Button {
                        terminateTrigger += 1
                        pendingTerminate = (proc, false)
                    } label: {
                        Label("温和结束 (SIGTERM)", systemImage: "stop.circle")
                            .symbolEffect(.bounce, value: terminateTrigger)
                    }
                    .buttonStyle(.bordered)

                    Button(role: .destructive) {
                        forceKillTrigger += 1
                        pendingTerminate = (proc, true)
                    } label: {
                        Label("强制结束 (SIGKILL)", systemImage: "xmark.octagon.fill")
                            .symbolEffect(.bounce, value: forceKillTrigger)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else if let feedback = actionFeedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Text("提示：无需 root 权限即可查看当前用户的完整进程指标；系统 root 进程在无提权状态下可能显示“受限”。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(16)
        .alert(
            pendingTerminate?.force == true ? "确认强制结束进程？" : "确认结束进程？",
            isPresented: Binding(
                get: { pendingTerminate != nil },
                set: { if !$0 { pendingTerminate = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingTerminate = nil }
            Button(pendingTerminate?.force == true ? "强制结束" : "结束进程", role: .destructive) {
                if let item = pendingTerminate {
                    let res = ProcessCollector.terminate(pid: item.proc.pid, force: item.force)
                    actionFeedback = res == 0
                        ? "已向 \(item.proc.name) (PID \(item.proc.pid)) 发送信号。"
                        : "结束进程失败（可能权限不足，errno=\(errno)）。"
                }
                pendingTerminate = nil
            }
        } message: {
            if let item = pendingTerminate {
                Text("\(item.proc.name) (PID \(item.proc.pid))")
            }
        }
    }
}
