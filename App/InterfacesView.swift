import SwiftUI
import AppKit

struct InterfacesView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("网络接口")
                        .font(.title2.bold())
                    Text("规则使用 BSD 名称（如 en0）指定出口。这里显示当前系统的接口、地址与默认路由标记。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("刷新") {
                    model.refreshInterfaces()
                }
            }
            .padding(18)

            Divider()

            if model.interfaces.isEmpty {
                EmptyStateView(
                    icon: "network.slash",
                    title: "没有检测到网络接口",
                    message: "请确认 Mac 已启用 Wi-Fi 或有线网络，然后点击“刷新”。"
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let defaultName = model.defaultInterfaceName {
                            InfoBanner(
                                icon: "arrow.triangle.turn.up.right.diamond.fill",
                                message: "系统默认路由当前指向 \(defaultName)。未命中规则的连接、以及开启回退后的失败连接会走系统默认路由。",
                                color: .blue
                            )
                        }
                        ForEach(model.interfaces) { info in
                            InterfaceRow(info: info)
                        }
                        InfoBanner(
                            icon: "info.circle",
                            message: "列表不包含 lo0 回环接口；utun 等虚拟接口也会显示。全局代理、VPN 或企业安全扩展可能改变应用身份与出口可见性，请按实际环境验证。",
                            color: .gray
                        )
                    }
                    .padding(18)
                }
            }
        }
    }
}

struct InterfaceRow: View {
    let info: NetworkInterfaceInfo

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Circle()
                .fill(info.isUp ? Color.green : Color.gray)
                .frame(width: 10, height: 10)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(info.displayName)
                        .font(.headline)
                    Text(info.bsdName)
                        .font(.system(.callout, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.gray.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    if info.isDefault {
                        Text("系统默认")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor)
                            .clipShape(Capsule())
                    }
                    if !info.isUp {
                        Text("不可用")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if let typeName = info.typeName, !typeName.isEmpty {
                        Text(typeName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if info.addresses.isEmpty {
                    Text("暂无 IPv4 / IPv6 地址")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(info.addresses.joined(separator: "   "))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.gray.opacity(0.2), lineWidth: 1)
        )
    }
}
