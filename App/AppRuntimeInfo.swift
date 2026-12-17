import Foundation

enum AppRuntimeInfo {
    static var providerBundleIdentifier: String {
        if let value = Bundle.main.object(forInfoDictionaryKey: "RBProviderBundleIdentifier") as? String,
           !value.isEmpty {
            return value
        }
        return "com.routebarpro.mac.extension"
    }

    static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }

    static var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }
}
