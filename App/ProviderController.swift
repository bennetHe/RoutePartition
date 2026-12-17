import Foundation
import NetworkExtension

/// Creates and starts the NETransparentProxyManager configuration that launches the
/// transparent proxy system extension.
final class ProviderController {
    private let providerBundleIdentifier: String
    private(set) var manager: NETransparentProxyManager?

    init(providerBundleIdentifier: String = AppRuntimeInfo.providerBundleIdentifier) {
        self.providerBundleIdentifier = providerBundleIdentifier
    }

    var status: NEVPNStatus {
        manager?.connection.status ?? .invalid
    }

    func loadManager() async throws {
        let managers = try await NETransparentProxyManager.loadAllFromPreferences()
        manager = managers.first { manager in
            (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerBundleIdentifier
        }
    }

    func start(
        scenarioName: String,
        configuration: ActiveConfiguration,
        logDirectoryPath: String
    ) async throws {
        try await loadManager()
        let manager = self.manager ?? NETransparentProxyManager()
        self.manager = manager

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(configuration)
        let configJSON = String(decoding: data, as: UTF8.self)

        let providerProtocol = NETunnelProviderProtocol()
        providerProtocol.providerBundleIdentifier = providerBundleIdentifier
        providerProtocol.serverAddress = "RouteBar Pro"
        providerProtocol.providerConfiguration = [
            "configJSON": configJSON,
            "logDirectoryPath": logDirectoryPath
        ]

        manager.protocolConfiguration = providerProtocol
        manager.localizedDescription = "RouteBar Pro · \(scenarioName)"
        manager.isEnabled = true

        try await manager.saveToPreferences()
        // Reload before starting; documented workaround for stale VPN configuration state.
        try await manager.loadFromPreferences()
        try manager.connection.startVPNTunnel()
    }

    func stop() async throws {
        if manager == nil {
            try? await loadManager()
        }
        manager?.connection.stopVPNTunnel()
    }
}
