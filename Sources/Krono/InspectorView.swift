import AppKit
import KronoCore
import SwiftUI
import UniformTypeIdentifiers

private enum InspectorTab: String, CaseIterable, Identifiable {
    case ports = "端口与连接"
    case fileLocks = "文件占用排查"
    case diskSpace = "磁盘空间快检"

    var id: String { rawValue }
}

struct InspectorView: View {
    @ObservedObject var engine: MonitorEngine

    @State private var tab: InspectorTab = .ports
    @State private var portQuery = ""
    @State private var connections: [PortConnection] = []
    @State private var loadingPorts = false
    @State private var portScanPulse = 0

    @State private var targetFilePath = ""
    @State private var fileHolders: [FileHolder] = []
    @State private var searchingFiles = false
    @State private var fileScanPulse = 0
    @State private var isDropTargeted = false

    @State private var diskHotspots: [DiskHotspotItem] = []
    @State private var scanningDisk = false
    @State private var hasScannedDisk = false
    @State private var diskScanPulse = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("排查模式", selection: $tab) {
                ForEach(InspectorTab.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 420)

            switch tab {
            case .ports:
                portsPanel
            case .fileLocks:
                fileLocksPanel
            case .diskSpace:
                diskSpacePanel
            }
        }
        .padding(16)
        .onAppear {
            if connections.isEmpty {
                refreshPorts()
            }
        }
    }

    private var portsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("按端口（如 8080）、进程名、状态（LISTEN）筛选…", text: $portQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { refreshPorts() }
                Button {
                    refreshPorts()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.bounce, value: portScanPulse)
                            .symbolEffect(.pulse, isActive: loadingPorts)
                        Text(loadingPorts ? "扫描中…" : "扫描端口")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(loadingPorts)
            }

            Table(connections) {
                TableColumn("进程") { conn in
                    Text(conn.processName).fontWeight(.medium)
                }
                .width(min: 140, ideal: 180)

                TableColumn("PID") { conn in
                    Text("\(conn.pid)").monospacedDigit()
                }
                .width(64)

                TableColumn("协议") { conn in
                    Text(conn.protocolName).monospacedDigit()
                }
                .width(56)

                TableColumn("本地地址") { conn in
                    Text("\(conn.localAddress):\(conn.localPort)").monospacedDigit()
                }
                .width(min: 160, ideal: 200)

                TableColumn("远端地址") { conn in
                    Text(conn.remotePort > 0 ? "\(conn.remoteAddress):\(conn.remotePort)" : "—")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(min: 160, ideal: 200)

                TableColumn("状态") { conn in
                    Text(conn.state)
                        .font(.caption.monospaced())
                        .foregroundStyle(conn.state == "LISTEN" ? .green : .secondary)
                }
                .width(100)
            }

            Text("共发现 \(connections.count) 条可见连接（非 root 权限下仅扫描当前用户有权访问的进程套接字）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var fileLocksPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("输入或拖入文件 / 文件夹路径…", text: $targetFilePath)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { scanFileHolders() }

                Button("选择文件…") {
                    pickFileOrFolder()
                }
                .buttonStyle(.bordered)

                Button {
                    scanFileHolders()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .symbolEffect(.bounce, value: fileScanPulse)
                            .symbolEffect(.pulse, isActive: searchingFiles)
                        Text(searchingFiles ? "排查中…" : "查找占用")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(targetFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searchingFiles)
            }

            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2.2 : 1.5, dash: [6, 4])
                )
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
                )
                .frame(height: 68)
                .overlay {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.badge.gearshape")
                            .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                            .symbolEffect(.pulse, isActive: isDropTargeted)
                        Text("把任意文件或文件夹拖到这里，立即列出占用它的进程")
                            .font(.callout)
                            .foregroundStyle(isDropTargeted ? .primary : .secondary)
                    }
                }
                .scaleEffect(isDropTargeted ? 1.015 : 1.0)
                .shadow(
                    color: isDropTargeted ? Color.accentColor.opacity(0.28) : .clear,
                    radius: isDropTargeted ? 8 : 0
                )
                .animation(.spring(response: 0.25), value: isDropTargeted)
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    guard let provider = providers.first else { return false }
                    Self.loadDroppedFilePath(from: provider) { path in
                        Task { @MainActor in
                            if let path {
                                targetFilePath = path
                                scanFileHolders()
                            }
                        }
                    }
                    return true
                }

            if fileHolders.isEmpty {
                ContentUnavailableView {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                            .symbolEffect(.pulse, isActive: searchingFiles)
                            .symbolEffect(.bounce, value: fileScanPulse)
                        Text(targetFilePath.isEmpty ? "等待选择文件" : "未发现当前用户进程占用")
                    }
                } description: {
                    Text(
                        targetFilePath.isEmpty
                            ? "拖入文件或点击上方“选择文件…”即可扫描打开句柄。"
                            : "该路径目前没有被当前用户可见的进程打开。"
                    )
                }
            } else {
                Table(fileHolders) {
                    TableColumn("进程") { holder in
                        Text(holder.processName).fontWeight(.medium)
                    }
                    .width(min: 140, ideal: 180)

                    TableColumn("PID") { holder in
                        Text("\(holder.pid)").monospacedDigit()
                    }
                    .width(64)

                    TableColumn("FD") { holder in
                        Text("\(holder.fd)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(50)

                    TableColumn("打开路径") { holder in
                        Text(holder.filePath)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    private var diskSpacePanel: some View {
        let existingItems = diskHotspots
            .filter(\.exists)
            .sorted { $0.sizeBytes > $1.sizeBytes }
        let maxBytes = max(UInt64(1), existingItems.map(\.sizeBytes).max() ?? 1)

        return VStack(alignment: .leading, spacing: 12) {
            GroupBox {
                if let disk = engine.latestSnapshot?.disk {
                    let available = disk.rootVolumeAvailableBytes
                    let criticalLimit: UInt64 = 15 * 1024 * 1024 * 1024
                    let lowLimit: UInt64 = 25 * 1024 * 1024 * 1024
                    let isCritical = available < criticalLimit
                    let isLow = available < lowLimit
                    let tint: Color = isCritical ? .red : (isLow ? .orange : .indigo)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: "internaldrive")
                                    .foregroundStyle(tint)
                                Text("根卷实时磁盘空间")
                                    .font(.headline)
                            }
                            Spacer()
                            Text("已用 \(Formatters.percent(disk.rootVolumeUsedPercent))")
                                .font(.callout.bold().monospacedDigit())
                                .foregroundStyle(tint)
                        }

                        ProgressView(value: min(100, max(0, disk.rootVolumeUsedPercent)), total: 100)
                            .tint(tint)

                        HStack(spacing: 24) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("可用").font(.caption).foregroundStyle(.secondary)
                                Text(Formatters.bytes(disk.rootVolumeAvailableBytes))
                                    .font(.callout.bold().monospacedDigit())
                                    .foregroundStyle(tint)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("已用").font(.caption).foregroundStyle(.secondary)
                                Text(Formatters.bytes(disk.rootVolumeUsedBytes))
                                    .font(.callout.bold().monospacedDigit())
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("可清除缓存").font(.caption).foregroundStyle(.secondary)
                                Text(Formatters.bytes(disk.rootVolumePurgeableBytes))
                                    .font(.callout.bold().monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("总容量").font(.caption).foregroundStyle(.secondary)
                                Text(Formatters.bytes(disk.rootVolumeTotalBytes))
                                    .font(.callout.bold().monospacedDigit())
                            }
                            Spacer()
                        }
                    }
                    .padding(6)
                } else {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在读取根卷容量信息…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
            }

            HStack(alignment: .center, spacing: 12) {
                Text("历史回溯默认只以零开销记录卷级可用空间，并关联当时写入最多的进程；下方“按需快检”仅在你点击时扫描常见大目录，不会在后台持续消耗 CPU 与磁盘。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Button {
                    scanDiskHotspots()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: scanningDisk ? "arrow.clockwise" : "internaldrive")
                            .symbolEffect(.bounce, value: diskScanPulse)
                            .symbolEffect(.pulse, isActive: scanningDisk)
                        Text(scanningDisk ? "扫描中…" : "按需扫描常见大目录")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(scanningDisk)
            }

            if existingItems.isEmpty {
                ContentUnavailableView {
                    VStack(spacing: 8) {
                        Image(systemName: "internaldrive.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                            .symbolEffect(.pulse, isActive: scanningDisk)
                            .symbolEffect(.bounce, value: diskScanPulse)
                        Text(
                            scanningDisk
                                ? "正在扫描常见大目录…"
                                : (hasScannedDisk ? "未发现可访问的常见大目录" : "点击上方按钮按需快检")
                        )
                    }
                } description: {
                    Text(
                        scanningDisk
                            ? "正在统计常见缓存、构建产物与下载目录体积，请稍候。"
                            : "按需统计常见大目录占用，找出真正吞噬磁盘空间的目录并在 Finder 中定位。"
                    )
                }
            } else {
                Table(existingItems) {
                    TableColumn("目录") { item in
                        Text(item.label)
                            .fontWeight(.medium)
                    }
                    .width(min: 140, ideal: 170)

                    TableColumn("路径") { item in
                        Text(item.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .width(min: 180, ideal: 260)

                    TableColumn("相对占比") { item in
                        let ratio = min(1.0, max(0.0, Double(item.sizeBytes) / Double(maxBytes)))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(.quaternary)
                            Capsule()
                                .fill(ratio > 0.7 ? Color.orange : Color.indigo)
                                .frame(width: max(4, 110 * ratio))
                        }
                        .frame(width: 110, height: 6)
                        .animation(.spring(duration: 0.4), value: item.sizeBytes)
                    }
                    .width(126)

                    TableColumn("占用大小") { item in
                        Text(Formatters.bytes(item.sizeBytes))
                            .monospacedDigit()
                            .fontWeight(.medium)
                    }
                    .width(92)

                    TableColumn("操作") { item in
                        Button("在 Finder 中打开") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color.accentColor)
                    }
                    .width(116)
                }
            }
        }
    }

    private func refreshPorts() {
        loadingPorts = true
        portScanPulse += 1
        engine.triggerUIRefreshPulse()
        let query = portQuery
        Task.detached(priority: .userInitiated) {
            let list = InspectorService.listPortConnections(filter: query)
            await MainActor.run {
                connections = list
                loadingPorts = false
            }
        }
    }

    private func scanFileHolders() {
        let path = targetFilePath
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        searchingFiles = true
        fileScanPulse += 1
        engine.triggerUIRefreshPulse()
        Task.detached(priority: .userInitiated) {
            let holders = InspectorService.findFileHolders(targetPath: path)
            await MainActor.run {
                fileHolders = holders
                searchingFiles = false
            }
        }
    }

    private func scanDiskHotspots() {
        scanningDisk = true
        diskScanPulse += 1
        engine.triggerUIRefreshPulse()
        Task.detached(priority: .userInitiated) {
            let items = InspectorService.scanCommonDiskHotspots()
            await MainActor.run {
                diskHotspots = items
                hasScannedDisk = true
                scanningDisk = false
            }
        }
    }

    private nonisolated static func loadDroppedFilePath(
        from provider: NSItemProvider,
        completion: @escaping @Sendable (String?) -> Void
    ) {
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            completion(url?.path)
        }
    }

    private func pickFileOrFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            targetFilePath = url.path
            scanFileHolders()
        }
    }
}
