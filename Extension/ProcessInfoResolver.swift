import Foundation
import Darwin
import NetworkExtension

struct ResolvedProcess: Sendable {
    let pid: Int32
    let executablePath: String?
    let executableName: String?
    let derivedBundleIdentifier: String?
    let displayName: String?
}

/// Resolves the source application of a flow from its audit token and signing identifier.
/// Uses libproc (bridging header) and caches results per audit token.
enum ProcessInfoResolver {
    private static let lock = NSLock()
    private static var cache: [Data: ResolvedProcess] = [:]
    private static let pathInfoCacheLock = NSLock()
    private static var pathInfoCache: [String: ResolvedProcess] = [:]

    private static let maximumPIDPathSize = UInt32(MAXPATHLEN * 4)

    static func identity(for flow: NEAppProxyFlow) -> FlowAppIdentity {
        let metadata = flow.metaData
        let signing = metadata.sourceAppSigningIdentifier
        let resolved = processInfo(fromAuditToken: metadata.sourceAppAuditToken)

        var identity = FlowAppIdentity()
        identity.signingIdentifier = signing.isEmpty ? nil : signing
        identity.pid = resolved?.pid
        identity.executablePath = resolved?.executablePath
        identity.executableName = resolved?.executableName
        identity.derivedBundleIdentifier = resolved?.derivedBundleIdentifier
        identity.displayName = resolved?.displayName
        if identity.displayName == nil {
            identity.displayName = identity.executableName
        }
        return identity
    }

    static func processInfo(fromAuditToken tokenData: Data?) -> ResolvedProcess? {
        guard let tokenData, !tokenData.isEmpty else { return nil }

        lock.lock()
        if let cached = cache[tokenData] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard tokenData.count == MemoryLayout<audit_token_t>.size else { return nil }
        let token = tokenData.withUnsafeBytes { buffer -> audit_token_t in
            buffer.baseAddress!.assumingMemoryBound(to: audit_token_t.self).pointee
        }
        let pid = audit_token_to_pid(token)
        guard pid > 0 else { return nil }

        let executablePath = executablePath(for: pid)
        let processName = executablePath.map { URL(fileURLWithPath: $0).lastPathComponent }
        let derivedBundleID = executablePath.flatMap { bundleIdentifier(forExecutablePath: $0) }
        let displayName = executablePath.flatMap { applicationDisplayName(forExecutablePath: $0) } ?? processName

        let info = ResolvedProcess(
            pid: pid,
            executablePath: executablePath,
            executableName: processName,
            derivedBundleIdentifier: derivedBundleID,
            displayName: displayName
        )

        lock.lock()
        if cache.count > 4096 { cache.removeAll(keepingCapacity: true) }
        cache[tokenData] = info
        lock.unlock()
        return info
    }

    private static func executablePath(for pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(maximumPIDPathSize))
        let length = buffer.withUnsafeMutableBufferPointer { pointer -> Int32 in
            guard let base = pointer.baseAddress else { return 0 }
            return proc_pidpath(pid, UnsafeMutableRawPointer(base), UInt32(pointer.count))
        }
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    /// The first enclosing `.app` bundle in the executable path, if any.
    static func applicationBundlePath(forExecutablePath path: String) -> String? {
        let components = URL(fileURLWithPath: path).pathComponents
        for (index, component) in components.enumerated() where component.hasSuffix(".app") {
            return NSString.path(withComponents: Array(components[0...index]))
        }
        return nil
    }

    private static func applicationDisplayName(forExecutablePath path: String) -> String? {
        guard let bundlePath = applicationBundlePath(forExecutablePath: path) else { return nil }
        let bundle = Bundle(path: bundlePath)
        let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
        if let name, !name.isEmpty { return name }
        return URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent
    }

    private static func bundleIdentifier(forExecutablePath path: String) -> String? {
        guard let bundlePath = applicationBundlePath(forExecutablePath: path) else { return nil }

        pathInfoCacheLock.lock()
        if let cached = pathInfoCache[path] {
            pathInfoCacheLock.unlock()
            return cached.derivedBundleIdentifier
        }
        pathInfoCacheLock.unlock()

        let identifier = Bundle(path: bundlePath)?.bundleIdentifier
        pathInfoCacheLock.lock()
        if pathInfoCache.count > 2048 { pathInfoCache.removeAll(keepingCapacity: true) }
        pathInfoCache[path] = ResolvedProcess(
            pid: 0,
            executablePath: path,
            executableName: URL(fileURLWithPath: path).lastPathComponent,
            derivedBundleIdentifier: identifier,
            displayName: nil
        )
        pathInfoCacheLock.unlock()
        return identifier
    }
}
