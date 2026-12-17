import SwiftUI
import AppKit
import NetworkExtension

// MARK: - Formatting helpers

extension RoutingRule {
    var appSummary: String {
        if matchAllApps { return "全部应用" }
        if apps.isEmpty { return "未选择应用" }
        return apps.map { app in
            let trimmed = app.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? app.value : trimmed
        }.joined(separator: "、")
    }

    var targetSummary: String {
        if targets.isEmpty { return "任意目标" }
        return targets.map { target in
            "\(target.kind.displayName) \(target.value)"
        }.joined(separator: "、")
    }

    var protocolSummary: String {
        if protocols.isEmpty { return "未选择协议" }
        return TransportProtocol.allCases.filter { protocols.contains($0) }.map { $0.displayName }.joined(separator: " + ")
    }

    var interfaceSummary: String {
        if action == .deny { return "不使用网卡" }
        if interfaces.isEmpty { return "未选择网卡" }
        return interfaces.joined(separator: " → ")
    }
}

extension FlowEvent {
    var timeDescription: String {
        Self.timeFormatter.string(from: timestamp)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

// MARK: - Shared components

struct InfoBanner: View {
    let icon: String
    let message: String
    var color: Color = .accentColor

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(color.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(color.opacity(0.25), lineWidth: 1)
        )
    }
}

struct CodeBlock: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines.indices, id: \.self) { index in
                Text(lines[index])
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct StatusHeader: View {
    @EnvironmentObject private var model: AppModel

    private var isProviderActive: Bool {
        switch model.connectionStatus {
        case .connected, .connecting, .reasserting, .disconnecting:
            return true
        default:
            return false
        }
    }

    private var statusColor: Color {
        switch model.connectionStatus {
        case .connected: return .green
        case .connecting, .reasserting: return .orange
        case .disconnecting: return .yellow
        default: return .gray
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                Text("网络扩展：\(model.connectionStatusText)")
                    .font(.headline)
                if model.connectionStatus == .connected {
                    Text("· \(model.runningScenarioName ?? "当前场景")")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                if isProviderActive {
                    Button("停止场景") {
                        Task { @MainActor in await model.stop() }
                    }
                    .disabled(model.isBusy)
                }
            }

            if let message = model.statusMessage, !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.needsRestart {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("场景配置已修改，普通规则变更需要重启场景后才会生效。")
                        .font(.callout)
                    Spacer()
                    Button("重启场景") {
                        Task { @MainActor in await model.restartRunningScenario() }
                    }
                    .disabled(model.isBusy)
                }
                .padding(10)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(EdgeInsets(top: 12, leading: 18, bottom: 10, trailing: 18))
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}
