# 构建、签名与运行（macOS）

本仓库是 XcodeGen 工程，不直接提交 `.xcodeproj`。所有构建步骤都需要在 Mac 上执行。

## 1. 前置条件

- macOS 15 或更新版本（`project.yml` 的部署目标为 15.0）
- Xcode 16 或更新版本（Command Line Tools 随 Xcode 安装）
- XcodeGen：`brew install xcodegen`
- Apple Developer Program 账号（付费）。Network Extension 相关 entitlement 不能用于免费个人团队。
- 两张真实网络（用于验收）：例如 Wi-Fi + 有线，或办公有线 + 手机热点

## 2. 选择 Bundle ID 与 Team

当前 `project.yml` 中的占位值：

```yaml
settings:
  base:
    DEVELOPMENT_TEAM: ""
    RB_APP_BUNDLE_ID: com.routebarpro.mac
    RB_PROVIDER_BUNDLE_ID: com.routebarpro.mac.extension
```

请改为你自己的反向域名标识：

- 主程序：`RB_APP_BUNDLE_ID`，例如 `com.yourcompany.routebarpro`
- 系统扩展：`RB_PROVIDER_BUNDLE_ID`，通常以主程序 Bundle ID 开头，例如 `com.yourcompany.routebarpro.extension`
- `DEVELOPMENT_TEAM`：填入你的 10 位 Team ID；也可以在生成工程后在 Xcode 的两个 target 的 Signing & Capabilities 中分别选择 Team（效果等价，但重新执行 `xcodegen` 会覆盖工程文件中的手工改动，因此更建议改 `project.yml`）

App 的 `Info.plist` 通过 `RBProviderBundleIdentifier`（值为 `$(RB_PROVIDER_BUNDLE_ID)`）告知主程序要激活哪个扩展，无需手工改 `Supporting/App-Info.plist`。

在 Apple Developer 网站上为两个 App ID 启用能力：

- Network Extensions（主程序与扩展都需要；本工程的 entitlement 使用 `app-proxy-provider-systemextension`）
- System Extension（主程序需要安装系统扩展；对应 `com.apple.developer.system-extension.install`）

使用 Xcode 自动签名时，如果提示 profile 不包含上述 entitlement，请到 Developer 网站确认 App ID 已启用对应 capability，并重新生成 provisioning profile。

> 安全提示：`Supporting/RouteBarProExtension.entitlements` 与 `Supporting/RouteBarPro.entitlements` 中已经写好 entitlement 键值；不要为了“让构建通过”而删除它们，否则扩展无法运行。

## 3. 生成并构建

```zsh
cd /path/to/routebarPro
xcodegen generate
open RouteBarPro.xcodeproj
```

在 Xcode 中检查：

1. 两个 target（RouteBarPro、RouteBarProExtension）的 Signing & Capabilities 使用同一个 Team。
2. 版本号一致（`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`）。
3. 主程序的 Build Phases 中存在 **Embed System Extensions**，把 `com.<...>.routebarpro.extension.systemextension` 嵌入到 `Contents/Library/SystemExtensions/`。
   - 若没有该阶段，先确认 XcodeGen 版本支持 `system-extension` 类型（2.18+），运行 `xcodegen --version`；仍缺失时请升级 XcodeGen 后重新生成，或在 Xcode 中手工添加该 Copy Files 阶段并选择 `System Extensions` 目标目录作为临时调试手段（重建工程后需重新添加）。
4. Scheme 选择 `RouteBarPro`，Run 目标为 My Mac。

命令行构建：

```zsh
xcodebuild -project RouteBarPro.xcodeproj \
  -scheme RouteBarPro \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  build

# 若未把 Team 写入 project.yml，可在命令行临时覆盖：
# xcodebuild ... DEVELOPMENT_TEAM=ABCDE12345 build
```

产物：

```
build/Build/Products/Debug/RouteBar Pro.app
```

其中应包含：

```
RouteBar Pro.app/
└── Contents/
    └── Library/
        └── SystemExtensions/
            └── com.yourcompany.routebarpro.extension.systemextension
```

可以用下面的命令快速检查：

```zsh
ls "/Applications/RouteBar Pro.app/Contents/Library/SystemExtensions"
codesign -d --entitlements :- "/Applications/RouteBar Pro.app"
codesign -d --entitlements :- \
  "/Applications/RouteBar Pro.app/Contents/Library/SystemExtensions/<你的扩展ID>.systemextension"
```

## 4. 安装到 /Applications 并首次运行

macOS 对系统扩展的激活有位置与签名要求。**建议将 App 复制到 `/Applications` 后运行**：

```zsh
cp -R "build/Build/Products/Debug/RouteBar Pro.app" /Applications/
open "/Applications/RouteBar Pro.app"
```

首次点击“保存并启动”时：

1. 主程序调用 `OSSystemExtensionRequest` 请求激活扩展。
2. 系统可能提示需要在“系统设置 → 隐私与安全性”中允许 RouteBar Pro 的系统扩展。允许后返回应用，再次点击启动（或等待激活请求完成）。
3. 随后可能出现网络扩展/VPN 配置提示，选择允许。
4. 状态栏应显示“运行中”；“连接日志”会先出现一条“场景已启动”的信息记录。

如果系统提示“重启后生效”，请重启 Mac 后重新启动场景。

查看系统扩展注册情况：

```zsh
systemextensionsctl list
```

> 不同 macOS 版本对开发签名系统扩展的加载限制不同。使用 Apple Development 签名在开发机上调试时，可能需要从 `/Applications` 运行并完成上述批准。使用 Developer ID 直接分发给其他用户时，通常还需要对 App 与内嵌扩展做 **notarization（公证）**；只签名不公证通常无法在别人的 Mac 上激活。

## 5. 调试与日志

### 扩展/主程序的统一日志

```zsh
log stream --predicate 'subsystem == "com.routebarpro.mac"' --level debug
```

只在这条命令启动后产生的日志才会持续显示。也可以事后查询：

```zsh
log show --last 10m --predicate 'subsystem == "com.routebarpro.mac"' --info
```

### 连接日志文件

应用把日志写在：

```
~/Library/Application Support/RouteBarPro/events.jsonl
```

如果应用处于沙盒容器内，路径会位于其容器下的 `Library/Application Support/RouteBarPro/`。应用“设置”页会显示实际路径并提供“在访达中显示”。

实时查看新事件：

```zsh
tail -f "$HOME/Library/Application Support/RouteBarPro/events.jsonl"
```

每条记录是一行 JSON，包含 `outcome`、`appName`、`bundleIdentifier`、`host`/`ipAddress`、`port`、`transport`、`ruleName`、`requestedInterfaces`、`selectedInterface`、`usedSystemFallback`、`message`。

### 配置与快照

```
~/Library/Application Support/RouteBarPro/scenarios.json     场景与规则
~/Library/Application Support/RouteBarPro/settings.json       连接发现开关、选中的场景
~/Library/Application Support/RouteBarPro/active-config.json  启动时的不可变配置快照
~/Library/Application Support/RouteBarPro/events.jsonl        连接事件日志
```

扩展不读这些文件作为配置源；主程序在启动场景时把快照与日志目录通过 `NETunnelProviderProtocol.providerConfiguration` 直接传给扩展。

### 其他命令

```zsh
networksetup -listallhardwareports
route -n get default
scutil --dns
ifconfig
```

## 6. 常见问题

### `xcodegen: command not found`

```zsh
brew install xcodegen
```

### 构建时报签名/entitlement 错误

- 确认两个 target 的 Team 相同、Bundle ID 已在 Developer 网站注册。
- 确认两个 App ID 都启用了 Network Extensions，主程序 App ID 启用了 System Extension 能力。
- 确认没有删除 `Supporting/` 下的 `.entitlements` 文件。
- 在 Xcode 中执行 Product → Clean Build Folder 后重试。

### 启动场景失败 / 一直等待批准

- 看 `log stream` 中的错误，以及 `systemextensionsctl list` 中扩展的状态。
- 确认 App 位于 `/Applications`，并且构建产物中的系统扩展已经嵌入且签名。
- 在“系统设置 → 隐私与安全性”中检查是否阻止了扩展加载。
- 如提示重启后生效，重启 Mac 再试。
- Developer ID 分发时，先完成 notarization。

### 日志里没有新连接

- 确认场景状态为“运行中”，且应用在规则中（Bundle ID 或进程名匹配正确）。
- 只有**新连接**会产生日志；让应用建立新连接（刷新页面、重新开始下载、重开应用）。
- 打开“连接发现”后重试，确认实际发起连接的是不是 Helper 进程；查看日志中的 Bundle ID 与进程名再修正规则。
- 修改规则或“连接发现”设置后需要重启场景。
- 域名规则只对系统提供主机名的连接有效；应用直接连 IP 时改用 IP/CIDR 规则。

### 连接失败 / 回退

- 日志的 `message` 会说明是某个接口不可用、连接超时还是所有接口均失败。
- 检查“网络接口”中网卡的可用状态与名称；规则里使用的是 BSD 名称（如 en0），不是系统界面里的显示名称。
- 如果不需要回退，关闭场景的“所有指定网卡均失败时使用系统路由”。

### 找不到源文件或编译 API 有差异

本仓库尚未在 Mac 上编译验证。若 Xcode 版本导致 Swift API 差异，优先检查：

- `NETransparentProxyProvider.startProxy` / `stopProxy` 的 async 重写签名；
- `NEAppProxyFlow.open(withLocalEndpoint:)`、`NEAppProxyTCPFlow.remoteEndpoint`、UDP 的 `readDatagrams` / `writeDatagrams` 旧式回调签名（本工程按 macOS 15 SDK 可用性编写）；
- `NWParameters(tls:tcp:)` / `NWParameters(dtls:udp:)` 与 `NWParameters.requiredInterface`；
- 系统扩展依赖 `libproc.tbd`、`libbsm.tbd` 是否可被 XcodeGen 的 `sdk:` 解析。

## 7. 纯逻辑测试（可选，最快）

在 Mac 上可以先用 SwiftPM 只编译/测试 `Shared/` 中的规则引擎与持久化辅助代码，不需要签名或系统扩展权限：

```zsh
swift test
```

## 8. 单元测试（Xcode 工程）

```zsh
xcodegen generate
xcodebuild test -project RouteBarPro.xcodeproj \
  -scheme RouteBarPro \
  -destination 'platform=macOS'
```

测试目标 `RouteBarProTests` 直接把 `Shared/` 源码与 `Tests/` 一起编译，不依赖应用扩展的签名。测试覆盖规则引擎与校验逻辑，不涉及真实网络。

## 9. 卸载

> 如果不想在本地 Mac 上手工构建，也可以直接使用仓库的 GitHub Actions 工作流自动编译和打包 DMG：见 [CI.md](CI.md)。

1. 在应用中停止场景并退出。
2. 删除应用：`rm -rf "/Applications/RouteBar Pro.app"`。
3. 如仍有系统扩展残留，可列出后卸载：

```zsh
systemextensionsctl list
# 语法：systemextensionsctl uninstall <TEAM-ID> <扩展 Bundle ID>
# 示例（替换为你的值）：
systemextensionsctl uninstall ABCDE12345 com.yourcompany.routebarpro.extension
```

4. 删除本地配置与日志（如不再需要）：

```zsh
rm -rf "$HOME/Library/Application Support/RouteBarPro"
```

## 10. 关于 App Store / App Extension 变体

TN3134 说明 macOS 的透明代理 provider 既可以打包为 system extension（本仓库方式），也可以打包为 App Extension（标注 App Store only）。若目标是 Mac App Store 发布，需要另行调整（不在本 MVP 范围内）：

- 将扩展 target 改为 App Extension（透明代理，`app-proxy-provider` entitlement 与相应 Info.plist），主程序不需要 `system-extension.install`；
- 为主程序与扩展启用 App Sandbox；
- 使用 App Group 共享配置与日志，或把扩展需要的数据经 providerConfiguration 传递；
- 补齐 App Store 隐私清单、审核资料与产品化要求。

当前代码使用系统扩展方式，并采用“主程序把日志目录绝对路径传给扩展”的方式共享日志，因此开发构建不需要 App Group。
