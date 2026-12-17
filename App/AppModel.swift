import Foundation
import Combine
import Network
import NetworkExtension

@MainActor
final class AppModel: ObservableObject {
    @Published var scenarios: [Scenario] = []
    @Published var selectedScenarioID: UUID?
    @Published var settings = AppSettings()

    @Published var events: [FlowEvent] = []
    @Published var interfaces: [NetworkInterfaceInfo] = []
    @Published var defaultInterfaceName: String?

    @Published var connectionStatus: NEVPNStatus = .invalid
    @Published var isBusy = false
    @Published var statusMessage: String?
    @Published var lastError: String?
    @Published var needsRestart = false
    @Published var runningScenarioID: UUID?
    @Published var runningScenarioName: String?

    @Published var discoveredApps: [DiscoveredApp] = []
    @Published var isScanningApps = false

    let store: SharedConfigStore
    private let logTail: EventLogTail
    private let provider: ProviderController
    private let extensionController: SystemExtensionController

    private let appPathMonitor = NWPathMonitor()
    private let appPathQueue = DispatchQueue(label: "com.routebarpro.mac.interface-monitor")
    private var interfaceTimer: Timer?
    private var pollTask: Task<Void, Never>?
    private var bootstrapped = false

    init(store: SharedConfigStore = SharedConfigStore()) {
        self.store = store
        self.logTail = EventLogTail(fileURL: store.eventsURL)
        self.provider = ProviderController()
        self.extensionController = SystemExtensionController()

        let loadedSettings = store.loadSettings()
        self.settings = loadedSettings
        if let loaded = store.loadScenarios() {
            self.scenarios = loaded
        } else {
            self.scenarios = DefaultScenarios.make()
            try? store.saveScenarios(self.scenarios)
        }
        if let selected = loadedSettings.selectedScenarioID, self.scenarios.contains(where: { $0.id == selected }) {
            self.selectedScenarioID = selected
        } else {
            self.selectedScenarioID = self.scenarios.first?.id
        }

        extensionController.onApprovalRequired = { [weak self] in
            self?.statusMessage = "系统正在等待你批准“RouteBar Pro”的系统扩展。请打开“系统设置 → 隐私与安全性”，允许后再次点击启动。"
        }
        extensionController.onResultMessage = { [weak self] message in
            self?.statusMessage = message
        }
    }

    // MARK: - Derived state

    var isConnected: Bool { connectionStatus == .connected }

    var connectionStatusText: String {
        switch connectionStatus {
        case .invalid: return "未配置"
        case .disconnected: return "未运行"
        case .connecting: return "正在连接…"
        case .connected: return "运行中"
        case .reasserting: return "正在重新连接…"
        case .disconnecting: return "正在停止…"
        @unknown default: return "未知状态"
        }
    }

    var runningDescription: String {
        if connectionStatus == .connected {
            return runningScenarioName ?? "场景"
        }
        if connectionStatus == .connecting { return "正在启动…" }
        return "未运行"
    }

    var dataDirectoryPath: String { store.directoryURL.path }
    var logFilePath: String { store.eventsURL.path }

    func isActiveScenario(_ id: UUID) -> Bool {
        guard runningScenarioID == id else { return false }
        switch connectionStatus {
        case .connected, .connecting, .reasserting: return true
        default: return false
        }
    }

    func scenario(withID id: UUID) -> Scenario? {
        scenarios.first { $0.id == id }
    }

    // MARK: - Bootstrap

    func bootstrapIfNeeded() async {
        guard !bootstrapped else { return }
        bootstrapped = true

        AppPaths.ensureDirectory()
        refreshInterfaces()
        startInterfaceUpdates()

        do {
            try await provider.loadManager()
        } catch {
            lastError = "无法读取网络扩展配置：\(error.localizedDescription)"
        }
        connectionStatus = provider.status
        if connectionStatus == .connected, let active = store.loadActiveConfiguration() {
            runningScenarioID = active.scenarioID
            runningScenarioName = active.scenarioName
        }
        pollLogs()
        startPolling()
    }

    private func startInterfaceUpdates() {
        appPathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshInterfaces()
            }
        }
        appPathMonitor.start(queue: appPathQueue)

        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshInterfaces()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        interfaceTimer = timer
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard let self else { return }
                await self.pollOnce()
            }
        }
    }

    private func pollOnce() {
        let newStatus = provider.status
        if newStatus != connectionStatus {
            connectionStatus = newStatus
        }
        if connectionStatus == .connected, runningScenarioID == nil,
           let active = store.loadActiveConfiguration() {
            runningScenarioID = active.scenarioID
            runningScenarioName = active.scenarioName
        }
        pollLogs()
    }

    private func pollLogs() {
        let newEvents = logTail.readNewEvents()
        guard !newEvents.isEmpty else { return }
        events.append(contentsOf: newEvents)
        let limit = 2000
        if events.count > limit {
            events.removeFirst(events.count - limit)
        }
    }

    // MARK: - Interfaces

    func refreshInterfaces() {
        let result = NetworkInterfaceService.enumerate()
        interfaces = result.interfaces
        defaultInterfaceName = result.defaultName
    }

    // MARK: - Scenario lifecycle

    func startScenario(_ id: UUID) async {
        guard !isBusy else { return }
        guard let scenario = scenario(withID: id) else {
            lastError = "找不到要启动的场景。"
            return
        }
        guard !scenario.activeRules.isEmpty else {
            lastError = "这个场景没有启用且有效的规则。请先添加规则，或修正规则中的错误。"
            return
        }

        isBusy = true
        lastError = nil
        statusMessage = "正在准备场景…"
        defer { isBusy = false }

        do {
            if [.connected, .connecting, .reasserting, .disconnecting].contains(connectionStatus) {
                statusMessage = "正在停止当前场景…"
                try await provider.stop()
                await waitForStatus(.disconnected, timeout: 6)
                if [.connected, .connecting, .reasserting, .disconnecting].contains(connectionStatus) {
                    throw NSError(
                        domain: "RouteBarPro",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "当前场景没有在预期时间内停止，请稍后重试。"]
                    )
                }
            }

            let active = ActiveConfiguration(
                scenarioID: scenario.id,
                scenarioName: scenario.name,
                rules: scenario.rules,
                fallbackToSystemRoute: scenario.fallbackToSystemRoute,
                discoveryLogging: settings.discoveryLogging,
                startedAt: Date()
            )
            try store.saveActiveConfiguration(active)

            statusMessage = "正在安装或检查系统扩展…"
            try await extensionController.activate()

            statusMessage = "正在启动网络扩展…"
            try await provider.start(
                scenarioName: scenario.name,
                configuration: active,
                logDirectoryPath: store.directoryURL.path
            )

            runningScenarioID = scenario.id
            runningScenarioName = scenario.name
            needsRestart = false
            connectionStatus = provider.status
            statusMessage = "已发出启动请求，等待网络扩展就绪…"
        } catch {
            lastError = "启动失败：\(error.localizedDescription)"
            statusMessage = nil
            store.clearActiveConfiguration()
            runningScenarioID = nil
            runningScenarioName = nil
            connectionStatus = provider.status
        }
    }

    func stop() async {
        guard !isBusy else { return }
        isBusy = true
        lastError = nil
        statusMessage = "正在停止场景…"
        defer { isBusy = false }

        do {
            try await provider.stop()
            await waitForStatus(.disconnected, timeout: 6)
            store.clearActiveConfiguration()
            runningScenarioID = nil
            runningScenarioName = nil
            needsRestart = false
            statusMessage = "场景已停止。"
        } catch {
            lastError = "停止失败：\(error.localizedDescription)"
            statusMessage = nil
        }
        connectionStatus = provider.status
    }

    func restartRunningScenario() async {
        guard let id = runningScenarioID ?? store.loadActiveConfiguration()?.scenarioID else {
            lastError = "没有可重启的场景。"
            return
        }
        await startScenario(id)
    }

    private func waitForStatus(_ target: NEVPNStatus, timeout: TimeInterval) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let current = provider.status
            connectionStatus = current
            if current == target { return }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        connectionStatus = provider.status
    }

    // MARK: - Scenario editing

    func persistSelectedScenario() {
        var updated = settings
        updated.selectedScenarioID = selectedScenarioID
        settings = updated
        do {
            try store.saveSettings(updated)
        } catch {
            lastError = "保存选择失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    func addScenario() -> Scenario {
        let name = uniqueScenarioName(base: "新场景")
        let scenario = Scenario(name: name, notes: "", rules: [], fallbackToSystemRoute: true)
        scenarios.append(scenario)
        selectedScenarioID = scenario.id
        persistScenarios()
        persistSelectedScenario()
        return scenario
    }

    @discardableResult
    func duplicateScenario(_ id: UUID) -> Scenario? {
        guard let original = scenario(withID: id) else { return nil }
        let name = uniqueScenarioName(base: original.name + " 副本")
        let copy = Scenario(
            id: UUID(),
            name: name,
            notes: original.notes,
            rules: original.rules.map(Self.duplicateRule),
            fallbackToSystemRoute: original.fallbackToSystemRoute,
            createdAt: Date(),
            updatedAt: Date()
        )
        scenarios.append(copy)
        selectedScenarioID = copy.id
        persistScenarios()
        persistSelectedScenario()
        return copy
    }

    private static func duplicateRule(_ rule: RoutingRule) -> RoutingRule {
        var copy = rule
        copy.id = UUID()
        copy.apps = rule.apps.map { AppMatcher(id: UUID(), kind: $0.kind, value: $0.value, displayName: $0.displayName) }
        copy.targets = rule.targets.map { TargetMatcher(id: UUID(), kind: $0.kind, value: $0.value) }
        return copy
    }

    func updateScenario(_ updated: Scenario) {
        guard let index = scenarios.firstIndex(where: { $0.id == updated.id }) else { return }
        var value = updated
        value.updatedAt = Date()
        scenarios[index] = value
        persistScenarios()
        if value.id == runningScenarioID, [.connected, .connecting, .reasserting].contains(connectionStatus) {
            needsRestart = true
        }
    }

    func deleteScenario(_ id: UUID) {
        guard scenarios.count > 1 else {
            lastError = "至少需要保留一个场景。"
            return
        }
        if id == runningScenarioID, [.connected, .connecting, .reasserting, .disconnecting].contains(connectionStatus) {
            lastError = "这个场景正在运行，请先停止后再删除。"
            return
        }
        scenarios.removeAll { $0.id == id }
        if runningScenarioID == id {
            runningScenarioID = nil
            runningScenarioName = nil
            needsRestart = false
        }
        if selectedScenarioID == id {
            selectedScenarioID = scenarios.first?.id
        }
        persistScenarios()
        persistSelectedScenario()
    }

    private func uniqueScenarioName(base: String) -> String {
        let existing = Set(scenarios.map { $0.name })
        if !existing.contains(base) { return base }
        var index = 2
        while existing.contains("\(base) \(index)") { index += 1 }
        return "\(base) \(index)"
    }

    private func persistScenarios() {
        do {
            try store.saveScenarios(scenarios)
        } catch {
            lastError = "保存场景失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Settings

    func updateDiscoveryLogging(_ enabled: Bool) {
        guard settings.discoveryLogging != enabled else { return }
        var updated = settings
        updated.discoveryLogging = enabled
        settings = updated
        do {
            try store.saveSettings(updated)
        } catch {
            lastError = "保存设置失败：\(error.localizedDescription)"
        }
        if [.connected, .connecting, .reasserting].contains(connectionStatus) {
            needsRestart = true
        }
    }

    // MARK: - Apps

    func refreshInstalledApps() {
        guard !isScanningApps else { return }
        isScanningApps = true
        Task { [weak self] in
            let apps = await Task.detached(priority: .userInitiated) {
                AppDiscovery.scan()
            }.value
            guard let self else { return }
            self.discoveredApps = apps
            self.isScanningApps = false
        }
    }

    // MARK: - Logs

    func clearLogs() {
        do {
            try store.clearEvents()
            logTail.reset()
            events.removeAll()
        } catch {
            lastError = "清空日志失败：\(error.localizedDescription)"
        }
    }
}
