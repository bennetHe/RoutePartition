import Foundation

// MARK: - Enums

enum RuleAction: String, Codable, CaseIterable, Sendable {
    case allow
    case deny

    var displayName: String {
        switch self {
        case .allow: return "允许并指定网卡"
        case .deny: return "拒绝"
        }
    }

    var shortName: String { self == .allow ? "允许" : "拒绝" }
}

enum TransportProtocol: String, Codable, CaseIterable, Hashable, Sendable {
    case tcp
    case udp

    var displayName: String { rawValue.uppercased() }
}

enum TargetKind: String, Codable, CaseIterable, Sendable {
    case domain
    case ip
    case cidr

    var displayName: String {
        switch self {
        case .domain: return "域名"
        case .ip: return "IP 地址"
        case .cidr: return "CIDR 网段"
        }
    }
}

enum AppMatchKind: String, Codable, CaseIterable, Sendable {
    case bundleIdentifier
    case executableName

    var displayName: String {
        switch self {
        case .bundleIdentifier: return "Bundle ID / 签名标识"
        case .executableName: return "进程名（可执行文件）"
        }
    }
}

enum FlowOutcome: String, Codable, CaseIterable, Sendable {
    case allowed
    case denied
    case passedThrough
    case failed
    case info

    var displayName: String {
        switch self {
        case .allowed: return "允许"
        case .denied: return "拒绝"
        case .passedThrough: return "未命中"
        case .failed: return "失败"
        case .info: return "信息"
        }
    }
}

// MARK: - Rule model

struct AppMatcher: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var kind: AppMatchKind
    var value: String
    var displayName: String

    init(id: UUID = UUID(), kind: AppMatchKind, value: String, displayName: String) {
        self.id = id
        self.kind = kind
        self.value = value
        self.displayName = displayName
    }
}

struct TargetMatcher: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var kind: TargetKind
    var value: String

    init(id: UUID = UUID(), kind: TargetKind, value: String) {
        self.id = id
        self.kind = kind
        self.value = value
    }
}

struct RoutingRule: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var name: String
    var enabled: Bool = true
    var action: RuleAction = .allow
    /// When true the `apps` array is ignored and every application matches.
    var matchAllApps: Bool = false
    var apps: [AppMatcher] = []
    /// Empty means any destination.
    var targets: [TargetMatcher] = []
    var protocols: Set<TransportProtocol> = [.tcp, .udp]
    /// Ordered egress interface names (BSD names such as en0 / en1). Ignored for deny rules.
    var interfaces: [String] = []

    init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        action: RuleAction = .allow,
        matchAllApps: Bool = false,
        apps: [AppMatcher] = [],
        targets: [TargetMatcher] = [],
        protocols: Set<TransportProtocol> = [.tcp, .udp],
        interfaces: [String] = []
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.action = action
        self.matchAllApps = matchAllApps
        self.apps = apps
        self.targets = targets
        self.protocols = protocols
        self.interfaces = interfaces
    }
}

struct Scenario: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var notes: String = ""
    var rules: [RoutingRule] = []
    /// When every selected interface fails, allow the flow to use the system route.
    /// Applies only to connections that matched an allow rule; unmatched connections
    /// are always handed back to the system when possible.
    var fallbackToSystemRoute: Bool = true
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        id: UUID = UUID(),
        name: String,
        notes: String = "",
        rules: [RoutingRule] = [],
        fallbackToSystemRoute: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.notes = notes
        self.rules = rules
        self.fallbackToSystemRoute = fallbackToSystemRoute
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Rules that are enabled and structurally valid, in evaluation order.
    var activeRules: [RoutingRule] {
        rules.filter { $0.enabled && $0.isValid }
    }
}

// MARK: - Runtime identity

struct FlowAppIdentity: Codable, Hashable, Sendable {
    /// Usually the application's bundle identifier (NEFlowMetaData.sourceAppSigningIdentifier).
    var signingIdentifier: String? = nil
    /// Identifier derived from the executable's containing .app bundle, when available.
    var derivedBundleIdentifier: String? = nil
    var pid: Int32? = nil
    var executablePath: String? = nil
    var executableName: String? = nil
    var displayName: String? = nil
}

struct FlowQuery: Sendable {
    var app: FlowAppIdentity
    var transport: TransportProtocol
    /// Domain / hostname supplied by the system or the resolver, when known.
    var host: String?
    /// Destination IP address (numeric string), when known.
    var ip: String?
    var port: Int?
}

// MARK: - Persisted configuration

struct AppSettings: Codable, Equatable, Sendable {
    /// Log TCP flows that do not match any rule. Useful for discovering helper processes.
    var discoveryLogging: Bool = false
    var selectedScenarioID: UUID? = nil
}

struct ActiveConfiguration: Codable, Equatable, Sendable {
    var scenarioID: UUID
    var scenarioName: String
    var rules: [RoutingRule]
    var fallbackToSystemRoute: Bool
    var discoveryLogging: Bool
    var startedAt: Date
}

// MARK: - Defaults and templates

enum DefaultScenarios {
    static func make() -> [Scenario] {
        [
            Scenario(
                name: "Wi-Fi 与有线分流",
                notes: "同时连接 Wi-Fi 与有线时，为指定应用选择出口网卡。先确认两张网卡都能独立联网，再为应用添加允许规则；修改规则后需要重启场景。详见“场景指南”。",
                rules: [],
                fallbackToSystemRoute: true
            ),
            Scenario(
                name: "办公内网 + 手机热点",
                notes: "仅在企业 IT 允许的前提下使用。建议保持“系统路由回退”关闭，并为办公应用和热点应用分别设置严格规则；内网 DNS 仍需按实际环境配置。详见“场景指南”。",
                rules: [],
                fallbackToSystemRoute: false
            )
        ]
    }
}
