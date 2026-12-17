import SwiftUI
import AppKit

struct RuleCheckResult {
    let title: String
    let detail: String
    let bullets: [String]
    let icon: String
    let color: Color
}

struct RuleCheckView: View {
    @EnvironmentObject private var model: AppModel
    @State private var bundleIdentifier = ""
    @State private var executableName = ""
    @State private var target = ""
    @State private var transport: TransportProtocol = .tcp
    @State private var showingAppPicker = false

    private var scenarioBinding: Binding<UUID?> {
        Binding(
            get: { model.selectedScenarioID },
            set: { newValue in
                model.selectedScenarioID = newValue
                model.persistSelectedScenario()
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("规则检查")
                        .font(.title2.bold())
                    Text("在本地模拟“某个应用的某个新连接”会命中哪条规则、尝试哪些网卡。不会发起真实网络连接。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                InfoBanner(
                    icon: "checkmark.shield",
                    message: "模拟使用当前已保存的场景与规则；未保存的编辑不会参与。规则不支持按端口匹配，端口请在连接日志中核对。",
                    color: .blue
                )

                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("场景")
                            .frame(width: 90, alignment: .trailing)
                            .foregroundStyle(.secondary)
                        Picker("", selection: scenarioBinding) {
                            ForEach(model.scenarios) { scenario in
                                Text(scenario.name).tag(Optional(scenario.id))
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 320)
                        Spacer()
                    }

                    HStack(alignment: .firstTextBaseline) {
                        Text("Bundle ID")
                            .frame(width: 90, alignment: .trailing)
                            .foregroundStyle(.secondary)
                        TextField("应用签名标识 / Bundle ID", text: $bundleIdentifier)
                            .textFieldStyle(.roundedBorder)
                        Button("选择应用…") {
                            showingAppPicker = true
                        }
                    }

                    HStack(alignment: .firstTextBaseline) {
                        Text("进程名")
                            .frame(width: 90, alignment: .trailing)
                            .foregroundStyle(.secondary)
                        TextField("可选，例如 Google Chrome Helper", text: $executableName)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(alignment: .firstTextBaseline) {
                        Text("目标")
                            .frame(width: 90, alignment: .trailing)
                            .foregroundStyle(.secondary)
                        TextField("域名或单个 IP（留空表示未知目标）", text: $target)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(alignment: .firstTextBaseline) {
                        Text("协议")
                            .frame(width: 90, alignment: .trailing)
                            .foregroundStyle(.secondary)
                        Picker("", selection: $transport) {
                            ForEach(TransportProtocol.allCases, id: \.self) { proto in
                                Text(proto.displayName).tag(proto)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 180)
                        Spacer()
                    }
                }
                .padding(16)
                .background(Color.gray.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                resultCard(simulate())
            }
            .padding(20)
            .frame(maxWidth: 860, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $showingAppPicker) {
            AppPickerView(
                onPick: { app in
                    bundleIdentifier = app.bundleIdentifier
                    if self.executableName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.executableName = app.executableName ?? ""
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

    private func simulate() -> RuleCheckResult {
        guard let scenarioID = model.selectedScenarioID,
              let scenario = model.scenario(withID: scenarioID) else {
            return RuleCheckResult(title: "请选择场景", detail: "选择一个已保存的场景来模拟规则。", bullets: [], icon: "questionmark.circle", color: .gray)
        }

        let bundle = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let process = executableName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundle.isEmpty || !process.isEmpty else {
            return RuleCheckResult(title: "请输入应用信息", detail: "填写 Bundle ID 或进程名，用来模拟发起连接的应用。", bullets: [], icon: "questionmark.circle", color: .gray)
        }

        let targetText = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if !targetText.isEmpty, CIDR.parse(targetText) != nil {
            return RuleCheckResult(
                title: "请输入单个 IP 或域名",
                detail: "规则检查需要用一个具体目标（如 10.1.2.3 或 example.com）来模拟连接。CIDR 网段请写在规则条件里，本工具会判断具体 IP 是否落在其中。",
                bullets: [],
                icon: "exclamationmark.triangle",
                color: .orange
            )
        }

        var host: String?
        var ip: String?
        if !targetText.isEmpty {
            if isIPAddress(targetText) {
                ip = targetText
            } else {
                host = targetText
            }
        }

        let identity = FlowAppIdentity(
            signingIdentifier: bundle.isEmpty ? nil : bundle,
            derivedBundleIdentifier: bundle.isEmpty ? nil : bundle,
            pid: nil,
            executablePath: nil,
            executableName: process.isEmpty ? nil : process,
            displayName: nil
        )
        let query = FlowQuery(app: identity, transport: transport, host: host, ip: ip, port: nil)
        let engine = RuleEngine(rules: scenario.rules)
        let verdict = engine.evaluate(query)
        let possible = engine.possibleMatch(app: identity, transport: transport)

        switch verdict {
        case .deny(let rule):
            return RuleCheckResult(
                title: "会被拒绝：规则“\(rule.name)”",
                detail: "拒绝规则命中后连接会被关闭，并且始终优先于所有允许规则。",
                bullets: [
                    "应用：\(rule.appSummary)",
                    "目标：\(rule.targetSummary)",
                    "协议：\(rule.protocolSummary)",
                    "动作：拒绝（不受网卡与系统回退设置影响）"
                ],
                icon: "hand.raised.fill",
                color: .red
            )

        case .allow(let rule):
            var bullets: [String] = []
            bullets.append("动作：允许")
            bullets.append("应用条件：\(rule.appSummary)")
            bullets.append("目标条件：\(rule.targetSummary)")
            bullets.append("协议：\(rule.protocolSummary)")
            bullets.append("网卡顺序：\(rule.interfaces.joined(separator: " → "))")

            let availability = rule.interfaces.map { name -> String in
                if let info = model.interfaces.first(where: { $0.bsdName == name }) {
                    return "\(name)（\(info.displayName)）= \(info.isUp ? "当前可用" : "当前不可用")"
                }
                return "\(name) = 当前未检测到"
            }
            if !availability.isEmpty {
                bullets.append("当前接口状态：" + availability.joined(separator: "；"))
            }
            bullets.append("系统路由回退：" + (scenario.fallbackToSystemRoute ? "已开启" : "已关闭（严格）"))

            let hasUsableInterface = rule.interfaces.contains { name in
                model.interfaces.first(where: { $0.bsdName == name })?.isUp == true
            }
            if hasUsableInterface {
                return RuleCheckResult(
                    title: "会命中允许规则“\(rule.name)”",
                    detail: "将按顺序尝试网卡，首选第一张可用的网卡。实际建连结果以“连接日志”为准。",
                    bullets: bullets,
                    icon: "checkmark.seal.fill",
                    color: .green
                )
            }
            if scenario.fallbackToSystemRoute {
                return RuleCheckResult(
                    title: "会命中允许规则“\(rule.name)”，但指定网卡当前均不可用",
                    detail: "场景已开启系统回退：如果各网卡均无法建连，连接会回退到系统默认路由。",
                    bullets: bullets,
                    icon: "exclamationmark.triangle.fill",
                    color: .orange
                )
            }
            return RuleCheckResult(
                title: "会命中允许规则“\(rule.name)”，但指定网卡当前均不可用",
                detail: "场景未开启系统回退：连接会失败，不会改走其他网络。",
                bullets: bullets,
                icon: "xmark.octagon.fill",
                color: .red
            )

        case .passThrough:
            if possible {
                return RuleCheckResult(
                    title: "未命中具体规则，将交还系统路由",
                    detail: "该应用与协议在场景中存在可能匹配的规则，但这次的目标/域名或其它条件没有匹配任何规则。TCP 连接会在进入网卡绑定前交还系统；UDP 数据报会按系统路由转发。",
                    bullets: [
                        "场景：\(scenario.name)",
                        "有效规则数：\(engine.rules.count)",
                        "系统默认接口：\(model.defaultInterfaceName ?? "未知")"
                    ],
                    icon: "arrow.uturn.backward.circle",
                    color: .gray
                )
            }
            return RuleCheckResult(
                title: "不会命中任何规则，交还系统路由",
                detail: "这个应用与协议没有对应的启用规则，连接不经过 RouteBar Pro 的网卡绑定，由 macOS 按系统路由处理。",
                bullets: [
                    "场景：\(scenario.name)",
                    "有效规则数：\(engine.rules.count)",
                    "系统默认接口：\(model.defaultInterfaceName ?? "未知")"
                ],
                icon: "arrow.uturn.backward.circle",
                color: .gray
            )
        }
    }

    private func resultCard(_ result: RuleCheckResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: result.icon)
                    .font(.title2)
                    .foregroundStyle(result.color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.title)
                        .font(.headline)
                    Text(result.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if !result.bullets.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(result.bullets, id: \.self) { line in
                        Text("• \(line)")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(result.color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(result.color.opacity(0.25), lineWidth: 1)
        )
    }
}
