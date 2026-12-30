<p align="center">
  <img src="docs/images/icon.png" width="112" height="112" alt="Krono App Icon" />
</p>

<h1 align="center">Krono</h1>

<p align="center">
  <a href="https://krono.opri.si">Website</a> · <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  A lightweight native macOS task manager, historical performance rewind monitor, disk space tracker, and read-only MCP server.<br />
  Built in pure Swift 6 with zero third-party dependencies · ~1.9 MB app bundle · 100% local SQLite storage
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Swift-6.0%20Pure-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Dependencies-Zero-34C759?style=flat-square" alt="Zero Dependencies" />
  <img src="https://img.shields.io/badge/Bundle-~1.9%20MB-5856D6?style=flat-square" alt="Bundle ~1.9 MB" />
  <img src="https://img.shields.io/badge/MCP-Read--Only%20stdio-00B3A4?style=flat-square" alt="MCP Read-Only" />
  <img src="https://img.shields.io/badge/License-MIT-gray?style=flat-square" alt="MIT License" />
</p>

---

## Screenshots

### 1. Historical Rewind: Pin Any CPU Spike & Inspect Offending Processes

Click or drag anywhere along the timeline to lock a timestamp, spot sleep/downtime gaps automatically, and inspect the busiest processes during that exact window.

<p align="center">
  <img src="docs/images/history-cpu.png" alt="Krono Historical Rewind — CPU Peak Inspection" width="92%" />
</p>

### 2. Disk Space History: Catch Sudden Free-Space Drops & Heavy Writers

Track root volume free space continuously over time. Jump directly to sudden drops and see which processes were writing heavily to disk at that moment.

<p align="center">
  <img src="docs/images/history-disk.png" alt="Krono Disk Space History" width="92%" />
</p>

### 3. Live Performance & Self-Overhead Monitoring

Monitor per-core CPU bars, memory breakdown and pressure, disk throughput and capacity, network traffic, Apple Silicon GPU utilization, thermal state, battery, and Krono's own CPU, physical memory, and sample duration so the monitor never becomes the bottleneck.

<p align="center">
  <img src="docs/images/performance.png" alt="Krono Live Performance & Self-Overhead" width="92%" />
</p>

### 4. Menu Bar Mini Monitor

Close the main window and keep Krono running quietly in the menu bar. Open the popover anytime for dual CPU/memory sparklines, root volume free space, GPU/disk/network stats, a live self-overhead pill, and top active processes.

<p align="center">
  <img src="docs/images/menubar.png" alt="Krono Menu Bar Popover" width="380" />
</p>

---

## Features

- **Interactive Historical Rewind**: Records system metrics and top processes locally to SQLite (WAL mode). Keeps raw high-precision samples for 24 hours and rolls up older history into 1-minute buckets for 30 days by default. Supports hover preview, click/drag pinning, automatic sleep/downtime gap shading, and one-click peak or disk-drop navigation.
- **Disk Space Tracking & On-Demand Hotspot Scan**: Records root volume available and total capacity with zero background filesystem traversal. When you want to reclaim space, trigger an on-demand scan of common large directories (Caches, Developer, Downloads, Trash, etc.) from the Inspector tab.
- **Transparent Self-Overhead Tracking**: Measures Krono's own CPU%, physical memory footprint, and sampling latency on every tick across the sidebar, menu bar, live performance card, and history charts. Automatically pauses heavy UI list and chart refreshes when the main window is closed.
- **Built-in Read-Only MCP Server (`--mcp`)**: The same binary serves a local stdio JSON-RPC 2.0 MCP server (`krono`) with no listening network port and 7 read-only tools, letting Codex, Claude Desktop, or Cursor diagnose past slowdowns and disk drops directly.
- **Process, Port & File Handle Inspector**: Flat and tree process views, search, sorting, Reveal in Finder, `SIGTERM`/`SIGKILL` controls, plus direct `libproc` inspection of TCP/UDP ports and open file holders without shelling out to external tools.
- **Native & Ultra-Lightweight**: Built directly on SwiftUI, Swift Charts, AppKit, Mach/libproc/IOKit, system `libsqlite3`, and `SMAppService`. No Electron, no WebView, no external packages—just a **~1.9 MB** native macOS app.

---

## Installation

### Option 1: Download Prebuilt Binary (Apple Silicon / macOS 14+)

1. Download `Krono-v0.3.0-macos-arm64.zip` from [GitHub Releases](https://github.com/MRZHUH/krono/releases) and unzip it.
2. Move `Krono.app` into `/Applications`.
3. Because this release uses local ad-hoc signing (not Apple Developer notarized), clear the quarantine attribute once before opening:

```bash
xattr -dr com.apple.quarantine /Applications/Krono.app
open /Applications/Krono.app
```

### Option 2: Build from Source (~15 seconds with Xcode Command Line Tools)

```bash
git clone https://github.com/MRZHUH/krono.git
cd krono
./scripts/build-app.sh --install
open /Applications/Krono.app
```

### Run Unit Tests

```bash
swift test
```

> To keep disk usage minimal after testing, run `swift test --scratch-path /tmp/krono-test && rm -rf /tmp/krono-test`.

---

## Read-Only MCP Integration

Krono includes a read-only `--mcp` stdio mode (`serverInfo.name = "krono"`) that queries your local SQLite history and live metrics without modifying system state or terminating processes.

### Codex (`~/.codex/config.toml`)

```toml
[mcp_servers.krono]
command = "/Applications/Krono.app/Contents/MacOS/Krono"
args = ["--mcp"]
```

### Claude Desktop / Cursor (`mcpServers`)

```json
{
  "mcpServers": {
    "krono": {
      "command": "/Applications/Krono.app/Contents/MacOS/Krono",
      "args": ["--mcp"]
    }
  }
}
```

### Available Read-Only Tools

| Tool | Description |
|---|---|
| `investigate_lag` | Automatically finds recent spikes or disk-space drops in a time range and returns the top offending processes |
| `query_history` | Queries historical series and summaries by range and metric (`cpu`, `memory`, `disk`, `disk_space`, `network`, `gpu`, `self_overhead`) |
| `get_system_status` | Returns a live snapshot of CPU, memory, disk throughput/capacity, network, GPU, thermal state, and battery |
| `list_processes` | Lists active processes sorted by CPU, memory, or disk I/O |
| `list_ports` | Lists active TCP/UDP listening sockets and network connections |
| `find_file_holders` | Finds processes holding open file descriptors for a given file or directory path |
| `get_self_overhead` | Reports Krono's own CPU, memory, sampling latency, and SQLite database size |

---

## Privacy & Permissions

- **100% Local**: All history stays on your Mac at `~/Library/Application Support/Krono/history.sqlite`. No telemetry, analytics, or outbound network requests.
- **No Root Required**: Runs under standard user privileges to monitor system-wide CPU, memory, disk, network, Apple Silicon GPU, and your user processes/ports/file handles. Without elevated privileges, root-owned system processes are marked as restricted and do not expose file handles.

## License

Released under the [MIT License](LICENSE).
