import SwiftUI
import AppKit

struct RuleEditorView: View {
    @EnvironmentObject private var model: AppModel
    @State private var draft: RoutingRule
    @State private var showingAppPicker = false
    @State private var manualExecutableName = ""
    @State private var manualInterfaceName = ""

    let onSave: (RoutingRule) -> Void
    let onCancel: () -> Void

    init(initialRule: RoutingRule, onSave: @escaping (RoutingRule) -> Void, onCancel: @escaping () -> Void) {
        _draft = State(initialValue: initialRule)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("编辑规则")
                    .font(.headline)
                Spacer()
                Toggle("启用", isOn: $draft.enabled)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    basicSection
                    appSection
                    targetSection
                    protocolSection
                    interfaceSection
                    validationSection
                }
                .padding(18)
            }

            Divider()

            HStack {
                Spacer()
                Button("取消") {
                    onCancel()
                }
                Button("完成") {
                    onSave(draft)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.validationIssues.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 740, height: 680)
        .sheet(isPresented: $showingAppPicker) {
            AppPickerView(
                onPick: { app in
                    if !draft.apps.contains(where: { $0.kind == .bundleIdentifier && $0.value == app.bundleIdentifier }) {
                        draft.apps.append(AppMatcher(kind: .bundleIdentifier, value: app.bundleIdentifier, displayName: app.name))
                    }
                    showingAppPicker = false
                },
                onCancel: {
                    showingAppPicker = false
                }
            )
            .environmentObject(model)
        }
    }

    // MARK: - Sections

    private var basicSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("基本")
                .font(.headline)
            TextField("规则名称", text: $draft.name)
                .textFieldStyle(.roundedBorder)
            Picker("动作", selection: $draft.action) {
                ForEach(RuleAction.allCases, id: \.self) { action in
                    Text(action.displayName).tag(action)
                }
            }
            .pickerStyle(.segmented)
            Text(draft.action == .deny
                 ? "拒绝规则命中后直接关闭连接，不使用网卡设置；拒绝规则始终优先于允许规则。"
                 : "允许规则命中后按网卡顺序尝试建连；场景级别的回退开关决定全部失败时是否使用系统路由。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("应用")
                .font(.headline)
            Toggle("全部应用", isOn: $draft.matchAllApps)
            if !draft.matchAllApps {
                if draft.apps.isEmpty {
                    Label("至少选择一个应用，或打开“全部应用”。", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                ForEach($draft.apps) { $app in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.displayName.isEmpty ? app.value : app.displayName)
                            Text("\(app.kind.displayName)：\(app.value)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            draft.apps.removeAll { $0.id == app.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(8)
                    .background(Color.gray.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                HStack(spacing: 8) {
                    Button("选择应用…") {
                        showingAppPicker = true
                    }
                    Spacer()
                    TextField("或按进程名添加（如 Google Chrome Helper）", text: $manualExecutableName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                    Button("添加进程名") {
                        addExecutableName()
                    }
                    .disabled(manualExecutableName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text("Bundle ID 匹配同时考虑签名标识与可执行文件所在 .app 的标识。辅助进程通常需要按进程名或它自己的 Bundle ID 添加。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var targetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("目标")
                .font(.headline)
            Text("留空表示任意目标。多个目标之间是“或”关系；应用、目标与协议必须同时满足。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if draft.targets.isEmpty {
                Text("任意目标（不限制域名 / IP / 网段）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach($draft.targets) { $target in
                HStack(spacing: 8) {
                    Picker("", selection: $target.kind) {
                        ForEach(TargetKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)

                    TextField(placeholder(for: target.kind), text: $target.value)
                        .textFieldStyle(.roundedBorder)

                    Button(role: .destructive) {
                        draft.targets.removeAll { $0.id == target.id }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
            HStack(alignment: .top) {
                Button("添加目标") {
                    draft.targets.append(TargetMatcher(kind: .domain, value: ""))
                }
                Spacer()
                Text("域名：example.com（含子域）、*.example.com（仅子域）、=example.com（精确）；IP/CIDR：10.0.0.5、10.0.0.0/8、fd00::/8")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var protocolSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("协议")
                .font(.headline)
            HStack(spacing: 24) {
                protocolToggle(title: "TCP", value: .tcp)
                protocolToggle(title: "UDP", value: .udp)
                if draft.protocols.isEmpty {
                    Label("至少选择一种协议", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    @ViewBuilder
    private var interfaceSection: some View {
        if draft.action == .deny {
            VStack(alignment: .leading, spacing: 8) {
                Text("网卡")
                    .font(.headline)
                Text("拒绝规则命中后直接关闭连接，不设置网卡，也不受场景回退开关影响。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("网卡（按顺序尝试）")
                    .font(.headline)
                Text("规则只尝试这里列出的网卡。首选失败时尝试下一张；是否在全部失败后回退到系统路由由场景开关决定。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if draft.interfaces.isEmpty {
                    Label("尚未选择网卡。", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                ForEach(draft.interfaces.indices, id: \.self) { index in
                    let name = draft.interfaces[index]
                    HStack(spacing: 8) {
                        Text("\(index + 1)")
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 20, alignment: .trailing)
                        Text(interfaceTitle(name))
                        Spacer()
                        Button {
                            draft.interfaces.swapAt(index, index - 1)
                        } label: {
                            Image(systemName: "arrow.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        .help("上移（提高优先级）")

                        Button {
                            draft.interfaces.swapAt(index, index + 1)
                        } label: {
                            Image(systemName: "arrow.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index >= draft.interfaces.count - 1)
                        .help("下移")

                        Button(role: .destructive) {
                            draft.interfaces.remove(at: index)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("移除")
                    }
                    .padding(7)
                    .background(Color.gray.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                HStack(spacing: 8) {
                    Menu("从当前接口添加") {
                        ForEach(model.interfaces) { info in
                            Button(info.pickerTitle + (info.isUp ? "" : "（当前不可用）")) {
                                addInterface(info.bsdName)
                            }
                            .disabled(draft.interfaces.contains(info.bsdName))
                        }
                    }
                    .disabled(model.interfaces.isEmpty)

                    TextField("或输入 BSD 名称（如 en5）", text: $manualInterfaceName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)

                    Button("添加网卡") {
                        addInterface(manualInterfaceName.trimmingCharacters(in: .whitespacesAndNewlines))
                        manualInterfaceName = ""
                    }
                    .disabled(manualInterfaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer()

                    Button("刷新接口") {
                        model.refreshInterfaces()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var validationSection: some View {
        if !draft.validationIssues.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Label("还需要修正以下问题：", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
                ForEach(draft.validationIssues, id: \.self) { issue in
                    Text("• \(issue)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: - Helpers

    private func protocolToggle(title: String, value: TransportProtocol) -> some View {
        Toggle(title, isOn: Binding(
            get: { draft.protocols.contains(value) },
            set: { isOn in
                if isOn {
                    _ = draft.protocols.insert(value)
                } else {
                    draft.protocols.remove(value)
                }
            }
        ))
    }

    private func placeholder(for kind: TargetKind) -> String {
        switch kind {
        case .domain: return "example.com"
        case .ip: return "10.0.0.5"
        case .cidr: return "10.0.0.0/8"
        }
    }

    private func addExecutableName() {
        let trimmed = manualExecutableName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !draft.apps.contains(where: { $0.kind == .executableName && $0.value == trimmed }) {
            draft.apps.append(AppMatcher(kind: .executableName, value: trimmed, displayName: trimmed))
        }
        manualExecutableName = ""
    }

    private func addInterface(_ rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !draft.interfaces.contains(name) else { return }
        draft.interfaces.append(name)
    }

    private func interfaceTitle(_ name: String) -> String {
        if let info = model.interfaces.first(where: { $0.bsdName == name }) {
            let availability = info.isUp ? "" : "（当前不可用）"
            return info.displayName == name ? "\(name)\(availability)" : "\(info.displayName) (\(name))\(availability)"
        }
        return "\(name)（当前未检测到）"
    }
}

struct AppPickerView: View {
    @EnvironmentObject private var model: AppModel
    @State private var searchText = ""
    @State private var manualBundleID = ""

    let onPick: (DiscoveredApp) -> Void
    let onCancel: () -> Void

    private var filteredApps: [DiscoveredApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.discoveredApps }
        return model.discoveredApps.filter { app in
            app.name.localizedCaseInsensitiveContains(query)
                || app.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择应用")
                    .font(.headline)
                Spacer()
                if model.isScanningApps {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("刷新") {
                    model.refreshInstalledApps()
                }
            }
            .padding(14)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索应用名称或 Bundle ID", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(Color.gray.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, 14)

            Divider()
                .padding(.top, 8)

            if model.discoveredApps.isEmpty && !model.isScanningApps {
                EmptyStateView(
                    icon: "app.badge",
                    title: "没有扫描到应用",
                    message: "点击“刷新”扫描 /Applications 与系统应用目录，或在下方手动输入 Bundle ID。"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filteredApps) { app in
                            Button {
                                onPick(app)
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name)
                                            .font(.body)
                                        Text(app.bundleIdentifier)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle")
                                }
                                .padding(.vertical, 7)
                                .padding(.horizontal, 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider()
                                .padding(.leading, 14)
                        }
                        if filteredApps.isEmpty {
                            Text("没有匹配的应用")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(24)
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 8) {
                TextField("手动输入 Bundle ID", text: $manualBundleID)
                    .textFieldStyle(.roundedBorder)
                Button("添加") {
                    let identifier = manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !identifier.isEmpty else { return }
                    onPick(DiscoveredApp(bundleIdentifier: identifier, name: identifier, path: "", executableName: nil))
                }
                .disabled(manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)

            HStack {
                Spacer()
                Button("关闭") {
                    onCancel()
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
        .frame(width: 560, height: 520)
        .onAppear {
            model.refreshInstalledApps()
        }
    }
}
