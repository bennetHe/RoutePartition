import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case scenarios
    case interfaces
    case connections
    case ruleCheck
    case guides
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scenarios: return "场景与规则"
        case .interfaces: return "网络接口"
        case .connections: return "连接日志"
        case .ruleCheck: return "规则检查"
        case .guides: return "场景指南"
        case .settings: return "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .scenarios: return "list.bullet.rectangle"
        case .interfaces: return "network"
        case .connections: return "doc.text.magnifyingglass"
        case .ruleCheck: return "checkmark.shield"
        case .guides: return "book"
        case .settings: return "gearshape"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedTab: MainTab? = .scenarios

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedTab) {
                Section("工作区") {
                    ForEach(MainTab.allCases) { tab in
                        Label(tab.title, systemImage: tab.systemImage)
                            .tag(tab)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 250)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Divider()
                    Text("RouteBar Pro \(AppRuntimeInfo.appVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("配置与日志仅保存在本机")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
            }
        } detail: {
            VStack(spacing: 0) {
                StatusHeader()
                Divider()
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            await model.bootstrapIfNeeded()
        }
        .alert("出错了", isPresented: errorBinding) {
            Button("好的") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedTab ?? .scenarios {
        case .scenarios:
            ScenariosView()
        case .interfaces:
            InterfacesView()
        case .connections:
            ConnectionsView()
        case .ruleCheck:
            RuleCheckView()
        case .guides:
            GuideView()
        case .settings:
            SettingsView()
        }
    }
}
