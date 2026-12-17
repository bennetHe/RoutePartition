# 架构、数据流与安全边界

## 1. 目标与非目标

**目标**：参考 RouteBar 的交互模型，实现一个 macOS 原型，让用户按 `应用 / 域名 / IP / CIDR + 协议` 为**新建** TCP/UDP 连接选择出口网卡，按顺序尝试备选网卡，并在全部失败时按场景设置决定是否回退到系统路由；同时提供可验证的连接日志、规则模拟和两套场景化配置指南。

**非目标 / 当前未实现**：

- 不是 VPN 或代理客户端；不提供远程节点、TLS 解密、流量改写、DNS 代理或认证。
- 不做带宽聚合；共享上游出口的多张网卡仍共享带宽。
- 不迁移已建立的连接；修改规则后需要重启场景。
- 不是 kill switch / 全系统断网保护；未命中规则的流量仍由系统路由处理。
- 不做完整的应用级 DNS 策略；内网 DNS 需要按系统网络服务或企业配置处理。
- 当前不做 TLS SNI / QUIC SNI 嗅探，域名规则只使用系统上报的主机名信息。

## 2. 组件

```
┌──────────────────────────── RouteBarPro.app（主程序）────────────────────────────┐
│ SwiftUI 界面                                                                     │
│  ├─ AppModel：场景/设置持久化、场景启停、状态轮询、日志增量读取                    │
│  ├─ ProviderController：NETransparentProxyManager 配置与启动/停止                  │
│  ├─ SystemExtensionController：OSSystemExtensionRequest 激活系统扩展               │
│  ├─ NetworkInterfaceService：SystemConfiguration + getifaddrs 接口枚举             │
│  ├─ AppDiscovery：读取 .app 元数据辅助选择规则应用                                 │
│  ├─ EventLogTail：增量读取 events.jsonl                                           │
│  └─ 视图：场景/规则编辑、接口、连接日志、规则检查、指南、设置                       │
│                                                                                   │
│ ~/Library/Application Support/RouteBarPro/                                        │
│  ├─ scenarios.json / settings.json / active-config.json                           │
│  └─ events.jsonl（扩展写入，主程序读取）                                           │
└───────────────────────────────────────────────────────────────────────────────────┘
             │ ① 激活系统扩展（OSSystemExtensionRequest）
             │ ② NETransparentProxyManager 保存并启动配置：
             │    NETunnelProviderProtocol.providerConfiguration =
             │    { configJSON, logDirectoryPath }
             ▼
┌───────────────── com.<...>.routebarpro.extension.systemextension ─────────────────┐
│ main.swift：NEProvider.startSystemExtensionMode()                                 │
│ TransparentProxyProvider : NETransparentProxyProvider                             │
│  ├─ startProxy：解码 ActiveConfiguration，建立 RuleEngine，启动 NWPathMonitor，    │
│  │             设置 includedNetworkRules（全部 outbound TCP/UDP 进入扩展）          │
│  ├─ handleNewFlow：解析应用身份 → 规则求值 → 决定拒绝/允许/交还系统                  │
│  ├─ TCPFlowHandler：出站连接（按网卡顺序，可回退系统路由）→ 双向转发 → 关闭           │
│  ├─ UDPFlowHandler：读取数据报 → 每个目标建关联/选网卡 → 双向转发                    │
│  ├─ ProcessInfoResolver：audit token → pid → 可执行路径 → .app Bundle ID/显示名     │
│  └─ EventLogWriter：追加 JSON Lines 事件                                            │
└───────────────────────────────────────────────────────────────────────────────────┘
             │ NWConnection(host:port:using:) + NWParameters.requiredInterface
             ▼
     指定的 BSD 接口（en0/en1/utun…）或系统默认路由 → 目标服务器
```

共享代码在 `Shared/`，同时编入主程序、系统扩展和测试目标：

- `Models.swift`：`RoutingRule`、`Scenario`、`ActiveConfiguration`、`AppSettings`、`FlowAppIdentity`、`FlowQuery`、`FlowEvent` 等。
- `RuleEngine.swift`：IP/CIDR/域名解析匹配、规则校验、规则求值。
- `Store.swift`：JSON 配置读写、路径约定。
- `EventLog.swift`：`FlowEvent` 与线程安全的 JSONL 追加器。

## 3. 为什么使用 NETransparentProxyProvider + 系统扩展

Apple 的 Network Extension 提供多种 provider。本需求的核心是“在应用发起新 TCP/UDP 连接时，知道来源应用与目标，并且能够选择出口接口”，可选方案对比如下：

| 方案 | 是否适合 | 说明 |
| --- | --- | --- |
| `NETransparentProxyProvider` | **当前采用** | 可以收到每个新 outbound TCP/UDP 流；知道来源应用（`NEFlowMetaData`/audit token）与目标；`handleNewFlow` 返回 `false` 可把 TCP 连接直接交还系统；扩展可自行创建出站连接并绑定接口。macOS 11+ 可用，本工程要求 macOS 15。 |
| `NEAppProxyProvider`（per-app VPN） | 不采用 | 需要按 App/域名配置 `NEAppRule`，主要面向 MDM/托管设备场景；对“灵活规则 + 交还系统”不如透明代理直接。 |
| `NEFilterDataProvider` | 不单独采用 | 能看见应用身份，但只能 allow/drop 等，不能直接为流指定出口网卡；要完成分流仍需配合代理/隧道。 |
| `NEPacketTunnelProvider`（utun） | 不采用（MVP） | 需要自建用户态网络栈并解析进程/SNI/DNS，复杂度和系统权限要求更高，也偏离“只对命中规则的流选接口”的产品模型。 |
| App Extension 版透明代理 | 备选 | TN3134 允许透明代理打包为 App Extension（标注 App Store only）。本 MVP 为本地开发/直接分发选用 System Extension + `OSSystemExtensionRequest` 激活（Info.plist 结构参考 mitmproxy redirector）。若目标为 Mac App Store，需要增加 Sandbox、App Group 等调整。 |

`NETransparentProxyProvider` 的关键语义（来自 Apple 文档及开源参考实现）：

- `NETransparentProxyNetworkSettings.includedNetworkRules` 配置要交给扩展的流。本工程规则为“任意远端、任意本地、协议 any、方向 outbound”，即所有新建 outbound TCP/UDP 流都会先进入 `handleNewFlow`。
- `handleNewFlow` 返回 `true` → 由扩展负责处理；返回 `false` → **透明代理**允许该流直接由系统按正常路径处理（这是它区别于 `NEAppProxyProvider` 的地方，后者返回 `false` 会直接关闭流）。
- `NEAppProxyTCPFlow.remoteEndpoint` 给出目标；`NEAppProxyUDPFlow` 的目标只在 `readDatagrams` 返回端点后才确定。
- 没有公开 API 可以让 `NEAppProxyFlow` 直接“绑定到某张网卡”。因此扩展用 `NWConnection` 重新建立出站连接，并通过 `NWParameters.requiredInterface` 指定接口。这天然是流级代理/中继，不是内核级的 socket 绑定。

**回环避免**：扩展自己建立的出站 `NWConnection` 也可能以新流的形式出现在透明代理的流量中。`handleNewFlow` 在规则求值之前先解析来源身份：如果来源 PID 等于扩展自身 `getpid()`（或签名标识等于扩展 Bundle ID），直接返回 `false` 交还系统。否则一条“全部应用”规则可能把扩展自己的上游连接再次送入扩展，形成递归。

## 4. 启动与配置数据流

1. 用户在 App 中启动场景。`AppModel.startScenario` 检查场景至少有一条启用且有效的规则，构造不可变的 `ActiveConfiguration`（场景 ID/名称、全部规则、回退开关、连接发现开关、启动时间）。
2. 将快照写入 `active-config.json`（供主程序重启后展示与恢复“正在运行”的信息），并把快照 JSON 字符串与日志目录绝对路径写入 `providerConfiguration`。
3. `SystemExtensionController` 调用 `OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier:queue:)`。委托回调在 `queue: .main` 上执行：
   - `requestNeedsUserApproval` → 更新界面提示；
   - `didFinishWithResult` → 恢复 continuation；
   - `didFailWithError` → 弹出错误。
4. `ProviderController` 找到或创建 `NETransparentProxyManager`，设置 `NETunnelProviderProtocol`：
   - `providerBundleIdentifier` = 主程序 Info.plist 中的 `RBProviderBundleIdentifier`；
   - `serverAddress` = 占位字符串（透明代理不连远端服务器，但协议对象需要一个地址字段）；
   - `providerConfiguration` = `{ configJSON, logDirectoryPath }`；
   - `manager.isEnabled = true`，保存后重新加载，然后 `startVPNTunnel()`。
5. 系统启动 system extension，`main.swift` 调用 `NEProvider.startSystemExtensionMode()` 进入 provider 事件循环。
6. 扩展 `startProxy`：
   - 从 `protocolConfiguration`（`NETunnelProviderProtocol`）读取 `providerConfiguration`；
   - 创建 `EventLogWriter`，解码 `ActiveConfiguration`，构造 `RuleEngine`；
   - 启动 `NWPathMonitor` 维护“接口名称 → `NWInterface`”映射；
   - 设置 `NETransparentProxyNetworkSettings` 的 `includedNetworkRules`；
   - 写入一条“场景已启动”的信息事件。
7. 主程序每约 0.6 秒轮询 `manager.connection.status`，每约 2 秒刷新接口列表；日志由 `EventLogTail` 增量读取。

**为什么规则快照通过 `providerConfiguration` 而不是共享文件**：系统扩展的运行上下文独立于登录用户（以系统级上下文运行），访问用户目录/App Group 的行为依签名与打包方式而不同；`providerConfiguration` 随 VPN 配置一起由系统传给 provider，最可靠。日志目录绝对路径由主程序通过同一字典传入；扩展追加写入，主程序读取。在系统扩展能访问该用户目录这一前提下工作（开发机上由同一用户安装、以 root 运行的扩展可以访问）。若未来改为沙盒化 App Extension，应改用 App Group 容器路径或 XPC。

## 5. 应用身份解析

`ProcessInfoResolver` 使用 `flow.metaData`：

- `sourceAppSigningIdentifier`（`String`）作为应用签名标识（通常是 Bundle ID）。
- `sourceAppAuditToken`（`Data`，`audit_token_t` 的字节）→ `audit_token_to_pid` → `proc_pidpath` 得到可执行文件路径；路径最后一个组件是进程名（可用于匹配 Helper 进程）；向上寻找第一个 `.app` 包，用 `Bundle(path:)` 读取 Bundle ID 与显示名称。
- 解析结果按 audit token 与路径做缓存；最多保留约 4096 条，超出后清空重新缓存。
- 如果 audit token 缺失或 `proc_pidpath` 失败，仍保留签名标识，只是无法得到进程名/显示名；规则仍可凭 Bundle ID 匹配。

`FlowAppIdentity` 保存：`signingIdentifier`、`derivedBundleIdentifier`、`pid`、`executablePath`、`executableName`、`displayName`。规则匹配时：

- `bundleIdentifier` 匹配：`signingIdentifier` 或 `derivedBundleIdentifier` 与之相等（不区分大小写）。
- `executableName` 匹配：进程名（或路径最后组件）与之完全相等。
- 这允许用户为 Helper 进程单独建规则，或把主应用与辅助进程分开走不同网卡。

## 6. 规则引擎

`RuleEngine.init` 只保留 `enabled && isValid` 的规则；无效规则（例如允许规则未选网卡、未选应用且未开启全部应用、目标格式错误）不参与路由，界面会在规则行显示原因。

`evaluate(query)`：

1. 遍历所有启用有效的拒绝规则（任意顺序）——第一条匹配即返回 `.deny`。拒绝规则永远优先。
2. 否则按规则列表顺序遍历允许规则——第一条匹配即返回 `.allow`。
3. 都不匹配返回 `.passThrough`。

匹配条件：

- 协议：`rule.protocols.contains(query.transport)`。
- 应用：`matchAllApps == true` 或任一 `AppMatcher` 匹配。
- 目标：`targets.isEmpty`（任意）或任一 `TargetMatcher` 匹配。
  - `.domain`：规范化主机名（小写、去尾点）；`example.com` 匹配自身及子域；`*.example.com` / `.example.com` 只匹配子域；`=example.com` 精确匹配。IP 字面量不当作域名匹配。
  - `.ip`：`inet_pton` 解析 IPv4/IPv6 后逐字节比较；IPv4-mapped IPv6 归一化为 IPv4；IPv6 zone（`%en0`）忽略后再比较。
  - `.cidr`：解析前缀长度并按位比较；IPv4 前缀不匹配 IPv6，反之亦然。

`possibleMatch(app:transport:)` 忽略目标条件：用于 UDP 决定是否需要拦截一个目标尚不可知的流，也用于规则检查界面解释“是否可能命中规则”。`hasDomainTargets` 属性为后续 SNI/DNS 扩展预留。

`FlowQuery.host` / `ip` 的来源：

- TCP：`remoteEndpoint`（`NWHostEndpoint.hostname`）若为 IP 则填 `ip`，否则填 `host`；`remoteHostname` 若非空且不是 IP，则覆盖 `host`（系统为 connect-by-name 的流提供）。
- UDP：从每个数据报返回的 `NWHostEndpoint.hostname` 填入 `ip`/`host`；同样用 `flow.remoteHostname`（非 IP 时）作为域名提示。
- 端口仅用于日志，不参与规则匹配（规则模型不含端口条件）。

## 7. TCP 处理流程

`handleNewFlow` 对 TCP 流：

1. 解析身份，读取 `remoteEndpoint`，构造 `FlowQuery`。
2. 用 `RuleEngine.evaluate` 立即求值：
   - `.passThrough`：若开启连接发现则写一条“未命中（交还系统路由）”日志；`return false`，流不进入扩展转发。
   - `.deny`：`return true`，异步任务中 `open` 流后以 `ECONNREFUSED` 关闭读写，写“拒绝”日志。
   - `.allow(rule)`：`return true`，异步任务交给 `TCPFlowHandler`。
3. `TCPFlowHandler.run`：
   - 出站连接使用代理流 `remoteEndpoint` 给出的原始主机/端口（而不是用于规则匹配的 `remoteHostname` 提示），避免对内网域名重新解析到不同地址；目标主机/端口无效则记录失败并尝试关闭流。
   - 调用 `provider.connectOutbound`：按 `rule.interfaces` 顺序去重后逐一尝试：
     1. 当前 `NWPath.availableInterfaces` 中按 BSD 名称找到 `NWInterface`；找不到记为“当前不可用”；
     2. 用 `NWParameters(tls: nil, tcp: .init())` 并设置 `parameters.requiredInterface = iface` 创建 `NWConnection`；
     3. 等待 `.ready`（超时 4 秒；`.waiting` / `.failed` / `.cancelled` 视为失败），成功则该网卡为实际接口；
     4. 全部失败且场景开启回退 → 使用 `requiredInterface = nil` 再尝试一次（系统路由）；成功则记录 `usedSystemFallback = true`、`selectedInterface = nil`；
     5. 关闭回退或系统路由也失败 → 抛出包含各接口失败原因的错误。
   - 出站连接就绪后打开本地流（`flow.open(withLocalEndpoint: nil)`）。打开失败则取消出站连接并记录失败。
   - 日志记录 `outcome = .allowed`、规则、请求网卡、实际网卡、是否回退、消息（“已绑定网卡 …” / “所有指定网卡均失败，已回退到系统路由”）。
   - 启动双向复制：
     - 本地 → 出站：`flow.readData` → `connection.send`，发送完成后再读下一块；
     - 出站 → 本地：`connection.receive` → `flow.write`，写入完成后再接收下一块。
   - 任一侧出错或读到 EOF：取消出站连接，并对流调用 `closeReadWithError` / `closeWriteWithError`。**当前为简化实现：一侧 EOF 会同时关闭双向，不支持 TCP 半关闭。**
   - 失败时（建连失败、流打开失败）会尝试打开再关闭流，让应用尽快观察到错误；日志记录 `outcome = .failed` 与原因。

**日志时机**：TCP 在出站连接成功且本地流成功打开后记录“允许”；失败时记录“失败”。因此“允许”表示已绑定到某接口并开始转发，不代表目标服务器已经返回应用层响应。

## 8. UDP 处理流程

UDP **没有连接建立**，目标主机/端口只有从数据报才能知道，而 `handleNewFlow` 必须同步返回是否处理。因此：

1. `handleNewFlow` 对 UDP 先做 `engine.possibleMatch(app:transport: .udp)`：
   - 没有任何可能匹配的规则 → `return false`，交还系统；这也是 DNS 等未被规则涉及的应用的 UDP 流通常不会进入扩展的原因。
   - 有可能匹配 → `return true`，异步处理该流。
2. `UDPFlowHandler.run` 打开流后循环 `readDatagrams`。对每个数据报与端点：
   - 构造 `FlowQuery`（数据报目标主机/IP + `flow.remoteHostname` 提示）；
   - `engine.evaluate`：
     - `.deny` → 丢弃该数据报，写一次拒绝日志（按 规则+目标 去重）；
     - `.allow(rule)` → 以规则网卡顺序连接一个到该目标（UDP 模式的 `NWConnection`），成功则缓存关联并按关联发送；全部失败时按场景回退设置决定系统路由或丢弃；
     - `.passThrough` → 数据报未命中任何具体规则（但流因其它规则被拦截）：以系统路由建立关联并按关联发送；若开启连接发现，写一条“未命中”日志。
3. 关联按 `规则ID（或 system） + 目标主机 + 端口` 缓存为 `UDPAssociation`，内部持有出站 `NWConnection` 与来自 `readDatagrams` 的 `NWHostEndpoint`。出站连接上的 `receive` 结果通过 `flow.writeDatagrams([data], sentBy: [clientEndpoint])` 写回本地应用，使应用看到的来源端点与它发送时的目标一致。
4. 任一关联出错/关闭后标记为 closed；同一目标的下一个数据报会重新建立关联。流结束或出错时关闭所有关联并关闭流。
5. 域规则对 UDP 的可靠性有限：只有系统提供 `remoteHostname` 或目标本身是域名时才能匹配域名规则；基于 IP/CIDR 的 UDP 规则最可靠。QUIC/DoH 等场景可能需要按 IP 规则处理。

## 9. 网络接口映射

扩展内的 `NWPathMonitor` 持续保存最新的 `NWPath`。`connectOutbound` 通过 `path.availableInterfaces.first(where: { $0.name == 名称 })` 取 `NWInterface`。若规则中的名称不在当前 `availableInterfaces` 中，该接口视为不可用，尝试下一张。

主程序的 `NetworkInterfaceService` 与扩展独立：

- `SCNetworkInterfaceCopyAll()` 提供 BSD 名称、本地化显示名（Wi-Fi、USB 以太网等）与类型；
- `getifaddrs()` 枚举非 loopback 接口、IPv4/IPv6 数值地址与 `IFF_UP` 标志；
- `SCDynamicStore` 的 `State:/Network/Global/IPv4` / `IPv6` 读取 `PrimaryInterface` 标记系统默认接口；
- 每 2 秒与路径变化时刷新；规则编辑器中可以通过菜单添加当前接口，也可以手工输入当前未接入的 BSD 名称（例如预配置一张断开的有线网卡）。

注意：主程序显示的接口列表来自系统 API，扩展绑定时的可用性取决于扩展进程中的 `NWPathMonitor` 视角，两者在极短时间内可能不同步；实际结果以扩展日志为准。

## 10. 日志与持久化

### 配置

- `scenarios.json`：`[Scenario]`，包含规则、回退开关、备注；
- `settings.json`：连接发现开关与选中场景 ID；
- `active-config.json`：最近一次启动的快照（主程序在成功启动后保留，停止/失败时清理）。

写入采用原子写。读取失败时主程序会回退到默认模板/默认设置，不会崩溃。

### 事件日志

`events.jsonl` 每行一个 `FlowEvent` JSON（ISO‑8601 时间）。字段包括：

`id, timestamp, scenarioID/Name, outcome, appName, bundleIdentifier, derivedBundleIdentifier, pid, executableName, transport, host, ipAddress, port, ruleID/Name, requestedInterfaces, selectedInterface, usedSystemFallback, message`。

- `outcome`：`allowed` / `denied` / `passedThrough` / `failed` / `info`。
- 写入由 `EventLogWriter` 的 `NSLock` 串行化；每次追加打开文件、定位到末尾、写入后关闭，因此主程序清空/删除日志后，下一次写入会重新创建文件。
- 文件创建时尝试设置 `0666` 权限，便于同用户主程序读取/删除；实际权限受进程 umask 影响。
- 主程序 `EventLogTail` 按字节偏移增量读取，处理半行缓冲、文件截断/替换，并最多保留最近 2000 条事件在内存中。
- 日志不包含：通信正文、URL 路径、HTTP 头、Cookie、TLS 载荷、DNS 查询内容（除非系统把它作为目标主机名暴露）、文件内容。

### 时间与清理

- 应用不自动清理事件文件（除用户点击“清空日志”外）；扩展每次追加日志前不轮转文件。长时间运行后文件可能增长；产品化时应加入按大小/日期轮转与日志条数上限。
- 单元测试不验证日志文件格式。

## 11. 线程、并发与资源

- `TransparentProxyProvider` 内部：
  - `NWPathMonitor` 在独立串行队列更新最新路径，`pathLock` 保护；
  - `relayQueue` 为并发队列，所有 `NWConnection` 的回调调度于此；
  - `handleNewFlow` 同步求值 TCP 规则（无 I/O），然后创建 `Task` 运行异步处理器；UDP 也以 `Task` 处理；
  - `EventLogWriter` 自带锁，可从任意线程追加。
- `TCPFlowHandler` 通过强引用捕获自身维持转发回调链存活；`finish` 用锁保证只执行一次，取消连接并关闭流。
- `UDPFlowHandler` 的 `associations`/`loggedKeys` 只在顺序读取循环中修改；`UDPAssociation` 自身用锁保护 `closed` 标志。
- `connectOutbound` 的每次尝试：`NWConnection` 在 `.ready` 后清除 `stateUpdateHandler`，避免循环引用；`ResumeOnce` 保证状态回调与超时竞争时 continuation 只恢复一次。
- 当前没有集中关闭“所有活动流”的注册表；停止 provider 时系统会关闭底层流，出站 `NWConnection` 会随回调错误结束。产品化时可维护活动处理器集合并在 `stopProxy` 中主动取消。

## 12. 安全、隐私与信任边界

- **权限**：系统扩展依赖 Network Extension 能力与系统扩展安装能力；这些 entitlement 只能由 Apple Developer 签名与 provisioning 提供。主程序本身不提升权限，扩展由系统管理。
- **流量处理**：扩展只根据目标主机/IP、端口、协议与新数据对匹配规则；不检查或记录应用负载内容。TCP/UDP 流被重新建立出站连接，源端口会改变，服务器看到的是扩展发起的连接。
- **共享隧道限制**：如果应用使用本机代理（浏览器 → 本地代理 → 互联网），扩展看到的应用通常是代理核心，目标是代理入口；它无法可靠地还原隧道内部原始应用与网站。若同时使用 VPN/全局代理，可能隐藏应用身份或抢占路由。
- **DNS**：扩展不解析 DNS、不提供按应用的 DNS 服务器选择；内网 DNS 必须由系统网络服务、企业 VPN/配置或手动 DNS 设置处理。
- **本地数据**：场景、规则、日志保存在本机 Application Support；日志含应用身份与目标元数据，分享给他人前需脱敏。没有遥测或上传。
- **企业边界**：允许把部分应用流量指向个人热点可能绕过组织网络审计/防护；本工具不提供合规隔离，不是安全控制手段的替代品。使用前须获得组织许可。
- **未命中与回退**：只有命中允许规则且成功绑定的连接被约束；未命中规则的 TCP 流返回系统；未命中/回退/旧连接/共享代理隧道均不受该规则出口约束。它不是 fail-closed 的隔离开关。

## 13. 已知设计取舍与后续方向

1. **域名规则**：当前用系统提供的 `remoteHostname` / 目标主机名；无 SNI 嗅探、DNS 缓存或 QUIC SNI 解析。后续可在 TCP 首包缓冲解析 TLS SNI / HTTP Host，或接入 DNS 代理/缓存映射目标 IP。
2. **TCP 半关闭**：当前一侧 EOF 即关闭双向。后续可为两个方向分别跟踪 EOF、FIN 与关闭时机，并保持有界缓冲和背压。
3. **UDP 关联生命周期**：当前关联长期保留到错误或流结束，没有空闲超时回收；后续增加超时与限流。
4. **日志轮转与脱敏**：增加文件大小/时间轮转、可选哈希化应用/目标、导出前脱敏。
5. **动态规则热更新**：可通过 provider 消息/XPC/共享内存实现不重启场景的配置刷新；当前为了确定性保持“启动快照”语义。
6. **App Store 版本**：切换为 App Extension + App Sandbox + App Group；重新验证 provider 获取应用身份与目录访问；补齐 StoreKit/隐私清单/审核资料。
7. **进程身份解析**：当前依赖 `proc_pidpath` 与 Bundle 路径；sandboxed app extension 可能需要调整（例如使用 audit token 的代码签名校验、NSWorkspace 不可用等）。
8. **端口规则 / 时间段 / 网络条件**：模型可扩展但当前未包含。
9. **测试**：当前仅有规则引擎单元测试；缺少针对 TCP/UDP 转发器、fallback、日志读写的自动化测试与真实双网络集成测试。

## 14. 参考资料

- Apple Developer Documentation: `NETransparentProxyProvider`, `NETransparentProxyManager`, `NETransparentProxyNetworkSettings`, `NEAppProxyFlow`, `NEAppProxyTCPFlow`, `NEAppProxyUDPFlow`, `NEFlowMetaData`, `NWParameters.requiredInterface`
- Apple Technote TN3134: *Network Extension provider deployment*
- Apple Technote TN3120: *Expected use cases for Network Extension packet tunnel providers*
- mitmproxy_rs macOS redirector: <https://github.com/mitmproxy/mitmproxy_rs>
- Greywall transparent proxy PoC 与相关 issue 讨论（系统扩展打包、entitlements、Info.plist 结构）：<https://github.com/GreyhavenHQ/greywall>
- RouteBar 官方功能与场景说明：<https://routebar.jlxxw.net/>（产品功能参考）
