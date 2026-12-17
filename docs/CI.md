# GitHub Actions：自动构建与 DMG 打包

仓库带两个工作流，全部在 GitHub 提供的 `macos-15` runner 上执行，不在本地 Windows 上编译。

| 工作流 | 文件 | 触发 | 产物 |
| --- | --- | --- | --- |
| CI | [.github/workflows/ci.yml](../.github/workflows/ci.yml) | 任意 push、pull_request、手动运行 | `RouteBarPro-unsigned` 工件：`RouteBarPro-<version>-unsigned.zip`（仅用于确认编译通过） |
| Package macOS DMG | [.github/workflows/release.yml](../.github/workflows/release.yml) | 推送 `v*` tag、手动运行 | `RouteBarPro-package` 工件：配置了 Secrets 时为签名并公证的 `RouteBarPro-<version>.dmg`；否则自动回退为 unsigned zip |

> **重要**：unsigned 包只用于确认代码能编译，**不能作为可分发的安装包**。macOS 不会加载未正确签名/配置的 Network Extension 系统扩展；要得到真正可用的 DMG，必须配置下面的 Secrets 和应用 ID。

## 1. 一次性准备

1. 把 [project.yml](../project.yml) 里的占位 Bundle ID 改写成你自己的：

   ```yaml
   RB_APP_BUNDLE_ID: com.yourcompany.routebarpro
   RB_PROVIDER_BUNDLE_ID: com.yourcompany.routebarpro.extension
   ```

   系统扩展 Bundle ID 要以主程序 Bundle ID 开头，并与 App Store Connect / Developer 网站上的 App ID 完全一致。

2. 在 Apple Developer 网站注册两个 App ID，并启用：
   - 主程序 App ID：Network Extensions、System Extension
   - 扩展 App ID：Network Extensions

3. 准备一个 **Developer ID Application** 证书（用于 DMG / 直接分发）：
   - 在“钥匙串访问 → 证书助理 → 从证书颁发机构请求证书…”生成 CSR；
   - 在 Developer 网站 Certificates 中创建 Developer ID Application 证书并下载 `.cer`；
   - 双击导入登录钥匙串，确认包含私钥；
   - 在钥匙串访问中右键该证书导出 `.p12`，设置导出密码；
   - 将 `.p12` 转为 base64 写入 Secret（下面的 `MACOS_CERT_P12_BASE64`）。

4. 创建一个 **App Store Connect API Key**（用于 Xcode 自动签名/生成 profile 和 `notarytool`）：
   - App Store Connect → 用户和访问 → 集成（或 App Store Connect API）→ 团队密钥；
   - 权限选择 App Manager 或 Admin（建议 Admin，确保自动签名可以管理 profile）；
   - 下载一次 `.p8` 私钥（只能下载一次），并记录 Key ID、Issuer ID。

5. 检查 GitHub 仓库的 `Settings → Secrets and variables → Actions` 已配置下列 **6 个 Repository secrets**：

| Secret | 内容 |
| --- | --- |
| `APPLE_TEAM_ID` | 10 位 Team ID |
| `MACOS_CERT_P12_BASE64` | Developer ID Application 证书 `.p12` 的 base64 |
| `MACOS_CERT_PASSWORD` | 导出 `.p12` 时设置的密码 |
| `APPSTORE_CONNECT_API_KEY_ID` | API Key 的 Key ID |
| `APPSTORE_CONNECT_API_KEY_ISSUER_ID` | API Key 的 Issuer ID |
| `APPSTORE_CONNECT_API_KEY_P8_BASE64` | `AuthKey_<KEYID>.p8` 的 base64 |

在 Mac 上生成 base64 并复制到剪贴板：

```zsh
base64 < DeveloperIDApplication.p12 | pbcopy
base64 < AuthKey_XXXXXXXXXX.p8 | pbcopy
```

> API Key 私钥只保存一次；请不要把 `.p8`、`.p12` 或它们的 base64 提交到仓库。不要给 fork 的 pull_request 配置 Secrets。
> 如果组织要求使用手动 provisioning profile 而不是 Xcode 自动签名，需要把 `scripts/ci-package.sh` 的 archive/export 改为手动签名配置；当前脚本使用 Xcode Automatic signing + App Store Connect API key。

## 2. 运行 CI（只编译 + 规则测试）

push 到任意分支或发起 Pull Request 后，`CI` 工作流自动运行：

1. 选择最新稳定 Xcode；
2. `brew install xcodegen`；
3. `swift test` —— 验证 `Shared/` 纯逻辑与规则引擎单元测试；
4. `bash scripts/ci-unsigned-build.sh` —— `xcodegen generate` 后以 `CODE_SIGNING_ALLOWED=NO` 构建 Release app，并打 zip；
5. 在 Actions 运行页面底部下载 `RouteBarPro-unsigned` 工件。

如果编译出错，先修复 CI 中的编译错误，再进入打包阶段；这就是将“代码尚未在 Mac 上编译”的风险交给云端 Xcode 暴露出来的步骤。

## 3. 生成 DMG 安装包

两种触发方式：

- 推送 tag：`git tag v0.1.0 && git push origin v0.1.0`（版本号取 tag 去掉前导 `v`）；
- 或 GitHub Actions 页面选择 **Package macOS DMG → Run workflow**（版本号取 `project.yml` 的 `MARKETING_VERSION`）。

`Package macOS DMG` 工作流的逻辑（`scripts/ci-package.sh`）：

- 6 个签名/公证 Secrets 全部存在时：
  1. 把 `.p8` 与 `.p12` 解码到 runner 临时目录，建立临时钥匙串并导入 Developer ID 证书；
  2. `xcodebuild archive`（自动签名 + API key）；
  3. `xcodebuild -exportArchive`，导出方法 `developer-id`；
  4. `codesign --verify --deep --strict` 校验导出的 App，检查内嵌系统扩展；
  5. 将 App 打成 zip 提交 `notarytool` 公证，并把票据 `stapler` 到 App；
  6. 制作带 `/Applications` 快捷方式的 DMG，再提交 `notarytool` 公证并 `stapler` 票据到 DMG；
  7. 输出 `dist/RouteBarPro-<version>.dmg`。
- 任一 Secret 缺失时：自动回退到 unsigned zip（与 CI 产物相同），并在日志里明确提示。

完成后在 Actions 运行页面下载 `RouteBarPro-package` 工件。签名并公证成功时其中包含 `.dmg`。

## 4. 常见失败与检查点

| 现象 | 优先检查 |
| --- | --- |
| CI 中 `swift test` 编译失败 | 先修 `Shared/` 的编译问题（这里不需要签名） |
| `xcodegen generate` 失败 | `project.yml` YAML 格式、XcodeGen 版本（建议 `brew upgrade xcodegen`） |
| unsigned 构建里找不到 app | 查看 `build/xcodebuild-unsigned.log`；确认 scheme 为 `RouteBarPro` |
| `xcodebuild archive` 提示 no signing certificate / team | `APPLE_TEAM_ID`、证书 `.p12` 是否正确导入；`security find-identity` 日志中是否有 Developer ID Application 身份 |
| 自动签名失败、无法创建 profile | Api Key 角色是否足够；两个 App ID 是否已启用 Network Extensions / System Extension 能力；Bundle ID 是否与 [project.yml](../project.yml) 一致 |
| `exportArchive` 失败 | 检查 `ExportOptions` 的 `teamID` 与 `method=developer-id`；确认 Developer ID Application 证书已导入 runner 临时钥匙串；查看 `build/logs/xcodebuild-export.log` |
| 公证失败 | API Key、Issuer ID 是否正确；App 是否已通过 Developer ID 签名（不能有 `CODE_SIGNING_ALLOWED=NO`）；首次公证可能较慢，等待 `--wait` 结果；查看 `build/logs/notarytool-app.log` 与 `build/logs/notarytool-dmg.log` |
| DMG 在别的 Mac 上提示无法验证 | 是否完成 notarization 与 stapling；App 是否包含合法签名的系统扩展；查看 `spctl` / 系统日志 |
| unsigned 包无法启用系统扩展 | 预期行为：unsigned 产物只用于编译验证，必须配置 Secrets 走签名流程 |

## 5. 产物与版本命名

- unsigned：`dist/RouteBarPro-<version>-unsigned.zip`
- signed/notarized：`dist/RouteBarPro-<version>.dmg`
- `<version>`：tag `v1.2.3` → `1.2.3`；非 tag 时取 [project.yml](../project.yml) 的 `MARKETING_VERSION`（当前为 `0.1.0`）
- GitHub 工件名：`RouteBarPro-unsigned`（CI）、`RouteBarPro-package`（Package DMG）

## 6. 说明与限制

- 这些工作流是在没有 GitHub 仓库、也没有真实 Apple 开发者凭据的情况下写出的，**尚未在你的仓库里实际运行过**；首次运行如报错，请把 Actions 日志贴回来修正。
- 签名路径依赖 Xcode 自动签名和 App Store Connect API Key。若你的团队只允许手动下载 profile，或 App ID / 证书尚未准备，先去 Apple Developer 网站完成第 1 步。
- `macos-15` runner、Xcode 版本与 GitHub Actions 的版本（`actions/checkout@v4`、`upload-artifact@v4`、`maxim-lobanov/setup-xcode@v1`）会随时间更新；如 runner 标签或 action 版本不可用，做相应替换即可。
- 打包流程不会自动创建 GitHub Release 页面；产物在 Actions 页面的 Artifacts 中下载。需要发布到 Releases 时可再加一步 `gh release upload` / `softprops/action-gh-release`。
- 打包出的 App 仍是 **系统扩展** 版本；App Store 分发所需的 App Extension + Sandbox + App Group 变体仍需单独实现（见 [ARCHITECTURE.md](ARCHITECTURE.md)）。
