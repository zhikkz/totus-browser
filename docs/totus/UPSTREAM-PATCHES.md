# 上游文件改动清单

Totus 尽量不改上游文件：新代码放在 `firefox-ios/Client/Totus/`，上游文件里的改动用 `TOTUS` 编译开关包起来，原来的代码留在 `#else` 里。这份清单列出所有改过的上游文件，合并上游（`scripts/totus/sync-upstream.sh`）以后逐项检查。

快速查找：

```bash
git grep -n -w TOTUS -- '*.swift'            # 所有带编译开关的改动
git diff 0061391675 HEAD --stat -- . ':!**/*.strings' ':!**/*.stringsdict'   # 与 M0 基线相比的全部改动
```

## 合并上游以后的步骤

1. 解决冲突。改动都在 `#if TOTUS` 里，冲突一般只是上游改了同一段代码：把上游的新代码放进 `#else`，再看 Totus 分支要不要跟着改。
2. 按顺序重跑下面的脚本。它们都是幂等的，没有变化就不会改文件：
   ```bash
   python3 scripts/totus/patch_xcodeproj.py
   python3 scripts/totus/patch_plists.py
   python3 scripts/totus/rebrand_strings.py && python3 scripts/totus/rebrand_strings.py --check
   python3 scripts/totus/brand_assets.py      # 上游加了新的品牌图片时，先把它加进脚本的列表
   python3 scripts/totus/mirror_rust_components.py all   # Package.swift 变了的时候
   ```
3. 检查上游新加的 Feature Flag：依赖 Mozilla 服务的，加进 `TotusPolicy.disabledFeatures`。
   上游新加了在网页视图之外发请求的地方时，脚本测试里的 `scripts/totus/ci/request_sites.py` 会失败：看过以后记进 `scripts/totus/ci/request-sites.txt`。替用户发的请求要改成经过 `TotusNetwork`（`prepare(_:route:)` 或 `totusDataTask`），会话从 `TotusProfileRoutes.configure` 或 `TotusSessionSlot` 拿（按配置文件分开），依赖 Mozilla 服务的在源头关掉，并写明关在哪里。
4. 推送后看 CI：单元测试、App 包里的品牌扫描和抓包检查都要通过。某个上游测试失败、又看不出和 Totus 的改动有关时，手动运行 `totus-baseline.yml`，在未修改的上游代码上跑同一个测试对比（默认和 CI 一样做 ad-hoc 签名）。有的上游测试单独跑能过、整套一起跑才失败（受前面测试留下的状态影响），单独跑通过时再用 `tests: all` 跑一次整套。
5. 把 `totus-ci.yml` 的 `UPSTREAM_BASE` 和 `totus-baseline.yml` 默认的 `ref` 改成合并进来的上游提交。
6. 重新核对测试名单，每次同步上游后都要做，免得名单越积越长，把 Totus 自己的问题盖住。改了 `UPSTREAM_BASE` 以后，名单里每一条都还记着旧的基线提交，CI 的 “Check the test lists against the upstream base” 一步（`test_lists.py check --base`）会失败，直到每一条都在新基线上核对过：
   - 在新的上游基线上运行 `totus-baseline.yml`，`tests` 填 `python3 scripts/totus/ci/test_lists.py names` 的输出，`ref` 填合并进来的上游提交。
   - `known-test-failures.txt`：上游已经通过的条目删掉。
   - `upstream-flaky-tests.txt`：一次通过不能说明稳定，`iterations` 填 25 再跑一次。上游已经稳定通过的条目移出名单；之后它在 Totus CI 里再不稳定，就按 Totus 自己的问题查。
   - 留下的条目更新基线提交、对照运行链接和日期。
   - 再看一遍 `PLAN.md` 的“已知问题”里写明同步上游时再看的条目。
7. 发版前运行 “Totus update block lists” 工作流更新拦截列表（合并时 Disconnect 列表的冲突取了上游版本）。

### 测试名单

三份名单都在 `scripts/totus/ci/`，格式由 `test_lists.py check` 检查（脚本测试里也会跑）；CI 还用 `--base "$UPSTREAM_BASE"` 检查前两份的每一条都是在当前上游基线上核对的：

- `known-test-failures.txt`：在未修改的上游代码上每次对照运行都失败的测试。照常运行和列出，不让 CI 失败；CI 会提示这次没有失败的条目。
- `upstream-flaky-tests.txt`：上游也偶发失败的测试（“上游偶发”）。照常运行，失败只给警告。
- `fixed-flaky-tests.txt`：因为 Totus 的问题而不稳定、已经修好的测试，附修复提交；之前的偶发记录不再计数。

前两份的每一条写明测试名、上游基线提交、对照运行的链接、核对日期和原因。只有对照运行在上游代码上同样失败的测试才能加进去。

CI 里“重跑后通过”有两种：整套运行时 xcodebuild 自动重试一次后通过的，以及名单外的新失败（不超过 5 个）单独再跑一次通过的。两种都写进运行摘要，并给出 “Flaky test” 警告（名单里的测试是 “Upstream flaky test”）。“Check flaky tests” 一步从前面运行的警告里统计最近 10 次运行（只算跑到了单元测试的运行）：名单外的测试被警告 3 次及以上，这一步失败，直到做了上游对照运行——上游也不稳定，就移进 `upstream-flaky-tests.txt`；上游稳定通过，就当作 Totus 的 bug 修好，并把修复提交写进 `fixed-flaky-tests.txt`。Totus 自己的测试（类名以 Totus 开头的，以及 Totus 在上游测试类里用 `#if TOTUS` 加的测试）没有这个余地：这次运行里只要重跑后才通过，这一步就失败，要在当前里程碑查清原因。里程碑汇报列出这期间所有重跑后通过的测试和次数。

单元测试本来就是串行的（`UnitTest.xctestplan` 没有打开并行，日志里也没有克隆的模拟器），CI 现在显式加了 `-parallel-testing-enabled NO`，防止上游改测试计划后变成并行。

## 1. 脚本生成的改动

| 脚本 | 改动的文件 | 改动内容 |
| --- | --- | --- |
| `scripts/totus/patch_xcodeproj.py` | `firefox-ios/Client.xcodeproj/project.pbxproj` | 只嵌入 ShareTo 扩展；签名设置交给 `Totus.xcconfig`；最低系统 iOS 18.4；ShareTo 加 `TOTUS` 开关和 Totus entitlements；只用 `TotusAppIcon`，排除上游图标；把 `Client/Totus/Sources`、`Client/Totus/Resources`、`Client/Totus/BlockLists`、`ClientTests/Totus` 和 `XCUITests/Totus` 加成同步文件夹；发布配置（Firefox）不再把 UI 测试用的网页（`test-fixtures`，含 Mozilla 网站的存档）复制进 App |
| `scripts/totus/patch_plists.py` | `firefox-ios/Client/Info.plist`、`firefox-ios/Extensions/ShareTo/Info.plist` | 删除广告归因（SKAdNetwork、归因端点）、远程推送后台模式、对 Focus/Klar 的查询和 Mozilla 字样；版本号改用 `TOTUS_VERSION`、构建号 `TOTUS_BUILD_NUMBER`，App 的 Info.plist 另存上游版本 `TotusUpstreamVersion` |
| `scripts/totus/rebrand_strings.py` | 所有 `.strings`、`.stringsdict`，`firefox-ios/Shared/Strings.swift` | 把可见文字里的 Firefox、Mozilla（含各语言音译）换成 Totus，只改值不改键（键带不带引号、值是否跨行都处理）；网址里的品牌名不动 |
| `scripts/totus/brand_assets.py` | 带狐狸或 Firefox 字样的图片、引导视频 | 换成占位的 Totus 图形，文件名和尺寸不变，见 `docs/totus/BRANDING.md` |
| `scripts/totus/mirror_rust_components.py` | `MozillaRustComponents/Package.swift` | Rust 组件包的下载地址改成本仓库 Release 的镜像，checksum 不变 |
| `scripts/totus/sync-upstream.sh`、`scripts/totus/upstream_removed.py` | `scripts/totus/upstream-removed.txt` 列出的文件 | 合并时上游改了这些文件（修改/删除冲突）就再次删除，上游加回来的也删掉；上游的工作流只保留 `totus-*.yml` |
| `scripts/totus/sync-upstream.sh`、`scripts/totus/upstream_removed.py` | `scripts/totus/upstream-regenerated.txt` 列出的文件（Disconnect 列表） | 合并冲突时取上游的版本，发版前再用 `update_block_lists.py` 重新下载 |
| `scripts/totus/update_block_lists.py` | `attachments/tracking-protection-lists-ios/disconnect-block-*.json` | 从远程设置下载最新的列表，校验 SHA-256 后覆盖；EasyList 列表写到 Totus 自己的 `Client/Totus/BlockLists/EasyList`，不碰上游的 `ad-block.json` |

## 2. 带 `TOTUS` 编译开关的改动

### 构建设置

| 文件 | 改动 |
| --- | --- |
| `BrowserKit/Package.swift` | 所有 BrowserKit target 定义 `TOTUS` |
| `firefox-ios/Client/Configuration/Fennec.xcconfig`、`Firefox.xcconfig` | 末尾 `#include "Totus.xcconfig"`（新文件，定义 ID、名称、URL scheme、entitlements、清空 Sentry/Nimbus/LiteLLM/壁纸地址、`-DTOTUS`） |

### 遥测、崩溃上报和实验（D1）

| 文件 | 改动 |
| --- | --- |
| `BrowserKit/Sources/Common/Logger/Wrapper/SentryWrapper.swift` | 没有 DSN，不启动 Sentry |
| `firefox-ios/Client/Telemetry/GleanWrapper.swift` | 设置里的数据收集开关不再调用 Glean：Glean 启动时收集就是关的，开关打不开它，也不会有排队的开关调用在 Glean 重新启动后才生效 |
| `firefox-ios/Client/Telemetry/GleanUsageReporting.swift` | 不发送使用情况 ping |
| `firefox-ios/Client/Telemetry/TelemetryWrapper.swift` | Glean 从第一次启动起上传关闭，上报地址 `https://telemetry.invalid`，ping 交给丢弃数据的 `TotusDiscardingPingUploader`，UI 测试启动方式也一样；退出类 ping 和每日使用 ping 关闭；“发送使用数据”等设置读到的都是关闭；进入后台时不探测 Focus、Klar 是否安装 |
| `firefox-ios/Client/Experiments/Experiments.swift` | 使用 `NimbusDisabled`（只用本地默认值），功能里的文字在和 Nimbus 相同的字符串包里查找（否则引导页显示表名和键名）；引导页条件交给 `TotusMessagingHelper` |
| `firefox-ios/Client/Nimbus/NimbusFeatureFlagLayer.swift` | `TotusPolicy.disabledFeatures` 里的功能总是关闭，调试开关也打不开 |
| `firefox-ios/Client/FeatureFlags/UserFeaturePreferenceManager.swift` | 同上，用户设置也打不开 |
| `firefox-ios/Client/Application/AppDelegate.swift` | 不初始化 Viaduct（Rust 组件的网络层）；不注册后台同步、Suggest 导入和 MetricKit 上报；不记录转化事件；回到前台时不拉取账号命令、推送订阅、首页故事、壁纸元数据和 Suggest 数据 |

### Mozilla 服务（D7）

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Application/AppDelegate+PushNotifications.swift` | 不注册远程推送 |
| `firefox-ios/Client/Application/RemoteSettings/Application Services/ASRemoteSettingsCollection.swift` | 不给任何远程设置集合创建客户端，只读 App 里的内置数据 |
| `firefox-ios/Providers/Profile.swift` | 不创建远程设置同步；远程设置上下文的版本用上游版本 |
| `firefox-ios/Providers/Merino/MerinoProvider.swift` | 首页故事直接返回错误，不发请求 |
| `firefox-ios/Providers/TopSitesProvider.swift` | 首页没有预设的快捷方式（D49）：`defaultTopSites` 返回空，不用 `Storage/DefaultSuggestedSites.swift` 里按语言预设的网站 |
| `firefox-ios/Client/Frontend/Home/Homepage/TopSites/DataManagement/GoogleTopSiteManager.swift` | 首页的 Google 图标打开 `https://www.google.com/webhp`，不带 Mozilla 和 Google 合作用的 `client`、`channel` 参数；判断是不是这个图标时也认这个地址 |
| `firefox-ios/Client/Frontend/PasswordManagement/BreachAlertsClient.swift` | 不查询数据泄露 |
| `firefox-ios/Client/Frontend/Share/ShareManager.swift` | 分享菜单不提供“发送到设备”（需要 Mozilla 账号） |
| `firefox-ios/Client/Frontend/Browser/SearchEngines/SearchEnginesManager.swift` | 用 `TotusSearchEngineProvider` 的内置引擎（Google、Bing、DuckDuckGo、百度） |
| `firefox-ios/Storage/RustKeychain.swift` | 使用默认钥匙串访问组，不依赖 Mozilla 的开发者团队 ID |
| `firefox-ios/Client/Coordinators/BaseCoordinator.swift` | 链接、二维码和快捷方式打开的路由先经过 `TotusPolicy.allows`：Mozilla 账号的登录链接、配对二维码和账号设置页不处理 |

### 广告拦截（D4）

广告拦截的列表在上游只能从远程设置获取。Totus 把 EasyList 列表随 App 打包（`Client/Totus/BlockLists/EasyList`，协议文件放在旁边），读取和启动时编译的代码在 `Client/Totus/Sources/TotusBundledAdBlockerList.swift` 和 `ContentBlocker+TotusAdBlocker.swift`。`TotusPolicy.disabledFeatures` 不再包含 `adBlocker`、`adBlockerBadge`。

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/ContentBlocker/ContentBlocker.swift` | 广告拦截列表改由 `TotusBundledAdBlockerListFetcher` 从 App 包里读取；启动清理完规则库后调用 `totusSetupDidComplete()`，广告拦截打开时编译这一版的列表 |
| `firefox-ios/Client/Application/AppLaunchUtil.swift` | 启动时把“广告拦截是否打开”（功能开关和用户设置）交给 `ContentBlocker` |

### 界面入口

| 文件 | 改动 |
| --- | --- |
| `BrowserKit/Sources/Shared/AppName.swift` | 名称返回 Totus |
| `firefox-ios/Client/Frontend/Settings/Main/AppSettingsTableViewController.swift` | 去掉“设为默认浏览器”（D16）、账号、通知（只管 Mozilla 的推广通知，Totus 不发）、隐私政策和 App 图标设置；连点 5 次版本号也不出现上游的调试菜单（里面有强制同步远程设置、换远程设置服务器、按输入的地址加载实验等，会连 Mozilla 服务或绕过 App 的请求设置）；支持分区只留介绍页和帮助页（反馈和数据共享走 Mozilla 服务）；设备上没有可用的 AI 功能时不显示“AI 控制”（`AIControlsModel.hasAvailableFeatures`，在 `Totus/Sources/AIControlsModel+Totus.swift`） |
| `firefox-ios/Client/Frontend/Settings/HomepageSettings/HomePageSettingViewController.swift` | 不显示首页故事开关 |
| `firefox-ios/Client/Frontend/Settings/HomepageSettings/TopSitesSettings/TopSitesSettingsViewController.swift` | 不显示赞助快捷方式开关 |
| `firefox-ios/Client/Frontend/Settings/SearchSettingsTableViewController.swift` | 地址栏建议不显示“搜索同步的标签页”开关 |
| `firefox-ios/Client/Frontend/Library/Bookmarks/BookmarksFolderEmptyStateView.swift` | 还没有书签时不显示“登录同步服务”按钮，说明文字不提同步 |
| `firefox-ios/Client/Frontend/Browser/MainMenu/MainMenuConfigurationUtility.swift` | 主菜单去掉登录入口 |
| `firefox-ios/Client/Frontend/Browser/MainMenu/Views/MainMenuViewController.swift` | 首页的主菜单不显示“设为默认浏览器”横幅（D16） |
| `firefox-ios/Client/Nimbus/OnboardingFeatureLayer/NimbusOnboardingKitFeatureLayer.swift` | 引导页去掉同步登录卡片和“设为默认浏览器”卡片（没有 `web-browser` 权限，D16） |
| `firefox-ios/Client/Frontend/Browser/Tabs/State/TabTrayPanelType.swift`、`TabTrayState.swift` | 请求同步标签面板时打开普通标签面板 |
| `firefox-ios/Client/Frontend/Browser/Tabs/Views/TabTrayViewController.swift` | 标签托盘不显示同步标签分段 |
| `firefox-ios/Client/Coordinators/TabTray/TabTrayCoordinator.swift` | 不创建同步标签面板 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | `totus://` 链接按 App 自己的 scheme 处理；移动版 UA 交给 WebKit 生成，桌面版用 Safari 请求桌面版网站时的字符串；新增带 `preferences` 的导航决定方法，按 Safari 的做法切换内容模式 |
| `firefox-ios/Extensions/ShareTo/ShareViewController.swift`、`UXConstants.swift` | 分享扩展用 `totus://` 打开 App；不显示“发送到设备”（要登录 Mozilla 账号），对话框的高度和行数相应减少 |
| `firefox-ios/Client/Coordinators/Browser/BrowserCoordinator.swift` | 调试菜单的“打开测试标签页”用 example.com |

### 版本号、帮助链接和 User-Agent

新的 BrowserKit 文件：`Common/Utilities/TotusAppInfo.swift`（上游基线版本）、`Common/Utilities/TotusNetwork.swift`（App 自己发请求时用的 UA，见下一小节）、`Common/Utilities/TotusUserAgent.swift`（Safari 的 UA 片段）、`Shared/TotusSupportUtils.swift`（帮助页链接）、`Shared/TotusUserAgentCache.swift`（WebKit 生成的 UA 缓存）。

| 文件 | 改动 |
| --- | --- |
| `BrowserKit/Sources/Shared/SupportUtils.swift` | 整个文件放进 `#if !TOTUS`，由 `TotusSupportUtils.swift` 取代：所有链接指向 `docs/help.md` |
| `firefox-ios/Client/Application/AppLaunchUtil.swift` | 升级判断和记录的版本用 `AppInfo.upstreamVersion`；启动时把 `TotusUserAgentIdentity`（读取并缓存 WebKit 生成的 UA）交给 `TotusNetwork.shared`，读到以后更新搜索建议用的 UA（广告拦截的改动见上一节） |
| `firefox-ios/Client/Application/UnitTestAppDelegate.swift` | 单元测试的宿主 App 给 `TotusNetwork.shared` 一个立刻回答的来源（`UserAgent.mobileUserAgent()`），上游请求类的测试不用等 WebKit；真正的读取由 `TotusUserAgentTests` 测 |
| `firefox-ios/Client/Experiments/RecordedNimbusContext.swift` | Nimbus 上下文的 `appVersion` 用上游版本 |
| `firefox-ios/Client/Application/RemoteSettings/Application Services/ASSearchEngineSelector.swift` | 搜索引擎配置的版本用上游版本 |
| `firefox-ios/Client/Frontend/Settings/Main/About/VersionSetting.swift` | 关于页显示 Totus 的版本、构建号和上游版本 |
| `BrowserKit/Sources/Shared/UserAgent.swift` | 所有 UA，包括同步、账号和 Wayback 用的客户端 UA，都是 Safari 的：移动版取 WebKit 生成的缓存，桌面版和 Safari 请求桌面版网站时的一样；没有按域名的例外。缓存为空时同步的 `mobileUserAgent()` 返回按上游模板拼的 UA，但没有请求会带着它发出去（见下一小节） |
| `BrowserKit/Sources/WebEngine/WKWebview/DefaultWKEngineConfigurationProvider.swift` | 网页视图的 `applicationNameForUserAgent` 设为 Mobile Safari 的结尾 |

### 开发者工具（M2）

新代码在 `firefox-ios/Client/Totus/Sources/DevTools/`，Eruda 和它的加载脚本在 `Client/Totus/Resources/DevTools/`（`scripts/totus/update_eruda.py` 更新）。

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Application/AppDelegate.swift` | 启动时把默认配置文件的 prefs 交给 `TotusDevTools` 和 `TotusFingerprint`（开发者工具的设置和功能开关存在这里） |
| `firefox-ios/Client/Frontend/TabContentsScripts/UserScriptManager.swift` | 重新注入用户脚本的最后，配置文件用指纹时加上指纹脚本（功能开关打开时），按设置给这个网页视图加上启动 Eruda 的脚本 |
| `firefox-ios/Client/TabManagement/Tab.swift` | 网页视图只在“允许网页检查器”打开时 `isInspectable`（上游总是打开）；新建网页视图和 `loadRequest` 之前先设好 UA（`Tab+TotusUserAgent.swift`），否则第一个请求的 UA 头和网页里的不一致 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | 记录主文档的响应（状态码和响应头），CSP 要求违规报告的网页在文档开始前把 Eruda 的用户脚本拿掉（重新注入这个标签页的用户脚本）；页面加载完把响应交给 Eruda 的 Totus 面板 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+KeyCommands.swift` | 加上 ⌘⌥I；为此 `let commands` 改为 `var commands`（这一处不在编译开关里，只有注释） |
| `firefox-ios/Client/Frontend/Browser/MainMenu/Redux/MenuNavigationDestination.swift` | 新的导航目标 `totusDeveloperTools`（不加进 `allCasesForTests`） |
| `firefox-ios/Client/Frontend/Browser/MainMenu/Redux/MainMenuMiddleware.swift` | 这个目标不记遥测 |
| `firefox-ios/Client/Frontend/Browser/MainMenu/MainMenuCoordinator.swift` | 这个目标交给导航处理者（`BrowserCoordinator` 实现 `TotusDevToolsNavigating`） |
| `firefox-ios/Client/Frontend/Browser/MainMenu/MainMenuConfigurationUtility.swift` | 网页上的主菜单在“桌面版网站”后面加“开发者工具” |
| `firefox-ios/Client/Frontend/Settings/Main/AppSettingsTableViewController.swift` | 隐私分区后面加“开发者工具”分区 |

### App 在网页视图之外发的请求

这些请求以前各自设 UA（有的是写死的 Mac Safari 16，有的是 CFNetwork 默认值），现在都经过 `TotusNetwork`：它从 `TotusUserAgentIdentity` 拿 WebKit 生成的 UA，还没读到时等着，读不到就报错，请求不发出去，所以不会有请求带着临时 UA 发出去。替某个标签页发的请求（下载、文档、Wallet 卡券、长按图片、证书、开发者工具的原始 HTML）用这个标签页网页视图的 UA：有 `customUserAgent`（桌面版）就用它，否则用 WebKit 的移动版；不属于任何标签页的请求（搜索建议、热门搜索、网站图标）用新标签页的默认模式，iPad 上是桌面版，iPhone 上是移动版（`TotusRequestUserAgent`）。M3 起这些请求按配置文件隔离会话，见下一小节。完整的清单（包括已关闭和只读本地文件的）在 `scripts/totus/ci/request-sites.txt`，CI 用 `request_sites.py` 核对。

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Frontend/Browser/SearchSuggestClient.swift` | 搜索建议先准备请求再发送；取消时连准备中的任务一起取消 |
| `firefox-ios/Client/Frontend/Browser/SearchEngines/TrendingSearchClient.swift` | 热门搜索的请求带上 UA |
| `BrowserKit/Sources/SiteImageView/FaviconURLProcessing/URLFetcher/HTMLDataRequest.swift` | 读网站 HTML（找图标和头图）用学到的 UA，不再用写死的 Mac Safari 16 |
| `BrowserKit/Sources/SiteImageView/ImageProcessing/SiteImageFetcher/DefaultSiteImageDownloader.swift` | 下载图标和头图前先拿到 UA，交给 Kingfisher |
| `BrowserKit/Sources/SiteImageView/ImageProcessing/HeroImageFetcher/HeroImageFetcher.swift` | 总是自己读 meta 标签找头图，不用 `LPMetadataProvider`（它自己发请求，App 无法控制 UA） |
| `firefox-ios/Client/Frontend/Browser/DownloadHelper/Download.swift`、`DownloadHelper.swift` | 下载开始前先拿到发起下载的网页视图的 UA，拿不到就按下载失败处理 |
| `firefox-ios/Client/TabManagement/Document/TemporaryDocument.swift` | 打开链接里的文档（PDF 等）时带上所在标签页的 UA |
| `firefox-ios/Client/Frontend/Browser/OpenInHelper/OpenPassBookHelper.swift` | 下载 Wallet 卡券时带上网页视图的 UA |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift`、`Actions/WebContextMenuActionsProvider.swift` | 长按图片保存、分享、复制时用 `totusDataTask`，带上标签页的 UA |
| `firefox-ios/Client/GeneralizedImageFetcher.swift` | 标签托盘的网站图标用 `totusDataTask` |
| `firefox-ios/Client/Frontend/TrackingProtection/CertificatesHelpers/CertificatesFetcher.swift`、`TrackingProtectionViewController.swift` | 连接详情页取证书的请求带上选中标签页的 UA（上游用 CFNetwork 的默认 UA） |
| `firefox-ios/Client/Frontend/Settings/SettingsContentViewController.swift` | 设置里打开的网页不设 `customUserAgent`，让 WebKit 生成和网页视图一样的移动版 UA |

### M3：配置文件

新代码在 `firefox-ios/Client/Totus/Sources/Profiles/`；BrowserKit 里新增 `Common/Utilities/TotusProfileRoutes.swift`（配置文件的可用状态、`TotusRoute` 和 `TotusSessionSlot`）。

每个非默认配置文件有自己的历史库 `totus/<配置文件 ID>/places.db`（`TotusProfilePlaces`，App 进后台时关闭，删除配置文件时先关再删）；默认配置文件用原来的 `places.db`。书签、固定的常用网站和阅读列表按配置文件设置（D28）：非默认配置文件默认用自己 `places.db` 里的书签和自己目录下的 `browser.db`（固定网站）、`ReadingList.db`，设为共用时用默认配置文件的（`TotusProfileLibraries`、`TotusProfileLibraryStores`）。

每个配置文件有自己的网站数据：默认配置文件用 `WKWebsiteDataStore.default()`（原来的数据），其他配置文件用 `WKWebsiteDataStore(forIdentifier:)`，无痕标签用各配置文件自己的非持久存储。网页视图和 App 发出的请求使用系统网络设置。配置文件不可用时，`TotusProfileRoutes` 和 `TotusWebsiteDataStores` 阻止联网。旧列表中的代理设置在迁移到第 3 版时移除，原先使用代理的配置文件关闭 WebRTC。只有用户确认后才允许这些列表联网。

| 文件 | 改动 |
| --- | --- |
| `BrowserKit/Sources/TabDataStore/TabData.swift` | 新增 `profileID`（可选，空就是默认配置文件；没有这个字段的旧数据照常读出） |
| `firefox-ios/Client/TabManagement/Tab.swift` | 新增 `profileID`；打开链接里的文档时把它交给 `TemporaryDocument` |
| `firefox-ios/Client/TabManagement/TabManagerImplementation.swift` | 新标签页属于打开它的标签页的配置文件，否则属于窗口的当前配置文件；弹出窗口属于打开者的配置文件；保存和恢复标签页时带上 `profileID`；选中标签页时把它的配置文件设为窗口的当前配置文件；网页视图用标签页所属配置文件的配置；实现 `TotusProfileTabHosting`（网页设置改动前关掉这个配置文件的网页视图、改完恢复选中的标签页（停在配置文件列表拦截页的标签页改回原网址，恢复后选中的标签页如果停在拦截页就直接打开原网页）、删除配置文件时关掉它的标签页、清除一个配置文件的全部历史时只重置它的标签页的前进后退记录） |
| `firefox-ios/Client/TabManagement/TabConfigurationProvider.swift` | 新增 `configuration(for:)`，按标签页的配置文件和无痕与否选网站数据存储；标签页拿到的是共用配置的副本，带上这个配置文件自己的偏好设置（`TotusWebPreferences`：“欺诈网站警告”、WebRTC），共用配置的偏好设置不动；开着指纹功能、设了时区的配置文件再换成这个时区的 WebKit 进程池（`TotusTimeZonePools`，M4）；`updateAllowsPopups` 同时改各配置文件的偏好设置；结束无痕浏览时一起丢掉各配置文件的无痕存储 |
| `BrowserKit/Sources/Common/Utilities/VPNProxySessionProvider.swift` | 上游 VPN 的会话和 `withVPNProxy()` 改用连不上的代理（Totus 不用上游 VPN，留下的调用方一律不直连） |
| `firefox-ios/Client/Application/AppLaunchUtil.swift` | 恢复标签页和发请求之前读出配置文件列表，只启用已就绪的配置文件；把“最近关闭的标签页”交给 `TotusProfileManager`，删除配置文件时一起删掉它的记录 |
| `firefox-ios/Client/Application/UnitTestAppDelegate.swift` | 单元测试的宿主 App 只用默认配置文件（列表不读写文件） |
| `firefox-ios/Client/Frontend/Browser/SearchSuggestClient.swift`、`SearchEngines/TrendingSearchClient.swift` | 会话从 `TotusSessionSlot` 拿，用前台标签页的配置文件 |
| `BrowserKit/Sources/SiteImageView/FaviconURLProcessing/URLFetcher/HTMLDataRequest.swift`、`ImageProcessing/SiteImageFetcher/DefaultSiteImageDownloader.swift` | 用图片所属配置文件（`SiteImageScope`）的会话，配置文件不可用时不发 |
| `firefox-ios/Client/TabManagement/Document/TemporaryDocument.swift` | 会话由 `TotusTabRequests` 按文档所在标签页准备（Cookie 和写回、缓存、UA，D21） |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | 文档、PDF、Wallet 卡券、下载和长按菜单都带上标签页（`TotusTabRequestContext`）；PDF 不再手动加 Cookie 头，会话自己带标签页的 Cookie（D21） |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+DownloadQueueDelegate.swift` | 下载完的卡券不再联网，交给一个不属于任何配置文件的辅助类 |
| `firefox-ios/Client/Frontend/Browser/OpenInHelper/OpenPassBookHelper.swift` | 用 `TotusTabRequests` 按网页视图取卡券，不再单独复制 Cookie（D21） |
| `firefox-ios/Client/Frontend/Browser/DownloadHelper/DownloadHelper.swift`、`Download.swift` | 下载的会话由 `TotusTabRequests` 按发起下载的标签页准备，配置文件不明时不联网；完成或暂停时把服务器设的 Cookie 写回标签页（D21） |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift`、`Actions/WebContextMenuActionsProvider.swift` | 长按图片保存、分享、复制用 `TotusTabRequests`，带网页所在网站的 Cookie（D21） |
| `firefox-ios/Client/GeneralizedImageFetcher.swift` | 什么都不取，直接回 nil（只用于 Totus 里不会出现的账号头像和账号菜单图标，D20） |
| `firefox-ios/Client/Frontend/TrackingProtection/CertificatesHelpers/CertificatesFetcher.swift`、`TrackingProtectionViewController.swift` | 由 `TotusTabRequests` 按选中标签页准备会话；没有标签页时禁止请求（D21） |
| `firefox-ios/Client/Frontend/Settings/Main/AppSettingsTableViewController.swift` | “开发者工具”前面加“配置文件”分区（功能开关 `profiles` 关掉时不显示） |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift` | 访问记录写进标签页所属配置文件的历史（`TotusProfileVisitRecorder`）；搜索框的最近搜索用前台配置文件的历史 |
| `firefox-ios/Client/Frontend/Browser/Toolbars/Redux/ToolbarMiddleware.swift` | 最近搜索用前台配置文件的历史 |
| `firefox-ios/Client/Frontend/Browser/SearchLoader.swift` | 地址栏的历史建议用前台配置文件的历史，书签建议用它用的书签库（D28） |
| `firefox-ios/Client/Frontend/Library/HistoryPanel/HistoryPanelViewModel.swift`、`HistoryPanel.swift` | 历史面板的列表、搜索、删除和“最近关闭的标签页”入口用面板所在窗口的配置文件 |
| `firefox-ios/Client/Utils/HistoryDeletionUtility.swift`、`Frontend/Library/ClearHistorySheetProvider.swift` | 历史面板里“清除最近历史”只清面板所在窗口的配置文件的历史、网站数据和最近关闭的标签页；“全部”只重置这个配置文件的标签页的前进后退记录 |
| `firefox-ios/Storage/RecentlyClosedTabs.swift` | `ClosedTab` 多存一个 `profileID`（默认配置文件不写；没有这个字段的旧记录算默认配置文件）；每个配置文件各留最近 10 个，新增按配置文件读取、弹出、清除和按时间删除的方法 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift`、`Extensions/BrowserViewController+KeyCommands.swift`、`Frontend/Library/RecentlyClosedTabsPanel/RecentlyClosedTabsPanel.swift` | 关掉的标签页带着它的配置文件记下来；“最近关闭的标签页”只列窗口当前配置文件的记录，重新打开时回到那个配置文件；⌘⇧T 重开选中标签页所在配置文件最近关掉的一个 |
| `firefox-ios/Client/Frontend/Settings/ClearPrivateDataTableViewController.swift` | 顶部加清除范围（`TotusDataScopeHeaderView`，默认窗口的配置文件，可选“所有配置文件”）；所有配置文件共用的项目只在“所有配置文件”时显示；清除时每一项对范围内的每个配置文件各做一次（`TotusScopedClearables`）；确认框列出要清除的配置文件；进入“网站数据”时带上所选配置文件 |
| `firefox-ios/Client/Frontend/Settings/Clearables.swift` | `HistoryClearable` 可以指定配置文件（历史、最近关闭的标签页、历史元数据、只重置这个配置文件的标签页的前进后退记录）；`CacheClearable` 和另外两个网站数据清除项一样可以指定网站数据存储 |
| `firefox-ios/Client/Frontend/Settings/WebsiteDataManagement/WebsiteDataManagementViewController.swift`、`WebsiteDataManagementViewModel.swift` | 顶部选配置文件，列出和删除所选配置文件的网站数据，默认窗口的配置文件 |
| `firefox-ios/Client/Frontend/TrackingProtection/TrackigProtectionRedux/TrackingProtectionModel.swift` | “清除 Cookie 和网站数据”清当前标签页所属配置文件的存储（无痕标签清它的无痕存储） |
| `firefox-ios/Client/Frontend/Home/Homepage/TopSites/DataManagement/TopSiteHistoryManager.swift`、`TopSitesManager.swift` | 常用网站来自前台配置文件的历史，从常用网站里移除时删它的访问记录 |
| `BrowserKit/Sources/Redux/Store.swift` | 运行中间件时把动作所属的窗口放进 `TotusWindowContext`，中间件读到的“正在用的配置文件”是这个窗口的 |
| `firefox-ios/Client/Application/SceneDelegate.swift`、`Coordinators/Browser/BrowserCoordinator.swift` | 窗口切到前台时它的配置文件成为正在用的配置文件；关窗口时清掉它的记录 |
| `firefox-ios/Client/Frontend/Browser/Search/SearchViewModel.swift`、`SearchSuggestClient.swift`、`SearchEngines/TrendingSearchClient.swift`、`SearchLoader.swift`、`BrowserViewController/Views/BrowserViewController.swift` | 搜索建议、热门搜索、最近搜索和地址栏的历史建议用搜索所在窗口的配置文件 |
| `firefox-ios/Client/Frontend/Settings/SettingsContentViewController.swift`、`Onboarding/Views/PrivacyPolicyViewController.swift`、`Browser/TermsOfUse/View/TermsOfUseLinkViewController.swift` | 标签页外的网页用临时存储，按窗口配置文件的状态决定是否联网（`TotusAuxiliaryWebView`） |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | 功能开关 `calendarFiles` 打开时（默认），日历文件改由 Totus 自己处理（`totusOfferCalendar`，D19），不再走后面的 Safari 视图 |
| `firefox-ios/Client/Frontend/Browser/Tabs/Middleware/TabManagerMiddleware.swift`、`Tabs/Models/TabModel.swift` | 标签页列表只列窗口当前配置文件的标签页，选“全部”时列出所有配置文件的并带上配置文件（`TabModel.totusProfileMark`）；数量、关闭最后一个、拖动排序（换算成全局位置）、关闭全部都按列出的标签页算；点开别的配置文件的标签页后通知浏览器提示已切换；新增 `TotusTabPanelActionType.profileChoiceChanged` 刷新列表 |
| `firefox-ios/Client/Frontend/Browser/Tabs/Views/TabDisplayPanelViewController.swift`、`TabCell.swift`、`ExperimentTabCell.swift` | 列表顶部加配置文件菜单（`TotusTabTrayProfileHeader`，只有一个配置文件时不显示）；“全部”时标签页角上显示配置文件的颜色和名字，读屏也读出配置文件 |
| `firefox-ios/Client/TabManagement/TabManagerImplementation.swift` | 关掉选中的标签页后选同一个配置文件的标签页，这个配置文件没有标签页了就在它里面新开一个；“关闭较早的标签页”和关闭全部（`TotusTabTrayHosting`）只关标签页列表列出的 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift`、`Extensions/BrowserViewController+KeyCommands.swift`、`Browser/Toolbars/TabSwipeGestureHandler.swift`、`Toolbars/AddressToolbarContainer.swift`、`Browser/TopTabDisplayManager.swift` | 工具栏的标签数、地址栏左右滑动、切换标签的快捷键和 iPad 顶部标签栏只用窗口当前配置文件的标签页；选中的标签页换了配置文件时刷新顶部标签栏；显示“已切换到配置文件”的提示 |
| `BrowserKit/Sources/SiteImageView/` 下的 `SiteImageModel.swift`、`FaviconImageViewModel.swift`、`HeroImageViewModel.swift`、`FaviconImageView.swift`、`HeroImageView.swift`、`SiteImageHandler.swift`、`FaviconURLProcessing/FaviconURLHandler.swift`、`ImageProcessing/ImageHandler.swift`、`ImageProcessing/HeroImageFetcher/HeroImageFetcher.swift`、`ImageProcessing/SiteImageCache/DefaultImageCache.swift` | 图片带上所属的配置文件和是否无痕（`totusScope`），换了配置文件就重新取；缓存和图标地址按配置文件分开（`TotusSiteImageStores`），没有配置文件时不联网；`DefaultImageCache` 读自己的缓存而不是 Kingfisher 的默认缓存（D20） |
| `BrowserKit/Sources/MenuKit/MenuSiteProtectionsHeader.swift` | 网站图标带上选中标签页的配置文件 |
| 显示网站图片的界面：`TabCell.swift`、`ExperimentTabCell.swift`、`TabTitleSupplementaryView.swift`、`TopTabCell.swift`、`TabWebViewPreview.swift`、`TabSwipeGestureHandler.swift`、`BackForwardTableViewCell.swift`、`BackForwardListViewController.swift`、`HistoryPanel.swift`、`RecentlyClosedTabsPanel.swift`、`BookmarksViewController.swift`、`EditBookmarkCell.swift`、`EditBookmarkViewController.swift`、`GroupedEditBookmarkViewController.swift`、`SearchViewModel.swift`、`SearchViewController.swift`、`PhotonActionSheet.swift`、`PhotonActionSheetViewModel.swift`、`PhotonActionSheetSiteHeaderView.swift`、`TrackingProtectionViewController.swift`、`MainMenuViewController.swift`、`HomepageHeroImageViewModel.swift`、`TopSiteCell.swift`、`JumpBackInCell.swift`、`BookmarksCell.swift`、`HomepageViewController.swift`、`CustomSearchViewController.swift`、`UserActivityHandler.swift`、`Tab.swift`、`TabModel.swift`、`TabManagerMiddleware.swift` | 传入图片所属的配置文件：标签页自己的、窗口的或选中标签页的（D20） |
| `firefox-ios/Client/Frontend/Settings/Clearables.swift`、`TabManagement/TabConfigurationProvider.swift` | 清除历史时只清这个配置文件的网站图片；结束无痕浏览时清掉无痕标签的图片 |
| `firefox-ios/Client/Frontend/Settings/Clearables.swift`、`TabManagement/TabConfigurationProvider.swift`、`TabManagement/Tab.swift`、`BrowserViewController+DownloadQueueDelegate.swift` | `CacheClearable` 带上配置文件，清缓存时一起清它替标签页发请求的缓存（`TotusRequestCaches`）；结束无痕浏览时清掉无痕标签的这些缓存；文档和卡券辅助类改用 `TotusTabRequestContext`（D21） |

书签、固定网站和阅读列表按配置文件（D28），书签和固定网站的图标只取访问过的网站的（D29）：

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Coordinators/Library/BookmarksCoordinator.swift`、`LibraryCoordinator.swift` | 书签面板和各个编辑页的读写、文件夹列表都用窗口的配置文件用的书签库（`TotusWindowBookmarks`，保存器和文件夹列表带上窗口） |
| `firefox-ios/Client/Frontend/Library/Bookmarks/Utitlity/BookmarksSaver.swift`、`FolderHierarchyFetcher.swift`、`GroupedFolderHierarchyFetcher.swift` | 新增 `totusWindow`，读写它的配置文件用的书签库；没有窗口时用正在用的配置文件的 |
| `firefox-ios/Client/Frontend/Library/Bookmarks/Legacy/BookmarksPanelViewModel.swift` | 固定、取消固定和“最近用过的文件夹”用窗口的配置文件用的库 |
| `firefox-ios/Client/Frontend/Library/Bookmarks/BookmarksViewController.swift` | 读窗口的书签库；有两个以上配置文件时顶部写明用的是哪一份（`TotusBookmarksLibraryBanner`）；书签图标只取访问过的网站的 |
| `firefox-ios/Client/Frontend/Library/Reader/ReaderPanel.swift`、`BrowserViewController/Extensions/BrowserViewController+ReaderMode.swift` | 阅读列表用窗口的配置文件用的 |
| `firefox-ios/Client/Frontend/Library/HistoryPanel/HistoryPanel.swift` | 历史面板里“固定到常用网站”固定到面板所在配置文件用的固定网站 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift`、`Extensions/BrowserViewController+WebViewDelegates.swift` | 加书签、删书签、编辑书签、书签提示、加入阅读列表和长按链接菜单的“已加书签”用窗口的配置文件用的库 |
| `firefox-ios/Client/Frontend/Browser/Tabs/Middleware/TabManagerMiddleware.swift` | 标签页菜单里的书签、固定和阅读列表状态及操作用动作所在窗口的配置文件用的库 |
| `firefox-ios/Client/Frontend/Home/Homepage/Bookmark/BookmarksMiddleware.swift`、`ContextMenu/ContextMenuState.swift` | 首页的书签区块和长按菜单用窗口的配置文件用的库 |
| `firefox-ios/Client/Frontend/Home/Homepage/TopSites/DataManagement/TopSiteHistoryManager.swift`、`TopSitesManager.swift`、`ShortcutsLibrary/ShortcutsLibraryViewController.swift`、`Home/Homepage/HomepageViewController.swift` | 固定的常用网站用配置文件用的（`TotusProfilePinnedSites`）；首页的常用网站、书签和常用网站库的图标只取访问过的网站的 |
| `firefox-ios/Client/Frontend/Library/Bookmarks/Edit Bookmark/EditBookmarkViewController.swift`、`GroupedEditBookmarkViewController.swift`、`Browser/Search/SearchViewController.swift`、`Widgets/PhotonActionSheet/PhotonActionSheet.swift`、`Home/Homepage/Bookmark/BookmarksCell.swift` | 编辑书签页、地址栏的书签建议和分享菜单顶部的图标只取访问过的网站的（`bookmarkImageScope`） |
| `firefox-ios/Storage/Rust/RustPlaces.swift` | 新增 `hasVisits(toHost:)`：历史里有没有这个主机的访问 |
| `BrowserKit/Sources/SiteImageView/Entities/SiteImageScope.swift` | 新增 `onlyVisitedHosts` 和 `forSitesNotVisited`；进行中请求的键分开这两种 |
| `BrowserKit/Sources/SiteImageView/ImageProcessing/SiteImageCache/TotusSiteImageStores.swift`（Totus 新文件） | `TotusVisitedHosts` 由 App 设置；这类图标先用缓存，缓存里没有时只在配置文件访问过同一主机后请求网站根地址；字母图不写进缓存；头图只用缓存 |
| `firefox-ios/Client/Application/AppLaunchUtil.swift` | 启动时把查历史的 `TotusProfileVisitedHosts` 交给网站图片的存储 |
| `firefox-ios/Client/Application/AppLaunchUtil.swift` | 启动 `TotusProfileListPrompter`：配置文件列表读不出来时提示，提供重试，列表损坏时还提供重置 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | 网页加载失败时（`didFailProvisionalNavigation` 和 `showErrorPage`），如果配置文件列表正拦着所有连接，改为显示 Totus 的说明页（`totusShowBlockedPage`） |
| `firefox-ios/Client/Frontend/InternalSchemeHandler/ErrorPageHelper.swift` | 错误域是 `TotusProfileList` 的错误页换成说明页的标题和说明；列表已经能读出来时，页面直接打开原来的网址 |
| `firefox-ios/Client/TabManagement/TabManagerImplementation.swift` | 新增 `totusTabProfileIDs()`：标签页里记着的配置文件，重置配置文件时一起清掉 |
| `firefox-ios/Client/Application/UnitTestAppDelegate.swift` | 单元测试宿主的列表存储补上 `profileIDsWithData()` 和 `moveListAside()` |

上游测试跟着改的：`Search/TrendingSearchClientTests.swift`、`TemporaryDocumentTests.swift`、`Utils/GeneralizedImageFetcherTests.swift` 在 `#if TOTUS` 里换成新的初始化方法；`TemporaryDocumentTests.swift` 和 `TrackingProtectionTests/CertificatesFetcherTests.swift` 在 `#if TOTUS` 里加了检查标签页 UA 的测试，D21 后改用 `TotusTabRequestContext`。

### M4：WebRTC 和隐私自检

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | 带 `WKWebpagePreferences` 的导航决定回调一开始，如果标签页的配置文件关闭了 WebRTC 而这版 WebKit 关不掉它，或者配置文件设了时区、而网页视图没拿到这个时区的进程池，就取消导航（内部页面和 `about:blank` 除外），主框架的导航弹窗说明原因（`TotusPageRefusal`） |
| `firefox-ios/Client/Application/WebServerUtil.swift` | 注册隐私自检页 `internal://local/totus/self-check`（`TotusSelfCheckHandler`） |

### M6：视频嗅探

新代码在 `firefox-ios/Client/Totus/Sources/MediaSniffer/`，网页上的悬浮按钮在 `Sources/PageButton/`，两个脚本在 `Client/Totus/Resources/Media/`。功能开关 `mediaSniffing` 默认打开（D45），可以在“设置 → 视频下载”里关掉（D48）；关着时不注入脚本，`TotusMediaSniffer` 什么都不记，悬浮按钮也不显示视频。悬浮按钮放在内容区（`contentContainer`）里网页的上面，主页、错误页盖在它上面，只在选中标签页的页面有视频或受保护时出现，点开是视频列表。扩展开关打开时，扩展商店的扩展详情页上也出现这个按钮，点开是“添加到 Totus”（见 M5）。

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Application/AppDelegate.swift` | 启动时把默认配置文件的 prefs 交给 `TotusMediaScripts`（功能开关存在这里） |
| `firefox-ios/Client/Frontend/TabContentsScripts/UserScriptManager.swift` | 重新注入用户脚本的最后，功能开关打开时加上嗅探的两个脚本（页面世界的 `TotusMediaPage.js` 和独立内容世界 `totusMedia` 里的 `TotusMediaCollector.js`） |
| `firefox-ios/Client/Frontend/Settings/Main/AppSettingsTableViewController.swift` | “扩展”分区后面加“视频下载”分区，里面是 `mediaSniffing` 的开关（`totusMediaSettings()`） |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift` | 新建网页视图时给标签页加上 `TotusMediaSniffer`（`totusAddMediaSniffer(to:)`），它的消息处理只在 `totusMedia` 内容世界里注册。网页上的悬浮按钮（D39）：加一个属性 `totusPageButton`；换选中的标签页、内容区换成网页或主页（`embedContent`、`frontEmbeddedContent`）、网址变了（`updateUIForReaderHomeStateForTab`，包括网页自己用 pushState 换地址）时更新按钮，换主题时给按钮换颜色 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | 主框架提交新页面时（`didCommit`）让 `TotusMediaSniffer` 清掉上一个页面的视频和受保护标记；导航响应（`navigationResponse`）的 MIME 类型说明框架的文档本身是视频、播放列表或清单时，交给 `TotusMediaSniffer`（主框架的等页面提交后再加入） |

### M7：视频下载

新代码在 `firefox-ios/Client/Totus/Sources/Media/`。下载任务一次只跑一个，只在 App 在前台时跑；无痕标签页的任务不写进任务列表。

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Application/AppLaunchUtil.swift` | 启动 `TotusMediaDownloads`：配置文件列表读出来以后读任务列表，接着跑没跑完的任务；进入后台时停下，回到前台再接着跑 |
| `firefox-ios/Client/TabManagement/TabConfigurationProvider.swift` | 结束无痕浏览时删掉无痕标签页的下载任务和它们下载的分片 |
| `firefox-ios/Client/Frontend/Library/Downloads/DownloadsPanel.swift` | 有视频下载任务时，在文件列表上面（表格的 `tableHeaderView`）显示“视频下载任务”：进度、暂停、继续、重试、删除；有任务时不显示“没有下载”的空白页 |
| `firefox-ios/Client/Coordinators/Library/DownloadsCoordinator.swift` | 点下载的 MP4、M4V、MOV 时用 App 里的播放器（`AVPlayerViewController`）播放，播放器里可以分享、存到相册、存到“文件”；其他文件照旧 |

### M5：浏览器扩展

新代码在 `firefox-ios/Client/Totus/Sources/WebExtensions/`。功能开关 `webExtensions` 默认打开；关掉时不读已安装的扩展，任何配置文件都没有扩展控制器，商店页的按钮和设置里的“扩展”也不显示。

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Application/AppLaunchUtil.swift` | 读出配置文件列表之后、恢复标签页之前，`TotusExtensionRuntime` 读已安装扩展的列表，再在后台加载扩展 |
| `firefox-ios/Client/TabManagement/TabConfigurationProvider.swift` | `configuration(for:)` 给有扩展的配置文件的标签页配上这个配置文件的扩展控制器（`webExtensionController`），没有扩展的配置文件不配 |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift` | `didInit()` 里把窗口的 `tabManager` 交给 `TotusExtensionTabs`，让扩展看到这个窗口的标签页、在这个窗口里弹出扩展的弹出页和权限询问；悬浮按钮的菜单显示扩展按钮的图标（`totusPageButtonImage`） |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | 导航决定里，带扩展控制器的网页视图允许打开 `webkit-extension://` 页面（扩展的选项页等），其他网页视图照旧 |
| `firefox-ios/Client/Frontend/Settings/Main/AppSettingsTableViewController.swift` | “配置文件”分区后面加“扩展”分区（扩展功能开关 `webExtensions` 关掉时不显示） |

扩展看到的标签页和窗口（`TotusExtensionTabs`）：每个配置文件的控制器只看到这个配置文件的标签页，App 的一个窗口在扩展看来是两个窗口（普通标签页和无痕标签页，各自有标签页时才有），正在用的窗口排在最前。标签页打开、关闭、切换、网址或标题变化时告诉对应配置文件的控制器（上游的 `TabManagerDelegate` 和 `TabEventHandler`，不改上游代码）。

`TotusProfileManager.windowTabHosts()` 在各窗口的标签页之后加上 `TotusExtensionRuntime`：配置文件改网页设置时，它的扩展控制器跟标签页一起关掉，下一个标签页用新设置建新的控制器；删除配置文件时删掉扩展为它存的数据。

### 诊断

| 文件 | 改动 |
| --- | --- |
| `firefox-ios/Client/Frontend/Browser/BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift` | 页面加载的几步（导航决定、开始、收到主文档响应、提交、完成）在 App 自己的日志里各记一行调试信息（`TotusNavigationLog`），只记网页视图的编号，不记网址 |

## 3. 删除的上游文件

`scripts/totus/upstream-removed.txt` 列出有意删除的上游文件和原因，只删会误导用户或会在本仓库实际运行的配置：上游的 GitHub 工作流（35 个）、`CODEOWNERS`、问题模板和 PR 模板、指向 Mozilla 的 `CONTRIBUTING.md`、`CODE_OF_CONDUCT.md`、`SECURITY.md`，以及换成 Totus 图片的引导页插图。Totus 自己的模板和安全说明在 `.github/` 下（文件名和上游不同，不会和上游冲突）。不起作用的上游配置（`taskcluster/`、`bitrise.yml`、`.mergify.yml`、`.github/l10n/` 等）保留，减少合并冲突。

## 4. 不带编译开关的改动

这些文件没法用编译开关，或改动只是文字：

| 文件 | 改动 |
| --- | --- |
| `.gitignore` | 忽略 `TotusLocal.xcconfig`（本地签名设置） |
| `firefox-ios/Client/Assets/About/Licenses.html`、`license_plist_config.yml` | 标题“Firefox for iOS”改为 Totus，“Mozilla Rust Components”改为 application-services；新增 Disconnect 列表、密码规则数据和 Eruda 的协议 |
| `firefox-ios/Client/Assets/About/LicenseFiles/Disconnect.txt`、`password-manager-resources.txt` | 新增，供 LicensePlist 重新生成许可页 |
| `firefox-ios/Client/Assets/RemoteSettingsData/attachments/tracking-protection-lists-ios/LICENSE.md` | 新增，写明这个目录里列表文件的协议 |
| `firefox-ios/Client/Assets/RemoteSettingsData/attachments/tracking-protection-lists-ios/disconnect-block-*.json` | 发版前由 `update_block_lists.py` 更新为远程设置上的最新版本（合并冲突取上游版本，见第 1 节） |
| `firefox-ios/Extensions/ActionExtension/Info.plist` | 显示名改为 Open in Totus（这个扩展目前不打包） |
| `MozillaRustComponents/Sources/MozillaRustComponentsWrapper/Places/Places.swift` | `PlacesReadConnection` 新增 `getVisitCountForHost(host:before:excludedTypes:)`，转调生成的接口里已有的同名方法（D29 查配置文件有没有访问过一个主机）。这个包不定义 `TOTUS`，所以不带开关；只加方法，不改已有的 |
| `firefox-ios/Client/Frontend/Settings/FirefoxSuggestSettingsViewController.swift` 和 `Client/Frontend/Settings/Main/Debug/` 下的 `FeatureFlagsDebugViewController.swift`、`FirefoxSuggestSettings.swift`、`ResetInstallationHistorySetting.swift`、`ResetSearchEnginePrefsSetting.swift` | 写死的英文文字改用 `AppName.shortName` |

## 5. 上游测试

上游测试会强行打开 `TotusPolicy` 关掉的功能，或者写死了 Firefox 的名称、URL scheme 和 Bundle ID。处理原则：只是写死了名称或 scheme 的，改成读取 App 自己的值，上游构建下结果不变，所以不加编译开关；验证已关闭功能的，用 `#if !TOTUS` 跳过并注明原因；只有个别断言受影响的，用 `#if TOTUS` 给出 Totus 下的期望值。

路径都相对于 `firefox-ios/firefox-ios-tests/Tests/ClientTests/`。

改成读取 App 自己的值（不带编译开关）：

| 文件 | 改动 |
| --- | --- |
| `Coordinators/RouteTests.swift`、`Coordinators/URLScannerTests.swift` | `firefox://` 改为 `URL.mozPublicScheme` |
| `Settings/AppSettingsTableViewControllerTests.swift` | `fennec://` 改为 `URL.mozInternalScheme`；`createSubject` 可以传入 `SummarizerNimbusUtils` |
| `Nimbus/NimbusIntegrationTests.swift`、`OnboardingTests/NimbusOnboardingKitFeatureLayerTests.swift` | 期望的 “Firefox” 改为 `AppName.shortName` |

用 `#if !TOTUS` 跳过：

| 文件 | 跳过的测试 | 原因 |
| --- | --- | --- |
| `Merino/MerinoProviderTests.swift` | 整个类 | 不请求首页故事 |
| `TranslationsTests/TranslationsMiddlewareTests.swift` | 整个类 | 翻译已关闭 |
| `MainMenu/MainMenuConfigurationUtilityTests.swift` | 6 个翻译菜单项测试 | 翻译已关闭 |
| `Toolbar/LeadingPageActionsBuilderTests.swift` | 4 个翻译按钮测试 | 翻译已关闭 |
| `Settings/AI Controls/AIControlsModelTests.swift` | 5 个 | 翻译、快速回答和云端摘要已关闭 |
| `Summarizer/SummarizerNimbusUtilsTests.swift` | 3 个 | 云端摘要及其 App Attest 已关闭 |
| `BrowserViewController/BrowserViewControllerTests.swift` | 摇一摇打开摘要 | 云端摘要已关闭 |
| `Frontend/Homepage/TopSitesManagerTests.swift` | 9 个赞助快捷方式测试 | 赞助快捷方式已关闭 |
| `Search/SearchViewModelTests.swift` | 4 个 Firefox Suggest 测试 | Suggest 已关闭 |
| `Sharing/ShareManagerTests.swift` | 3 个“发送到设备”、3 个 Sent from Firefox 测试 | 两者都已关闭 |
| `Sharing/ShareTelemetryActivityItemProviderTests.swift`、`Sharing/URLActivityItemProviderTests.swift` | 3 个、2 个 | Sent from Firefox 已关闭 |
| `TabTray/Redux/TabTrayStateTests.swift`、`TabTray/TabTrayViewControllerTests.swift`、`Coordinators/TabTray/TabTrayCoordinatorTests.swift` | 4 个、2 个、1 个同步标签测试 | 没有同步标签 |
| `TelemetryWrapperTests.swift` | 2 个 Nimbus 事件测试、2 个每日使用 ping 测试 | Nimbus 不记录事件；每日使用 ping 关闭 |
| `TermsOfUse/TermsOfUseCoordinatorTests.swift`、`Coordinators/LaunchView/LaunchScreenViewModelTests.swift` | 2 个、2 个 | 使用条款和服务条款页已关闭 |
| `UserFeaturePreferenceManagerTests.swift` | 4 个读取已关闭功能用户设置的测试 | 这些功能已关闭 |
| `ClientTests.swift` | `testSyncUA` | 同步 UA 是 Safari 的，`TotusUserAgentTests` 覆盖 |
| `../SharedTests/SupportUtilsTests.swift` | 整个类 | 链接改为帮助页，`TotusSupportUtilsTests` 覆盖 |
| `../SharedTests/UserAgentTests.swift` | 5 个 | 检查的是 Firefox 字符串和按域名的 UA 例外 |
| `BrowserKit/Tests/SiteImageViewTests/ImageProcessing/HeroImageFetcherTests.swift` | 4 个 `LPMetadataProvider` 测试 | Totus 不用 `LPMetadataProvider` |

用 `#if TOTUS` 改期望值：

| 文件 | 改动 |
| --- | --- |
| `BrowserViewController/BrowserViewControllerTests.swift` | 摘要关闭后，切换到首页时少一个旧式 action、多一个新式 action |
| `TabTray/TabTrayViewControllerTests.swift` | 标签托盘少了同步标签分段，期望 2 个 |
| `Downloads/DownloadTests.swift` | 给 HTTP 下载测试提供默认配置文件的标签页上下文，目标地址限定在本机回环接口。检查会话按需创建、释放和使用系统网络设置的行为。 |
| `OnboardingTests/NimbusOnboardingKitFeatureLayerTests.swift` | 卡片序号测试不用会被过滤掉的同步登录卡片和设为默认浏览器卡片 |
| `Settings/TopSitesSettingsViewControllerTests.swift` | 少一个赞助开关，期望数量改为 1 |
| `Frontend/Browser/TopSitesHelperTests.swift` | 没有预设的快捷方式：预设数量改为 0；2 个和预设网站比较优先级的测试，期望只有访问过或固定的那 1 个 |
| `Microsurvey/MicrosurveyCoordinatorTests.swift` | 2 个隐私声明链接测试：期望帮助页 |
| `VPN/ProxyLeakGuardHelperTests.swift` | “了解更多”链接：期望帮助页；页面加载最多等 30 秒，不是 5 秒。签名的 Totus 构建没有 `web-browser` 权限，模拟器里第一个页面要等 AuthKit 大约 15 秒（日志 “Failed to fetch authorized URLs”）；上游构建和不签名的 Totus 构建都不等（对照运行 48625555157、48621400045、48629856702、48635170312） |
| `Settings/RelayMaskSettingsViewControllerTests.swift` | Relay 账号管理链接：期望帮助页 |
| `VPN/VPNProxySessionProviderTests.swift` | 2 个 `sharedWithVPNProxy` 测试：期望连不上的代理（`allowFailover` 关），有没有 VPN 代理都一样 |

给 UI 测试用的启动参数（只在 UI 测试启动 App 时起作用）：

| 文件 | 改动 |
| --- | --- |
| `BrowserKit/Sources/Common/Constants/LaunchArguments.swift` | 新增 `TotusAddTestCreditCard`；新增 `TotusTestBookmarkProfiles`（书签图标的抓包场景用）；新增 `TotusTestDamagedProfileList`（配置文件列表读不出来的抓包场景用）；新增 `TotusTestFingerprintPrefix`（指纹的网站检查用：打开指纹功能、加一个带指纹和指定时区的配置文件）；新增 `TotusTestNoLinkPreviews`（关掉链接预览，长按图片时用） |
| `firefox-ios/Client/Application/UITestAppDelegate.swift` | 带这个参数启动时，配置文件里没有银行卡就存一张测试卡（4111 1111 1111 1111），让设置页遍历能打开“付款方式”里的卡；带 `TotusTestBookmarkProfiles` 启动时，在读列表之前加两个配置文件（一个共用书签，一个独立），并在默认配置文件的书签里加一个谁都没访问过的 `bookmark.totus.test` 网址（`TotusTestBookmarksLaunch`）；带 `TotusTestDamagedProfileList` 启动时，在读列表之前把列表换成读不出来的内容（`TotusTestProfileListLaunch`）；带 `TotusTestFingerprintPrefix` 启动时，打开指纹功能，在读列表之前加一个带指纹和这个时区的配置文件（`TotusTestFingerprintLaunch`）。这几步放在 `prepareTotusProfiles` 里；带 `TotusTestNoLinkPreviews` 启动时关掉“显示链接预览”：链接预览的网页视图在屏幕上时，XCUITest 读一次界面要两分钟左右，慢的 CI 机器上会超时 |

上游在 CI 运行器上本来就失败或偶发失败的测试记在 `scripts/totus/ci/known-test-failures.txt` 和 `upstream-flaky-tests.txt`，见上文“测试名单”。

`firefox-ios-tests/Tests/ClientTests/Info.plist` 加了 `NSPrincipalClass`（`TotusTestBundle`，在 `ClientTests/Totus/` 里）：它在任何测试之前用没有同步账户的 profile 建好上游的全局标签页事件处理器（否则 `AccountSyncHandler` 会在测试之间去已重置的依赖容器里取 `WindowManager`，测试宿主崩溃），并启动 `TotusTestTimeline`：单元测试运行时记下每个测试的开始和结束，以及主线程半秒以上没有响应的时刻。CI 用 `scripts/totus/ci/timeline.py` 把新失败和重跑才通过的测试前后的主线程卡顿打印出来，用来查只等 1 秒左右的测试为什么超时。

Totus 自己的单元测试在 `firefox-ios-tests/Tests/ClientTests/Totus/`，另外 `BrowserKit/Tests/WebEngineTests/DefaultWKEngineConfigurationProviderTests.swift` 加了一个 `#if TOTUS` 的 UA 测试，`Coordinators/BaseCoordinatorTests.swift` 和 `Settings/AppSettingsTableViewControllerTests.swift` 加了 `#if TOTUS` 测试（账号路由不处理；调试菜单不出现；没有可用的 AI 功能时不显示“AI 控制”，有端侧摘要时显示）；抓包场景（浏览、进后台再回来、逐个打开设置页、新建无痕标签、使用开发者工具、页面摘要、追踪器拦截、在设置里新建配置文件并在其中打开新标签页）和 UA 对比用的 UI 测试在 `firefox-ios-tests/Tests/XCUITests/Totus/`，只在 CI 里通过环境变量运行；脚本的测试在 `scripts/totus/tests/`。
