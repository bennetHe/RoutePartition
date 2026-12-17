import Foundation
import Network
import Darwin

enum RelayError: LocalizedError {
    case invalidPort(UInt16)
    case timeout
    case cancelled
    case allInterfacesFailed([String])
    case noRemoteEndpoint
    case flowOpenFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPort(let port):
            return "无效的目标端口 \(port)"
        case .timeout:
            return "连接超时"
        case .cancelled:
            return "连接已取消"
        case .allInterfacesFailed(let reasons):
            return "所有指定网卡均无法建立连接：\(reasons.joined(separator: "；"))"
        case .noRemoteEndpoint:
            return "无法读取连接的目标地址"
        case .flowOpenFailed(let message):
            return "打开本地流失败：\(message)"
        }
    }
}

struct OutboundConnection {
    let connection: NWConnection
    let selectedInterface: String?
    let usedSystemFallback: Bool
}

/// Resumes a checked continuation at most once. Used by connect attempts where the state
/// handler, timeout and cancellation can race.
final class ResumeOnce<T> {
    private var continuation: CheckedContinuation<T, Error>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(_ result: Result<T, Error>) -> Bool {
        lock.lock()
        let current = continuation
        continuation = nil
        lock.unlock()
        guard let current else { return false }
        current.resume(with: result)
        return true
    }
}

func makeNetworkConnection(
    host: String,
    port: UInt16,
    transport: TransportProtocol,
    requiredInterface: NWInterface?
) throws -> NWConnection {
    guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
        throw RelayError.invalidPort(port)
    }
    let parameters: NWParameters
    switch transport {
    case .tcp:
        parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
    case .udp:
        parameters = NWParameters(dtls: nil, udp: NWProtocolUDP.Options())
    }
    parameters.requiredInterface = requiredInterface
    return NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: parameters)
}

/// Starts the connection and waits until it becomes ready. Waiting, failure, cancellation
/// and timeout are treated as failures so the caller can fall back to the next interface.
func waitUntilReady(_ connection: NWConnection, timeout: TimeInterval, queue: DispatchQueue) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        let once = ResumeOnce(continuation)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if once.resume(.success(())) {
                    connection.stateUpdateHandler = nil
                }
            case .failed(let error):
                connection.stateUpdateHandler = nil
                if once.resume(.failure(error)) {
                    connection.cancel()
                }
            case .waiting(let error):
                connection.stateUpdateHandler = nil
                if once.resume(.failure(error)) {
                    connection.cancel()
                }
            case .cancelled:
                once.resume(.failure(RelayError.cancelled))
            case .setup, .preparing:
                break
            @unknown default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) {
            if once.resume(.failure(RelayError.timeout)) {
                connection.cancel()
            }
        }
    }
}
