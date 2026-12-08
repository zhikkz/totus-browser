<!-- This Source Code Form is subject to the terms of the Mozilla Public
   - License, v. 2.0. If a copy of the MPL was not distributed with this
   - file, You can obtain one at https://mozilla.org/MPL/2.0/. -->

# M0 代码结构笔记

基线：上游 `mozilla-mobile/firefox-ios` 的 `main` 分支，提交 `0061391675`（2026-12）。
本笔记只记录和 Totus 改造相关的结构与入口，路径都相对仓库根目录。

## 1. 仓库与工具链

| 目录 | 内容 | Totus 处理 |
|---|---|---|
| `firefox-ios/` | 浏览器主工程 `Client.xcodeproj` | 二次开发对象 |
| `focus-ios/` | Firefox Focus | 不改、不构建 |
| `BrowserKit/` | 共享 Swift Package（WebEngine、ToolbarKit、MenuKit、TabDataStore、Redux、Common、Shared…） | 新增 Totus 模块放这里 |
| `MozillaRustComponents/` | Rust 组件的 Swift 包装；二进制是预编译 XCFramework | 保留本地库，去掉联网 |
| `SampleBrowser/`、`SampleComponentLibraryApp/` | 示例工程 | 不改 |
| `.github/workflows/` | Mozilla 自己的 CI（翻译导入、Nimbus 更新、Bitrise 等） | M1 删除或停用 |

- 工具链（根 README）：**Xcode 27.1、Swift 6.2**；上游最低 iOS 15.0，Totus 改为 **18.4**。
- `bootstrap.sh`：装 SwiftLint 0.65.0（`.swiftlint-version`）、从 GitHub 下载 `nimbus-fml`、`npm install && npm run build`（webpack 打包注入脚本）。
- SPM 依赖（`Client.xcodeproj/.../Package.resolved` 和 `BrowserKit/Package.swift`）：Kingfisher、Fuzi、Dip、SwiftyBeaver、GCDWebServer、SwiftDraw、Down、swift-certificates/crypto/asn1、swift-syntax、ModifiedCopyMacro、glean-swift、**sentry-cocoa**（要删）、KIF/MappaMundi（只用于测试）。
- **Rust 组件二进制**：`MozillaRustComponents/Package.swift` 的 `binaryTarget` 在**构建时**从 `firefox-ci-tc.services.mozilla.com` 下载 `MozillaRustComponents.xcframework.zip`（v164）。App 运行时不连这个地址，但 Mozilla CI 的产物有过期时间，影响以后能否复现构建（见 PLAN 的决策 D5）。
- Xcode 构建阶段里会联网或依赖 Mozilla 工具的：`Glean SDK Generator`（`bin/sdk_generator.sh`，用 pip 装 glean_parser）、`Nimbus Feature Manifest Generator`、`Swiftlint`、`Run Periphery`。

## 2. Xcode 目标、配置与标识

`Client` 目标内嵌的 App 扩展：

| 目标 | 类型 | Totus |
|---|---|---|
| `ShareTo` | 分享扩展（加书签/阅读列表/用 Firefox 打开/发送到设备） | **保留**，改成“用 Totus 打开” |
| `ActionExtension` | 动作扩展（用 Firefox 打开） | 删除 |
| `CredentialProvider` | 系统密码自动填充 | 删除（另占 App ID） |
| `NotificationService` | 推送通知服务 | 删除 |
| `WidgetKitExtension` | 小组件 + 下载实时活动 | 删除 |
| `Sticker` | iMessage 贴纸 | 删除 |

框架目标 `Sync`、`Localizations`、`RustMozillaAppServices`，静态库 `Account`、`Storage` 不占 App ID，保留。

构建配置：`Debug`（Fennec scheme，`Fennec.xcconfig`）、`Fennec_Enterprise`、`Firefox`（Release）、`FirefoxBeta`、`FirefoxStaging`。xcconfig 层级：`Common.xcconfig` → `Debug.xcconfig`/`Release.xcconfig` → `version.xcconfig`（`APP_VERSION = 163.0`）。

| 变量 | 上游取值 | 用在哪 |
|---|---|---|
| `MOZ_BUNDLE_ID` | `org.mozilla.ios.Fennec` / `.Firefox` | 主 App Bundle ID，扩展是 `$(MOZ_BUNDLE_ID).$(PRODUCT_NAME)` |
| `MOZ_BUNDLE_DISPLAY_NAME` | `Fennec ($(USER))` / `Firefox` | `CFBundleDisplayName` |
| `MOZ_PUBLIC_URL_SCHEME` | `firefox` | `CFBundleURLTypes` |
| `MOZ_INTERNAL_URL_SCHEME` | `fennec` / `firefox-internal` | 内部 scheme |
| `DEVELOPMENT_TEAM` | `43AQ936H96`（Mozilla） | 签名 |
| `CHANNEL` | developer / release / beta | `-DMOZ_CHANNEL_*` 编译开关、Nimbus 渠道 |

Entitlements（`Client/Entitlements/*`、`Extensions/Entitlements/*`）：`aps-environment`、`com.apple.developer.web-browser`、`browser.app-installation`、`autofill-credential-provider`、`networking.multipath`、App Group `group.org.mozilla.ios.*`、钥匙串组 `$(AppIdentifierPrefix)org.mozilla.ios.*`；Firefox/Beta 还有空的 `associated-domains`。

`Client/Info.plist` 里要清理的：`SKAdNetworkItems`、`NSAdvertisingAttributionReportEndpoint`/`AttributionCopyEndpoint`（adjust-skadnetwork.com）、`SentryCloudDSN`、`NimbusURL`、`LiteLLMAPI*`、`BGTaskSchedulerPermittedIdentifiers`（sync、通知、Suggest 导入）、`remote-notification` 后台模式、`NSUserActivityTypes` 中的 `org.mozilla.ios.firefox.browsing`、用户可见的 `NS*UsageDescription` 文案（含 “Firefox”）。

## 3. 启动与整体架构

- `Client/Application/main.swift` → `AppDelegate`：
  - `AppDelegate` 第 82 行 `Viaduct.shared.initialize(...)`：Rust 组件的 HTTP 后端；
  - `AppLaunchUtil.setUpPreLaunchDependencies()`：日志与 **Sentry**（`logger.setup(sendCrashReports:)`）、**Glean**（`TelemetryWrapper.shared.setup`）、`Glean.shared.applyServerKnobsConfig`、**Nimbus**（`Experiments.initialize()`）；
  - 之后是推送注册（`pushNotificationSetup()`、`verifyAutopushSubscriptions()`）和 `BackgroundFetchAndProcessingUtility`。
- `SceneDelegate` → `Coordinators/`（`SceneCoordinator` → `BrowserCoordinator`）→ `BrowserViewController`（5400 行，`Frontend/Browser/BrowserViewController/Views/`）。
- 状态管理：BrowserKit `Redux`（各功能有 `*Action`、`*Middleware`、`*State`）。依赖注入：`AppContainer`（Dip）。
- 功能开关：`Client/FeatureFlags/FeatureFlagID.swift` + `FeatureFlagsProvider` → `NimbusFeatureFlagLayer`（取 Nimbus 特性值，可被 Prefs 的调试开关覆盖）。

## 4. 标签页与 WebView（功能一到四的主要接入点）

- `Client/TabManagement/TabManagerImplementation.swift`：每个窗口一个 TabManager；`tabConfigurationProvider.configuration(isPrivate:)` 取配置后调用 `tab.createWebview(...)`（约 1193、1427 行）。
- `Client/TabManagement/TabConfigurationProvider.swift` → `BrowserKit/Sources/WebEngine/WKWebview/DefaultWKEngineConfigurationProvider.swift`：
  - 普通标签共用静态的 `WKWebsiteDataStore.default()`，隐私标签共用 `nonPersistent()`；
  - 上游已有 **VPN 代理**：`applyProxyConfigurations(_:forcingSessionReset:)` 设置 `proxyConfigurations`，并追加一个不可达的 OHTTP 配置，迫使 WebKit 丢掉旧连接池（就是 WebKit Bug 316948 的绕法）；
  - iOS 27.2 以前用私有特性开关关掉 WebTransport（它会绕过代理）。
- `Client/TabManagement/Tab.swift`：`createWebview(with:configuration:)` 新建 `TabWebView`（`TabWebView.swift`，继承 WKWebView），**无条件设置 `isInspectable = true`**（Totus 要改成设置开关，默认关），然后由 `UserScriptManager` 注入脚本。`TabContentScript` 协议 + 每个标签自己的 `TabContentScriptManager` 负责 message handler。
- 注入脚本：
  - 源码在 `Client/Frontend/UserContent/UserScripts/{AllFrames,MainFrame}/{AtDocumentStart,AtDocumentEnd}` 和几个专用目录（`Autofill…`、`NightMode…`、`Webcompat…`、`ProxyLeakGuard…`）；由根目录 `webpack.config.js` 打包成 `Client/Assets/*.js`，打包结果提交在仓库里。
  - `UserScriptManager.swift`：每个包裹进 `(function(){ const APP_ID_TOKEN = '<每次启动随机的 UUID>'; ... })()`；大部分放在 `.defaultClient` 隔离世界，只有必须改写页面对象的才放 `.page`。
  - `ProxyLeakGuard.js`（VPN 开启时注入）：屏蔽 WebRTC、WebTransport 等可能绕过代理的接口，可作为指纹功能里 WebRTC 防泄露的参考。
- 导航代理：`BrowserViewController+WebViewDelegates.swift`，`decidePolicyFor navigationAction`（约 625 行）、`decidePolicyFor navigationResponse`（约 973 行，1068 行用 `DownloadHelper` 判断是否转为下载）。
- 键盘快捷键：`BrowserViewController+KeyCommands.swift`（加 ⌘⌥I）。
- 标签持久化：`BrowserKit/Sources/TabDataStore/`，`TabData`（Codable：id、title、siteUrl、isPrivate、时间戳…）按窗口存成文件。多配置文件需要给 `TabData` 加 `profileID` 字段。
- BrowserKit 的 `WebEngine`（`WKEngine`、`WKEngineSession`、`WKContentScriptManager`）目前只在 SampleBrowser 和部分功能里用，主 App 的标签仍走上面的旧 `Tab` 路径。Totus 的接入以旧路径为准。

## 5. 本地数据（Profile）

`firefox-ios/Providers/Profile.swift`：`Profile` 协议 + `BrowserProfile`。这里的 “Profile” 指整个 App 的用户数据容器，和 Totus 的“配置文件”不是一回事，Totus 代码里用 `BrowsingProfile` 命名以免混淆。

- 目录：App Group 容器下的 `profile.<localName>/`（App 里是 `profile.profile`）。
- 数据库：`places.db`（Rust Places，**历史和书签在同一个库里**）、`logins.db`（Rust Logins，密钥在钥匙串）、`autofill.db`（地址和信用卡）、`tabs.db`（远程标签，同步用）、`browser.db`（旧 SQLite：置顶网站等）、`ReadingList.db`。
- 偏好：`NSUserDefaultsPrefs(prefix: localName)`。
- 注意：新建 `BrowserProfile` 且目录不存在时，会执行 `RustKeychain.wipeKeychain()` 和 `prefs.clearAll()`，所以**不能简单地为每个 Totus 配置文件再建一个 `BrowserProfile`**。
- 同步：`RustSyncManager`（`Providers/RustSyncManager.swift`）、`RustFirefoxAccounts`（`firefox-ios/RustFxA/`）、`Account/`（含 `Autopush`）。
- `remoteSettingsService`、`firefoxSuggest` 都挂在 Profile 上。
- `profile.places` 在 Client 里约有 40 处直接调用（历史面板、首页、地址栏建议、书签等）。

## 6. 下载

- `Client/Frontend/Browser/DownloadHelper/`：`DownloadHelper`（判断响应是否该下载）、`DownloadQueue`、`Download.swift`（`HTTPDownload` 用前台 `URLSession(configuration: .ephemeralMPTCP.withVPNProxy())`，不支持后台和断点续传；`BlobDownload` 处理 blob:）、`DownloadProgressManager`、实时活动。
- JS 端：`AllFrames/AtDocumentStart/DownloadHelper.js` + `TabContentsScripts/DownloadContentScript.swift`（blob 下载）。
- 管理界面：`Client/Frontend/Library/Downloads/`（`DownloadsPanel` 列出 `Documents/Downloads` 里的文件）、`Coordinators/Library/DownloadsCoordinator.swift`。

## 7. 菜单、工具栏、设置

- 主菜单：`Client/Frontend/Browser/MainMenu/`（`MainMenuConfigurationUtility` 决定菜单项，Redux 驱动），UI 组件在 `BrowserKit/Sources/MenuKit`。
- 工具栏：`BrowserKit/Sources/ToolbarKit`（`AddressToolbar`、`NavigationToolbar`），App 侧的状态在 `Client/Frontend/Browser/Toolbars/`。
- 设置：`Client/Frontend/Settings/Main/AppSettingsTableViewController.swift`，子目录 `About`、`Account`、`General`、`Privacy`、`Support`、`Debug`。
- 搜索引擎：`Client/Frontend/Browser/SearchEngines/`，`SearchEngineProvider` 协议，目前实现是 `ASSearchEngineProvider`（从 Remote Settings 拿配置）。可以干净地替换成内置列表实现。

## 8. 连接 Mozilla 或第三方服务的组件清单

| 组件 | 位置 | 连接 | Totus 处理 |
|---|---|---|---|
| Glean 遥测 | `Client/Telemetry/`、`Client/Glean/`、glean-swift | incoming.telemetry.mozilla.org | 永不初始化，关闭上传，隐藏设置项 |
| Sentry 崩溃上报 | `BrowserKit/Sources/Common/Logger/Wrapper/SentryWrapper.swift` | mozilla.sentry.io | 删掉依赖，换成空实现 |
| Nimbus 实验 | `Client/Experiments/`、`Client/Nimbus/` | Remote Settings | 只用本地默认值，不拉取 |
| Remote Settings | `Client/Application/RemoteSettings/`、`Profile.remoteSettingsService` | firefox.settings.services.mozilla.com | 不同步，只用内置数据 |
| 账号与同步 | `RustFxA/`、`Sync/`、`Account/`、`Providers/RustSyncManager.swift` | accounts.firefox.com、token server | 隐藏入口，不初始化 |
| 推送 | `Account/Autopush`、`AppDelegate+PushNotifications.swift` | push.services.mozilla.com | 删除 |
| 首页故事和推荐 | `Frontend/StoriesFeed`、Merino | merino.services.mozilla.com | 关闭 |
| 赞助快捷方式和广告 | `AdsClient`、`SponsoredTile*`、Unified Ads | ads.mozilla.org、tiles-cdn… | 关闭 |
| Firefox Suggest | `Profile.firefoxSuggest`、`BackgroundFirefoxSuggestIngestUtility` | Remote Settings | 关闭 |
| Relay 邮箱掩码 | `RelayController.swift` | relay.firefox.com | 关闭 |
| Mozilla VPN（内置代理） | `Client/VPN`、`BrowserKit/Sources/VPNKit` | vpn.mozilla.org、MLPA、OHTTP、App Attest | 关闭（代理能力由配置文件代理替代） |
| AI 摘要和快速回答 | `SummarizeKit`、`QuickAnswersKit`、`LLMKit`、`MLPAKit` | mlpa-…fastly.net | 关闭 |
| 翻译 | `Client/Frontend/Translations` | Remote Settings 下载模型 | 关闭 |
| 网页兼容性报告 | `WebCompatReporterKit` | Mozilla | 关闭 |
| 小调查和消息 | `Microsurvey`、`Experiments/Messaging` | Nimbus | 关闭 |
| 安装归因 | `Application/ConversionTracking`、Info.plist 的 SKAdNetwork | adjust-skadnetwork.com | 删除 |
| 壁纸 | `AppearanceSettings/WallpaperSettings` | Mozilla 的 S3 存储桶 | 只保留内置和自定义壁纸 |
| 搜索引擎配置和图标 | `ASSearchEngineSelector` 等 | Remote Settings | 换成内置列表 |
| Rust 组件网络 | `Viaduct.shared.initialize` | 上面所有 Rust 侧请求 | 不初始化 Viaduct，作为总闸 |

## 9. 品牌与协议

- `BrowserKit/Sources/Shared/AppName.swift`：`AppName.shortName = "Firefox"`，很多字符串通过 `%@` 取这个值。
- 本地化：7896 个 `.strings`/`.stringsdict` 文件，其中 3591 个含 Firefox 或 Mozilla；英文源字符串在 `firefox-ios/Shared/Strings.swift`（约 420 行含品牌名）。
- 图标：`Client/Assets/AppIcons.xcassets`、`LiquidGlassAppIcons`、`Images.xcassets`（wordmark、logo），启动页 `Client/Application/LaunchScreen.xib`，关于页 `Settings/Main/About`。
- 内置追踪拦截列表 `Client/Assets/RemoteSettingsData/attachments/tracking-protection-lists-ios/disconnect-*.json` 来自 Disconnect，协议是 **CC BY-NC-SA 4.0**（见 mozilla-services/shavar-prod-lists 的 LICENSE）。它不是 GPL，但也不在允许的 MIT/BSD/Apache/LGPL 范围内，需要决定怎么处理（见 PLAN 的决策 D4）。`ad-block.json` 的来源和协议还要再查。

## 10. 和需求直接相关的现成能力

- 每个数据存储的代理和“强制重建连接池”的写法（VPN 功能）可以直接复用到每个配置文件的代理。
- `ProxyLeakGuard.js` 和关闭 WebTransport 的写法可以复用到 WebRTC 防泄露。
- `DownloadHelper` 已经在 `navigationResponse` 里判断 MIME 类型，视频主文档直接下载就接在这里。
- `isInspectable` 已经启用，只需要改成受开关控制。
- 注入脚本已有随机 `APP_ID_TOKEN` 和隔离世界的约定，新桥接沿用并加强。
