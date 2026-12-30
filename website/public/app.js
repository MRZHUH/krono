const VIEWS = {
  cpu: {
    src: "/images/history-cpu.png",
    portrait: false,
    telemetry: {
      en: "Pinned 13:32:10 · CPU 85.7% · swift-frontend 262.3%",
      zh: "已锁定 13:32:10 · CPU 85.7% · swift-frontend 262.3%",
    },
    caption: {
      en: "Click or drag anywhere on the timeline to lock a timestamp, reveal sleep and downtime gaps, and inspect the busiest processes in that window.",
      zh: "点击或拖动历史曲线锁定任意时刻，自动标出休眠与中断间隙，并在下方还原该时间窗内最忙的进程。",
    },
    alt: {
      en: "Krono historical rewind view pinned on a CPU peak",
      zh: "Krono 历史回溯界面，锁定 CPU 峰值并列出当时最忙进程",
    },
  },
  disk: {
    src: "/images/history-disk.png",
    portrait: false,
    telemetry: {
      en: "Pinned 13:41:10 · Free 132.2 GB · docker write 131.6 MB/s",
      zh: "已锁定 13:41:10 · 可用 132.2 GB · docker 写入 131.6 MB/s",
    },
    caption: {
      en: "Track root volume free space continuously over time. Jump directly to sudden drops and identify the top disk-writing processes from that exact minute.",
      zh: "持续记录根卷可用空间变化，一键定位空间骤降时刻，并关联当时写盘最重的进程。",
    },
    alt: {
      en: "Krono disk space history tracking a sudden free-space drop",
      zh: "Krono 磁盘空间历史追踪界面，定位可用空间骤降",
    },
  },
  perf: {
    src: "/images/performance.png",
    portrait: false,
    telemetry: {
      en: "Krono self-overhead · 1.7% CPU · 54.3 MB RAM · 23.2 ms tick",
      zh: "Krono 自身开销 · CPU 1.7% · 内存 54.3 MB · 单次采样 23.2 ms",
    },
    caption: {
      en: "Live per-core CPU bars, memory breakdown, disk I/O, network, Apple Silicon GPU, and Krono's own self-overhead monitor in one native SwiftUI window.",
      zh: "实时展示每核心负载、内存明细与压力、磁盘与网络吞吐、Apple Silicon GPU，以及底部的 Krono 自身开销监控卡片。",
    },
    alt: {
      en: "Krono live performance dashboard and self-overhead card",
      zh: "Krono 实时性能与自身开销监控面板",
    },
  },
  menubar: {
    src: "/images/menubar.png",
    portrait: true,
    telemetry: {
      en: "Menu bar mode · 3s sampling · heavy UI paused when closed",
      zh: "菜单栏常驻 · 3 秒采样 · 关闭主窗口后自动停止重列表刷新",
    },
    caption: {
      en: "Close the main window and keep Krono quietly recording in the menu bar with dual CPU/memory sparklines, disk space bar, self-overhead pill, and top processes.",
      zh: "关闭主窗口后保留菜单栏低开销后台记录，弹出小窗口即可查看双迷你曲线、磁盘余量、自身开销胶囊与最忙进程。",
    },
    alt: {
      en: "Krono menu bar popover with dual sparklines and top processes",
      zh: "Krono 菜单栏迷你监控面板",
    },
  },
};

const MCP_SNIPPETS = {
  codex: {
    path: "~/.codex/config.toml",
    code: `[mcp_servers.krono]\ncommand = "/Applications/Krono.app/Contents/MacOS/Krono"\nargs = ["--mcp"]`,
  },
  claude: {
    path: "~/Library/Application Support/Claude/claude_desktop_config.json",
    code: `{\n  "mcpServers": {\n    "krono": {\n      "command": "/Applications/Krono.app/Contents/MacOS/Krono",\n      "args": ["--mcp"]\n    }\n  }\n}`,
  },
  cursor: {
    path: "~/.cursor/mcp.json",
    code: `{\n  "mcpServers": {\n    "krono": {\n      "command": "/Applications/Krono.app/Contents/MacOS/Krono",\n      "args": ["--mcp"]\n    }\n  }\n}`,
  },
};

const COPY = {
  en: {
    navFeatures: "Features",
    navMcp: "MCP",
    navInstall: "Install",
    navDownload: "Download",
    heroTitle: "Rewind your Mac's performance.",
    heroLead:
      "A 1.9 MB native macOS monitor written in pure Swift 6. Krono records CPU, memory, GPU, disk space, and top processes to local SQLite so you can pinpoint what froze your Mac ten minutes ago—or let your AI agent investigate through a built-in read-only MCP server.",
    downloadBtn: "Download for macOS",
    githubBtn: "View source on GitHub",
    specPlatformLabel: "Platform",
    specBundleLabel: "App bundle",
    specStackLabel: "Stack",
    specStackVal: "Pure Swift 6, zero dependencies",
    specStorageLabel: "Telemetry",
    specStorageVal: "100% local SQLite, MIT",
    tabCpu: "CPU Peak Rewind",
    tabDisk: "Disk Space Drop",
    tabPerf: "Live & Self-Overhead",
    tabMenubar: "Menu Bar Popover",
    featuresHeading: "Built to answer what happened, without getting in the way.",
    featuresIntro:
      "Live monitors only help if you happen to be staring at them during a freeze. Krono keeps a compact rolling record on disk and stays out of your CPU budget.",
    feat1Title: "30-day interactive history",
    feat1Body:
      "Writes raw high-precision samples to local SQLite (WAL mode) for 24 hours, then automatically rolls up older history into 1-minute buckets retained for 30 days. Sleep and downtime gaps are shaded clearly instead of interpolated over.",
    feat2Title: "Disk space tracking without background crawling",
    feat2Body:
      "Continuously records root volume free space so you can jump straight to sudden drops and see which process was writing heavily at that minute. When you need directory sizes, trigger an on-demand hotspot scan for Caches, Developer, Downloads, and Trash.",
    feat3Title: "Self-overhead accountability",
    feat3Body:
      "Every sample records Krono's own CPU percentage, physical memory footprint, and sampling latency. Close the main window to pause heavy UI lists and charts while keeping background recording alive from the menu bar.",
    feat4Title: "Direct Mach, IOKit, and libproc telemetry",
    feat4Body:
      "Reads per-core CPU, memory pressure, Apple Silicon GPU utilization, flat or tree process lists, TCP/UDP ports, and open file holders directly through native macOS APIs—no Electron, no WebView, and no spawning external shell tools.",
    mcpHeading: "Ask your AI why your Mac slowed down.",
    mcpIntro:
      "The same Krono binary includes a read-only stdio JSON-RPC 2.0 MCP server (--mcp). No network ports, no write permissions, and ~4 MB process overhead—connect it to Codex, Claude Desktop, or Cursor to inspect historical spikes and disk drops directly.",
    toolLag: "Finds recent CPU, memory, GPU, or disk-space spikes and attributes them to top processes.",
    toolHistory: "Returns time-range summaries, gaps, and peak moments across all recorded metrics.",
    toolStatus: "Reads live CPU, memory pressure, disk capacity, network, GPU, thermal, and battery state.",
    toolInspect: "Inspects active processes, listening sockets, and processes holding a given file path.",
    toolSelf: "Audits Krono's own CPU, memory, sampling time, and SQLite database size.",
    copyBtn: "Copy",
    copiedBtn: "Copied",
    installHeading: "Install in seconds.",
    installIntro:
      "Download the prebuilt Apple Silicon bundle from GitHub Releases, or compile locally in about 15 seconds with Xcode Command Line Tools.",
    installPrebuiltTitle: "Prebuilt macOS app (v0.3.0)",
    installPrebuiltBody:
      "Unzip Krono-v0.3.0-macos-arm64.zip and move Krono.app into /Applications. Because the release uses local ad-hoc signing instead of Apple Developer notarization, clear the quarantine attribute once before first launch:",
    linkZip: "Download Krono-v0.3.0-macos-arm64.zip",
    linkRelease: "Release notes & SHA-256",
    installSourceTitle: "Build from source",
    installSourceBody:
      "Compiles directly with swiftc using zero third-party packages and leaves almost no temporary build footprint on disk:",
    installNote: "Requires macOS 14+ and Xcode Command Line Tools. Runs under standard user permissions without root.",
    footerPrivacy:
      "100% local SQLite storage at ~/Library/Application Support/Krono/history.sqlite. Zero telemetry.",
    langButton: "中文",
  },
  zh: {
    navFeatures: "核心功能",
    navMcp: "只读 MCP",
    navInstall: "安装",
    navDownload: "下载",
    heroTitle: "把 macOS 的性能变成可回放的时间线。",
    heroLead:
      "纯 Swift 6 编写、整包仅 1.9 MB 的 macOS 原生任务管理器。Krono 将 CPU、内存、GPU、磁盘剩余空间与高占用进程持续写入本机 SQLite，既能在界面里一键回溯十分钟前的卡顿，也能通过内置只读 MCP 接口让 AI 直接排查历史异常。",
    downloadBtn: "下载 macOS 版",
    githubBtn: "查看 GitHub 源码",
    specPlatformLabel: "系统要求",
    specBundleLabel: "应用体积",
    specStackLabel: "技术栈",
    specStackVal: "纯 Swift 6，零第三方依赖",
    specStorageLabel: "数据存储",
    specStorageVal: "100% 本机 SQLite，MIT 开源",
    tabCpu: "CPU 峰值回溯",
    tabDisk: "磁盘空间骤降",
    tabPerf: "实时性能与自身开销",
    tabMenubar: "菜单栏小窗口",
    featuresHeading: "不仅看此刻，更帮你查清刚才到底发生了什么。",
    featuresIntro:
      "实时监控只有在卡顿时正好盯着屏幕才有用。Krono 在后台用极低开销留下可回溯记录，并且始终把自身资源占用摆在明面上。",
    feat1Title: "30 天交互式历史回溯",
    feat1Body:
      "最近 24 小时保留高精度原始样本写入本地 SQLite（WAL 模式），更早历史自动聚合为 1 分钟桶并默认保留 30 天。休眠与未运行间隙自动灰色标注，不做虚假插值。",
    feat2Title: "零后台遍历的磁盘空间追踪",
    feat2Body:
      "持续记录根卷可用空间，空间突然变少时一键“定位骤降”即可揪出当时写盘最重的进程；需要清理目录时再按需触发 Caches、Developer、Downloads、废纸篓热点扫描。",
    feat3Title: "防自我消耗的自身开销监控",
    feat3Body:
      "每次采样同步记录 Krono 自身的 CPU%、物理内存与单次采样耗时。关闭主窗口后自动停止前端列表与图表刷新，只保留菜单栏低频后台采样。",
    feat4Title: "直连 Mach、IOKit 与 libproc",
    feat4Body:
      "直接通过 macOS 原生接口采集每核心负载、内存压力、Apple Silicon GPU、进程树、TCP/UDP 端口与文件句柄占用——无 Electron、无 WebView、不频繁拉起外部命令。",
    mcpHeading: "让 AI 直接帮你查历史卡顿。",
    mcpIntro:
      "同一个 Krono 可执行文件内置 stdio JSON-RPC 2.0 只读 MCP 服务（--mcp），不开监听端口、不修改系统状态、单次进程内存约 4 MB，可直接接入 Codex、Claude Desktop 或 Cursor。",
    toolLag: "自动定位指定时间窗内的 CPU、内存、GPU 或磁盘空间异常，并关联当时高占用进程。",
    toolHistory: "按时间范围与指标返回历史汇总、采样间隙和峰值时刻。",
    toolStatus: "读取当前 CPU、内存压力、磁盘余量、网络、GPU、温控与电池状态。",
    toolInspect: "查看当前活跃进程、TCP/UDP 监听端口，以及占用某个文件或目录的进程。",
    toolSelf: "检查 Krono 自身的 CPU、物理内存、采样耗时与 SQLite 数据库体积。",
    copyBtn: "复制",
    copiedBtn: "已复制",
    installHeading: "十几秒即可用上。",
    installIntro: "可以直接下载 GitHub Releases 预编译包，也可以用 Xcode Command Line Tools 本地直编安装。",
    installPrebuiltTitle: "下载预编译包（v0.3.0）",
    installPrebuiltBody:
      "解压 Krono-v0.3.0-macos-arm64.zip 并将 Krono.app 移入 /Applications。当前版本使用本地 ad-hoc 签名（未做 Apple Developer 公证），首次打开前执行一次清除隔离属性即可：",
    linkZip: "下载 Krono-v0.3.0-macos-arm64.zip",
    linkRelease: "查看发布说明与 SHA-256",
    installSourceTitle: "从源码一键编译",
    installSourceBody: "使用 swiftc 直接编译，零第三方依赖包，构建完成后几乎不留磁盘缓存：",
    installNote: "支持 macOS 14+（Apple Silicon），普通用户权限即可运行，无需 root。",
    footerPrivacy: "所有历史记录仅保存在本机 ~/Library/Application Support/Krono/history.sqlite，零遥测上报。",
    langButton: "EN",
  },
};

let currentLang = "en";
let currentView = "cpu";

function renderView(viewKey) {
  const view = VIEWS[viewKey];
  if (!view) return;
  currentView = viewKey;

  const img = document.getElementById("stage-image");
  const viewport = document.getElementById("stage-viewport");
  const telemetry = document.getElementById("stage-telemetry");
  const caption = document.getElementById("stage-caption");

  img.src = view.src;
  img.alt = view.alt[currentLang];
  viewport.classList.toggle("is-portrait", view.portrait);
  telemetry.textContent = view.telemetry[currentLang];
  caption.textContent = view.caption[currentLang];

  document.querySelectorAll(".stage-tab").forEach((btn) => {
    const active = btn.dataset.view === viewKey;
    btn.classList.toggle("is-active", active);
    btn.setAttribute("aria-selected", active ? "true" : "false");
  });
}

function renderMcp(clientKey) {
  const snippet = MCP_SNIPPETS[clientKey];
  if (!snippet) return;
  document.getElementById("mcp-path").textContent = snippet.path;
  document.getElementById("mcp-code").textContent = snippet.code;
  document.querySelectorAll(".code-tab").forEach((btn) => {
    const active = btn.dataset.mcp === clientKey;
    btn.classList.toggle("is-active", active);
    btn.setAttribute("aria-selected", active ? "true" : "false");
  });
}

function applyLang(lang) {
  currentLang = lang === "zh" ? "zh" : "en";
  document.documentElement.lang = currentLang === "zh" ? "zh-CN" : "en";
  const dict = COPY[currentLang];

  document.querySelectorAll("[data-i18n]").forEach((el) => {
    const key = el.dataset.i18n;
    if (dict[key]) {
      el.textContent = dict[key];
    }
  });

  document.getElementById("lang-toggle").textContent = dict.langButton;
  renderView(currentView);
  try {
    localStorage.setItem("krono.lang", currentLang);
  } catch (_) {}
}

document.querySelectorAll(".stage-tab").forEach((btn) => {
  btn.addEventListener("click", () => renderView(btn.dataset.view));
});

document.querySelectorAll(".code-tab").forEach((btn) => {
  btn.addEventListener("click", () => renderMcp(btn.dataset.mcp));
});

document.getElementById("lang-toggle").addEventListener("click", () => {
  applyLang(currentLang === "en" ? "zh" : "en");
});

document.querySelectorAll(".copy-btn").forEach((btn) => {
  btn.addEventListener("click", async () => {
    const targetId = btn.dataset.copyTarget;
    const el = document.getElementById(targetId);
    if (!el) return;
    try {
      await navigator.clipboard.writeText(el.textContent);
      const dict = COPY[currentLang];
      btn.textContent = dict.copiedBtn;
      btn.classList.add("is-copied");
      setTimeout(() => {
        btn.textContent = dict.copyBtn;
        btn.classList.remove("is-copied");
      }, 1600);
    } catch (_) {}
  });
});

try {
  const saved = localStorage.getItem("krono.lang");
  if (saved === "zh" || saved === "en") {
    applyLang(saved);
  } else {
    applyLang("en");
  }
} catch (_) {
  applyLang("en");
}
