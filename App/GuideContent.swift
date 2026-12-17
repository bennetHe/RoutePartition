import Foundation

struct GuideSection: Identifiable {
    let id = UUID()
    let title: String
    let paragraphs: [String]
    let steps: [String]
    let commands: [String]
    let warning: String?

    init(
        title: String,
        paragraphs: [String] = [],
        steps: [String] = [],
        commands: [String] = [],
        warning: String? = nil
    ) {
        self.title = title
        self.paragraphs = paragraphs
        self.steps = steps
        self.commands = commands
        self.warning = warning
    }
}

struct GuideDocument: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let sections: [GuideSection]
}

enum GuideLibrary {
    static let all: [GuideDocument] = [wifiEthernet, officeHotspot]

    static let wifiEthernet = GuideDocument(
        id: "wifi-ethernet",
        title: "Wi-Fi 与有线分流",
        subtitle: "从双网络准备、允许规则、系统回退设置，到用新连接日志确认实际网卡。",
        sections: [
            GuideSection(
                title: "1. 开始前准备",
                paragraphs: [
                    "同时连接 Wi-Fi 与有线（或 USB / Thunderbolt 网卡），先分别只保留一张网卡，确认每张网络都能独立完成你需要的访问。",
                    "打开“网络接口”页，记录每张网卡的真实 BSD 名称（例如 en0、en1）、系统友好名称与当前默认标记。不要照搬其他机器的接口名。",
                    "RouteBar Pro 只处理命中规则的连接；没有命中的流量仍走 macOS 系统路由。通常保持系统默认网络为“其他应用”应使用的线路，可通过“系统设置 → 网络”调整服务顺序。",
                    "若同时使用了全局代理、VPN 或企业安全扩展，请先确认它们不会隐藏原始应用身份；共享代理/VPN 隧道内部无法可靠地按原始应用拆分。"
                ],
                steps: [],
                commands: []
            ),
            GuideSection(
                title: "2. 建立网卡顺序与回退策略",
                paragraphs: [
                    "一个允许规则中的网卡按“首选 → 备选”顺序尝试。只有首选不可用或建连失败时才会尝试下一张。",
                    "“所有网卡失败时使用系统路由”是场景级开关：打开时，所有指定网卡失败后会回退到系统默认路由；关闭后，失败会直接返回错误，不会改走其他网络。"
                ],
                steps: [
                    "在“场景与规则”中选择或新建一个场景。",
                    "为每条允许规则添加需要尝试的网卡；只选一张网卡表示严格绑定该网卡。",
                    "根据用途决定是否打开“所有网卡失败时使用系统路由”。需要严格限制出口时关闭它。"
                ],
                commands: []
            ),
            GuideSection(
                title: "3. 添加两条允许规则",
                paragraphs: [
                    "典型配置：下载工具走有线，另一个应用走 Wi-Fi。先用两条简单规则验证，再增加域名、IP 或 CIDR 限制。",
                    "匹配条件必须同时满足：应用（或“全部应用”）、目标（留空表示任意，否则任一目标匹配）、协议（TCP / UDP）。",
                    "拒绝规则永远先于允许规则匹配；允许规则按列表从上到下，第一条匹配的规则生效。"
                ],
                steps: [
                    "规则 A：动作为“允许”，应用选择下载工具，目标留空，协议勾选 TCP 与 UDP，网卡只选有线。",
                    "规则 B：动作为“允许”，应用选择另一个需要走 Wi-Fi 的应用，目标留空，协议勾选 TCP 与 UDP，网卡只选 Wi-Fi。",
                    "保存规则。如果场景已经在运行，顶部会提示“配置已变更”，点击“重启场景”后新规则才会生效。"
                ],
                commands: []
            ),
            GuideSection(
                title: "4. 启动并用新连接验证",
                paragraphs: [
                    "规则修改不会迁移已经建立的连接，也不会自动重启扩展。请让应用建立新连接后再看日志。",
                    "首次启动会要求批准系统扩展与网络扩展。没有获得批准的扩展无法运行。"
                ],
                steps: [
                    "点击“保存并启动”。在系统设置中批准 RouteBar Pro 的系统扩展，并允许网络扩展。",
                    "重新发起下载和另一个应用的请求（例如刷新页面或开始新下载）。",
                    "打开“连接日志”，核对应用 → 目标 → 规则 → 请求网卡 → 实际网卡 → 是否回退。",
                    "若显示“未命中”，在设置中临时开启“连接发现”，重试并确认真正发起连接的程序（可能是辅助进程）。",
                    "若显示“失败”，查看消息中是哪张网卡不可用、连接超时还是被拒绝规则拦截。"
                ],
                commands: [
                    "networksetup -listallhardwareports",
                    "route -n get default",
                    "scutil --dns",
                    "curl --interface en0 https://ifconfig.me",
                    "log stream --predicate 'subsystem == \"com.routebarpro.mac\"' --level debug"
                ]
            ),
            GuideSection(
                title: "5. 常见问题与边界",
                paragraphs: [
                    "浏览器、下载器或 Electron 应用可能由 Helper 进程联网。以连接日志中出现的 Bundle ID / 进程名为准，必要时按进程名添加匹配项，然后重启场景。",
                    "域名规则依赖系统上报的主机名；应用直接连接 IP 或只暴露 IP 时，请改用 IP / CIDR 规则。域名匹配支持 example.com（含子域）、*.example.com（仅子域）、=example.com（仅精确）。",
                    "本工具不解密 HTTPS、不读取传输正文、不聚合多条线路带宽。共用同一宽带出口的网卡仍共享总带宽。",
                    "未命中规则的流量、开启回退的失败连接、以及修改规则前已存在的连接，不由本工具强制约束。它不是全系统断网保护或完整的内外网隔离。"
                ],
                steps: [],
                commands: []
            )
        ]
    )

    static let officeHotspot = GuideDocument(
        id: "office-hotspot",
        title: "办公内网 + 手机热点",
        subtitle: "在企业允许的前提下，区分办公应用出口、内网 DNS、热点流量与安全策略边界。",
        sections: [
            GuideSection(
                title: "使用前提与安全边界",
                paragraphs: [
                    "仅在所在组织 IT / 信息安全部门明确允许的前提下使用。为部分应用指定个人热点，可能使相关流量绕过企业网络出口的审计与防护，增加数据泄露风险。",
                    "RouteBar Pro 只约束命中允许规则的新建 TCP/UDP 连接。没有命中规则的流量仍可能走系统默认网络；如果手机热点成为系统默认路由，其他应用可能从热点出网。",
                    "本工具不读取或上传通信内容、不解密 HTTPS、不提供全系统断网保护，也不能替代企业合规隔离、EDR 或 VPN 管理策略。"
                ],
                steps: [],
                commands: [],
                warning: "涉及企业设备、业务系统或工作数据时，请先向 IT 管理人员确认允许的使用方式。不要为了测试而关闭组织要求的安全软件、VPN 或管理策略。"
            ),
            GuideSection(
                title: "1. 准备两张网络",
                paragraphs: [
                    "准备办公有线网络与个人手机热点。USB 共享热点和 Wi-Fi 热点在 macOS 中通常显示为不同 BSD 接口名，请以“网络接口”页实际显示为准。",
                    "建议让办公有线保持系统默认路由（在“系统设置 → 网络”中调整服务顺序）；RouteBar Pro 不会自动改变系统默认路由。"
                ],
                steps: [
                    "连接办公有线并确认可访问内网主机；记录其 BSD 名称、地址。",
                    "连接手机热点（USB 或 Wi-Fi），确认热点可用；记录其 BSD 名称。",
                    "在“网络接口”页确认两张网卡都出现、哪一张带“系统默认”标记。",
                    "分别测试：断开另一张网络时，内网目标和互联网目标是否仍可达。"
                ],
                commands: [
                    "networksetup -listallhardwareports",
                    "route -n get default",
                    "ifconfig"
                ]
            ),
            GuideSection(
                title: "2. 内网 DNS 需要单独配置",
                paragraphs: [
                    "DNS 解析由系统解析器和网络服务设置决定，mDNSResponder 发起的查询在连接日志中可能不显示为办公应用本身。因此不能把“应用分流”当成“按应用切换 DNS”。",
                    "请在公司有线对应的网络服务中配置组织提供的内网 DNS（或使用组织批准的 split DNS / VPN 配置），确保内网主机名能被解析；并用“连接日志”确认办公应用最终连接的是内网 IP。",
                    "如果内网域名解析失败，先在终端验证 DNS，再排查规则。不要为了测试改掉公司要求的 DNS 或安全策略。"
                ],
                steps: [
                    "在“系统设置 → 网络 → 有线服务 → 详细信息 → DNS”中按组织要求配置内网 DNS（或由企业配置下发）。",
                    "用 dig 指定内网 DNS 验证内网主机名。",
                    "启动场景后确认办公应用的内网连接命中规则且实际网卡为有线。",
                    "若应用使用私有 DNS / DoH 或直接连接 IP，需要按应用行为调整规则或 DNS 配置。"
                ],
                commands: [
                    "scutil --dns",
                    "dig @<内网DNS服务器> <内网主机名>"
                ]
            ),
            GuideSection(
                title: "3. 创建严格规则",
                paragraphs: [
                    "推荐为这个场景关闭“所有网卡失败时使用系统路由”，避免热点断开后办公流量悄然回退到另一条网络。",
                    "只给确实允许走热点的个人应用添加热点规则；不要创建“全部应用 → 手机热点”的规则。未命中的应用交给系统路由，因此保持办公有线为系统默认网络非常重要。",
                    "如果办公应用只需要访问内网，可在其规则中把目标限制为内网 CIDR / 内网域名，不要留空为任意目标（留空表示应用访问任何目标都走指定网卡）。"
                ],
                steps: [
                    "新建/选择“办公内网 + 手机热点”场景，关闭“所有网卡失败时使用系统路由”。",
                    "规则 1（办公应用 → 办公有线）：允许；选择办公应用的 Bundle ID；目标填写内网 CIDR（如 10.0.0.0/8）或内网域名，按需留空；协议 TCP+UDP；网卡只选办公有线。",
                    "规则 2（个人应用 → 手机热点）：允许；只选择明确允许走热点的应用；目标留空或按需限制；协议按实际需要；网卡只选热点。",
                    "保存规则并检查每条规则没有黄色错误提示。拒绝规则会优先匹配并完全拦截，不会按网卡区分，因此不要用拒绝规则来表达“只禁止走热点”。"
                ],
                commands: []
            ),
            GuideSection(
                title: "4. 启动并验证出口",
                paragraphs: [
                    "需要让应用建立新连接，连接日志才会记录；旧连接不会迁移。",
                    "判断严格性：日志中的“实际网卡”应为期望网卡；如果出现“系统路由（回退）”或未命中，说明当前连接没有按预期绑定。"
                ],
                steps: [
                    "点击“保存并启动”，确认状态为“运行中”。",
                    "触发办公应用的内网访问，确认日志实际网卡为办公有线、未回退。",
                    "触发明确允许的个人应用，确认日志实际网卡为手机热点。",
                    "检查其他未配置规则的应用，确认它们仍按系统默认路由（应为办公有线）出网。",
                    "测试期间如需临时停止，点击“停止场景”；停止后系统网络行为恢复为系统默认。"
                ],
                commands: [
                    "dig @<内网DNS服务器> <内网主机名>",
                    "route -n get default",
                    "log stream --predicate 'subsystem == \"com.routebarpro.mac\"' --level debug"
                ]
            ),
            GuideSection(
                title: "5. 安全边界检查清单",
                paragraphs: [
                    "仅在企业明确允许的前提下使用个人热点分流。",
                    "办公敏感应用的规则只选择公司网络对应的网卡，并关闭系统路由回退。",
                    "保持系统默认路由/网络服务顺序指向可信的公司网络，避免未命中流量默认走热点。",
                    "不关闭企业要求的安全软件、VPN、DNS 或管理策略；若它们改变了应用身份或流量路径，按组织要求处理。",
                    "连接日志保留在本机，不含通信正文；分享日志前遮盖私有域名、IP 与内部路径。",
                    "停止场景后确认网络恢复，再离开办公环境。"
                ],
                steps: [],
                commands: []
            )
        ]
    )
}
