import Foundation
import SystemConfiguration
import Darwin

struct NetworkInterfaceInfo: Identifiable, Hashable, Sendable {
    var bsdName: String
    var displayName: String
    var typeName: String?
    var addresses: [String]
    var isUp: Bool
    var isDefault: Bool
    var isLoopback: Bool

    var id: String { bsdName }

    /// Title used in pickers, e.g. "Wi-Fi (en0)".
    var pickerTitle: String {
        if displayName == bsdName { return bsdName }
        return "\(displayName) (\(bsdName))"
    }
}

enum NetworkInterfaceService {
    /// Enumerates non-loopback interfaces using SystemConfiguration for friendly names
    /// and getifaddrs for addresses/flags. Also returns the system's primary interface.
    static func enumerate() -> (interfaces: [NetworkInterfaceInfo], defaultName: String?) {
        let scInterfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        var friendly: [String: (displayName: String?, typeName: String?)] = [:]
        for interface in scInterfaces {
            guard let bsdName = SCNetworkInterfaceGetBSDName(interface) as String?, !bsdName.isEmpty else { continue }
            let displayName = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
            let typeName = SCNetworkInterfaceGetInterfaceType(interface) as String?
            friendly[bsdName] = (displayName, typeName)
        }

        var flagsByInterface: [String: (up: Bool, loopback: Bool)] = [:]
        var addressesByInterface: [String: [String]] = [:]

        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else {
            return ([], primaryInterfaceName())
        }
        defer { freeifaddrs(pointer) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            var flagsEntry = flagsByInterface[name] ?? (false, false)
            flagsEntry.up = flagsEntry.up || ((flags & IFF_UP) != 0)
            flagsEntry.loopback = flagsEntry.loopback || ((flags & IFF_LOOPBACK) != 0)
            flagsByInterface[name] = flagsEntry

            if let address = current.pointee.ifa_addr {
                let family = Int32(address.pointee.sa_family)
                if family == AF_INET || family == AF_INET6 {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    let length = socklen_t(address.pointee.sa_len)
                    let result = getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    if result == 0 {
                        var text = String(cString: host)
                        if family == AF_INET6, let percent = text.firstIndex(of: "%") {
                            text = String(text[..<percent])
                        }
                        var list = addressesByInterface[name] ?? []
                        if !list.contains(text) { list.append(text) }
                        addressesByInterface[name] = list
                    }
                }
            }
            cursor = current.pointee.ifa_next
        }

        let primaryName = primaryInterfaceName()
        var interfaces: [NetworkInterfaceInfo] = []
        for (name, flags) in flagsByInterface {
            if flags.loopback { continue }
            let sc = friendly[name]
            let displayName = sc?.displayName ?? name
            let addresses = (addressesByInterface[name] ?? []).sorted { lhs, rhs in
                let lhsV6 = lhs.contains(":")
                let rhsV6 = rhs.contains(":")
                if lhsV6 != rhsV6 { return !lhsV6 }
                return lhs < rhs
            }
            interfaces.append(NetworkInterfaceInfo(
                bsdName: name,
                displayName: displayName,
                typeName: sc?.typeName,
                addresses: addresses,
                isUp: flags.up,
                isDefault: name == primaryName,
                isLoopback: flags.loopback
            ))
        }

        interfaces.sort { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            if lhs.isUp != rhs.isUp { return lhs.isUp }
            return lhs.bsdName.localizedStandardCompare(rhs.bsdName) == .orderedAscending
        }
        return (interfaces, primaryName)
    }

    private static func primaryInterfaceName() -> String? {
        guard let store = SCDynamicStoreCreate(kCFAllocatorDefault, "RouteBarPro" as CFString, nil, nil) else {
            return nil
        }
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let value = SCDynamicStoreCopyValue(store, key as CFString),
               let dictionary = value as? [String: Any],
               let name = dictionary["PrimaryInterface"] as? String,
               !name.isEmpty {
                return name
            }
        }
        return nil
    }
}
