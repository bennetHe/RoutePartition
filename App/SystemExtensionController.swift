import Foundation
import SystemExtensions
import OSLog

/// Wraps OSSystemExtensionRequest in async/await. The request queue is the main queue,
/// so delegate callbacks and UI-facing closures run on the main thread.
final class SystemExtensionController: NSObject, OSSystemExtensionRequestDelegate {
    private let log = Logger(subsystem: "com.routebarpro.mac", category: "app")
    private var continuation: CheckedContinuation<Void, Error>?
    private var activeRequest: OSSystemExtensionRequest?

    var onApprovalRequired: (@MainActor () -> Void)?
    var onResultMessage: (@MainActor (String) -> Void)?

    func activate() async throws {
        if continuation != nil {
            throw NSError(
                domain: "RouteBarPro",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "已有一个系统扩展请求正在等待批准，请先在系统设置中处理。"]
            )
        }
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: AppRuntimeInfo.providerBundleIdentifier,
            queue: .main
        )
        request.delegate = self
        activeRequest = request

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            OSSystemExtensionManager.shared.submitRequest(request)
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        let current = continuation
        continuation = nil
        activeRequest = nil
        current?.resume(with: result)
    }

    // MARK: - OSSystemExtensionRequestDelegate

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        log.notice("System extension request needs user approval")
        Task { @MainActor in
            self.onApprovalRequired?()
        }
    }

    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        log.error("System extension request failed: \(error.localizedDescription, privacy: .public)")
        finish(.failure(error))
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        switch result {
        case .completed:
            log.notice("System extension request completed")
            finish(.success(()))
        case .willCompleteAfterReboot:
            log.notice("System extension request will complete after reboot")
            finish(.success(()))
            Task { @MainActor in
                self.onResultMessage?("系统扩展将在重启 Mac 后生效。")
            }
        @unknown default:
            finish(.success(()))
        }
    }
}
