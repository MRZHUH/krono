import AppKit
import KronoCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var engine: MonitorEngine

    @State private var dbStats: HistoryDatabaseStats?
    @State private var selfSummary: SelfOverheadSummary?
    @State private var loginEnabled = LoginItemManager.isEnabled
    @State private var statusMessage: String?
    @State private var confirmClear = false
    @State private var copyCodexPulse = 0
    @State private var copyJsonPulse = 0
    @State private var compactPulse = 0
    @State private var statusPulse = 0

    var body: some View {
        Form {
            Section("采样与历史保留") {
                Picker("采样间隔", selection: $engine.samplingInterval) {
                    Text("2 秒（更精细）").tag(2.0)
                    Text("3 秒（推荐平衡）").tag(3.0)
                    Text("5 秒（更省电）").tag(5.0)
                    Text("10 秒（极低开销）").tag(10.0)
                }

                Picker("聚合历史保留天数", selection: $engine.retentionDays) {
                    Text("7 天").tag(7)
                    Text("14 天").tag(14)
                    Text("30 天").tag(30)
                }

                Text("策略：最近 24 小时保留原始高精度采样，超过 1 分钟的数据自动聚合写入 1 分钟历史表，默认最多保留 30 天，以极低磁盘空间实现全月回溯。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("后台运行") {
                Toggle("登录时自动启动（保持历史曲线连续）", isOn: $loginEnabled)
                    .onChange(of: loginEnabled) { _, newValue in
                        do {
                            try LoginItemManager.setEnabled(newValue)
                            showStatus(newValue ? "已启用登录自启动。" : "已关闭登录自启动。")
                        } catch {
                            loginEnabled = LoginItemManager.isEnabled
                            showStatus("修改自启动失败：\(error.localizedDescription)（请先用 scripts/build-app.sh 打包为 .app 运行）")
                        }
                    }

                LabeledContent("当前状态", value: LoginItemManager.statusDescription)
            }

            Section("只读 MCP 接口（供 AI 客户端查历史卡顿）") {
                Toggle("允许本地 MCP 只读查询", isOn: $engine.mcpEnabled)

                LabeledContent("启动命令", value: "/Applications/Krono.app/Contents/MacOS/Krono --mcp")

                Text("提供 7 个只读工具：get_system_status、query_history、investigate_lag、list_processes、list_ports、find_file_holders、get_self_overhead。通过 stdio JSON-RPC 运行，不开监听端口、不可结束进程或修改系统。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button {
                        let snippet = """
                        [mcp_servers.krono]
                        command = "/Applications/Krono.app/Contents/MacOS/Krono"
                        args = ["--mcp"]
                        """
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(snippet, forType: .string)
                        copyCodexPulse += 1
                        showStatus("已复制 Codex MCP 配置片段到剪贴板。")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.doc")
                                .symbolEffect(.bounce, value: copyCodexPulse)
                            Text("复制 Codex config.toml 片段")
                        }
                    }

                    Button {
                        let snippet = """
                        {
                          "mcpServers": {
                            "krono": {
                              "command": "/Applications/Krono.app/Contents/MacOS/Krono",
                              "args": ["--mcp"]
                            }
                          }
                        }
                        """
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(snippet, forType: .string)
                        copyJsonPulse += 1
                        showStatus("已复制通用 MCP JSON 配置到剪贴板。")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.doc")
                                .symbolEffect(.bounce, value: copyJsonPulse)
                            Text("复制 Claude / 通用 JSON 配置")
                        }
                    }
                }
            }

            Section("Krono 自身开销（最近 24 小时）") {
                if let snap = engine.latestSnapshot {
                    LabeledContent(
                        "当前实时",
                        value: "CPU \(Formatters.percent(snap.selfMetrics.cpuPercent)) · 内存 \(Formatters.bytes(snap.selfMetrics.memoryBytes)) · 单次采样 \(String(format: "%.1f ms", snap.selfMetrics.sampleDurationMs))"
                    )
                }
                if let s = selfSummary, s.sampleCount > 0 {
                    LabeledContent("24h 平均 / 峰值 CPU", value: "\(Formatters.percent(s.avgCpuPercent)) / \(Formatters.percent(s.maxCpuPercent))")
                    LabeledContent("24h 平均 / 峰值内存", value: "\(Formatters.bytes(s.avgMemoryBytes)) / \(Formatters.bytes(s.maxMemoryBytes))")
                    LabeledContent("24h 平均单次采样耗时", value: String(format: "%.1f ms", s.avgSampleDurationMs))
                }
            }

            Section("本机历史数据库") {
                if let stats = dbStats {
                    LabeledContent("存储路径", value: stats.filePath)
                    LabeledContent("磁盘占用", value: Formatters.bytes(stats.fileSizeBytes))
                    LabeledContent("原始采样数", value: "\(stats.rawSampleCount) 条")
                    LabeledContent("1 分钟聚合桶", value: "\(stats.rollupBucketCount) 条")
                    if let earliest = stats.earliestTimestamp, let latest = stats.latestTimestamp {
                        LabeledContent("记录时间跨度", value: "\(Self.dateFmt.string(from: earliest)) ~ \(Self.dateFmt.string(from: latest))")
                    }
                }

                HStack {
                    Button {
                        compactPulse += 1
                        engine.triggerUIRefreshPulse()
                        let store = engine.historyStore
                        let retention = engine.retentionDays
                        Task.detached(priority: .utility) {
                            store.rollupAndPrune(rawRetentionHours: 24, rollupRetentionDays: retention)
                            store.compact()
                            await MainActor.run {
                                refreshStats()
                                showStatus("已完成历史聚合与数据库压缩。")
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .symbolEffect(.bounce, value: compactPulse)
                            Text("立即聚合与压缩")
                        }
                    }

                    Button("在 Finder 中显示") {
                        let url = URL(fileURLWithPath: engine.historyStore.databasePath)
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }

                    Spacer()

                    Button("清空全部历史", role: .destructive) {
                        confirmClear = true
                    }
                }
            }

            Section("能力与隐私说明") {
                Text("• 所有采样数据与进程历史仅保存在本机 SQLite 数据库中，无任何联网遥测。\n• 全机 CPU、内存、磁盘、网络、Apple Silicon GPU 及当前用户的进程、端口、文件句柄均无需 root 权限即可采集。\n• 受 macOS 安全模型限制，无提权状态下无法读取其他用户（如 root）进程的文件句柄和精细能耗，也未引入内核驱动或 Endpoint Security 扩展。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let statusMessage {
                Section {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.blue)
                            .symbolEffect(.bounce, value: statusPulse)
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .formStyle(.grouped)
        .animation(.easeOut(duration: 0.2), value: statusMessage)
        .onAppear {
            refreshStats()
            loginEnabled = LoginItemManager.isEnabled
        }
        .alert("确认清空全部历史记录？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                engine.historyStore.clearAll()
                refreshStats()
                showStatus("已清空全部本机历史数据。")
            }
        } message: {
            Text("此操作会删除所有已保存的历史曲线和进程记录，且不可撤销。")
        }
    }

    private func showStatus(_ message: String) {
        statusPulse += 1
        withAnimation(.easeOut(duration: 0.2)) {
            statusMessage = message
        }
    }

    private func refreshStats() {
        engine.triggerUIRefreshPulse()
        let store = engine.historyStore
        Task.detached(priority: .utility) {
            let stats = store.stats()
            let summary = store.querySelfOverheadSummary(hours: 24)
            await MainActor.run {
                dbStats = stats
                selfSummary = summary
            }
        }
    }

    private static let dateFmt: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()
}
