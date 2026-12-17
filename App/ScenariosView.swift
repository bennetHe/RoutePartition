import SwiftUI
import AppKit

struct ScenariosView: View {
    @EnvironmentObject private var model: AppModel
    @State private var scenarioToDelete: Scenario?

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { scenarioToDelete != nil },
            set: { if !$0 { scenarioToDelete = nil } }
        )
    }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 230, idealWidth: 260, maxWidth: 320)

            if let id = model.selectedScenarioID, let scenario = model.scenario(withID: id) {
                ScenarioEditorView(scenario: scenario)
                    .id(scenario.id)
                    .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                EmptyStateView(
                    icon: "list.bullet.rectangle",
                    title: "选择一个场景",
                    message: "在左侧选择或新建一个场景。"
                )
            }
        }
        .alert("删除场景？", isPresented: deleteBinding, presenting: scenarioToDelete) { scenario in
            Button("删除", role: .destructive) {
                model.deleteScenario(scenario.id)
                scenarioToDelete = nil
            }
            Button("取消", role: .cancel) {
                scenarioToDelete = nil
            }
        } message: { scenario in
            Text("将删除场景“\(scenario.name)”及其全部规则，操作不可撤销。")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("场景")
                    .font(.title3.bold())
                Spacer()
                Button {
                    model.addScenario()
                } label: {
                    Image(systemName: "plus")
                }
                .help("新建场景")

                Button {
                    if let id = model.selectedScenarioID {
                        model.duplicateScenario(id)
                    }
                } label: {
                    Image(systemName: "plus.square.on.square")
                }
                .help("复制场景")
                .disabled(model.selectedScenarioID == nil)

                Button {
                    if let id = model.selectedScenarioID, let scenario = model.scenario(withID: id) {
                        scenarioToDelete = scenario
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .help("删除场景")
                .disabled(model.selectedScenarioID == nil)
            }
            .padding(12)

            Divider()

            List(selection: $model.selectedScenarioID) {
                ForEach(model.scenarios) { scenario in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(scenario.name)
                                .lineLimit(1)
                            if model.isActiveScenario(scenario.id) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 7, height: 7)
                            }
                        }
                        Text("\(scenario.activeRules.count) 条有效规则 · 共 \(scenario.rules.count) 条")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .tag(scenario.id)
                }
            }
            .listStyle(.sidebar)
            .onChange(of: model.selectedScenarioID) { _ in
                model.persistSelectedScenario()
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

struct ScenarioEditorView: View {
    @EnvironmentObject private var model: AppModel
    @State private var draft: Scenario
    @State private var editingRule: RoutingRule?

    init(scenario: Scenario) {
        _draft = State(initialValue: scenario)
    }

    private var hasUnsavedChanges: Bool {
        guard let saved = model.scenario(withID: draft.id) else { return true }
        var lhs = draft
        var rhs = saved
        lhs.updatedAt = .distantPast
        rhs.updatedAt = .distantPast
        return lhs != rhs
    }

    private var isActive: Bool {
        model.isActiveScenario(draft.id)
    }

    private var canStart: Bool {
        !draft.activeRules.isEmpty && !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                notesSection
                fallbackSection
                rulesSection
            }
            .padding(20)
        }
        .sheet(item: $editingRule) { rule in
            RuleEditorView(initialRule: rule) { updated in
                if let index = draft.rules.firstIndex(where: { $0.id == updated.id }) {
                    draft.rules[index] = updated
                } else {
                    draft.rules.append(updated)
                }
                editingRule = nil
            } onCancel: {
                editingRule = nil
            }
            .environmentObject(model)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                TextField("场景名称", text: $draft.name)
                    .textFieldStyle(.plain)
                    .font(.title2.bold())

                Spacer()

                if hasUnsavedChanges {
                    Text("有未保存的修改")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if model.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("保存") {
                    model.updateScenario(draft)
                }
                .disabled(!hasUnsavedChanges)

                if isActive {
                    Button("重启场景") {
                        Task { @MainActor in
                            model.updateScenario(draft)
                            await model.startScenario(draft.id)
                        }
                    }
                    .disabled(model.isBusy || !canStart)
                    Button("停止场景") {
                        Task { @MainActor in
                            await model.stop()
                        }
                    }
                    .disabled(model.isBusy)
                } else {
                    Button("保存并启动") {
                        Task { @MainActor in
                            model.updateScenario(draft)
                            await model.startScenario(draft.id)
                        }
                    }
                    .disabled(model.isBusy || !canStart)
                }
            }

            if !canStart {
                Label("场景至少要有一条启用且有效的规则才能启动。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if isActive {
                Label("此场景正在运行。修改规则、目标或回退设置后，需要点击“重启场景”才会生效。", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("场景说明")
                .font(.headline)
            TextEditor(text: $draft.notes)
                .font(.body)
                .frame(minHeight: 64, maxHeight: 96)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.gray.opacity(0.25), lineWidth: 1)
                )
        }
    }

    private var fallbackSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("系统路由回退")
                .font(.headline)
            Toggle("所有指定网卡均失败时使用系统路由", isOn: $draft.fallbackToSystemRoute)
            Text("开启：命中允许规则的连接在所选网卡全部不可用或建连失败时，回退到系统默认路由。关闭：严格绑定指定网卡，失败直接报错。未命中规则的连接默认交还系统处理，不受此开关影响。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Color.gray.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("规则")
                    .font(.headline)
                Text("拒绝规则始终优先；允许规则从上到下匹配第一条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("添加规则") {
                    editingRule = newRule()
                }
            }

            if draft.rules.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("还没有规则")
                        .font(.headline)
                    Text("添加一条允许规则，为应用、域名或 IP 指定出口网卡。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("添加第一条规则") {
                        editingRule = newRule()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(Color.gray.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ForEach($draft.rules) { $rule in
                    RuleRowView(
                        rule: $rule,
                        canMoveUp: canMoveUp(rule),
                        canMoveDown: canMoveDown(rule),
                        onEdit: { editingRule = rule },
                        onMoveUp: { move(rule, by: -1) },
                        onMoveDown: { move(rule, by: 1) },
                        onDelete: { draft.rules.removeAll { $0.id == rule.id } }
                    )
                }
            }
        }
    }

    private func newRule() -> RoutingRule {
        RoutingRule(
            name: "新规则",
            action: .allow,
            matchAllApps: false,
            apps: [],
            targets: [],
            protocols: [.tcp, .udp],
            interfaces: []
        )
    }

    private func canMoveUp(_ rule: RoutingRule) -> Bool {
        guard let index = draft.rules.firstIndex(where: { $0.id == rule.id }) else { return false }
        return index > 0
    }

    private func canMoveDown(_ rule: RoutingRule) -> Bool {
        guard let index = draft.rules.firstIndex(where: { $0.id == rule.id }) else { return false }
        return index < draft.rules.count - 1
    }

    private func move(_ rule: RoutingRule, by offset: Int) {
        guard let index = draft.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        let target = index + offset
        guard draft.rules.indices.contains(target) else { return }
        draft.rules.swapAt(index, target)
    }
}

struct RuleRowView: View {
    @Binding var rule: RoutingRule
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onEdit: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("", isOn: $rule.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(rule.action.shortName)
                        .font(.caption.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background((rule.action == .allow ? Color.green : Color.red).opacity(0.15))
                        .foregroundStyle(rule.action == .allow ? Color.green : Color.red)
                        .clipShape(Capsule())

                    Text(rule.name)
                        .font(.headline)

                    if !rule.enabled {
                        Text("已停用")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text("应用：\(rule.appSummary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("目标：\(rule.targetSummary) · 协议：\(rule.protocolSummary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("网卡：\(rule.interfaceSummary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !rule.validationIssues.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(rule.validationIssues, id: \.self) { issue in
                            Label(issue, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Button(action: onMoveUp) {
                    Image(systemName: "arrow.up")
                }
                .disabled(!canMoveUp)
                .help("上移（提高允许规则优先级）")

                Button(action: onMoveDown) {
                    Image(systemName: "arrow.down")
                }
                .disabled(!canMoveDown)
                .help("下移")

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                }
                .help("编辑规则")

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .help("删除规则")
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.gray.opacity(0.2), lineWidth: 1)
        )
    }
}
