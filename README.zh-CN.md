<p align="center">
  <img src="docs/images/icon.png" width="112" height="112" alt="Krono App Icon" />
</p>

<h1 align="center">Krono</h1>

<p align="center">
  <a href="https://krono.opri.si">官网</a> · <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  轻量级 macOS 原生任务管理器、历史性能回溯、磁盘空间追踪与只读 MCP 工具。<br />
  纯 Swift 6（零第三方依赖）构建 · 安装包仅 ~1.9 MB · 数据 100% 本地存储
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

## 界面预览

### 1. 历史回溯：一键定位 CPU 卡顿峰值与当时进程

支持点击或拖动曲线锁定任意历史时刻，自动标记休眠/中断间隙，并在下方还原该时间窗内的最忙进程。

<p align="center">
  <img src="docs/images/history-cpu.png" alt="Krono 历史回溯 — CPU 峰值定位" width="92%" />
</p>

### 2. 磁盘空间历史追踪：抓出空间骤降与高写入进程

持续记录根卷可用空间变化，一键“定位骤降”即可回看哪一分钟空间突然变少，以及当时是哪个进程在疯狂写盘。

<p align="center">
  <img src="docs/images/history-disk.png" alt="Krono 磁盘空间历史追踪" width="92%" />
</p>

### 3. 实时性能与自身开销监控

展示每核心负载、内存明细与压力、磁盘 I/O 与卷空间、网络流量、Apple Silicon GPU 占用、温控/电池，并实时监控 Krono 自身 CPU、物理内存和单次采样耗时，确保监控工具本身不成为负担。

<p align="center">
  <img src="docs/images/performance.png" alt="Krono 实时性能与自身开销" width="92%" />
</p>

### 4. 菜单栏迷你监控面板

关闭主窗口后自动常驻菜单栏低开销后台记录，弹出小窗口即可查看 CPU / 内存双迷你曲线、磁盘剩余空间、GPU / 读写 / 网络、自身开销胶囊和当前最忙进程。

<p align="center">
  <img src="docs/images/menubar.png" alt="Krono 菜单栏小窗口" width="380" />
</p>

---

## 核心特性

- **交互式历史回溯**：后台低开销采样并写入本地 SQLite（WAL 模式）。最近 24 小时保留原始高精度样本，历史数据自动聚合为 1 分钟桶并默认保留 30 天；支持悬停预览、点击/拖动锁定任意时间点、自动标注休眠/未运行间隙以及一键定位峰值或磁盘空间骤降。
- **磁盘空间追踪与按需热点扫描**：零后台遍历地持续记录根卷可用空间和总容量；需要排查大目录时，可在“端口与文件 -> 磁盘空间热点”手动触发一次常见目录扫描（Caches、Developer、Downloads、Trash 等）。
- **自身开销透明可观测**：每次采样同步记录 Krono 自身的 CPU%、物理内存与采样耗时，支持在侧边栏、菜单栏、实时页与历史曲线中独立回看；关闭主窗口后自动停止前端列表与图表刷新以压低后台开销。
- **只读 MCP 接口（内置 `--mcp`）**：同一二进制提供 stdio JSON-RPC 2.0 只读服务（不开网络端口、零外部依赖），内置 7 个只读工具，方便直接让 Codex、Claude Desktop 或 Cursor 排查历史卡顿与磁盘骤降。
- **进程、端口与文件占用**：平铺/进程树视图、搜索排序、定位可执行文件、发送 `SIGTERM` / `SIGKILL`；基于 `libproc` 直接查看监听端口与文件句柄占用，无需调用外部命令。
- **极致轻量**：纯 Swift 6 直连 macOS 原生框架（SwiftUI、Swift Charts、AppKit、Mach/libproc/IOKit、系统 `libsqlite3`、`SMAppService`），无需 Electron / WebView / 任何第三方包，成品 `.app` 约 **1.9 MB**。

---

## 安装与使用

### 方式一：下载 GitHub Releases 预编译包（Apple Silicon / macOS 14+）

1. 前往 [Releases](https://github.com/MRZHUH/krono/releases) 下载 `Krono-v0.3.0-macos-arm64.zip` 并解压。
2. 将 `Krono.app` 拖入 `/Applications`。
3. 由于当前版本使用本地 ad-hoc 签名（未经过 Apple Developer 公证），首次打开若提示“已损坏”或“无法验证开发者”，在终端执行一次清除隔离属性即可：

```bash
xattr -dr com.apple.quarantine /Applications/Krono.app
open /Applications/Krono.app
```

### 方式二：从源码一键编译安装（仅需 Xcode Command Line Tools，约 15 秒）

```bash
git clone https://github.com/MRZHUH/krono.git
cd krono
./scripts/build-app.sh --install
open /Applications/Krono.app
```

### 运行单元测试

```bash
swift test
```

> 若希望测试后保持极低磁盘占用，可使用 `swift test --scratch-path /tmp/krono-test && rm -rf /tmp/krono-test`。

---

## 只读 MCP 接入（让 AI 直接排查历史卡顿）

Krono 内置 `--mcp` 只读模式（server 名称 `krono`），直接读取本机历史数据库与实时系统状态，不会修改系统设置或结束任何进程。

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

### 提供的只读工具

| 工具名 | 用途 |
|---|---|
| `investigate_lag` | 自动查找指定时间窗内的异常峰值或磁盘空间骤降，并关联当时的 Top 进程 |
| `query_history` | 按时间范围与指标（`cpu` / `memory` / `disk` / `disk_space` / `network` / `gpu` / `self_overhead`）查询历史序列 |
| `get_system_status` | 获取当前 CPU、内存、磁盘吞吐与剩余空间、网络、GPU、温控与电池快照 |
| `list_processes` | 按 CPU、内存或磁盘 I/O 列出当前活跃进程 |
| `list_ports` | 列出当前 TCP/UDP 监听端口与网络连接 |
| `find_file_holders` | 查找占用指定文件或目录的进程 |
| `get_self_overhead` | 检查 Krono 自身的资源占用与数据库体积 |

---

## 隐私与权限说明

- **100% 本地运行**：所有采样数据仅保存在本机 `~/Library/Application Support/Krono/history.sqlite`，不包含任何统计埋点、遥测上报或网络请求。
- **无需 root 权限**：普通用户权限即可采集全机 CPU、内存、磁盘、网络、Apple Silicon GPU 及当前用户的进程、端口和文件句柄；非提权状态下，部分 root 系统进程会标注为受限且不暴露文件句柄。

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
