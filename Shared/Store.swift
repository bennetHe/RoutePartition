import Foundation

enum AppPaths {
    /// ~/Library/Application Support/RouteBarPro. When the app is sandboxed this resolves
    /// inside its container. The absolute path is passed to the network extension.
    static var dataDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("RouteBarPro", isDirectory: true)
    }

    static var scenariosFile: URL { dataDirectory.appendingPathComponent("scenarios.json") }
    static var settingsFile: URL { dataDirectory.appendingPathComponent("settings.json") }
    static var activeConfigurationFile: URL { dataDirectory.appendingPathComponent("active-config.json") }
    static var eventsFile: URL { dataDirectory.appendingPathComponent("events.jsonl") }

    static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
    }
}

/// File based configuration store. The app writes scenarios/settings; the provider
/// receives an immutable snapshot through providerConfiguration at start time.
final class SharedConfigStore {
    let directoryURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(directoryURL: URL = AppPaths.dataDirectory) {
        self.directoryURL = directoryURL
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    var scenariosURL: URL { directoryURL.appendingPathComponent("scenarios.json") }
    var settingsURL: URL { directoryURL.appendingPathComponent("settings.json") }
    var activeConfigurationURL: URL { directoryURL.appendingPathComponent("active-config.json") }
    var eventsURL: URL { directoryURL.appendingPathComponent("events.jsonl") }

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        ensureDirectory()
        let data = try encoder.encode(value)
        try data.write(to: url, options: [.atomic])
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    // Scenarios

    func loadScenarios() -> [Scenario]? {
        guard let scenarios: [Scenario] = read([Scenario].self, from: scenariosURL), !scenarios.isEmpty else {
            return nil
        }
        return scenarios
    }

    func saveScenarios(_ scenarios: [Scenario]) throws {
        try write(scenarios, to: scenariosURL)
    }

    // Settings

    func loadSettings() -> AppSettings {
        read(AppSettings.self, from: settingsURL) ?? AppSettings()
    }

    func saveSettings(_ settings: AppSettings) throws {
        try write(settings, to: settingsURL)
    }

    // Active configuration snapshot (for the provider and for UI bookkeeping)

    func saveActiveConfiguration(_ configuration: ActiveConfiguration) throws {
        try write(configuration, to: activeConfigurationURL)
    }

    func loadActiveConfiguration() -> ActiveConfiguration? {
        read(ActiveConfiguration.self, from: activeConfigurationURL)
    }

    func clearActiveConfiguration() {
        try? FileManager.default.removeItem(at: activeConfigurationURL)
    }

    // Convenience

    func makeEventWriter() -> EventLogWriter {
        EventLogWriter(directoryURL: directoryURL)
    }

    func clearEvents() throws {
        guard FileManager.default.fileExists(atPath: eventsURL.path) else { return }
        try FileManager.default.removeItem(at: eventsURL)
    }
}
