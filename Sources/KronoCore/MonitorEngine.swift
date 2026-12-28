import AppKit
import Combine
import Foundation

private final class BackgroundSampler: @unchecked Sendable {
    let systemCollector = SystemMetricsCollector()
    let processCollector = ProcessCollector()
    private let historyStore: HistoryStore
    private let queue = DispatchQueue(label: "com.krono.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let onSample: @Sendable (SystemSnapshot, [ProcessSample]) -> Void

    init(
        historyStore: HistoryStore,
        onSample: @escaping @Sendable (SystemSnapshot, [ProcessSample]) -> Void
    ) {
        self.historyStore = historyStore
        self.onSample = onSample
    }

    deinit {
        timer?.cancel()
    }

    func primeAndStart(interval: TimeInterval) {
        queue.async { [weak self] in
            guard let self else { return }
            _ = self.systemCollector.sample()
            _ = self.processCollector.sample()
            _ = self.systemCollector.sampleSelf()
        }
        schedule(interval: interval)
    }

    func schedule(interval: TimeInterval) {
        let safeInterval = max(1.0, interval)
        queue.async { [weak self] in
            guard let self else { return }
            self.timer?.cancel()
            let newTimer = DispatchSource.makeTimerSource(queue: self.queue)
            newTimer.schedule(deadline: .now() + 0.5, repeating: safeInterval, leeway: .milliseconds(250))
            newTimer.setEventHandler { [weak self] in
                self?.tick()
            }
            newTimer.resume()
            self.timer = newTimer
        }
    }

    func handleWillSleep() {
        queue.async { [weak self] in
            guard let self else { return }
            self.systemCollector.resetDeltas()
            self.processCollector.resetDeltas()
        }
    }

    func handleDidWake() {
        queue.async { [weak self] in
            guard let self else { return }
            self.systemCollector.resetDeltas()
            self.processCollector.resetDeltas()
            _ = self.systemCollector.sample()
            _ = self.processCollector.sample()
            _ = self.systemCollector.sampleSelf()
        }
    }

    func triggerRollup(retentionDays: Int) {
        let store = historyStore
        queue.async {
            store.rollupAndPrune(rawRetentionHours: 24, rollupRetentionDays: retentionDays)
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.timer?.cancel()
            self?.timer = nil
        }
    }

    private func tick() {
        autoreleasepool {
            let tickStart = CFAbsoluteTimeGetCurrent()
            let now = Date()
            let snapshot = systemCollector.sample(now: now)
            let procs = processCollector.sample(now: now)
            let durationMs = (CFAbsoluteTimeGetCurrent() - tickStart) * 1000.0
            let selfStats = systemCollector.sampleSelf(now: now, sampleDurationMs: durationMs)
            let enrichedSnapshot = snapshot.withSelfMetrics(selfStats)
            historyStore.record(snapshot: enrichedSnapshot, processes: procs)
            onSample(enrichedSnapshot, procs)
        }
    }
}

@MainActor
public final class MonitorEngine: ObservableObject {
    @Published public private(set) var latestSnapshot: SystemSnapshot?
    public private(set) var recentSnapshots: [SystemSnapshot] = []
    public private(set) var processes: [ProcessSample] = []
    public private(set) var topMenuProcesses: [ProcessSample] = []
    @Published public private(set) var uiRefreshPulse: Int = 0
    @Published public var isLivePaused: Bool = false
    public var isMainWindowVisible: Bool = true

    @Published public var samplingInterval: TimeInterval {
        didSet {
            UserDefaults.standard.set(samplingInterval, forKey: Self.samplingIntervalKey)
            sampler?.schedule(interval: samplingInterval)
        }
    }

    @Published public var retentionDays: Int {
        didSet {
            UserDefaults.standard.set(retentionDays, forKey: Self.retentionDaysKey)
        }
    }

    @Published public var mcpEnabled: Bool {
        didSet {
            UserDefaults.standard.set(mcpEnabled, forKey: Self.mcpEnabledKey)
        }
    }

    public let historyStore: HistoryStore
    public let cpuBrandString: String
    public let logicalCoreCount: Int

    private var sampler: BackgroundSampler?
    private var tickCount: Int = 0
    nonisolated(unsafe) private var sleepObservers: [NSObjectProtocol] = []
    private let maxRecentCount = 60

    private static let samplingIntervalKey = "krono.samplingInterval"
    private static let retentionDaysKey = "krono.retentionDays"
    public static let mcpEnabledKey = "krono.mcpEnabled"

    public init(historyStore: HistoryStore) {
        self.historyStore = historyStore
        let savedInterval = UserDefaults.standard.double(forKey: Self.samplingIntervalKey)
        self.samplingInterval = savedInterval >= 1.0 ? savedInterval : 3.0

        let savedRetention = UserDefaults.standard.integer(forKey: Self.retentionDaysKey)
        self.retentionDays = savedRetention >= 1 ? savedRetention : 30

        if UserDefaults.standard.object(forKey: Self.mcpEnabledKey) == nil {
            self.mcpEnabled = true
            UserDefaults.standard.set(true, forKey: Self.mcpEnabledKey)
        } else {
            self.mcpEnabled = UserDefaults.standard.bool(forKey: Self.mcpEnabledKey)
        }

        let infoCollector = SystemMetricsCollector()
        self.cpuBrandString = infoCollector.cpuBrandString
        self.logicalCoreCount = infoCollector.logicalCoreCount

        let createdSampler = BackgroundSampler(historyStore: historyStore) { [weak self] snapshot, procs in
            Task { @MainActor [weak self] in
                self?.applySample(snapshot: snapshot, processes: procs)
            }
        }
        self.sampler = createdSampler

        observeSleepWake()
        createdSampler.primeAndStart(interval: samplingInterval)
    }

    public init(
        demoHistoryStore: HistoryStore,
        latestSnapshot: SystemSnapshot,
        recentSnapshots: [SystemSnapshot],
        processes: [ProcessSample],
        cpuBrandString: String = "Apple M4 Pro",
        logicalCoreCount: Int = 12,
        samplingInterval: TimeInterval = 3.0,
        retentionDays: Int = 30
    ) {
        self.historyStore = demoHistoryStore
        self.samplingInterval = samplingInterval
        self.retentionDays = retentionDays
        self.mcpEnabled = true
        self.cpuBrandString = cpuBrandString
        self.logicalCoreCount = logicalCoreCount
        self.recentSnapshots = recentSnapshots
        self.processes = processes
        self.topMenuProcesses = Array(
            processes.filter { $0.metricsAccessible }
                .sorted { $0.cpuPercent > $1.cpuPercent }
                .prefix(4)
        )
        self.latestSnapshot = latestSnapshot
        self.sampler = nil
    }

    deinit {
        for observer in sleepObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    public func startSampling() {
        sampler?.primeAndStart(interval: samplingInterval)
    }

    public func triggerRollupNow() {
        sampler?.triggerRollup(retentionDays: retentionDays)
    }

    public func triggerUIRefreshPulse() {
        uiRefreshPulse &+= 1
    }

    private func applySample(snapshot: SystemSnapshot, processes procs: [ProcessSample]) {
        tickCount += 1
        if tickCount % 30 == 0 {
            triggerRollupNow()
        }
        if !isLivePaused {
            topMenuProcesses = Array(
                procs.filter { $0.metricsAccessible }
                    .sorted { $0.cpuPercent > $1.cpuPercent }
                    .prefix(4)
            )
            let cap = isMainWindowVisible ? maxRecentCount : 30
            recentSnapshots.append(snapshot)
            if recentSnapshots.count > cap {
                recentSnapshots.removeFirst(recentSnapshots.count - cap)
            }
            if isMainWindowVisible {
                processes = procs
            } else if !processes.isEmpty {
                processes = []
            }
            // Emit a single objectWillChange notification after all sample buffers are updated.
            latestSnapshot = snapshot
        }
    }

    private func observeSleepWake() {
        let center = NSWorkspace.shared.notificationCenter
        let willSleep = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampler?.handleWillSleep()
            }
        }
        let didWake = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampler?.handleDidWake()
            }
        }
        sleepObservers = [willSleep, didWake]
    }
}
