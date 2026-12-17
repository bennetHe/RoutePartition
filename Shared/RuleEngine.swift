import Foundation
import Darwin

// MARK: - IP / CIDR helpers

struct IPAddress: Equatable, Sendable {
    let family: Int32
    let bytes: [UInt8]

    /// Parses an IPv4 / IPv6 literal. IPv6 zone identifiers (fe80::1%en0) are accepted
    /// and ignored for matching purposes. IPv4-mapped IPv6 addresses are normalised to IPv4.
    static func parse(_ raw: String) -> IPAddress? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let percent = text.firstIndex(of: "%") {
            text = String(text[..<percent])
        }

        var v4 = in_addr()
        let v4Result = text.withCString { inet_pton(AF_INET, $0, &v4) }
        if v4Result == 1 {
            let bytes = withUnsafeBytes(of: &v4) { Array($0) }
            return IPAddress(family: AF_INET, bytes: bytes)
        }

        var v6 = in6_addr()
        let v6Result = text.withCString { inet_pton(AF_INET6, $0, &v6) }
        if v6Result == 1 {
            var bytes = withUnsafeBytes(of: &v6) { Array($0) }
            if bytes.count == 16, bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff {
                return IPAddress(family: AF_INET, bytes: Array(bytes[12..<16]))
            }
            return IPAddress(family: AF_INET6, bytes: bytes)
        }
        return nil
    }

    var isIPv4: Bool { family == AF_INET }
}

struct CIDR: Equatable, Sendable {
    let network: IPAddress
    let prefix: Int

    static func parse(_ raw: String) -> CIDR? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let prefix = Int(parts[1]),
              let network = IPAddress.parse(String(parts[0])) else {
            return nil
        }
        let maximum = network.family == AF_INET ? 32 : 128
        guard prefix >= 0, prefix <= maximum, network.bytes.count * 8 >= maximum else {
            return nil
        }
        return CIDR(network: network, prefix: prefix)
    }

    func contains(_ address: IPAddress) -> Bool {
        guard address.family == network.family, address.bytes.count == network.bytes.count else {
            return false
        }
        let fullBytes = prefix / 8
        let extraBits = prefix % 8
        for index in 0..<fullBytes where address.bytes[index] != network.bytes[index] {
            return false
        }
        if extraBits > 0 {
            let mask = UInt8(0xff) << (8 - extraBits)
            if (address.bytes[fullBytes] & mask) != (network.bytes[fullBytes] & mask) {
                return false
            }
        }
        return true
    }
}

func isIPAddress(_ text: String) -> Bool {
    IPAddress.parse(text) != nil
}

// MARK: - Domain matching

enum DomainMatcher {
    /// Domain patterns:
    /// - `example.com` matches example.com and all of its subdomains
    /// - `*.example.com` / `.example.com` matches subdomains only
    /// - `=example.com` matches exactly example.com
    static func normalizeHost(_ raw: String) -> String {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        return host
    }

    static func matches(pattern rawPattern: String, host rawHost: String) -> Bool {
        var host = normalizeHost(rawHost)
        guard !host.isEmpty, IPAddress.parse(host) == nil else { return false }
        var pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while pattern.hasSuffix(".") { pattern.removeLast() }
        guard !pattern.isEmpty else { return false }

        if pattern.hasPrefix("=") {
            pattern.removeFirst()
            return host == pattern
        }
        if pattern.hasPrefix("*.") {
            let suffix = String(pattern.dropFirst(2))
            return host.hasSuffix("." + suffix)
        }
        if pattern.hasPrefix(".") {
            let suffix = String(pattern.dropFirst())
            return host.hasSuffix("." + suffix)
        }
        return host == pattern || host.hasSuffix("." + pattern)
    }
}

// MARK: - Target matching

extension TargetMatcher {
    /// Returns a user-facing validation error, or nil when the target is well formed.
    var validationIssue: String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "不能为空" }

        switch kind {
        case .domain:
            var body = trimmed.lowercased()
            if body.hasPrefix("*.") {
                body.removeFirst(2)
            } else if body.hasPrefix(".") {
                body.removeFirst()
            } else if body.hasPrefix("=") {
                body.removeFirst()
            }
            while body.hasSuffix(".") { body.removeLast() }
            guard !body.isEmpty else { return "域名不能为空" }
            if body.contains("://") || body.contains("/") || body.contains(":") || body.contains("?") || body.contains("#") || body.contains(" ") {
                return "只填写域名，不要包含协议、端口或路径"
            }
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-._")
            if body.unicodeScalars.contains(where: { !allowed.contains($0) }) {
                return "域名格式不正确（国际化域名请使用 punycode）"
            }
            if body.contains("..") || body.hasPrefix("-") || body.hasSuffix("-") {
                return "域名格式不正确"
            }
            return nil

        case .ip:
            if IPAddress.parse(trimmed) == nil {
                return "IP 地址格式不正确"
            }
            return nil

        case .cidr:
            if CIDR.parse(trimmed) == nil {
                return "CIDR 格式不正确（例如 10.0.0.0/8 或 fd00::/8）"
            }
            return nil
        }
    }

    func matches(host: String?, ip: String?) -> Bool {
        switch kind {
        case .domain:
            guard let host else { return false }
            return DomainMatcher.matches(pattern: value, host: host)
        case .ip:
            guard let ip, let lhs = IPAddress.parse(ip), let rhs = IPAddress.parse(value) else { return false }
            return lhs == rhs
        case .cidr:
            guard let ip, let address = IPAddress.parse(ip), let network = CIDR.parse(value) else { return false }
            return network.contains(address)
        }
    }
}

// MARK: - Rule validation

extension AppMatcher {
    var validationIssue: String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "缺少应用标识" }
        if kind == .executableName && trimmed.contains("/") {
            return "进程名只填写可执行文件名，不要包含路径"
        }
        return nil
    }
}

extension RoutingRule {
    var validationIssues: [String] {
        var issues: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append("规则名称不能为空")
        }
        if protocols.isEmpty {
            issues.append("至少选择 TCP 或 UDP 中的一种")
        }
        if !matchAllApps {
            if apps.isEmpty {
                issues.append("请选择应用，或开启“全部应用”")
            }
            for (index, app) in apps.enumerated() {
                if let issue = app.validationIssue {
                    issues.append("应用 \(index + 1)：\(issue)")
                }
            }
        }
        for (index, target) in targets.enumerated() {
            if let issue = target.validationIssue {
                issues.append("目标 \(index + 1)：\(issue)")
            }
        }
        if action == .allow {
            if interfaces.isEmpty {
                issues.append("允许规则至少需要选择一张网卡")
            }
            if interfaces.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                issues.append("网卡名称不能为空")
            }
        }
        return issues
    }

    var isValid: Bool { validationIssues.isEmpty }
}

// MARK: - Rule engine

enum RuleVerdict: Equatable, Sendable {
    case allow(RoutingRule)
    case deny(RoutingRule)
    case passThrough

    var rule: RoutingRule? {
        switch self {
        case .allow(let rule), .deny(let rule): return rule
        case .passThrough: return nil
        }
    }

    var action: RuleAction? {
        switch self {
        case .allow: return .allow
        case .deny: return .deny
        case .passThrough: return nil
        }
    }
}

struct RuleEngine: Sendable {
    /// Only enabled, structurally valid rules take part in routing.
    let rules: [RoutingRule]

    init(rules: [RoutingRule]) {
        self.rules = rules.filter { $0.enabled && $0.isValid }
    }

    /// Returns the routing decision for a flow.
    /// Policy: any matching deny rule wins regardless of position; otherwise the first
    /// matching allow rule (in list order) decides; otherwise the flow passes through.
    func evaluate(_ query: FlowQuery) -> RuleVerdict {
        for rule in rules where rule.action == .deny {
            if matches(rule, query) { return .deny(rule) }
        }
        for rule in rules where rule.action == .allow {
            if matches(rule, query) { return .allow(rule) }
        }
        return .passThrough
    }

    /// True when an enabled rule could apply to this app and transport before the
    /// destination is known (used to decide whether a UDP flow must be intercepted).
    func possibleMatch(app: FlowAppIdentity, transport: TransportProtocol) -> Bool {
        rules.contains { rule in
            rule.protocols.contains(transport) && appMatches(rule, app: app)
        }
    }

    /// True when at least one enabled rule contains destination-domain conditions.
    var hasDomainTargets: Bool {
        rules.contains { rule in
            rule.targets.contains { $0.kind == .domain }
        }
    }

    func matches(_ rule: RoutingRule, _ query: FlowQuery) -> Bool {
        guard rule.protocols.contains(query.transport) else { return false }
        guard appMatches(rule, app: query.app) else { return false }
        guard targetMatches(rule, query: query) else { return false }
        return true
    }

    private func appMatches(_ rule: RoutingRule, app: FlowAppIdentity) -> Bool {
        if rule.matchAllApps { return true }
        return rule.apps.contains { matcher in
            let expected = matcher.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !expected.isEmpty else { return false }
            switch matcher.kind {
            case .bundleIdentifier:
                let value = expected.lowercased()
                return app.signingIdentifier?.lowercased() == value
                    || app.derivedBundleIdentifier?.lowercased() == value
            case .executableName:
                if app.executableName == expected { return true }
                if let path = app.executablePath {
                    return URL(fileURLWithPath: path).lastPathComponent == expected
                }
                return false
            }
        }
    }

    private func targetMatches(_ rule: RoutingRule, query: FlowQuery) -> Bool {
        if rule.targets.isEmpty { return true }

        let host: String? = {
            guard let raw = query.host else { return nil }
            return IPAddress.parse(raw) == nil ? raw : nil
        }()
        let ip: String? = {
            if let explicit = query.ip { return explicit }
            if let raw = query.host, IPAddress.parse(raw) != nil { return raw }
            return nil
        }()

        return rule.targets.contains { $0.matches(host: host, ip: ip) }
    }
}
