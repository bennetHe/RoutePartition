import Foundation

struct FlowEvent: Codable, Identifiable, Sendable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var scenarioID: UUID? = nil
    var scenarioName: String? = nil
    var outcome: FlowOutcome
    var appName: String? = nil
    var bundleIdentifier: String? = nil
    var derivedBundleIdentifier: String? = nil
    var pid: Int32? = nil
    var executableName: String? = nil
    var transport: TransportProtocol? = nil
    var host: String? = nil
    var ipAddress: String? = nil
    var port: Int? = nil
    var ruleID: UUID? = nil
    var ruleName: String? = nil
    var requestedInterfaces: [String] = []
    var selectedInterface: String? = nil
    var usedSystemFallback: Bool = false
    var message: String? = nil

    var targetDescription: String {
        let address: String?
        if let host, !host.isEmpty {
            address = host
        } else if let ipAddress, !ipAddress.isEmpty {
            address = ipAddress
        } else {
            address = nil
        }
        guard var address else { return "—" }
        if let port {
            address += ":\(port)"
        }
        return address
    }

    var appDisplayDescription: String {
        let name = appName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let identifier = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty && !identifier.isEmpty { return "\(name) · \(identifier)" }
        if !name.isEmpty { return name }
        if !identifier.isEmpty { return identifier }
        if let executableName { return executableName }
        if let pid { return "pid \(pid)" }
        return "未知应用"
    }

    var interfaceDisplayDescription: String {
        if let selectedInterface, !selectedInterface.isEmpty { return selectedInterface }
        if outcome == .denied { return "—" }
        if usedSystemFallback { return "系统路由（回退）" }
        return "—"
    }
}

/// Append-only JSON Lines writer shared by the network extension (one writer) and the app.
/// The file lives in the app's Application Support directory; a path is passed to the
/// extension through NETunnelProviderProtocol.providerConfiguration.
final class EventLogWriter {
    let directoryURL: URL
    let fileURL: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder

    init(directoryURL: URL) {
        self.directoryURL = directoryURL
        self.fileURL = directoryURL.appendingPathComponent("events.jsonl", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        self.encoder = encoder
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    func append(_ event: FlowEvent) {
        lock.lock()
        defer { lock.unlock() }

        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(
                    atPath: fileURL.path,
                    contents: nil,
                    attributes: [.posixPermissions: NSNumber(value: 0o666)]
                )
            }
            var line = try encoder.encode(event)
            line.append(0x0A)
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } catch {
            // Logging must never take down the data path. The caller may also log to OSLog.
        }
    }
}
