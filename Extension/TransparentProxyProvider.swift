import Foundation
import Network
import NetworkExtension
import OSLog
import Darwin

let extensionLog = Logger(subsystem: "com.routebarpro.mac", category: "extension")

/// Transparent proxy provider packaged as a macOS system extension.
///
/// The provider receives every new outbound TCP/UDP flow. For TCP it can decide
/// synchronously whether to claim the flow: unmatched flows are returned to macOS by
/// returning false. For UDP the destination is only known from the first datagram, so
/// flows from apps with applicable rules are claimed and each datagram is evaluated.
final class TransparentProxyProvider: NETransparentProxyProvider {
    private(set) var configuration: ActiveConfiguration?
    private(set) var ruleEngine: RuleEngine?
    private(set) var eventWriter: EventLogWriter?

    let relayQueue = DispatchQueue(label: "com.routebarpro.mac.extension.relay", attributes: .concurrent)

    private let pathMonitorQueue = DispatchQueue(label: "com.routebarpro.mac.extension.path")
    private let pathLock = NSLock()
    private var currentPath: Network.NWPath?
    private var pathMonitor: NWPathMonitor?

    // MARK: - Provider lifecycle

    override func startProxy(options: [String: Any]? = nil) async throws {
        guard let providerProtocol = protocolConfiguration as? NETunnelProviderProtocol else {
            throw RelayError.flowOpenFailed("缺少 NETunnelProviderProtocol 配置")
        }
        let providerConfiguration = providerProtocol.providerConfiguration ?? [:]

        if let logDirectoryPath = providerConfiguration["logDirectoryPath"] as? String, !logDirectoryPath.isEmpty {
            eventWriter = EventLogWriter(directoryURL: URL(fileURLWithPath: logDirectoryPath, isDirectory: true))
        }

        guard let configJSON = providerConfiguration["configJSON"] as? String,
              let configData = configJSON.data(using: .utf8) else {
            extensionLog.error("Missing configJSON in providerConfiguration")
            eventWriter?.append(FlowEvent(outcome: .failed, message: "扩展启动失败：缺少场景配置"))
            throw RelayError.flowOpenFailed("缺少场景配置")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let configuration = try decoder.decode(ActiveConfiguration.self, from: configData)
            self.configuration = configuration
            self.ruleEngine = RuleEngine(rules: configuration.rules)
        } catch {
            extensionLog.error("Unable to decode configuration: \(error.localizedDescription, privacy: .public)")
            eventWriter?.append(FlowEvent(outcome: .failed, message: "扩展启动失败：配置无法解析 \(error.localizedDescription)"))
            throw error
        }

        startPathMonitor()

        let settings = NETransparentProxyNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        settings.includedNetworkRules = [
            NENetworkRule(
                remoteNetwork: nil,
                remotePrefix: 0,
                localNetwork: nil,
                localPrefix: 0,
                protocol: .any,
                direction: .outbound
            )
        ]
        try await setTunnelNetworkSettings(settings)

        let ruleCount = ruleEngine?.rules.count ?? 0
        eventWriter?.append(FlowEvent(
            scenarioID: configuration?.scenarioID,
            scenarioName: configuration?.scenarioName,
            outcome: .info,
            message: "场景已启动，共载入 \(ruleCount) 条有效规则"
        ))
        extensionLog.notice("RouteBar Pro provider started with \(ruleCount, privacy: .public) valid rules")
    }

    override func stopProxy(with reason: NEProviderStopReason) async {
        pathMonitor?.cancel()
        pathMonitor = nil
        pathLock.lock()
        currentPath = nil
        pathLock.unlock()

        eventWriter?.append(FlowEvent(
            scenarioID: configuration?.scenarioID,
            scenarioName: configuration?.scenarioName,
            outcome: .info,
            message: "场景已停止（\(Self.description(for: reason))）"
        ))
        extensionLog.notice("RouteBar Pro provider stopped: \(Self.description(for: reason), privacy: .public)")
    }

    private static func description(for reason: NEProviderStopReason) -> String {
        switch reason {
        case .none: return "未说明原因"
        case .userInitiated: return "用户停止"
        case .providerFailed: return "扩展运行失败"
        case .noNetworkAvailable: return "没有可用网络"
        case .unrecoverableNetworkChange: return "网络发生不可恢复的变化"
        case .providerDisabled: return "扩展被禁用"
        case .authenticationCanceled: return "认证已取消"
        case .configurationFailed: return "配置失败"
        case .idleTimeout: return "空闲超时"
        case .configurationDisabled: return "配置被禁用"
        case .configurationRemoved: return "配置已移除"
        case .superceded: return "被新配置替代"
        case .userLogout: return "用户已注销"
        case .userSwitch: return "用户已切换"
        case .connectionFailed: return "连接失败"
        case .sleep: return "系统休眠"
        case .appUpdate: return "应用更新"
        case .internalError: return "扩展内部错误"
        @unknown default: return "未知原因"
        }
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.pathLock.lock()
            self.currentPath = path
            self.pathLock.unlock()
        }
        monitor.start(queue: pathMonitorQueue)
        pathMonitor = monitor
    }

    func interface(named name: String) -> NWInterface? {
        pathLock.lock()
        let path = currentPath
        pathLock.unlock()
        return path?.availableInterfaces.first(where: { $0.name == name })
    }

    // MARK: - Flow entry point

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        guard let configuration, let engine = ruleEngine else { return false }
        let identity = ProcessInfoResolver.identity(for: flow)

        // Loop avoidance: outbound connections created by this provider must never be
        // claimed again, even when a rule matches "all apps".
        if identity.pid == getpid() {
            return false
        }
        if let ownBundleIdentifier = Bundle.main.bundleIdentifier,
           identity.signingIdentifier == ownBundleIdentifier {
            return false
        }

        if let tcp = flow as? NEAppProxyTCPFlow {
            guard let endpoint = tcp.remoteEndpoint as? NWHostEndpoint else {
                return false
            }
            let query = makeQuery(identity: identity, transport: .tcp, host: endpoint.hostname, portString: endpoint.port, remoteHostname: tcp.remoteHostname)
            let verdict = engine.evaluate(query)

            switch verdict {
            case .passThrough:
                if configuration.discoveryLogging {
                    appendEvent(outcome: .passedThrough, identity: identity, query: query, rule: nil, message: "未命中规则，交还系统路由")
                }
                return false
            case .allow, .deny:
                Task {
                    await self.processTCPFlow(
                        tcp,
                        identity: identity,
                        query: query,
                        verdict: verdict,
                        targetHost: endpoint.hostname,
                        targetPortString: endpoint.port
                    )
                }
                return true
            }
        }

        if let udp = flow as? NEAppProxyUDPFlow {
            // The destination is not known until the first datagram is read.
            guard engine.possibleMatch(app: identity, transport: .udp) else {
                return false
            }
            Task { await self.processUDPFlow(udp, identity: identity) }
            return true
        }

        return false
    }

    private func makeQuery(
        identity: FlowAppIdentity,
        transport: TransportProtocol,
        host hostString: String,
        portString: String,
        remoteHostname: String?
    ) -> FlowQuery {
        var host: String?
        var ip: String?
        if isIPAddress(hostString) {
            ip = hostString
        } else if !hostString.isEmpty {
            host = hostString
        }
        if let remoteHostname, !remoteHostname.isEmpty, !isIPAddress(remoteHostname) {
            host = remoteHostname
        }
        return FlowQuery(app: identity, transport: transport, host: host, ip: ip, port: Int(portString))
    }

    private func processTCPFlow(
        _ flow: NEAppProxyTCPFlow,
        identity: FlowAppIdentity,
        query: FlowQuery,
        verdict: RuleVerdict,
        targetHost: String,
        targetPortString: String
    ) async {
        guard let configuration else { return }

        switch verdict {
        case .deny(let rule):
            let error = NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(ECONNREFUSED),
                userInfo: [NSLocalizedDescriptionKey: "RouteBar Pro 规则“\(rule.name)”拒绝了此连接"]
            )
            do {
                try await flow.open(withLocalEndpoint: nil)
            } catch {
                // The refusal below is what the application observes.
            }
            flow.closeReadWithError(error)
            flow.closeWriteWithError(error)
            appendEvent(outcome: .denied, identity: identity, query: query, rule: rule, message: "被拒绝规则“\(rule.name)”拦截")

        case .allow(let rule):
            let handler = TCPFlowHandler(
                flow: flow,
                provider: self,
                identity: identity,
                query: query,
                rule: rule,
                configuration: configuration,
                targetHost: targetHost,
                targetPortString: targetPortString
            )
            await handler.run()

        case .passThrough:
            break
        }
    }

    private func processUDPFlow(_ flow: NEAppProxyUDPFlow, identity: FlowAppIdentity) async {
        guard let configuration else { return }
        let handler = UDPFlowHandler(
            flow: flow,
            provider: self,
            identity: identity,
            configuration: configuration
        )
        await handler.run()
    }

    // MARK: - Outbound connections

    /// Tries each requested interface in order; if all fail and the scenario enables it,
    /// tries the system route as a last resort.
    func connectOutbound(
        host: String,
        port: UInt16,
        transport: TransportProtocol,
        requestedInterfaces: [String],
        fallbackToSystem: Bool
    ) async throws -> OutboundConnection {
        var reasons: [String] = []
        var seen: Set<String> = []

        for name in requestedInterfaces where seen.insert(name).inserted {
            guard let interface = interface(named: name) else {
                reasons.append("\(name)：当前不可用")
                continue
            }
            do {
                let connection = try makeNetworkConnection(
                    host: host,
                    port: port,
                    transport: transport,
                    requiredInterface: interface
                )
                try await waitUntilReady(connection, timeout: RelayPolicy.connectTimeout, queue: relayQueue)
                return OutboundConnection(connection: connection, selectedInterface: name, usedSystemFallback: false)
            } catch {
                reasons.append("\(name)：\(error.localizedDescription)")
            }
        }

        if fallbackToSystem {
            if requestedInterfaces.isEmpty {
                // A valid allow rule has at least one interface. An empty list is treated as
                // a deliberate "system route" request only when fallback is enabled.
            }
            do {
                let connection = try makeNetworkConnection(
                    host: host,
                    port: port,
                    transport: transport,
                    requiredInterface: nil
                )
                try await waitUntilReady(connection, timeout: RelayPolicy.connectTimeout, queue: relayQueue)
                return OutboundConnection(connection: connection, selectedInterface: nil, usedSystemFallback: true)
            } catch {
                reasons.append("系统路由：\(error.localizedDescription)")
            }
        }

        if reasons.isEmpty {
            reasons.append("没有可用的指定网卡")
        }
        throw RelayError.allInterfacesFailed(reasons)
    }

    // MARK: - Events

    @discardableResult
    func appendEvent(
        outcome: FlowOutcome,
        identity: FlowAppIdentity? = nil,
        query: FlowQuery? = nil,
        rule: RoutingRule? = nil,
        requestedInterfaces: [String] = [],
        selectedInterface: String? = nil,
        usedSystemFallback: Bool = false,
        message: String? = nil
    ) -> FlowEvent? {
        guard let configuration else { return nil }
        let event = FlowEvent(
            scenarioID: configuration.scenarioID,
            scenarioName: configuration.scenarioName,
            outcome: outcome,
            appName: identity?.displayName,
            bundleIdentifier: identity?.signingIdentifier ?? identity?.derivedBundleIdentifier,
            derivedBundleIdentifier: identity?.derivedBundleIdentifier,
            pid: identity?.pid,
            executableName: identity?.executableName,
            transport: query?.transport,
            host: query?.host,
            ipAddress: query?.ip,
            port: query?.port,
            ruleID: rule?.id,
            ruleName: rule?.name,
            requestedInterfaces: requestedInterfaces,
            selectedInterface: selectedInterface,
            usedSystemFallback: usedSystemFallback,
            message: message
        )
        eventWriter?.append(event)
        return event
    }
}

enum RelayPolicy {
    static let connectTimeout: TimeInterval = 4.0
    static let maxTCPChunk = 16_384
    static let maxUDPDatagram = 65_535
}
