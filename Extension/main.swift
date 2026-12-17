import Foundation
import NetworkExtension
import OSLog

let startupLog = Logger(subsystem: "com.routebarpro.mac", category: "extension")
let providerVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
startupLog.notice("Starting RouteBar Pro network extension \(providerVersion, privacy: .public)")

autoreleasepool {
    NEProvider.startSystemExtensionMode()
}

dispatchMain()
