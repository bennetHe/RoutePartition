import XCTest

#if canImport(RouteBarCore)
@testable import RouteBarCore
#endif

final class RuleEngineTests: XCTestCase {
    private func makeApp(_ identifier: String) -> AppMatcher {
        AppMatcher(kind: .bundleIdentifier, value: identifier, displayName: identifier)
    }

    private func makeRule(
        name: String,
        action: RuleAction = .allow,
        apps: [AppMatcher]? = nil,
        matchAllApps: Bool = false,
        targets: [TargetMatcher] = [],
        protocols: Set<TransportProtocol> = [.tcp, .udp],
        interfaces: [String] = ["en0"],
        enabled: Bool = true
    ) -> RoutingRule {
        RoutingRule(
            name: name,
            enabled: enabled,
            action: action,
            matchAllApps: matchAllApps,
            apps: apps ?? [makeApp("com.example.app")],
            targets: targets,
            protocols: protocols,
            interfaces: interfaces
        )
    }

    private func query(
        app: FlowAppIdentity = FlowAppIdentity(signingIdentifier: "com.example.app"),
        transport: TransportProtocol = .tcp,
        host: String? = nil,
        ip: String? = nil
    ) -> FlowQuery {
        FlowQuery(app: app, transport: transport, host: host, ip: ip, port: 443)
    }

    func testDenyWinsRegardlessOfOrder() {
        let allow = makeRule(name: "allow first", interfaces: ["en0"])
        let deny = makeRule(name: "deny later", action: .deny, interfaces: [])
        let engine = RuleEngine(rules: [allow, deny])

        XCTAssertEqual(engine.evaluate(query()), .deny(deny))
    }

    func testFirstMatchingAllowWins() {
        let first = makeRule(name: "first", interfaces: ["en0"])
        let second = makeRule(name: "second", interfaces: ["en1"])
        let engine = RuleEngine(rules: [first, second])

        XCTAssertEqual(engine.evaluate(query()), .allow(first))
    }

    func testPassThroughWhenNoRuleMatches() {
        let rule = makeRule(name: "only tcp", protocols: [.tcp])
        let engine = RuleEngine(rules: [rule])

        XCTAssertEqual(engine.evaluate(query(transport: .udp)), .passThrough)
    }

    func testDisabledAndInvalidRulesAreIgnored() {
        let disabled = makeRule(name: "disabled", enabled: false)
        let invalid = makeRule(name: "missing interface", interfaces: [])
        let valid = makeRule(name: "valid", interfaces: ["en1"])
        let engine = RuleEngine(rules: [disabled, invalid, valid])

        XCTAssertEqual(engine.rules.map { $0.name }, ["valid"])
        XCTAssertEqual(engine.evaluate(query()), .allow(valid))
    }

    func testBundleIdentifierMatchesSigningOrDerivedIdentifier() {
        let fromSigning = makeRule(name: "signing", apps: [makeApp("com.example.app")])
        let identity = FlowAppIdentity(signingIdentifier: "com.example.app", derivedBundleIdentifier: "com.example.other")
        XCTAssertEqual(RuleEngine(rules: [fromSigning]).evaluate(query(app: identity)), .allow(fromSigning))

        let fromDerived = makeRule(name: "derived", apps: [makeApp("com.example.derived")])
        let derivedIdentity = FlowAppIdentity(signingIdentifier: nil, derivedBundleIdentifier: "com.example.derived")
        XCTAssertEqual(RuleEngine(rules: [fromDerived]).evaluate(query(app: derivedIdentity)), .allow(fromDerived))
    }

    func testExecutableNameMatchesHelperProcess() {
        let helper = AppMatcher(kind: .executableName, value: "Google Chrome Helper", displayName: "Helper")
        let rule = makeRule(name: "helper", apps: [helper])
        let identity = FlowAppIdentity(signingIdentifier: nil, executableName: "Google Chrome Helper")
        XCTAssertEqual(RuleEngine(rules: [rule]).evaluate(query(app: identity)), .allow(rule))
    }

    func testDomainMatchingVariants() {
        let base = makeRule(name: "domain", targets: [TargetMatcher(kind: .domain, value: "example.com")])
        let engine = RuleEngine(rules: [base])
        XCTAssertEqual(engine.evaluate(query(host: "example.com")), .allow(base))
        XCTAssertEqual(engine.evaluate(query(host: "api.example.com")), .allow(base))
        XCTAssertEqual(engine.evaluate(query(host: "notexample.com")), .passThrough)

        let wildcard = makeRule(name: "wildcard", targets: [TargetMatcher(kind: .domain, value: "*.example.com")])
        let wildcardEngine = RuleEngine(rules: [wildcard])
        XCTAssertEqual(wildcardEngine.evaluate(query(host: "api.example.com")), .allow(wildcard))
        XCTAssertEqual(wildcardEngine.evaluate(query(host: "example.com")), .passThrough)

        let exact = makeRule(name: "exact", targets: [TargetMatcher(kind: .domain, value: "=example.com")])
        let exactEngine = RuleEngine(rules: [exact])
        XCTAssertEqual(exactEngine.evaluate(query(host: "example.com")), .allow(exact))
        XCTAssertEqual(exactEngine.evaluate(query(host: "api.example.com")), .passThrough)
    }

    func testIPTargetDoesNotMatchDifferentAddress() {
        let rule = makeRule(name: "ip", targets: [TargetMatcher(kind: .ip, value: "10.1.2.3")])
        let engine = RuleEngine(rules: [rule])
        XCTAssertEqual(engine.evaluate(query(ip: "10.1.2.3")), .allow(rule))
        XCTAssertEqual(engine.evaluate(query(ip: "10.1.2.4")), .passThrough)
        XCTAssertEqual(engine.evaluate(query(host: "api.example.com")), .passThrough)
    }

    func testCIDRIPv4AndIPv6() {
        let v4Rule = makeRule(name: "v4", targets: [TargetMatcher(kind: .cidr, value: "10.0.0.0/8")])
        let v4Engine = RuleEngine(rules: [v4Rule])
        XCTAssertEqual(v4Engine.evaluate(query(ip: "10.255.255.1")), .allow(v4Rule))
        XCTAssertEqual(v4Engine.evaluate(query(ip: "11.0.0.1")), .passThrough)

        let v6Rule = makeRule(name: "v6", targets: [TargetMatcher(kind: .cidr, value: "fd00::/8")])
        let v6Engine = RuleEngine(rules: [v6Rule])
        XCTAssertEqual(v6Engine.evaluate(query(ip: "fd12:3456::1")), .allow(v6Rule))
        XCTAssertEqual(v6Engine.evaluate(query(ip: "fe80::1")), .passThrough)

        // Non-byte-aligned prefixes exercise the partial-byte mask.
        let v4Partial = makeRule(name: "v4 partial", targets: [TargetMatcher(kind: .cidr, value: "192.168.1.0/25")])
        let v4PartialEngine = RuleEngine(rules: [v4Partial])
        XCTAssertEqual(v4PartialEngine.evaluate(query(ip: "192.168.1.127")), .allow(v4Partial))
        XCTAssertEqual(v4PartialEngine.evaluate(query(ip: "192.168.1.128")), .passThrough)
    }

    func testProtocolConditionsAreRequired() {
        let tcpOnly = makeRule(name: "tcp", protocols: [.tcp])
        let engine = RuleEngine(rules: [tcpOnly])
        XCTAssertEqual(engine.evaluate(query(transport: .tcp)), .allow(tcpOnly))
        XCTAssertEqual(engine.evaluate(query(transport: .udp)), .passThrough)
    }

    func testPossibleMatchIgnoresDestination() {
        let rule = makeRule(name: "specific", targets: [TargetMatcher(kind: .domain, value: "example.com")], protocols: [.tcp])
        let engine = RuleEngine(rules: [rule])
        let identity = FlowAppIdentity(signingIdentifier: "com.example.app")
        XCTAssertTrue(engine.possibleMatch(app: identity, transport: .tcp))
        XCTAssertFalse(engine.possibleMatch(app: FlowAppIdentity(signingIdentifier: "com.other.app"), transport: .tcp))
        XCTAssertFalse(engine.possibleMatch(app: identity, transport: .udp))
    }

    func testInvalidTargetValidation() {
        XCTAssertNotNil(TargetMatcher(kind: .domain, value: "https://example.com/path").validationIssue)
        XCTAssertNotNil(TargetMatcher(kind: .ip, value: "999.1.1.1").validationIssue)
        XCTAssertNotNil(TargetMatcher(kind: .cidr, value: "10.0.0.0/33").validationIssue)
        XCTAssertNil(TargetMatcher(kind: .domain, value: "example.com").validationIssue)
        XCTAssertNil(TargetMatcher(kind: .domain, value: "*.example.com").validationIssue)
        XCTAssertNil(TargetMatcher(kind: .cidr, value: "fd00::/8").validationIssue)
    }

    func testRuleValidation() {
        let missingApp = makeRule(name: "no app", apps: [], interfaces: ["en0"])
        XCTAssertFalse(missingApp.isValid)

        let missingInterface = makeRule(name: "no iface", interfaces: [])
        XCTAssertFalse(missingInterface.isValid)

        let denyWithoutInterface = makeRule(name: "deny", action: .deny, interfaces: [])
        XCTAssertTrue(denyWithoutInterface.isValid)

        let noProtocol = makeRule(name: "no proto", protocols: [])
        XCTAssertFalse(noProtocol.isValid)
    }
}
