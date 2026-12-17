import SwiftUI
import AppKit

enum EventFilter: String, CaseIterable, Identifiable {
    case all
    case allowed
    case denied
    case passedThrough
    case failed
    case info

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .allowed: return "已允许"
        case .denied: return "已拒绝"
        case .passedThrough: return "未命中"
        case .failed: return "失败"
        case .info: return "信息"
        }
    }
}

struct ConnectionsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var filter: EventFilter = .all
    @State private var searchText = ""
    @State private var showingClearConfirmation = false

    private var filteredEvents: [FlowEvent] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.events.reversed().filter { event in
            let matchesFilter: Bool
            switch filter {
            case .all: matchesFilter = true
            case .allowed: matchesFilter = event.outcome == .allowed
            case .denied: matchesFilter = event.outcome == .denied
            case .passedThrough: matchesFilter = event.outcome == .passedThrough
            case .failed: matchesFilter = event.outcome == .failed
            case .info: matchesFilter = event.outcome == .info
            }
            guard matchesFilter else { return false }
            guard !query.isEmpty else { return true }
            let haystack = [
                event.appDisplayDescription,
                event.targetDescription,
                event.ruleName ?? "",
                event.message ?? "",
                event.interfaceDisplayDescription,
                event.executableName ?? "",
                event.host ?? "",
                event.ipAddress ?? ""
            ].joined(separator: " ")
            return haystack.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
        }
        .alert("清空连接日志？", isPresented: $showingClearConfirmation) {
            Button("清空", role: .destructive) {
                model.clearLogs()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除本机的日志文件，不影响场景、规则或正在运行的扩展。")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("连接日志")
                        .font(.title2.bold())
                    Text("记录新连接命中规则后的决策与实际网卡。已有连接不会迁移；修改规则或设置后需要重启场景。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("清空日志") {
                    showingClearConfirmation = true
                }
                .disabled(model.events.isEmpty)
            }

            HStack(spacing: 12) {
                Picker("筛选", selection: $filter) {
                    ForEach(EventFilter.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 150)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索应用、目标、规则或说明", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(6)
                .background(Color.gray.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .frame(maxWidth: 320)

                Spacer()
                Text("\(filteredEvents.count) / \(model.events.count) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("日志文件：\(model.logFilePath)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(18)
    }

    @ViewBuilder
    private var content: some View {
        if model.events.isEmpty {
            EmptyStateView(
                icon: "doc.text.magnifyingglass",
                title: "还没有连接记录",
                message: "启动场景后，让应用建立新的连接（例如刷新页面或开始下载），这里会显示规则命中、实际网卡与失败原因。"
            )
        } else if filteredEvents.isEmpty {
            EmptyStateView(
                icon: "line.3.horizontal.decrease.circle",
                title: "没有符合条件的记录",
                message: "调整筛选条件或搜索关键字。"
            )
        } else {
            Table(filteredEvents) {
                TableColumn("时间") { event in
                    Text(event.timeDescription)
                        .font(.system(.caption, design: .monospaced))
                }
                TableColumn("应用") { event in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.appDisplayDescription)
                            .lineLimit(1)
                        if let executableName = event.executableName,
                           !executableName.isEmpty,
                           event.appName != executableName {
                            Text("进程：\(executableName)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                TableColumn("目标") { event in
                    Text(event.targetDescription)
                        .lineLimit(2)
                }
                TableColumn("协议") { event in
                    Text(event.transport?.displayName ?? "—")
                }
                TableColumn("结果") { event in
                    Text(event.outcome.displayName)
                        .font(.caption.bold())
                        .foregroundStyle(color(for: event.outcome))
                }
                TableColumn("规则") { event in
                    Text(event.ruleName ?? "—")
                        .lineLimit(1)
                }
                TableColumn("请求网卡") { event in
                    Text(event.requestedInterfaces.isEmpty ? "—" : event.requestedInterfaces.joined(separator: " → "))
                        .lineLimit(1)
                }
                TableColumn("实际网卡") { event in
                    Text(event.interfaceDisplayDescription)
                        .lineLimit(1)
                }
                TableColumn("说明") { event in
                    Text(event.message ?? "")
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func color(for outcome: FlowOutcome) -> Color {
        switch outcome {
        case .allowed: return .green
        case .denied: return .red
        case .failed: return .orange
        case .passedThrough: return .gray
        case .info: return .blue
        }
    }
}
