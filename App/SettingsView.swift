import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingClearLogsConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("设置")
                        .font(.title2.bold())
                    Text("所有配置、连接日志都只保存在本机。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                discoverySection
                logsSection
                extensionSection
                privacySection
            }
            .padding(22)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert("清空连接日志？", isPresented: $showingClearLogsConfirmation) {
            Button("清空", role: .destructive) {
                model.clearLogs()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除本机的日志文件，不影响场景、规则或正在运行的扩展。")
        }
    }

    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("连接发现")
                .font(.headline)
            Toggle("记录未命中规则的 TCP 连接", isOn: Binding(
                get: { model.settings.discoveryLogging },
                set: { model.updateDiscoveryLogging($0) }
            ))
            Text("开启后，未命中规则的 TCP 新连接也会写入一条“未命中”日志，方便排查真正发起联网的辅助进程。正在运行时修改需要重启场景才生效。不会记录通信正文。UDP 仅在应用存在可能匹配的规则时才会被拦截并记录。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var logsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("日志与数据目录")
                .font(.headline)
            Text("路径：\(model.dataDirectoryPath)")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            Text("连接日志文件：\(model.logFilePath)")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
            HStack {
                Button("在访达中显示") {
                    try? FileManager.default.createDirectory(at: model.store.directoryURL, withIntermediateDirectories: true)
                    _ = NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: model.dataDirectoryPath)
                }
                Button("清空日志") {
                    showingClearLogsConfirmation = true
                }
                .disabled(model.events.isEmpty)
            }
            Text("界面最多保留最近 2000 条记录。第三方工具或人工分享日志前，请遮盖私有域名、IP 与内部路径。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var extensionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("网络扩展")
                .font(.headline)
            Text("当前状态：\(model.connectionStatusText)")
            Text("扩展标识：\(AppRuntimeInfo.providerBundleIdentifier)")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
            Text("首次启动需要批准系统扩展与网络扩展。如果请求失败：确认 RouteBar Pro.app 已放在“应用程序”文件夹、使用同一 Apple Developer 团队签名、已为 App ID 启用 Network Extensions 能力，并按系统提示在“系统设置 → 隐私与安全性”中允许。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("打开隐私与安全性设置") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SystemExtensions") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("隐私与边界")
                .font(.headline)
            Text("RouteBar Pro 不解密 HTTPS、不读取或上传通信正文、不记录传输内容。它按连接建立时的应用、目标和协议匹配规则，为新 TCP/UDP 连接选择网卡；不会做全系统断网保护，不聚合带宽，也不会迁移已存在的连接。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Version \(AppRuntimeInfo.appVersion) (\(AppRuntimeInfo.buildNumber))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
