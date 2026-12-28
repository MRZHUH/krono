import Darwin
import Foundation

public enum InspectorService {
    public static func listPortConnections(filter: String = "") -> [PortConnection] {
        let pids = ProcessCollector.listAllPids()
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var connections: [PortConnection] = []
        var seen = Set<String>()

        for pid in pids where pid > 0 {
            guard let fds = listFileDescriptors(pid: pid), !fds.isEmpty else { continue }
            var cachedName: String?

            for fd in fds where fd.proc_fdtype == PROX_FDTYPE_SOCKET {
                var sockInfo = socket_fdinfo()
                let size = Int32(MemoryLayout<socket_fdinfo>.stride)
                let res = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &sockInfo, size)
                guard res == size else { continue }

                let family = sockInfo.psi.soi_family
                guard family == AF_INET || family == AF_INET6 else { continue }

                let kind = sockInfo.psi.soi_kind
                let protoName: String
                let inInfo: in_sockinfo
                let stateName: String

                if kind == SOCKINFO_TCP {
                    protoName = family == AF_INET6 ? "TCP6" : "TCP"
                    let tcp = sockInfo.psi.soi_proto.pri_tcp
                    inInfo = tcp.tcpsi_ini
                    stateName = tcpStateName(tcp.tcpsi_state)
                } else if kind == SOCKINFO_IN {
                    protoName = family == AF_INET6 ? "UDP6" : "UDP"
                    inInfo = sockInfo.psi.soi_proto.pri_in
                    stateName = "UDP"
                } else {
                    continue
                }

                let localPort = UInt16(bigEndian: UInt16(truncatingIfNeeded: inInfo.insi_lport))
                let remotePort = UInt16(bigEndian: UInt16(truncatingIfNeeded: inInfo.insi_fport))
                if localPort == 0 && remotePort == 0 { continue }

                let localAddr = formatAddress(inInfo: inInfo, isLocal: true, family: family)
                let remoteAddr = formatAddress(inInfo: inInfo, isLocal: false, family: family)

                let procName: String
                if let existing = cachedName {
                    procName = existing
                } else {
                    let resolved = resolveProcessName(pid: pid)
                    cachedName = resolved
                    procName = resolved
                }

                let item = PortConnection(
                    pid: pid,
                    processName: procName,
                    protocolName: protoName,
                    localAddress: localAddr,
                    localPort: localPort,
                    remoteAddress: remoteAddr,
                    remotePort: remotePort,
                    state: stateName
                )

                guard seen.insert(item.id).inserted else { continue }

                if query.isEmpty
                    || procName.lowercased().contains(query)
                    || "\(localPort)".contains(query)
                    || "\(remotePort)".contains(query)
                    || localAddr.lowercased().contains(query)
                    || remoteAddr.lowercased().contains(query)
                    || stateName.lowercased().contains(query)
                    || protoName.lowercased().contains(query)
                    || "\(pid)".contains(query) {
                    connections.append(item)
                }
            }
        }

        connections.sort { lhs, rhs in
            if lhs.state == "LISTEN" && rhs.state != "LISTEN" { return true }
            if lhs.state != "LISTEN" && rhs.state == "LISTEN" { return false }
            if lhs.localPort != rhs.localPort { return lhs.localPort < rhs.localPort }
            return lhs.pid < rhs.pid
        }
        return connections
    }

    public static func findFileHolders(targetPath: String) -> [FileHolder] {
        let trimmed = targetPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let expanded = (trimmed as NSString).expandingTildeInPath
        let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        let resolvedTarget = URL(fileURLWithPath: standardized).resolvingSymlinksInPath().path
        let canonicalTarget: String? = {
            var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
            guard realpath(standardized, &buf) != nil else { return nil }
            let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            return String(decoding: bytes, as: UTF8.self)
        }()

        let targets = Array(Set([standardized, resolvedTarget, canonicalTarget].compactMap { $0 }))
        let pids = ProcessCollector.listAllPids()
        var holders: [FileHolder] = []
        var seen = Set<String>()

        for pid in pids where pid > 0 {
            guard let fds = listFileDescriptors(pid: pid), !fds.isEmpty else { continue }
            var cachedName: String?
            var cachedPath: String?

            for fd in fds where fd.proc_fdtype == PROX_FDTYPE_VNODE {
                var vnodeInfo = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout<vnode_fdinfowithpath>.stride)
                let res = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &vnodeInfo, size)
                guard res == size else { continue }

                let openPath = withUnsafeBytes(of: vnodeInfo.pvip.vip_path) { raw -> String in
                    let bytes = raw.prefix { $0 != 0 }
                    return String(decoding: bytes, as: UTF8.self)
                }
                guard !openPath.isEmpty else { continue }

                let matched = targets.contains { target in
                    if openPath == target { return true }
                    let prefix = target.hasSuffix("/") ? target : target + "/"
                    return openPath.hasPrefix(prefix)
                }
                guard matched else { continue }

                let procPath = cachedPath ?? {
                    let resolved = ProcessCollector.resolvePath(pid: pid)
                    cachedPath = resolved
                    return resolved
                }()
                let procName = cachedName ?? {
                    let resolved = procPath.isEmpty
                        ? resolveProcessName(pid: pid)
                        : (procPath as NSString).lastPathComponent
                    cachedName = resolved
                    return resolved
                }()

                let holder = FileHolder(
                    pid: pid,
                    processName: procName,
                    executablePath: procPath,
                    filePath: openPath,
                    fd: fd.proc_fd
                )
                if seen.insert(holder.id).inserted {
                    holders.append(holder)
                }
            }
        }

        holders.sort { lhs, rhs in
            if lhs.processName != rhs.processName { return lhs.processName < rhs.processName }
            if lhs.pid != rhs.pid { return lhs.pid < rhs.pid }
            return lhs.filePath < rhs.filePath
        }
        return holders
    }

    public static func scanCommonDiskHotspots() -> [DiskHotspotItem] {
        let home = NSHomeDirectory()
        let candidates: [(label: String, rawPath: String)] = [
            ("应用与系统缓存", "~/Library/Caches"),
            ("Xcode / 开发者数据", "~/Library/Developer"),
            ("应用支持数据", "~/Library/Application Support"),
            ("下载目录", "~/Downloads"),
            ("文稿目录", "~/Documents"),
            ("Codex 本地数据", "~/.codex"),
            ("废纸篓", "~/.Trash"),
            ("系统临时目录", "/tmp")
        ]

        let fileManager = FileManager.default
        var results: [DiskHotspotItem] = []
        results.reserveCapacity(candidates.count)

        for candidate in candidates {
            let expandedPath: String
            if candidate.rawPath.hasPrefix("~/") {
                expandedPath = home + String(candidate.rawPath.dropFirst(1))
            } else if candidate.rawPath == "~" {
                expandedPath = home
            } else {
                expandedPath = candidate.rawPath
            }

            let exists = fileManager.fileExists(atPath: expandedPath)
            let sizeBytes = exists ? measureDirectorySizeBytes(path: expandedPath) : 0
            results.append(DiskHotspotItem(
                label: candidate.label,
                path: expandedPath,
                sizeBytes: sizeBytes,
                exists: exists
            ))
        }

        results.sort { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes > rhs.sizeBytes }
            if lhs.exists != rhs.exists { return lhs.exists && !rhs.exists }
            return lhs.label < rhs.label
        }
        return results
    }

    private static func measureDirectorySizeBytes(path: String) -> UInt64 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-sk", path]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return 0
        }

        let outputData = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let outputText = String(data: outputData, encoding: .utf8) else { return 0 }
        let trimmed = outputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstToken = trimmed.split(whereSeparator: { $0.isWhitespace }).first,
              let kilobytes = UInt64(firstToken) else {
            return 0
        }
        return kilobytes &* 1024
    }

    private static func listFileDescriptors(pid: Int32) -> [proc_fdinfo]? {
        let bufferSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bufferSize > 0 else { return nil }
        let stride = MemoryLayout<proc_fdinfo>.stride
        let count = Int(bufferSize) / stride
        guard count > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
        let actualBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, bufferSize)
        guard actualBytes > 0 else { return nil }
        return Array(fds.prefix(Int(actualBytes) / stride))
    }

    private static func resolveProcessName(pid: Int32) -> String {
        let path = ProcessCollector.resolvePath(pid: pid)
        if !path.isEmpty {
            let base = (path as NSString).lastPathComponent
            if !base.isEmpty { return base }
        }
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size {
            let name = withUnsafeBytes(of: bsd.pbi_name) { raw -> String in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if !name.isEmpty { return name }
        }
        return "PID \(pid)"
    }

    private static func formatAddress(inInfo: in_sockinfo, isLocal: Bool, family: Int32) -> String {
        if family == AF_INET {
            var addr = isLocal ? inInfo.insi_laddr.ina_46.i46a_addr4 : inInfo.insi_faddr.ina_46.i46a_addr4
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return "0.0.0.0" }
            return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        } else {
            var addr = isLocal ? inInfo.insi_laddr.ina_6 : inInfo.insi_faddr.ina_6
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &addr, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil else { return "::" }
            return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
    }

    private static func tcpStateName(_ state: Int32) -> String {
        switch state {
        case TSI_S_CLOSED: return "CLOSED"
        case TSI_S_LISTEN: return "LISTEN"
        case TSI_S_SYN_SENT: return "SYN_SENT"
        case TSI_S_SYN_RECEIVED: return "SYN_RECV"
        case TSI_S_ESTABLISHED: return "ESTABLISHED"
        case TSI_S__CLOSE_WAIT: return "CLOSE_WAIT"
        case TSI_S_FIN_WAIT_1: return "FIN_WAIT_1"
        case TSI_S_CLOSING: return "CLOSING"
        case TSI_S_LAST_ACK: return "LAST_ACK"
        case TSI_S_FIN_WAIT_2: return "FIN_WAIT_2"
        case TSI_S_TIME_WAIT: return "TIME_WAIT"
        default: return "UNKNOWN"
        }
    }
}
