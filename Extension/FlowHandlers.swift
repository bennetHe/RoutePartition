import Foundation
import Network
import NetworkExtension
import Darwin

// MARK: - TCP

final class TCPFlowHandler {
    private let flow: NEAppProxyTCPFlow
    private let provider: TransparentProxyProvider
    private let identity: FlowAppIdentity
    private let query: FlowQuery
    private let rule: RoutingRule
    private let configuration: ActiveConfiguration
    private let targetHost: String
    private let targetPortString: String
    private var connection: NWConnection?

    private let finishLock = NSLock()
    private var finished = false

    init(
        flow: NEAppProxyTCPFlow,
        provider: TransparentProxyProvider,
        identity: FlowAppIdentity,
        query: FlowQuery,
        rule: RoutingRule,
        configuration: ActiveConfiguration,
        targetHost: String,
        targetPortString: String
    ) {
        self.flow = flow
        self.provider = provider
        self.identity = identity
        self.query = query
        self.rule = rule
        self.configuration = configuration
        self.targetHost = targetHost
        self.targetPortString = targetPortString
    }

    func run() async {
        guard !targetHost.isEmpty,
              let targetPort = UInt16(targetPortString), targetPort > 0 else {
            provider.appendEvent(
                outcome: .failed,
                identity: identity,
                query: query,
                rule: rule,
                requestedInterfaces: rule.interfaces,
                message: "目标地址或端口无效"
            )
            await closeUnopenedFlow(error: RelayError.noRemoteEndpoint)
            return
        }

        do {
            let outbound = try await provider.connectOutbound(
                host: targetHost,
                port: targetPort,
                transport: .tcp,
                requestedInterfaces: rule.interfaces,
                fallbackToSystem: configuration.fallbackToSystemRoute
            )
            connection = outbound.connection

            do {
                try await flow.open(withLocalEndpoint: nil)
            } catch {
                outbound.connection.cancel()
                let wrapped = RelayError.flowOpenFailed(error.localizedDescription)
                finish(error: wrapped)
                provider.appendEvent(
                    outcome: .failed,
                    identity: identity,
                    query: query,
                    rule: rule,
                    requestedInterfaces: rule.interfaces,
                    message: wrapped.localizedDescription
                )
                return
            }

            let message: String?
            if outbound.usedSystemFallback {
                message = "所有指定网卡均失败，已回退到系统路由"
            } else if let selected = outbound.selectedInterface {
                message = "已绑定网卡 \(selected)"
            } else {
                message = nil
            }
            provider.appendEvent(
                outcome: .allowed,
                identity: identity,
                query: query,
                rule: rule,
                requestedInterfaces: rule.interfaces,
                selectedInterface: outbound.selectedInterface,
                usedSystemFallback: outbound.usedSystemFallback,
                message: message
            )

            startRelay()
        } catch {
            provider.appendEvent(
                outcome: .failed,
                identity: identity,
                query: query,
                rule: rule,
                requestedInterfaces: rule.interfaces,
                message: error.localizedDescription
            )
            await closeUnopenedFlow(error: error)
        }
    }

    private func closeUnopenedFlow(error: Error) async {
        do {
            try await flow.open(withLocalEndpoint: nil)
        } catch {
            // The close below still reports the original failure to the application.
        }
        finish(error: error)
    }

    private func startRelay() {
        pumpFlowToConnection()
        pumpConnectionToFlow()
    }

    private func pumpFlowToConnection() {
        flow.readData { data, error in
            if let error {
                self.finish(error: error)
                return
            }
            if let data, !data.isEmpty {
                guard let connection = self.connection else {
                    self.finish(error: RelayError.cancelled)
                    return
                }
                connection.send(content: data, completion: .contentProcessed { sendError in
                    if let sendError {
                        self.finish(error: sendError)
                    } else {
                        self.pumpFlowToConnection()
                    }
                })
            } else {
                // A clean EOF from the application. This MVP closes both directions once
                // either side finishes; existing TCP connections are never migrated.
                self.finish(error: nil)
            }
        }
    }

    private func pumpConnectionToFlow() {
        guard let connection else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: RelayPolicy.maxTCPChunk) { data, _, _, error in
            if let error {
                self.finish(error: error)
                return
            }
            if let data, !data.isEmpty {
                self.flow.write(data) { writeError in
                    if let writeError {
                        self.finish(error: writeError)
                    } else {
                        self.pumpConnectionToFlow()
                    }
                }
            } else {
                self.finish(error: nil)
            }
        }
    }

    private func finish(error: Error?) {
        finishLock.lock()
        if finished {
            finishLock.unlock()
            return
        }
        finished = true
        finishLock.unlock()

        connection?.stateUpdateHandler = nil
        connection?.cancel()
        flow.closeReadWithError(error)
        flow.closeWriteWithError(error)
    }
}

// MARK: - UDP

final class UDPFlowHandler {
    private let flow: NEAppProxyUDPFlow
    private let provider: TransparentProxyProvider
    private let identity: FlowAppIdentity
    private let configuration: ActiveConfiguration

    /// Keyed by "<rule-or-system>:<remote host>:<remote port>". Only touched from `run`'s
    /// sequential loop, so no additional locking is required here.
    private var associations: [String: UDPAssociation] = [:]
    private var loggedKeys: Set<String> = []

    init(
        flow: NEAppProxyUDPFlow,
        provider: TransparentProxyProvider,
        identity: FlowAppIdentity,
        configuration: ActiveConfiguration
    ) {
        self.flow = flow
        self.provider = provider
        self.identity = identity
        self.configuration = configuration
    }

    func run() async {
        do {
            try await flow.open(withLocalEndpoint: nil)
        } catch {
            provider.appendEvent(
                outcome: .failed,
                identity: identity,
                query: nil,
                message: "UDP 流打开失败：\(error.localizedDescription)"
            )
            return
        }

        do {
            while true {
                let batch = try await readDatagramBatch()
                if batch.isEmpty { break }
                for (datagram, endpoint) in batch {
                    await handle(datagram: datagram, clientEndpoint: endpoint)
                }
            }
        } catch {
            provider.appendEvent(
                outcome: .failed,
                identity: identity,
                query: nil,
                message: "UDP 读取失败：\(error.localizedDescription)"
            )
        }

        flow.closeReadWithError(nil)
        flow.closeWriteWithError(nil)
        for association in associations.values {
            association.close()
        }
        associations.removeAll()
    }

    private func readDatagramBatch() async throws -> [(Data, NWHostEndpoint)] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[(Data, NWHostEndpoint)], Error>) in
            flow.readDatagrams { datagrams, endpoints, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let datagrams, let endpoints else {
                    continuation.resume(returning: [])
                    return
                }
                var pairs: [(Data, NWHostEndpoint)] = []
                pairs.reserveCapacity(min(datagrams.count, endpoints.count))
                for (datagram, endpoint) in zip(datagrams, endpoints) {
                    guard let hostEndpoint = endpoint as? NWHostEndpoint else { continue }
                    pairs.append((datagram, hostEndpoint))
                }
                continuation.resume(returning: pairs)
            }
        }
    }

    private func handle(datagram: Data, clientEndpoint: NWHostEndpoint) async {
        guard let engine = provider.ruleEngine else { return }
        let destinationHost = clientEndpoint.hostname
        guard let destinationPort = UInt16(clientEndpoint.port), destinationPort > 0 else {
            return
        }

        var host: String?
        var ip: String?
        if isIPAddress(destinationHost) {
            ip = destinationHost
        } else if !destinationHost.isEmpty {
            host = destinationHost
        }
        if let remoteHostname = flow.remoteHostname, !remoteHostname.isEmpty, !isIPAddress(remoteHostname) {
            host = remoteHostname
        }

        let query = FlowQuery(
            app: identity,
            transport: .udp,
            host: host,
            ip: ip,
            port: Int(destinationPort)
        )
        let verdict = engine.evaluate(query)

        switch verdict {
        case .deny(let rule):
            logOnce(
                key: "deny:\(rule.id.uuidString):\(destinationHost):\(destinationPort)",
                outcome: .denied,
                query: query,
                rule: rule,
                requestedInterfaces: [],
                selectedInterface: nil,
                usedSystemFallback: false,
                message: "UDP 数据报被拒绝规则“\(rule.name)”丢弃"
            )

        case .allow(let rule):
            await send(
                datagram,
                clientEndpoint: clientEndpoint,
                destinationHost: destinationHost,
                destinationPort: destinationPort,
                query: query,
                rule: rule,
                requestedInterfaces: rule.interfaces,
                fallbackToSystem: configuration.fallbackToSystemRoute
            )

        case .passThrough:
            await send(
                datagram,
                clientEndpoint: clientEndpoint,
                destinationHost: destinationHost,
                destinationPort: destinationPort,
                query: query,
                rule: nil,
                requestedInterfaces: [],
                fallbackToSystem: true
            )
        }
    }

    private func send(
        _ datagram: Data,
        clientEndpoint: NWHostEndpoint,
        destinationHost: String,
        destinationPort: UInt16,
        query: FlowQuery,
        rule: RoutingRule?,
        requestedInterfaces: [String],
        fallbackToSystem: Bool
    ) async {
        let routeKey = rule?.id.uuidString ?? "system"
        let key = "\(routeKey):\(destinationHost):\(destinationPort)"

        if let existing = associations[key], !existing.isClosed {
            existing.send(datagram)
            return
        }

        do {
            let outbound = try await provider.connectOutbound(
                host: destinationHost,
                port: destinationPort,
                transport: .udp,
                requestedInterfaces: requestedInterfaces,
                fallbackToSystem: fallbackToSystem
            )
            let association = UDPAssociation(
                flow: flow,
                connection: outbound.connection,
                selectedInterface: outbound.selectedInterface,
                usedSystemFallback: outbound.usedSystemFallback,
                clientEndpoint: clientEndpoint
            )
            associations[key] = association
            association.start()
            association.send(datagram)

            if let rule {
                let message: String?
                if outbound.usedSystemFallback {
                    message = "所有指定网卡均失败，已回退到系统路由"
                } else if let selected = outbound.selectedInterface {
                    message = "已绑定网卡 \(selected)"
                } else {
                    message = nil
                }
                logOnce(
                    key: "allow:\(key)",
                    outcome: .allowed,
                    query: query,
                    rule: rule,
                    requestedInterfaces: requestedInterfaces,
                    selectedInterface: outbound.selectedInterface,
                    usedSystemFallback: outbound.usedSystemFallback,
                    message: message
                )
            } else if configuration.discoveryLogging {
                logOnce(
                    key: "pass:\(key)",
                    outcome: .passedThrough,
                    query: query,
                    rule: nil,
                    requestedInterfaces: [],
                    selectedInterface: nil,
                    usedSystemFallback: false,
                    message: "UDP 目标未命中规则，使用系统路由"
                )
            }
        } catch {
            if let rule {
                logOnce(
                    key: "fail:\(key)",
                    outcome: .failed,
                    query: query,
                    rule: rule,
                    requestedInterfaces: requestedInterfaces,
                    selectedInterface: nil,
                    usedSystemFallback: false,
                    message: error.localizedDescription
                )
            } else if configuration.discoveryLogging {
                logOnce(
                    key: "passfail:\(key)",
                    outcome: .failed,
                    query: query,
                    rule: nil,
                    requestedInterfaces: [],
                    selectedInterface: nil,
                    usedSystemFallback: false,
                    message: "UDP 系统路由发送失败：\(error.localizedDescription)"
                )
            }
        }
    }

    private func logOnce(
        key: String,
        outcome: FlowOutcome,
        query: FlowQuery,
        rule: RoutingRule?,
        requestedInterfaces: [String],
        selectedInterface: String?,
        usedSystemFallback: Bool,
        message: String?
    ) {
        guard loggedKeys.insert(key).inserted else { return }
        provider.appendEvent(
            outcome: outcome,
            identity: identity,
            query: query,
            rule: rule,
            requestedInterfaces: requestedInterfaces,
            selectedInterface: selectedInterface,
            usedSystemFallback: usedSystemFallback,
            message: message
        )
    }
}

// MARK: - UDP association

final class UDPAssociation {
    private let flow: NEAppProxyUDPFlow
    private let connection: NWConnection
    let selectedInterface: String?
    let usedSystemFallback: Bool
    private let clientEndpoint: NWHostEndpoint

    private let lock = NSLock()
    private var closed = false

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    init(
        flow: NEAppProxyUDPFlow,
        connection: NWConnection,
        selectedInterface: String?,
        usedSystemFallback: Bool,
        clientEndpoint: NWHostEndpoint
    ) {
        self.flow = flow
        self.connection = connection
        self.selectedInterface = selectedInterface
        self.usedSystemFallback = usedSystemFallback
        self.clientEndpoint = clientEndpoint
    }

    func start() {
        receiveNext()
    }

    func send(_ data: Data) {
        if isClosed { return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil {
                self?.close()
            }
        })
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: RelayPolicy.maxUDPDatagram) { [weak self] data, _, _, error in
            guard let self, !self.isClosed else { return }
            if let error {
                _ = error
                self.close()
                return
            }
            if let data, !data.isEmpty {
                self.flow.writeDatagrams([data], sentBy: [self.clientEndpoint]) { [weak self] writeError in
                    guard let self else { return }
                    if writeError != nil {
                        self.close()
                    } else {
                        self.receiveNext()
                    }
                }
            } else {
                self.receiveNext()
            }
        }
    }

    func close() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        lock.unlock()

        connection.stateUpdateHandler = nil
        connection.cancel()
    }
}
