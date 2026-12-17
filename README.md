# RouteBar Pro

参考 [RouteBar](https://routebar.jlxxw.net/) 的“按应用选择网络出口”思路实现的 macOS 原型：让不同应用、域名或 IP 的新连接走指定的网络接口（Wi-Fi、以太网、USB 热点等），并用连接日志验证实际出口。

> **当前状态说明**
>
> 本仓库是在 Windows 工作区中生成的代码与文档，**尚未在 macOS / Xcode 上编译或实机验证**。Swift、Network Extension 与 XcodeGen 配置参考了 Apple 公开文档和可工作的开源实现（mitmproxy redirector、Greywall 透明代理 PoC 等），但首次在 Mac 上构建时仍可能需要根据 Xcode 版本修正少量编译或签名配置。请按 [构建文档](docs/BUILD.md) 在 Mac 上完成编译、签名与验收。

## 功能概览

| 能力 | 说明 |
| --- | --- |
| 按应用分流 | 按 Bundle ID / 签名标识匹配应用，也支持按可执行文件名（进程名）匹配辅助进程 |
| 目标匹配 | 域名（含子域 / 通配 / 精确）、IPv4/IPv6 地址、CIDR 网段；留空表示任意目标 |
| 协议 | TCP、UDP 可分别勾选；应用、目标、协议条件同时满足 |
| 允许规则 | 指定按顺序尝试的出口网卡；首选不可用或建连失败时尝试下一张 |
| 拒绝规则 | 拒绝规则始终优先匹配，命中后关闭连接，不受回退设置影响 |
| 系统路由回退 | 场景级开关：所有指定网卡失败时是否回退到系统默认路由 |
| 场景 | 多组规则命名保存，支持新建、复制、删除；同一时间运行一个场景 |
| 网络接口 | 显示 BSD 名称、系统友好名称、IPv4/IPv6 地址、系统默认标记与可用状态 |
| 连接日志 | 新连接命中规则、请求/实际网卡、回退、失败原因；JSON Lines 保存在本机 |
| 连接发现 | 可选记录未命中规则的 TCP 连接，帮助找到真正发起联网的辅助进程 |
| 规则检查 | 本地模拟某个应用 + 目标 + 协议的决策，不发起真实连接 |
| 场景指南 | 应用内 + 文档形式提供“Wi-Fi 与有线分流”和“办公内网 + 手机热点”两套逐步流程 |

## 它如何工作

```
应用/进程的新建 TCP/UDP 连接
        │
        ▼
NETransparentProxyProvider（系统扩展，macOS Network Extension）
        │  1. 从 NEFlowMetaData / audit token 解析来源应用
        │  2. 读取目标主机/IP 与协议，按规则求值
        │  3. 拒绝 → 关闭连接
        │     允许 → 按规则网卡顺序用 NWParameters.requiredInterface 建立出站连接
        │     未命中 → TCP 直接 return false 交还系统；UDP 已拦截的目标未命中时按系统路由转发
        ▼
指定的 BSD 网络接口 / 系统默认路由
        │
        ▼
目标服务器
```

- 扩展对 TCP/UDP 进行流级代理转发（读取本地流、写入出站连接，反向同理），**不解密 HTTPS，不读取或记录传输正文**。
- 规则和日志路径通过 `NETunnelProviderProtocol.providerConfiguration` 传给扩展；规则快照在启动场景时固定，因此**普通规则修改需要重启场景**。
- 扩展通过比较来源 PID 与自身 `getpid()` 来避免“全部应用”规则把扩展自己的上游连接再次拦截，防止递归。
- 本工具不会迁移已建立的连接，也不聚合多条线路的带宽。

## 快速开始（在 Mac 上）

前置条件：macOS 15+、Xcode 16 或更新、XcodeGen、Apple Developer Program 账号（Network Extension 能力需要付费开发者账号；系统扩展还需要对应的签名/配置）。

```zsh
brew install xcodegen
cd routebarPro
xcodegen generate
open RouteBarPro.xcodeproj
```

在 Xcode 中为 **RouteBarPro** 和 **RouteBarProExtension** 两个 target 设置同一个 Team，并确保 App ID 已启用 Network Extensions / System Extension 能力（详见 [构建文档](docs/BUILD.md)）。然后：

```zsh
xcodebuild -project RouteBarPro.xcodeproj \
  -scheme RouteBarPro \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  build

# 系统扩展通常需要从 /Applications 运行
cp -R "build/Build/Products/Debug/RouteBar Pro.app" /Applications/
open "/Applications/RouteBar Pro.app"
```

首次启动场景时，macOS 会要求批准 RouteBar Pro 的系统扩展与网络扩展。批准后状态应变为“运行中”。排查日志：

```zsh
log stream --predicate 'subsystem == "com.routebarpro.mac"' --level debug
```

### 没有 Mac？使用 GitHub Actions 自动出包

仓库自带两个 macOS 工作流：

- **CI**（[.github/workflows/ci.yml](.github/workflows/ci.yml)）：每次 push / PR 运行 `swift test` 并做 unsigned Release 编译，上传 `RouteBarPro-unsigned` zip（只用于确认编译通过，不能加载系统扩展）。
- **Package macOS DMG**（[.github/workflows/release.yml](.github/workflows/release.yml)）：推送 `v*` tag 或手动运行。配置好 6 个签名/公证 Secrets 后，自动 archive、Developer ID 导出、制作 DMG、公证并装订票据；未配置 Secrets 时回退为 unsigned zip。

完整步骤、Secrets 列表、证书与 API Key 获取方式和常见失败排查见 [docs/CI.md](docs/CI.md)。

## 使用流程

1. **网络接口**：确认双网络已经就绪，记录网卡的 BSD 名称（如 `en0`、`en1`）、系统默认接口与地址。
2. **场景与规则**：新建场景；添加允许/拒绝规则；为允许规则选择并排序网卡；设置系统路由回退开关；保存。
3. **规则检查**：在“规则检查”页用具体应用/进程、目标与协议模拟一次连接，确认命中的规则与网卡顺序。
4. **启动场景**：点击“保存并启动”并批准扩展。运行中修改规则后顶部会出现“重启场景”提示。
5. **连接日志**：让应用建立新连接，确认“规则”“请求网卡”“实际网卡”“回退”列符合预期。
6. **停止场景**：停止后扩展不再处理新连接，系统网络行为恢复为系统默认。

### 规则求值语义

- 只使用**启用且通过结构校验**的规则；校验失败的规则会在编辑器中显示黄色提示，不参与路由。
- **拒绝规则永远先匹配**：任意一条匹配的拒绝规则都会关闭连接，无论它排在允许规则之前还是之后。
- 没有拒绝匹配时，按列表从上到下匹配允许规则，**第一条命中**的规则生效。
- 没有规则命中时：
  - TCP：`handleNewFlow` 返回 `false`，macOS 按系统路由直接处理（不会经过扩展转发）。
  - UDP：如果没有规则可能匹配该应用/协议，同样返回 `false`；如果应用存在可能匹配的规则而被拦截，具体数据报未命中规则时由扩展按系统路由转发。
- 允许规则命中后，依次尝试规则中列出的网卡；全部失败时：
  - 场景开启“所有指定网卡均失败时使用系统路由” → 使用系统默认路由建立出站连接，日志标记“系统路由（回退）”；
  - 场景关闭该开关 → 关闭连接并记录失败原因。
- 域名匹配：`example.com` 匹配自身及子域；`*.example.com` / `.example.com` 只匹配子域；`=example.com` 只匹配精确主机名。
- 规则不按端口匹配。应用、目标与协议必须同时满足；多个目标之间是“或”，一个目标都不填表示任意目标。

## 两套场景指南

- [Wi-Fi 与有线分流](docs/GUIDE-wifi-ethernet-split.md)：双网络准备 → 允许规则 → 系统回退设置 → 新连接日志验证。
- [办公内网 + 手机热点](docs/GUIDE-office-intranet-hotspot.md)：企业允许前提、办公应用/热点应用分别绑定网卡、内网 DNS 配置与验证、安全策略边界检查清单。

应用内的“场景指南”页也包含简化版的逐步流程与常用命令。默认自带两个空场景模板（尚未添加规则，需要按指南选择你自己的应用与网卡）。

## 目录结构

```
routebarPro/
├── App/                      主程序（SwiftUI + AppKit）
│   ├── RouteBarProApp.swift
│   ├── AppModel.swift        状态、场景/设置持久化、日志轮询、场景启停
│   ├── ProviderController.swift
│   ├── SystemExtensionController.swift
│   ├── NetworkInterfaceService.swift
│   ├── AppDiscovery.swift
│   ├── EventLogTail.swift
│   ├── GuideContent.swift
│   └── ...                   SwiftUI 视图、共享组件
├── Extension/                网络扩展（NETransparentProxyProvider 系统扩展）
│   ├── main.swift
│   ├── TransparentProxyProvider.swift
│   ├── FlowHandlers.swift    TCP/UDP 转发
│   ├── ProcessInfoResolver.swift
│   ├── ExtensionSupport.swift
│   └── ...
├── Shared/                   主程序与扩展共用
│   ├── Models.swift
│   ├── RuleEngine.swift
│   ├── Store.swift
│   └── EventLog.swift
├── Supporting/               Info.plist、entitlements、桥接头文件
├── Resources/Assets.xcassets AppIcon
├── Tests/                    规则引擎单元测试
├── docs/                     指南、构建、架构、验收、隐私
├── scripts/                  图标生成、构建、测试、日志脚本
└── project.yml               XcodeGen 工程定义
```

## 隐私与数据

- 规则、设置、连接日志只保存在本机：`~/Library/Application Support/RouteBarPro/`（若启用沙盒则位于容器内）。
- 日志最多在界面内存中保留最近 2000 条；`events.jsonl` 可由用户清空。
- 日志包含：来源应用标识/进程名/pid（若可解析）、目标主机或 IP、端口、协议、命中规则、网卡与失败原因；**不包含**通信正文、URL 路径、Cookie、请求头或 TLS 内容。
- 无分析/遥测、无上传。详见 [隐私说明](docs/PRIVACY.md)。

## 已知限制

- 域名匹配使用系统提供给扩展的主机名（`remoteHostname` / 目标主机名）。应用直接连接 IP、或系统只提供 IP 的连接需要使用 IP/CIDR 规则；当前版本不做 TLS SNI / QUIC SNI / DNS 嗅探。
- 使用“全部应用”且勾选 UDP 的规则时，所有应用的 UDP 新流都会被拦截后再按目标判断是否命中；这会增加开销并可能影响组播/局域网发现类 UDP。实际配置时尽量把 UDP 规则限定到具体应用。
- 不提供按应用的 DNS 选择；DNS 由 mDNSResponder 与系统网络服务解析，请按指南配置系统/内网 DNS。扩展不解密流量，也不做 DNS 代理。
- TCP 转发目前是“任一侧结束/出错就关闭双向”的简化实现，没有完善的 TCP 半关闭语义；UDP 为每个流/目标维护一个出站关联。
- 不迁移已有连接、不聚合带宽、不提供全系统断网保护/kill switch，也不等同于企业合规隔离。
- 全局代理、VPN、企业安全扩展可能隐藏原始应用或改变流量路径，规则效果需按实际环境验证。
- 退出应用不会自动停止正在运行的场景（菜单栏提供“停止场景并退出”）；如通过 Cmd+Q 直接退出，请重新打开应用后停止场景。
- 仅面向 macOS 15+；当前使用**系统扩展**打包（直接分发路径）。`docs/ARCHITECTURE.md` 讨论了改为 App Store 可用的 App Extension + 沙盒 + App Group 的方案与需要补齐的内容。
- 未包含付费/试用（StoreKit）逻辑。
- **当前代码未经过 Mac 编译与实机测试**；详见 [验收清单](docs/ACCEPTANCE.md)。

## 测试

在 Mac 上可以先用 SwiftPM 只跑纯逻辑测试（不需要 Xcode 工程、签名或系统扩展权限）：

```zsh
swift test
```

完整的 Xcode 测试：

```zsh
xcodegen generate
xcodebuild test -project RouteBarPro.xcodeproj \
  -scheme RouteBarPro \
  -destination 'platform=macOS'
```

单元测试位于 `Tests/RuleEngineTests.swift`，覆盖拒绝优先、允许规则顺序、应用/域名/IP/CIDR/协议匹配、无效规则忽略、目标校验等。`Package.swift` 只包含 `Shared/` 纯逻辑代码；界面与 Network Extension 必须通过 Xcode 工程构建。

## 更多文档

- [构建、签名与运行](docs/BUILD.md)
- [GitHub Actions 自动构建与 DMG 打包](docs/CI.md)
- [架构、数据流与安全边界](docs/ARCHITECTURE.md)
- [Wi-Fi 与有线分流指南](docs/GUIDE-wifi-ethernet-split.md)
- [办公内网 + 手机热点指南](docs/GUIDE-office-intranet-hotspot.md)
- [验收清单与测试矩阵](docs/ACCEPTANCE.md)
- [隐私说明](docs/PRIVACY.md)

## 参考与致谢

- RouteBar 官网功能说明与场景文章：<https://routebar.jlxxw.net/>（仅作为产品功能参考，本仓库与其无关联）
- Apple Network Extension 文档：`NETransparentProxyProvider`、`NEAppProxyFlow`、`NETransparentProxyManager`、TN3134
- mitmproxy_rs 的 macOS redirector（系统扩展启动、透明代理与流量复制参考）：<https://github.com/mitmproxy/mitmproxy_rs>
- Greywall 透明代理 PoC 与相关讨论（系统扩展打包、entitlements 与 Info.plist 结构参考）：<https://github.com/GreyhavenHQ/greywall>
