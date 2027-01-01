<!-- This Source Code Form is subject to the terms of the Mozilla Public
   - License, v. 2.0. If a copy of the MPL was not distributed with this
   - file, You can obtain one at https://mozilla.org/MPL/2.0/. -->

# Totus 整体方案

配套文档：[M0 代码结构笔记](M0-code-structure.md)。标注“待定”的条目见文末的决策清单。

## 1. 总体原则

1. **少改上游**：Totus 的代码集中放在
   - `firefox-ios/Client/Totus/`：App 层的界面、协调器，以及和 `Tab`、`BrowserViewController` 的接线；
   - `BrowserKit/Sources/Totus*`：不依赖 App 的逻辑（解析、模型、脚本生成），可以单独做单元测试；
   - `firefox-ios/Client/Totus/UserScripts/`：Totus 注入脚本的源码，用单独的 `webpack.totus.config.js` 打包，不改上游的 webpack 配置；
   - `docs/totus/`、`scripts/totus/`：文档和脚本。
2. **编译开关**：在新的 `Totus.xcconfig` 里给 Swift 加 `-DTOTUS`。对上游文件的改动尽量写成 `#if TOTUS … #else 原代码 #endif`，或者在上游文件里只加一行调用、把逻辑放进 `Client/Totus/`。每个改过的上游文件都登记在 `docs/totus/UPSTREAM-PATCHES.md`，同步上游时按这份清单检查。
3. **功能开关**：Totus 的新功能不走 Nimbus，用本地的 `TotusFeature` 枚举（存在 UserDefaults，有默认值）。设置里只能切换 `mediaSniffing`（“设置 → 视频下载”，D48），其余的目前只有测试会改。
4. **同步上游**：仓库保留上游完整历史。本地加 `upstream` remote（`scripts/totus/sync-upstream.sh` 负责添加和合并），定期把上游 `main` 合并进来，不做 rebase。
5. **并发与代码风格**：新代码遵守 Swift 6 严格并发（UI 和 WebKit 相关代码标 `@MainActor`，跨线程的模型实现 `Sendable`），沿用仓库的 `.swiftlint.yml`，新文件都加 MPL-2.0 协议头。界面文字全部放进 `Client/Totus/Resources/{en,zh-Hans}.lproj/Totus.strings`。
6. **编译验证**：我这边是 Linux 容器，没有 Xcode。编译、单元测试和模拟器验证都通过 GitHub Actions 的 `xcode-27` 运行器（Xcode 27.1）完成；真机验证需要你在自己的设备上做：从 M4 起不再每个里程碑做一次，全部功能做完后统一做一次（D32），各里程碑要真机确认的项目攒进同一份清单。

## 2. 各里程碑方案

### M1 改名、去 Mozilla 化、精简 App 扩展、CI 出 IPA

- **ID 与签名**：新建 `firefox-ios/Client/Configuration/Totus.xcconfig`，集中定义
  `TOTUS_BUNDLE_ID_PREFIX = io.github.zhikkz.totus`，由它派生 `MOZ_BUNDLE_ID`、App Group（`group.io.github.zhikkz.totus`）、钥匙串组、`MOZ_PUBLIC_URL_SCHEME = totus`、内部 scheme、显示名 `Totus`；`Fennec.xcconfig` 和 `Firefox.xcconfig` 末尾各 include 一行。工程里写死的 `DEVELOPMENT_TEAM = 43AQ936H96` 改成空，由使用者在 Xcode 里选自己的 Team。另加 `Totus`（Release）和 `TotusDebug` 两个 scheme。
- **最低系统**：App 目标的 `IPHONEOS_DEPLOYMENT_TARGET` 改成 18.4。BrowserKit 包的 platform 不动，新模块用 `@available(iOS 18.4, *)`。
- **App 扩展**：只从 `Client` 的 “Embed App Extensions” 和依赖里拿掉 ActionExtension、CredentialProvider、NotificationService、WidgetKitExtension、Sticker。目标本身先留在工程里，以减少 pbxproj 冲突。Entitlements 删掉 `aps-environment`、`web-browser`、`browser.app-installation`、`autofill-credential-provider`、`multipath`、`associated-domains`；Info.plist 删掉 SKAdNetwork、归因端点、Sentry、Nimbus、LiteLLM、后台任务标识、`remote-notification` 后台模式。
- **改名**：`scripts/totus/rebrand_strings.py` 批量处理所有 `.strings`/`.stringsdict`（只改值，不改键）、`Strings.swift` 的英文默认值和 `InfoPlist.strings`；`AppName.shortName` 在 `#if TOTUS` 下返回 “Totus”。只用在已关闭功能里的字符串（Mozilla 账号、Pocket、Relay 等）也一起替换，保证即使漏关某个入口也不显示 Mozilla。做完抽查 zh-CN、zh-TW、en、ja、de、ru，然后用脚本扫一遍整个 `.app` 包，确认没有残留的 “Firefox”/“Mozilla” 可见文字。
- **图标**：原创的占位 Totus 图标（几何字母 T），覆盖 `AppIcons.xcassets`、`LiquidGlassAppIcons`、wordmark、首页 logo、启动页、关于页。`firefox-ios/Client/Assets/README.md` 写明各图尺寸。删掉其余带狐狸的备选图标。
- **切断后端**（都放在 `#if TOTUS` 下）：
  - Rust 组件的网络总闸 `Viaduct`：在 `TOTUS` 下不初始化，Rust 侧的请求会直接返回错误；同时在源头关掉所有会调用联网接口的地方（远程设置同步、Nimbus 拉取、账号、推送、Suggest 导入），两层都以抓包为准；
  - Glean 照常初始化，但上传从第一次启动起就关闭，上报地址改成无效地址；设置里的“发送使用数据”等开关隐藏；
  - Sentry 不配置 DSN、不启动（保留依赖，减少改动）；
  - Nimbus 用 `NimbusDisabled`（只用 FML 里的默认值），首个版本按需要用本地覆盖值打开或关闭个别上游功能；
  - Remote Settings 从不同步，追踪保护列表、密码规则等只用 App 包里的内置数据；
  - 隐藏并关闭：账号与同步、推送、首页故事和赞助内容、Firefox Suggest、Relay、Mozilla VPN、云端 AI 摘要和快速回答（系统的端侧摘要保留，见 D26）、翻译、网页兼容性报告、小调查、在线壁纸、热门搜索；
  - 搜索：新增 `TotusSearchEngineProvider: SearchEngineProvider`，内置 Google、Bing、DuckDuckGo、百度（图标随包），自定义引擎沿用上游已有功能。
- **CI**：
  - `totus-ci.yml`：推送到开发分支时在模拟器上编译并运行 Totus 单元测试，然后在模拟器里启动 App 截图（现在分三层，见第 3 节和 D31）；
  - `totus-release.yml`：推送 `v*` 标签时用 `xcodebuild archive CODE_SIGNING_ALLOWED=NO` 打包，生成 `Totus-<版本>.ipa` 和 SHA-256，上传到 Release。
- **抓包验证**：CI 在运行模拟器的 Mac 上用 tcpdump 抓包（模拟器的流量走宿主机的网络，不需要装证书，也能看到不经过 URLSession 的请求），从 DNS 查询和 TLS 握手的 SNI 里取出域名。脚本化地完成启动、空闲 2 分钟、打开 example.com 和 wikipedia.org，然后断言没有访问 mozilla.org、mozilla.com、mozilla.net、firefox.com、mozaws.net、mozgcp.net、sentry.io、adjust 等域名，同时断言打开的页面确实被访问过，证明流程真的跑了。抓包文件作为 CI 产物保存，你也可以在 Mac 上用 Proxyman 复核。（原计划用 mitmproxy，改用 tcpdump 是因为它不依赖代理设置和证书，漏抓的可能更小。）M1 之后加上按进程的归属（macOS PKTAP），场景加上第二次启动、进后台再回来、所有设置页和新建无痕标签。

### M2 开发者工具

- **Eruda**：固定版本的 `eruda.min.js` 随包分发（MIT），版本号和 SHA-256 记在 THIRD_PARTY_NOTICES。在页面环境（`.page` world）里用 WKUserScript 注入，外面套一层：Eruda 本身是 UMD 模块，提供局部的 `module` 对象，它就不会写 `window.eruda`；实例挂在随机名字的不可枚举属性上。初始化时打开 `useShadowDom`。如果在 github.com 这类严格 CSP 的站点上内联样式被拦，就把 Eruda 写入样式的方式改成 `adoptedStyleSheets`。
- **Network 补全**：在 Eruda 里加一个 “Totus” 面板。用 PerformanceObserver 的 `resource` 条目补上图片、脚本、样式等请求；主文档的状态码和响应头由原生层在 `navigationResponse` 里记录后传给面板；面板里写明拿不到子资源的请求体和响应体。
- **原生面板**（SwiftUI，从菜单打开，iPad 上用分栏）：
  - 查看源码：当前 DOM（在 `.defaultClient` world 取 outerHTML）和原始 HTML（URLSession 带上这个配置文件的 Cookie 和 UA 再请求一次）；
  - Cookie 编辑器：基于 `WKHTTPCookieStore`，可以增删改查，包括 HttpOnly；
  - 存储查看：localStorage、sessionStorage、IndexedDB（`indexedDB.databases()` 列出库，逐个对象库用游标读前 N 条）；
  - JS 执行：`callAsyncJavaScript` 在页面环境里运行，显示返回值或异常。
- **入口**：主菜单加“开发者工具”；可选悬浮按钮；`⌘⌥I`。设置里有“对所有页面自动注入”和“允许 Mac Safari 调试”两个开关，后者控制 `isInspectable`，默认关（上游默认是开）。
- **桥接安全**：每个 WebView 生成一个随机令牌，只写进注入脚本的闭包里。页面脚本运行前先保存 `postMessage` 的原始引用。原生端同时校验令牌、来源 frame 和 content world。需要原生能力的逻辑都放在 `.defaultClient` 或自定义 world；只有 Eruda 和控制台劫持在页面环境运行。

- **实际做法（M2 完成后补记）**：
  - 桥接：没有页面可以调用的消息处理器。只有原生调用页面：`callAsyncJavaScript` 带参数调用 Eruda 的接口，接口挂在每次启动随机命名、不可枚举、不可改写的 window 属性上。原生面板读 DOM、存储和 Cookie 都在 `.defaultClient` world 里进行；只有用户自己输入的 JS 和 Eruda 在页面环境运行。没有页面到原生的通道，也就不需要令牌。
  - CSP：除了 `adoptedStyleSheets`，还处理了 Shadow DOM 里的样式、字体（data: 字体改用 `FontFace` 加载）和 Eruda 构建里的 `new Function`（`update_eruda.py` 打补丁关掉）。Eruda 模板里的 `style` 属性仍会产生违规报告，写进帮助页的限制。
  - 原生面板在 iPhone 和 iPad 上都是可拖动高度的表单页，没有做分栏；IndexedDB 用 `getAll`/`getAllKeys` 读前 50 条。设置多一个“显示悬浮按钮”开关。

### M3 多配置文件和代理（涉及数据结构，开工前要你确认，见 D2、D3）

> 代理已在 v0.1.0-alpha.2 移除（D46）。这一节和后面各处提到的配置文件代理只作记录，网页、扩展和下载现在都用系统网络设置。

- **模型**：`BrowsingProfile { id: UUID, name, color, note, fingerprint, proxy, createdAt }`，存成 App Group 里的 `totus/profiles.json`。代理密码存钥匙串，不写进 JSON。“默认配置文件”使用原来的 `WKWebsiteDataStore.default()` 和原来的数据库，所以老数据不用迁移。其他配置文件使用 `WKWebsiteDataStore(forIdentifier: id)`。
- **标签**：`TabData` 增加可选字段 `profileID`（旧数据解码为 nil，即默认配置文件）。`TabConfigurationProvider` 按标签所属的配置文件选数据存储和 WebExtension 控制器。标签托盘和 iPad 顶部标签栏显示配置文件颜色。
- **历史**：每个非默认配置文件一份独立的 Rust Places 库（`profile.profile/totus/<id>/places.db`）。新增 `ProfileScopedPlaces`，按配置文件返回对应的 `RustPlaces`，上游约 40 处 `profile.places` 调用中涉及历史的改成通过它取。书签、固定网站和阅读列表按配置文件设置（见 D28）：非默认配置文件默认用自己 `places.db` 里的书签和自己目录下的 `browser.db`、`ReadingList.db`，也可以设为与默认配置文件共用。
- **删除和复制**：删除时关闭该配置文件的标签，调用 `WKWebsiteDataStore.remove(forIdentifier:)`，再删掉它的库文件和钥匙串条目。复制时新建 UUID，复制指纹参数和代理，不复制 Cookie。
- **导入导出**：JSON 格式，带版本号。勾选“包含 Cookie”后才导出 Cookie，并弹窗说明其中有登录凭据。
- **代理**：用 Network 框架的 `ProxyConfiguration(httpCONNECTProxy:)` 和 `ProxyConfiguration(socksv5Proxy:)`，再调用 `applyCredential(username:password:)`。切换代理的流程：保存该配置文件下所有标签的 `interactionState` → 销毁这些 WebView → 设置新的 `proxyConfigurations`，并沿用上游 VPN 代码里追加 OHTTP 配置、强制重建连接池的做法 → 重建 WebView 并恢复状态。下载器的 URLSession 也使用同一个代理（`URLSessionConfiguration.proxyConfigurations`）。

### M4 指纹参数和自检页

> 画布、WebGL 和音频噪声、随机种子、设备模板已移除（D47），这一节里相应的内容只作记录。现在只剩时区和位置，界面上的名字也改成了“时区和位置”（D48）。

- `TotusFingerprint` 模块里放：设备模板库（只有和本机同类的模板：iPhone 上只用 iPhone 模板，iPad 上只用 iPad 模板，iPad 模板可以用桌面版 UA，这是真 iPad 的默认行为；iPhone 上不提供 Mac 桌面 Safari 模板，Android、Chrome、Windows 一律不做。屏幕尺寸、像素比、UA 里的 Safari 和系统版本、`hardwareConcurrency`、WebGL 厂商和渲染器都保持真实值，所以同类设备之间网页读到的都一样，模板只给设备起名字，见 D37、D38）、由配置文件种子决定的随机数生成器，以及一致性校验（UA 和 `platform`、触点数、屏幕要匹配，时区和语言要合法等）。单元测试覆盖所有模板和随机生成的结果。
- 注入脚本 `atDocumentStart`、所有 frame、`.page` world：
  - 被改写的函数用 Proxy 包装原生函数，同时改写 `Function.prototype.toString`，让它们返回 `[native code]`；属性描述符照原生复制，getter 挂在原型上；
  - 对 `about:blank`、`srcdoc` 和动态创建的 iframe，在 `contentWindow` 第一次被访问时同步补上覆盖；
  - 时区不在脚本里改：设了时区的配置文件用 WebKit 进程池的时区设置，页面、所有 frame 和 Worker 里的 `Date`、`Intl` 都一致（D38）；
  - Canvas、WebGL readPixels、音频：加由种子决定的噪声；
  - 地理位置：拒绝，或返回固定坐标。
- UA 不改（D37）。语言跟随 App：Accept-Language 不能按配置文件改，`navigator.language` 也不单独改（D38）。
- 自检页 `internal://local/totus/self-check`（D34 先做了 WebRTC 和 WebTransport 部分）：页面和 Worker 读到的值（时区、语言、核心数、UA、画布、WebGL）已经并排列出，附 browserleaks 和 CreepJS 链接，并写明这项功能的局限（Worker 里读到的画布是真实值；TLS、HTTP/2、IP、DNS 由系统决定；没有 Service Worker，网站能察觉）。
- 编辑页的指纹设置（功能开关打开时显示，默认配置文件不显示）：开关、可搜索的时区列表（第一项跟随本机）、位置（询问 / 始终拒绝 / 固定位置）、重新生成噪声。不提供模板选择：模板现在只有名字（D38）。
- 指纹说明里还要写明：网站能检测到 Totus 不支持网页里的 Service Worker（见 D16），这一点改不了。
- 网页里没有 `navigator.serviceWorker`，网站很容易察觉。M4 评估要不要提供一个替身（调用 `register()` 时返回失败）；只有在主流网站上测过没有问题，才默认打开。
- 指纹脚本和密码管理器扩展都会改写网页接口（扩展替换 `navigator.credentials`，见 D17）：M4 的脚本不碰 `navigator.credentials`，M5 再确认两者的注入顺序不冲突。

### M5 浏览器扩展

- 每个配置文件一个 `WKWebExtensionController`，用 `WKWebExtensionController.Configuration(identifier: profileID)` 建持久化配置，让扩展自己的存储也按配置文件隔离。这一点需要先在模拟器上写一个小测试确认：两个控制器加载同一个扩展，`storage.local` 是否真的分开。已确认（快速检查 49534856120，`TotusWebExtensionEvaluationTests`）：标识不同的两个控制器加载同一个扩展（上下文标识相同），第二个读不到第一个写的 `storage.local`；用第一个标识重新建控制器能读回原来的值，所以存储按控制器标识分开并且持久。控制器已实现（`TotusExtensionRuntime`，功能开关 `webExtensions` 默认关闭）：只给启用了扩展的配置文件建；扩展页面用这个配置文件的数据存储（带代理）和 WebRTC、WebTransport 开关，关不掉时不运行扩展；扩展的 `uniqueIdentifier` 和页面地址用安装时生成的 ID，更新和重启后存储不变；改代理或网页设置时控制器重建，删除配置文件时用控制器的数据记录接口删掉扩展为它存的数据。快速检查 49618253317 确认：删除后用同一配置文件重新加载扩展，后台读不回原来存的值（`storage.local` 从 13 字节变为 0 字节）；WebKit 仍保留一条 0 字节的数据记录（扩展的状态），不含存储内容。
- 让 `Tab` 实现 `WKWebExtensionTab`，用一个窗口适配器实现 `WKWebExtensionWindow`；标签打开、关闭、激活、加载完成时调用控制器的 `didOpenTab`、`didCloseTab`、`didActivateTab`、`didChangeTabProperties`。实现 `WKWebExtensionControllerDelegate` 处理新建标签、打开选项页、显示弹出页和权限请求。
- 安装：`.zip`、`.xpi` 直接解压，`.crx` 去掉 CRX2 或 CRX3 文件头再解压，然后解析 manifest、检查兼容性（列出不支持的接口，例如阻塞式 `webRequest`），弹出权限确认，解压到 `Application Support/Totus/Extensions/<id>/`，再用 `WKWebExtension(resourceBaseURL:)` 加载。
- 商店：识别 Chrome 应用商店（`chromewebstore.google.com/detail/*/<id>`）和 Firefox 附加组件网站（`addons.mozilla.org/*/addon/<slug>`）的详情页，在网页右下角的浮动按钮里显示“添加到 Totus”（D39）。CRX 从 Google 公开的 `clients2.google.com/service/update2/crx` 地址下载；XPI 先通过 AMO 公开 API 查到下载地址再下载。这些都只在用户点了按钮之后才发请求。
- 扩展管理页：启用或停用、按配置文件启用、查看和修改权限、选项页、删除、显示 MV2 或 MV3。扩展默认不在隐私标签中运行。只做手动检查更新。已实现（设置 >“扩展”，D44），另外可以从文件安装。
- 后台（见 D16，Totus 没有 `web-browser` 权限，扩展的 Service Worker 后台很可能起不来）：
  - 安装来源优先用 Firefox 附加组件网站上的版本，它们的后台是 `background.scripts`（事件页），不受 Service Worker 限制；
  - 从 Chrome 应用商店安装、manifest 里只有 `background.service_worker` 的扩展，安装时补上 `"scripts"`（指向同一个文件）和 `"persistent": false`，让 WebKit 按后台页面运行；
  - 后台页面里没有 `importScripts`：安装时把它引用的文件展开成多个 `scripts`，或者补一个兼容实现；`"type": "module"` 的后台按模块方式加载；
  - M5 一开始先验证两件事：不改写时 Service Worker 后台是不是真的不会启动；改写之后能不能正常运行。第一件已确认（同一次快速检查）：只有 `background.service_worker` 时，`loadBackgroundContent` 一直不返回，60 秒内后台也没发来消息；同一个脚本写成 `background.scripts` 时立刻运行。WebKit 还报了几个错误，下次运行打印出具体内容。所以改写 Chrome 扩展的后台是必须的。改写已实现（`TotusExtensionBackgroundRewrite`，还没接到安装流程上）：补兼容脚本，把字符串字面量的 `importScripts` 展开成 `scripts`，参数不是字面量时报错、不安装。之前的测试直接等待 `loadBackgroundContent`，在 CI 上卡了一个多小时，已改为不等待它。用 uBlock Origin Lite（Chrome 版和 Firefox 版）、Dark Reader、SponsorBlock 测，结果写进扩展兼容性表格。
- 通行密钥由密码管理器的浏览器扩展提供（见 D17）：
  - 系统的通行密钥接口只能用于 App 自己的关联域名，Totus 用不了，不尝试；
  - Bitwarden、1Password 的扩展用自己的实现替换网页里的 `navigator.credentials.create/get`，浏览器本身不支持 WebAuthn 也能用。M5 要保证这类扩展正常工作：内容脚本能注入网页的主环境（MAIN world），能和扩展后台通信，弹出页能打开；
  - 测试：分别用 Bitwarden（优先用 Firefox 附加组件网站上的版本）和 1Password 的扩展，在 webauthn.io 和 passkeys.io 上各完成一次通行密钥的注册和登录，再在 GitHub 上试一次登录，结果写进扩展兼容性表格；
  - 帮助页写明：同一时间只启用一个密码管理器扩展，两个同时开会互相抢 `navigator.credentials`；
  - 确认指纹脚本（M4）和这类扩展的注入顺序不冲突；
  - 为解决“打开网页变慢”而关掉系统层面的通行密钥或单点登录功能时，不能影响扩展在网页里提供的通行密钥；
  - 扩展方案走不通时，再评估由 Totus 自己实现（网页里替换 `navigator.credentials`，弹出 Totus 自己的窗口，通行密钥存在 Totus 的钥匙串里，用原生层拿到的真实来源校验域名，签名前要求面容 ID 或设备密码验证）。这一条先不做，等你决定。

### M6 视频嗅探和直链下载 / M7 HLS、DASH 和下载管理

- 嗅探脚本放在隔离 world 运行，负责扫描 DOM 和 MutationObserver、PerformanceObserver。改写 `fetch`、`XMLHttpRequest.open`、`HTMLMediaElement.src`、`MediaSource`/`SourceBuffer.appendBuffer`、`requestMediaKeySystemAccess` 的钩子必须在页面环境，通过带令牌的桥接把结果传给隔离 world。
- 原生层：在 `navigationResponse` 里按 MIME 类型把视频主文档直接交给下载器；网页右下角的浮动按钮显示视频数量（D39）。
- 受保护内容：页面调用了 EME、出现 `WebKitMediaKeys`，或者 m3u8 里有 `KEYFORMAT="com.apple.streamingkeydelivery"` 或其他非 AES-128 的 `#EXT-X-KEY`，就标记为“受保护内容，不支持下载”，并立即停止对这个页面的收集。
- 嗅探已完成（功能开关 `mediaSniffing` 默认打开，D45；可以在“设置 → 视频下载”里关掉，D48）。已知情况：
  - 网页只是查询 EME（`requestMediaKeySystemAccess`、`WebKitMediaKeys.isTypeSupported`）、并没有真的播放加密内容，也会被标为受保护。这是有意从严，可能误判一些只做能力检测的播放器；
  - 上一个页面发出、在换页时还没送到的消息，可能记到新页面上（很少见，只影响列表，不影响受保护判断）。
- `TotusMedia` 模块：M3U8 解析（主播放列表、媒体播放列表、`EXT-X-MAP`、`EXT-X-KEY`、`EXT-X-BYTERANGE`、`ENDLIST`）、MPD 解析（SegmentTemplate、SegmentList、SegmentBase）、标准 AES-128-CBC 解密（CommonCrypto）、分片调度（并发数可调、重试、进度持久化）、fMP4 拼接。所有解析器都有单元测试。
- `TotusMedia` 已完成解析、解密和分片下载器（30df0d5eb6）。目前的限制，做下载界面时处理：
  - 每个响应整个读进内存，分片和拼接结果还没有改成边下边写文件；
  - 直播播放列表（没有 `ENDLIST`）的滑动窗口不支持断点续传；
  - 少于 32 位十六进制数字的 IV 当作格式错误；
  - DASH：`S@n` 忽略；`EssentialProperty` 忽略；xlink 一律不支持。只在初始化段或分片里声明的加密，下载器会在 MP4 盒子里查到（`pssh`、`encv`、`enca`、`sinf`、`tenc`、`senc` 等）并停止，按受保护内容处理；
  - 调用方下载结束后要调用 Cookie 的 `writeBack()`。
- 直链：后台 `URLSession`，用 resumeData 断点续传。HLS 和 DASH 在前台下载；每个分片写完就记录进度，App 回到前台后接着下。
- 封装（D40）：fMP4 分片直接拼接；画面和声音分开时用 `AVAssetWriter` 合成；TS 分片用 Swift 解复用 H.264、HEVC 和 AAC，再由 `AVAssetWriter` 原样写进 MP4，其他编码按原样拼成 `.ts` 保存。TS 的解复用（`TotusTSDemuxer`）和转封装（`TotusTSRemuxer`）已接到下载流程上（`TotusMediaTaskRunner`）：只收一路 H.264 或 HEVC 画面和一路 AAC 声音，有 MP3、AC-3 等其他编码、两路以上声音，或者开头几个分片之后才出现的声音或画面，都拒绝转封装，由调用方改存 `.ts`；遇到 `EXT-X-DISCONTINUITY` 时，后面的分片接在前面的结尾之后，参数集变了就换新的格式描述（写入器不接受时同样改存 `.ts`）；某一路长时间没有数据（例如插播的广告没有声音）时写入器可能停住，30 秒没进展就判为失败。测试用 ffmpeg 生成的 64×64 小分片（H.264 两段、HEVC 一段），只放在测试代码里。
- 日历文件（`.ics`，见 D19）：在 App 里处理，所有配置文件都一样。用该标签页的代理、Cookie 和 UA 下载，解析后用 `EKEventEditViewController` 让用户确认添加（iOS 17 起不需要日历权限）。文件里有多个事件时，先列出来让用户选，再逐个确认。解析失败就提示，并提供“存储到文件”。不再交给 Safari 视图。
- 下载管理页：在上游 `DownloadsPanel` 的基础上加一个“任务”分区，支持暂停、继续、重试、删除；内置 AVPlayer 播放；可以导出到“文件”、存到相册、分享。第一次使用时弹出使用提醒。已实现（D45）：任务放在“下载”页文件列表的上面；只在前台下载，一次一个。

### M8 README、侧载源、v0.1.0

- 中英文 README，包括安装、限制、隐私、视频下载使用提醒、时区和位置设置的能力和局限、扩展兼容性表格。
- AltStore 格式的源文件 `altstore/source.json`，由 Release 工作流自动更新后提交回仓库。已实现：只收正式版本（标签里没有 `-`），提交到默认分支；默认分支要是设了保护规则不让工作流推送，这一步会失败，需要手动合并。README 已更新到 M7，扩展兼容性表格已按 `extension_checks` 的结果（运行 49754141390）补上：uBlock Origin Lite、Dark Reader、SponsorBlock 两个商店的版本都能安装和启动；Bitwarden 的 Chrome 版不能安装、Firefox 版后台启动出错；1Password 能装上但后台缺 `chrome.notifications` 报错。密码管理器的兼容性留到 v0.1.0 之后再看。
- v0.1.0 的候选提交 `33e8cfd1b0`：快速检查 49763625603、完整 CI 49773101423 通过（第三次尝试才分到运行器，见第 5 节；没跑测试的两次不算），内部测试包 #9（运行 49773105656）。完整 CI 里只有已列出的上游失败，另有两个上游的 `TabManagerPreserveTabsTests` 泄漏检查在整次运行里失败、单独再跑通过，按规则记进了“10 次里”的统计。接下来：按 [DEVICE-TEST.md](DEVICE-TEST.md) 做一次真机测试，通过后开 PR 普通合并到 main，再由你推 `v0.1.0` 标签。检查的第一轮（运行 49745328253）发现第 2 版扩展的常驻后台在 iOS 上不能启动、Chrome 网上应用店对要求新版 Chrome 的扩展返回空内容，都已修好。

### M9 外部 Agent 控制（MCP）（v0.1.0 之后）

目标：Totus 在手机上提供 MCP 服务器，电脑上的 Agent 可以列出和切换配置文件、标签页，打开网址、后退、前进，读取页面结构和文字，点击、输入、滚动，截图，等待加载完成。

- 默认关闭。入口在“设置 → 开发者工具”，名为“外部 Agent 控制（MCP）”，不和上游的“AI 控制”放在一起。
- 传输用 MCP Streamable HTTP。默认只监听 127.0.0.1，电脑通过 USB 端口转发连接（例如 `iproxy`）；监听局域网要另开一个开关，打开时显示风险提示。
- 每次打开都生成新的随机令牌，每个请求都要带上；校验 Host 和 Origin，电脑上的网页不能通过 DNS 重绑定访问这个端口。
- 只在 Totus 位于前台时可用。有 Agent 连接时一直显示“正在被外部 Agent 控制”和断开按钮，并记录最近的操作。
- Agent 能用哪些配置文件由用户逐个勾选，默认一个都不勾；无痕标签永远不暴露。执行任意 JavaScript、读取 Cookie 和存储、下载文件，这三项各自单独授权。
- 页面上的操作由隔离 world 里的脚本完成。
- 帮助页写明限制：脚本触发的点击和输入 `isTrusted` 为 false，有反自动化检测的网站能察觉；App 进入后台后连接会断开。
- 依赖只用 MIT、BSD、Apache 协议的。具体实现方式（例如用系统的 Network 框架自己实现 HTTP，还是用某个这类协议的库）开工前再确认。

## 3. 测试策略

- BrowserKit 里的 `Totus*` 模块：XCTest 单元测试，CI 用 `xcodebuild test -scheme BrowserKit-Package` 运行。纯逻辑的部分（M3U8 和 MPD 解析、CRX 解包、指纹一致性）我在 Linux 上也会用 swift 工具链先跑一遍。
- `ClientTests` 里新增 `TotusTests` 组：配置文件隔离、桥接令牌校验、搜索引擎列表、Viaduct 和 Glean 没有被初始化。
- 注入脚本：用 Node 加 jsdom 写单元测试（`npm run test:totus`），覆盖 toString 伪装、时区一致性、DRM 检测等。
- 端到端：CI 模拟器里的 XCUITest 冒烟测试，加上 M1 的抓包验证。真机部分附清单由你执行：M3–M7 统一做一次的清单见 [DEVICE-TEST.md](DEVICE-TEST.md)。
- **CI 分三层**（D31）。每次运行都有 Linux 上的脚本检查（脚本单元测试、SwiftLint、品牌名扫描、上游补丁的编译开关、测试名单），模拟器那一步按层级跑：
  - 快速检查：推送到开发分支时自动运行。编译 App 和测试，跑 Totus 自己的单元测试（`Totus*Tests` 类，加上上游测试类里 `#if TOTUS` 的测试）。目标是 30 分钟内出结果，不算排队等运行器的时间。同一分支有新的推送时，正在跑的快速检查会被取消。
  - 针对性测试：手动运行（Actions → Totus CI → Run workflow，层级选 `targeted`）。可以指定单元测试（`all`、`none`，或者 `totus` 和类名、`类名/测试名`，Swift Testing 的测试组和测试也行）、抓包的部分（`launch` 是两次启动，`onboarding` 是引导页，场景测试写测试名如 `test7TrackerBlocking`，或者 `all`）和做 UA 对照的设备。写的名字要在源码里找得到，跑完还要检查每个名字都真的跑了测试；选了会打开公共网站的场景，抓包照样要求看到这些网站的域名查询。改了测试或 CI 脚本，先用它单独验证受影响的测试。屏蔽列表的更新工作流用它跑 Totus 单元测试、读这些列表的上游测试（`TPStatsBlocklistsTests`、`RemoteDataTypeTests`）和 `test7TrackerBlocking`。
  - 完整回归：全部 ClientTests、两次启动加全部抓包场景、两台模拟器的 UA 对照，约 2 小时 20 分钟。手动运行时选 `full`；每天北京时间 03:17 自动跑一次。GitHub 的定时任务只在默认分支上运行，所以要等这份工作流合并进 main 才生效，测的也是 main；开发分支在里程碑验收和合并前手动运行。
  - 判定标准不随层级改变，跑了的测试照旧判定。“10 次里 3 次”只数完整的运行（往回最多看 300 次运行）；只跑一部分测试时，只数这次需要重试的测试，加上它在以前完整运行里的次数，没跑的测试不会让它失败。Totus 自己的测试需要重试就算失败；没跑到的已知上游失败不再提示。

## 4. 已确认的决定（D1–D8 为 2026-12-08，其余写在各条里）

| 编号 | 决定 |
|---|---|
| D1 遥测 | “彻底失效”，不删代码。Glean 照常初始化，但从第一次启动起就关闭上传，上报地址改成无效地址；Sentry 不配置 DSN、不启动；Nimbus 只用本地默认值，不拉取远程实验；远程设置等后台拉取全部关闭。所有改动用 `TOTUS` 编译开关包起来。单元测试检查这些开关和地址的取值；每个里程碑都抓包确认，以抓包结果为准 |
| D2 数据结构 | 同意。默认配置文件就是现有数据（原 `places.db` 和 `WKWebsiteDataStore.default()`），不迁移、不改原表结构；`TabData.profileID` 为空表示默认配置文件；新配置文件的历史库按 UUID 命名放在单独目录，删除配置文件时连同库文件和数据存储一起删；历史和书签同在一个 Places 库（已在结构笔记里确认），书签读写固定走默认配置文件的库（已由 D28 改为按配置文件设置）；配置文件列表存在独立的小文件里 |
| D3 标签托盘 | 默认只显示当前配置文件的标签，另有“全部”视图并用颜色区分。新标签属于当前配置文件。无痕标签也属于当前配置文件：用不保存数据的存储，但沿用该配置文件的指纹和代理 |
| D4 Disconnect 列表 | 保留增强型追踪保护。列表当作随 App 附带的独立数据文件单独存放，照实写明实际随附的协议文本；关掉运行时从 Mozilla 更新列表的逻辑，随 App 发版更新。若为 NC 协议，README 注明商用需替换。M1 汇报后补充：广告拦截按同样的办法恢复，开发阶段用脚本下载列表，连同协议文件提交进仓库并打包进 App，运行时不联网获取，每次发版前跑一次脚本更新 |
| D5 Rust 组件包 | 镜像到本仓库的 Release，`Package.swift` 的 url 改为镜像地址、checksum 不变；用脚本完成“读取 url 和 checksum → 下载 → 校验 → 上传 → 改写 url”，每次合并上游后重跑；THIRD_PARTY_NOTICES 记录 application-services 版本和源码地址 |
| D6 仓库 | 已公开，Actions 已开启 |
| D7 依赖 Mozilla 服务的功能 | 用开关隐藏，代码保留；除了隐藏入口，还要在源头关掉后台请求（如首页故事预取、壁纸元数据拉取），以抓包为准 |
| D8 FFmpeg | 已由 D40 取代：不引入 FFmpeg。原来的记录：M7 再定细节；倾向自己写脚本编译最小化 LGPL 版：从 `--disable-everything` 开始，只开 TS、MP4 的解封装器和封装器、相关解析器和 `aac_adtstoasc` 等比特流过滤器，不带编码器，不加 `--enable-gpl`/`--enable-nonfree`，脚本进仓库、CI 可复现 |
| D9 main 分支（2026-12-11） | main 建在 M2 验收时的提交 `cceacfde0d`，之后只通过 PR 修改；每个里程碑验收后开 PR 用普通合并并入 main，不用 Squash 和 Rebase |
| D10 标签托盘（2026-12-11，补充 D3） | 托盘顶部显示当前配置文件（颜色点和名称），点开可选其他配置文件或“全部”；选某个配置文件就切换当前窗口的配置文件。“全部”视图里每个标签用颜色区分，点开别的配置文件的标签时把当前窗口切换到那个配置文件，并短暂提示“已切换到配置文件 X”。无痕标签用同样的筛选；工具栏的标签数和 iPad 顶部标签栏只算当前配置文件；筛选状态下拖动排序按全局顺序调整。新建标签、在地址栏上左右滑动切换标签都只针对当前配置文件 |
| D11 清除数据（2026-12-11） | “清除私人数据”页顶部显示清除范围，默认是当前窗口的配置文件并写明名字，可以改成“所有配置文件”，确认框里列出会被清除的配置文件；已下载的文件不属于某个配置文件，只在选“所有配置文件”时出现。“网站数据”页顶部可以选配置文件，默认是当前窗口的 |
| D12 最近关闭的标签（2026-12-11） | 同意数据格式变更：记录加可选的 `profileID`，旧记录归默认配置文件；只显示当前配置文件的记录；恢复时回到原来的配置文件；删除配置文件时连同它的记录一起删 |
| D13 App 自己发的请求的 UA（2026-12-11） | M3 就做：替某个标签页发的请求，UA 和这个标签页实际使用的 UA 完全一致；不属于任何标签页的请求，用该配置文件在这台设备默认模式下的 UA |
| D14 多窗口和内置网页（2026-12-11） | 每个窗口里的界面（历史面板、常用网站、设置等）都用这个窗口自己的配置文件，不按“最后操作的窗口”；拿不到所属窗口的地方列出来交给你决定。设置和帮助里打开的网页用当前窗口配置文件的代理，数据用不保存的临时存储；代理不可用时加载失败，不直连 |
| D15 安全浏览和下载（2026-12-11） | WebKit 的安全浏览查询不经过代理，可以接受，但代理设置的说明里要写明；配置文件设置里加“欺诈网站警告”开关（默认开）。切换代理时进行中的下载继续用旧代理，帮助页写明 |
| D16 没有 `web-browser` 权限的后果（2026-12-11） | 不需要“设为默认浏览器”和“通行密钥”。网页里的 Service Worker：不用 App-Bound Domains（它会让所有网页视图默认都不能注入脚本），接受这个限制，在帮助页和 README 里写明；挑几个依赖 Service Worker 的网站测试，结果写进兼容性说明；M4 的指纹说明写明网站能检测到。扩展的后台见 M5。打开网页变慢：真机复核之后，如果问题确实存在，再查是哪个功能在打开网页前去问 AuthKit；和通行密钥、网页登录凭据有关的功能可以直接关掉，看能不能消除这段等待 |
| D17 通行密钥（2026-12-11） | 由密码管理器的浏览器扩展提供，不用系统的通行密钥接口（只能用于 App 自己的关联域名）。M5 保证 Bitwarden、1Password 这类扩展能用（MAIN world 内容脚本、和后台通信、弹出页），测试和帮助页要求见 M5。关掉系统层面的通行密钥或单点登录功能时不能影响扩展提供的通行密钥。Totus 自己实现通行密钥先不做，等你决定 |
| D18 打开网页变慢（2026-12-11，补充 D16） | 每次导航前去问 AuthKit 的是 WebKit 的 AppSSO（可扩展单点登录），和 `web-browser` 权限无关；模拟器上没有 15 秒的等待。等真机复核：连续测 10 次导航，报告中位数和最慢的一次，不只看第一次（开发者工具里的“导航计时”记录每次导航各步骤的时间，并算出最近 10 次的中位数和最慢一次）。真机确实慢，再用 `_setExtensibleSSOEnabled:` 关掉：调用前先检查这个方法存不存在；用功能开关控制，设置里提供开关；帮助页写明“关闭后，公司或学校配置的单点登录在 Totus 里不能用”。关掉它不能影响扩展提供的通行密钥（D17）。结论（2026-12-12）：真机上打开网页的速度和 Safari 一样，保留 AppSSO 的询问，不调用 `_setExtensibleSSOEnabled:`，D18 结束；开发者工具的“导航计时”面板留在计划里，优先级低 |
| D19 日历文件和描述文件（2026-12-11） | `.ics`：改为在 App 里处理，所有配置文件都一样，并入 M6 和下载功能一起做（见 M6）；在那之前保持现在的临时做法（使用代理的配置文件不交给 Safari 视图，弹出提示）。`.mobileconfig`：维持现在的做法，不另外开发；使用代理的配置文件提示“当前配置文件使用了代理，无法交给 Safari 安装。请换一个不使用代理的配置文件打开这个链接。” |
| D20 网站图标和头图（2026-12-11，修正 D14） | `SiteImageView` 不能用“正在使用的窗口”的配置文件：iPad 多窗口时，这会让配置文件 A 的代理和 Cookie 去请求配置文件 B 里的网站，把两个身份关联起来。改为由显示图片的界面明确传入配置文件（标签页、历史、书签、常用网站都知道自己属于哪个配置文件）；实在拿不到配置文件时不发网络请求，只用缓存或字母占位图。网站图标缓存按配置文件分开存，无痕模式用临时缓存，清除数据或删除配置文件时一起清掉（图标缓存可以被用来跨会话追踪，不能在配置文件之间共用）。菜单图标和账号头像：确认不发网络请求；如果会发，按同样的规则处理。已做：界面带上标签页、窗口或选中标签页的配置文件；没有配置文件的地方（同步的标签页、Pocket 故事、快速回答，在 Totus 里都关掉了）不联网；账号头像和账号菜单图标在 Totus 里不会出现，取图改为什么都不做 |
| D21 替标签页发的请求（2026-12-11，补充 D13） | 下载、文档、Wallet 卡券、长按图片、证书、开发者工具的原始 HTML 这些请求，除了 UA，也都要走该标签页所属配置文件的代理和 Cookie。不用 `HTTPCookieStorage.shared`、`URLCache.shared` 这类全局共享的存储：每个配置文件用自己的 URLSession 配置，Cookie 存储独立并和这个配置文件的 `WKHTTPCookieStore` 同步，服务器返回的 Set-Cookie 写回这个配置文件（和网页里一样）；缓存独立，无痕模式用临时缓存；代理用这个配置文件的，连不上时请求直接失败，不改成直连。逐个确认这些请求现在是否经过配置文件的代理：只要有一个没有，M3 就有真实 IP 泄露，必须在 M3 验收前修完。抓包场景覆盖下载文件、长按存图、Wallet 卡券、证书和原始 HTML。检查结果：6 类请求修改前都已经走标签页所属配置文件的代理，配置文件不明时连不上，没有发现绕过代理的请求；缺 Set-Cookie 写回和按配置文件的缓存，证书请求拿不到标签页时用正在使用的配置文件。已做：`TotusTabRequests` 为这些请求准备会话（代理、独立 Cookie 存储和写回、按配置文件的缓存，无痕在内存里），清除缓存、删除配置文件、结束无痕浏览时清掉；单元测试在本机测试代理上验证；CI 抓包的代理场景覆盖这 5 类请求（证书、复制和保存图片、下载、Wallet 卡券、原始 HTML），`tab_requests.py` 按代理日志检查请求经过代理、带标签页的 Cookie、写回 Cookie。注意：代理场景判断页面打开的条件（地址栏里的查询参数、页面里的链接）在 CI 上从没满足过（地址栏只显示网站名，改版后的 example.net 没有链接），所以这 5 类请求的抓包还没在 CI 上跑完过；条件已改为网站名、网页文字和错误页，抓包结果以修改后的那次 CI 为准 |
| D22 版本 v0.1.0-alpha.1（2026-12-11） | 标签由你推送：这个会话的 git 代理只允许推送开发分支，推送标签和用 API 建标签都被拒绝（HTTP 403）。你同意在 fba6978269 上打标签，不重跑被取消的 CI（它的 App 代码和 CI 全部通过的 1869fd9782 相同，发布工作流也在它上面跑通过）。推送标签后如果过滤列表检查失败，在 fba6978269 上做一个只更新列表的提交，在那个提交上打标签；这个提交不合并到 main，Release 说明写明它和 fba6978269 的区别。结果：发布工作流通过（运行 48788299306，过滤列表检查也通过），预发布版 v0.1.0-alpha.1 已发布，不需要只更新列表的提交 |
| D23 真机测试包（2026-12-11） | M3 的构建不发 Release。需要真机测试时，用 CI 产物（artifact）提供 IPA：公开仓库的 CI 产物任何登录 GitHub 的人都能下载，所以保存 3 天，文件名带 `internal-test`，说明里写明“含已知 WebRTC 泄露，仅供测试”。已做：手动运行 “Totus release” 工作流就是内部测试包，产物名 `totus-internal-test-ipa-<运行号>`，IPA 名 `Totus-<版本>-<运行号>-internal-test.ipa`，保存 3 天，里面附 `README-internal-test.txt` 写明含已知 WebRTC 泄露、仅供测试，运行摘要里也写明；打标签时的产物也改为保存 3 天（发布作业马上就用） |
| D24 真机测试结果（2026-12-12，iOS 27.0.1，内部测试包） | 开发者工具的五个页面、Eruda 和设置里的三个开关正常；打开网页的速度和 Safari 一样（见 D18）；标签页列表按配置文件显示正常（D10）；代理还没有在真机上测。引导页显示的是文字的表名和键名（例如 `Onboarding/Onboarding.Modern.BrandRefresh.Welcome.TitleV3.v149`）：`NimbusDisabled` 没有设置查找文字用的资源包，已改为用 App 的字符串资源包；引导页里设为默认浏览器的卡片拿掉（Totus 没有这个权限，见 D16） |
| D25 Eruda 的隐藏和关闭（2026-12-12） | 打开过 Eruda 的标签页，刷新和之后的网页都会自动启动它；关掉“显示悬浮按钮”又没接键盘时，它的面板收不起来。当前标签页运行着 Eruda 时，原生面板加“隐藏 Eruda 面板”和“关闭 Eruda”。关闭：销毁 Eruda，恢复它替换过的 `console` 等；恢复得不干净就告诉用户，然后重新加载网页；这个标签页之后的网页不再自动启动，直到再次手动打开。开着“在每个网页启动”时，关闭只对当前标签页有效，面板里写明。已做，帮助页已更新 |
| D26 “AI 控制”页（2026-12-12） | 保留苹果系统的端侧网页摘要，先核实它的代码路径不发网络请求；设备上没有可用的 AI 功能时隐藏“AI 控制”入口；帮助页加“AI 功能”一节（Totus 没有云端 AI；唯一的 AI 功能是系统端侧网页摘要，需要支持 Apple Intelligence 的设备和语言；“屏蔽 AI 增强功能”可以关掉它），两个“了解”链接指向这一节；README 写准确：关掉的是 Mozilla 的云端摘要，系统端侧摘要保留。核实结果：摘要用 FoundationModels 的系统模型在本机生成；摘要指令从 Remote Settings 取，Totus 里 Remote Settings 没有客户端，只用随包的默认指令；网页语言用 NaturalLanguage 在本机判断；云端摘要和它的 App Attest 功能开关在 Totus 里固定关闭，Info.plist 里也没有它的地址和密钥，所以没有 Apple Intelligence 时什么摘要都不生成，不会退回云端。CI 的“页面摘要”抓包场景里 App 和网页视图没有访问任何地址（CI 的模拟器生成摘要会出错，真机上摘要能否生成要你确认） |
| D27 外部 Agent 控制（2026-12-12） | 新增 M9“外部 Agent 控制（MCP）”，排在 M8（v0.1.0）之后，现在不做。要求见 M9 |
| D28 书签按配置文件隔离（2026-12-12，修正 D2 里“书签读写固定走默认库”） | 在 M3 里做，按配置文件设置，不用全局开关。非默认配置文件的编辑页里有“书签和固定网站：与默认配置文件共用 / 独立”，默认“独立”，新建的和已有的都按“独立”处理（还没有带配置文件功能的公开版本，测试数据不迁移）；默认配置文件始终用默认库。独立时用这个配置文件自己 `places.db` 里的书签，从空开始，不复制；改回共用时它自己的书签保留但不显示，不合并，再改回独立时重新显示。固定的常用网站、首页里和书签有关的区块、地址栏的书签建议、阅读列表都跟着这个设置走。书签面板顶部写明当前用哪一份。删除配置文件时，如果它有自己的书签，确认框写明会一起删掉；复制只复制这个设置；导出导入带这个设置，不带书签内容。已做：`TotusProfileLibraries` 按配置文件决定用哪一份库，`TotusProfileLibraryStores` 打开各配置文件自己的 `browser.db`（固定网站）和 `ReadingList.db`；书签面板、编辑页、文件夹选择、首页书签区块和常用网站、地址栏建议、阅读模式栏、长按菜单、标签页菜单的“加入书签/固定/阅读列表”都按窗口的配置文件取。仍然进默认库的：从其他浏览器导入的书签、分享扩展加入的书签和阅读列表（扩展里没有配置文件）。“最近用过的书签文件夹”这个偏好是全局的，文件夹不在当前库里时退回“移动设备书签”。单元测试覆盖设置的读写、复制、导出导入、按设置选库、来回切换不合并、删除提示里的数量 |
| D29 书签和固定网站的图标（2026-12-12，补充 D20） | 书签面板和常用网站按窗口的配置文件取图标；以前缓存里没有时，会经过这个配置文件的代理请求书签的完整网址来找图标。共用的书签里有别的配置文件收藏的网址，这会让一个配置文件去访问它从没去过的网站，甚至请求另一个身份专属的网址（比如带账号 ID 的后台页面），网站能借 IP 把两个身份联系起来。规则：显示书签和固定网站时先用这个配置文件自己的图标缓存；缓存里没有时，只有这个配置文件的历史里访问过同一主机（主机名完全相同，`www` 也算不同主机）才联网获取，而且只请求网站根地址（协议 + 主机 + 端口），不请求完整网址；否则显示字母占位图，这时字母图不写进缓存，以免以后访问了这个网站，标签页也一直显示字母。头图（大图）只用缓存。已做：`SiteImageScope.forSitesNotVisited` 标记这类图标，书签面板、首页的书签和常用网站、常用网站库、编辑书签页、地址栏的书签建议、分享菜单顶部都用它；历史查询用 Places 的 `getVisitCountForHost`。CI 抓包场景 `test8ProfilesBookmarks`：默认配置文件里有一个谁都没访问过的 `bookmark.totus.test` 书签，在共用书签的配置文件里打开首页和书签面板，再在独立的配置文件里打开书签面板；这些阶段里 App 和网页视图发出任何请求（包括 DNS 查询）都算失败，任何进程查询 `totus.test` 也算失败 |
| D30 配置文件列表的版本和读不出来时（2026-12-13，PR #1 之后） | PR #1 拣选进 M3 分支（提交 26d9aa3820，作者用 GitHub 的 noreply 地址），PR #1 关闭不合并。版本号低于当前版本的列表自动迁移，迁移前备份原文件；高于当前版本的单独处理。列表读不出来时分三种情况：设备第一次解锁前读不到，不提示，全部不联网，解锁后自动恢复；来自更新版本的 Totus，提示安装新版本，只给“重试”；确实损坏，提示所有网页已暂停加载，给“重试”和“重置”，重置要二次确认（写明只剩不用代理的默认配置文件、网页会直接连网、其他配置文件和它们的 Cookie、历史、书签、代理密码都删除），读不出来的列表改名保留。被拦住期间打开的网页显示 Totus 的说明页，帮助页写明这几种情况。M3 验收顺序：补完这些 → 完整 CI → 新的内部测试包 → 真机测试 → 开 PR 合并到 main（普通合并）（验收顺序已由 D31 调整） |
| D31 开发和 CI 的节奏（2026-12-14） | 优先提高开发效率和真机反馈的速度。内部测试包不再等完整 CI 全部通过，可以和完整 CI 同时开始。CI 分三层（第 3 节）：普通的开发提交默认只跑快速检查；改了测试或 CI 脚本，先用针对性测试单独验证受影响的测试，不再每次都跑两个多小时的完整 CI；完整回归在每日回归、里程碑验收和合并 main 前跑。已经确认属于上游或测试框架的问题单独记录、单独处理（上游的记在 `known-test-failures.txt` 或 `upstream-flaky-tests.txt`，测试框架的记在第 5 节），不阻塞无关的功能开发；不许靠删断言、掩盖失败或跳过关键测试来变绿。代理绕过、隐私泄露、数据隔离、凭据安全、数据损坏这几类问题照旧严格把关，不能记成上游或测试框架的问题放过去。等 CI 的时候继续做别的独立工作。快速反馈（推送后快速检查出结果）控制在 30 分钟以内。M3 验收顺序改为：新的内部测试包和完整 CI 同时开始 → 真机测试 → 看完整 CI 的结果：每个失败要么修好，要么确认是上游或测试框架的问题并记录，上面几类关键问题一个都不能有，Totus 自己的测试不能靠重试通过 → 汇报内部测试包和完整 CI 两个提交之间 App 代码的差异 → 开 PR 普通合并到 main（合并的提交要跑过完整 CI，和验收那次不是同一个提交就再跑一次） |
| D32 真机测试的时机（2026-12-14） | 为了省时间和资源，真机测试只在全部功能做完后统一做一次；M3 的这次真机测试跳过。里程碑验收改为：编译、CI 模拟器验证、单元测试、CHANGELOG 和汇报；要真机确认的项目攒进最后的清单。M3 不单独合并：M4 做完后跑一次完整 CI，M3 和 M4 一起开 PR 普通合并到 main。内部测试包也等最后的真机测试再出 |
| D33 配置文件列表 v2（2026-12-14，M4） | 每个配置文件加指纹设置（是否启用、设备模板、随机种子、语言、时区、WebGL 厂商和渲染器、地理位置）和 WebRTC 模式。列表格式从版本 1 升到 2，按 D30 自动迁移，迁移前备份原文件；已有的配置文件迁移后指纹关闭（读到的都是真实值），WebRTC 为“有代理时关闭”。旧版本的 Totus 读到 v2 列表会提示安装新版本。复制配置文件时复制指纹设置，但换一个新的随机种子，两个配置文件的 Canvas 等指纹不会相同 |
| D34 有代理时的 WebRTC（2026-12-14，M4；2026-12-15 按你的答复改） | WebKit 的 WebRTC 流量（STUN、TURN）不走数据存储的代理（CI 抓包证实），只用 relay 候选地址也照样从本机直连网页指定的 TURN 服务器，所以不做“只允许经过代理的候选地址”，WebRTC 也不放在指纹脚本里处理。每个配置文件的 WebRTC 只有两种：开（只在没设代理时生效）和关。设了代理就强制关闭，不提供“知道风险仍然打开”的选项；编辑页显示“开了代理时始终关闭”，去掉代理后恢复这个配置文件自己的设置。在 WebKit 设置层关：私有属性 `_peerConnectionEnabled`（`PeerConnectionEnabled` 是 embedder 级别，不在 `_features` 里，没有别的入口），让所有 frame（包括 `about:blank`、`srcdoc`、动态创建的 iframe）里都没有 `RTCPeerConnection` 等接口。调用前检查方法是否存在；不存在时不退回到只靠脚本删除，而是让这个配置文件不加载网页并弹窗说明原因（失败即关闭，内部页面除外），CI 的单元测试在当前系统版本上找不到这个方法时直接失败。上游的防泄露脚本照旧加上（也挡住会从本机直连的 WebAuthn 跨站请求）。其他绕开代理的 UDP 通道：WebTransport（这版 WebKit 默认开、Window 和 Worker 里都有）用 `_features` 里的 `WebTransportEnabled` 一起关，同样失败即关闭；网页的 HTTP/3 没有开关，WebKit 只在代理全是 HTTP CONNECT 或 SOCKS5 时不建 QUIC 连接，由 CI 确认：test9Proxy 打开一个支持 HTTP/3 的网站，看响应协议里没有 h3，抓包里代理阶段 App 和 WebKit 进程不能有任何 UDP。自检页 `internal://local/totus/self-check`（配置文件长按菜单“打开隐私自检”）列出主页面、几种 iframe 和 Worker 里的 WebRTC 和 WebTransport，不连任何网站。帮助页写明开了代理的配置文件里网页视频通话用不了。这部分单独验收：自检页和抓包都确认后，删掉 `release-blockers.txt` 里的 WebRTC 条目，M3 加这部分先发 0.1.0-alpha.2，不等整个 M4。验收结果（2026-12-15，CI 运行 49508752485，模拟器）：开着 SOCKS5 代理，主页面、空白 iframe、`srcdoc` iframe、用 HTML 写的 iframe、嵌套 iframe 里都没有 `RTCPeerConnection`，主页面、各 frame 和 Worker 里都没有 WebTransport，候选地址 0 个；HTTP/3 网站的 6 个请求都经过代理答复；自检页的结论是全部关闭；抓包里代理阶段 App 和网页视图进程没有任何连接或 DNS 查询，也没有 UDP，主抓包的 604 个连接和 DNS 查询都能对上进程。已删掉 `release-blockers.txt` 的 WebRTC 条目，内部测试包的说明也去掉了“含已知 WebRTC 泄露”。真机验收时再用自检页和 BrowserLeaks 确认一次 |
| D35 指纹的默认值和模板（2026-12-14，M4；2026-12-15 的收窄见 D37） | 默认配置文件保持真实值（和 Safari 一样）。新建的配置文件默认启用指纹，随机选一个和本机同类（iPhone 或 iPad）、逻辑屏幕尺寸相同的真实设备模板，屏幕数值不会和网页的实际布局矛盾；可以关掉或换模板。UA 里的 Safari 版本始终用本机 WebKit 的真实版本，模板不改它（改了网页能从接口特征看出不一致） |
| D36 M3 单独合并和 0.1.0-alpha.2（2026-12-15） | 按你的答复，M3 用内部测试包 #8 对应的提交（35c434198a，完整 CI 运行 49234493041 通过）单独开 PR #2，普通合并到 main（合并提交 0b6f7fb4de），不含 M4 的改动。0.1.0-alpha.2 = M3 加 D34 的 WebRTC 部分；指纹功能的开关在这个版本默认关闭，新建的配置文件也不带指纹，等 D37 的收窄和评估做完再打开 |
| D37 指纹的收窄（2026-12-15，M4） | 只改能在页面脚本、CSS、Worker 和请求头之间保持一致的项，做不到一致的保持真实值。模板只用和本机同类的（iPhone 上只用 iPhone 模板，iPad 上只用 iPad 模板，iPad 可以用桌面版 UA）；不做 Mac、Android、Chrome、Windows 模板。屏幕尺寸和像素比、UA 里的 Safari 和系统版本、WebGL 厂商和渲染器都保持真实值。语言：Accept-Language 不能按配置文件改就不单独改 `navigator.language`，跟随 App 的语言。时区和噪声要覆盖 Worker（包括 OffscreenCanvas），做不到的在自检页把页面和 Worker 读到的值并排列出。只有新建的配置文件默认打开，默认配置文件始终不改，迁移来的默认关闭。另外评估 WebKit 自带的高级指纹保护能不能按配置文件打开、噪声能不能按配置文件固定，CreepJS 的结果报给你再定默认开哪些项 |
| D38 指纹的评估结果（2026-12-15，M4） | ① 语言：WebKit 的 Accept-Language 由网络进程按它自己的语言生成，所有配置文件共用一个网络进程，`setOverrideLanguages` 只在 Linux 端口（SOUP）传给网络进程，所以不能按配置文件改；`navigator.language` 也不改，网页语言跟随 App。App 在 iOS 设置里单独设语言后请求头会不会跟着变，CI 的 `proxy/language` 和 `proxy/language-app` 两段在模拟器上比对（用 `-AppleLanguages` 启动参数代替设置）：App 语言为英语时请求头 `en-US,en;q=0.9`，网页和 Worker 读到 `en-US`；App 单独设成简体中文后请求头变成 `zh-CN,zh-Hans;q=0.9`，网页和 Worker 读到 `zh-CN`，两处一起变（run 49445355295）。已写进帮助页，真机验收再确认一次。② 时区：WebKit 进程池配置的私有属性 `timeZoneOverride`（iOS 16 起）让这个池启动的网页进程里 `Date` 和 `Intl` 都用这个时区，页面、所有 frame、专用 Worker 和共享 Worker（共享 Worker 跑在发起页面的进程池里）一致。所以时区改由引擎设定：每个时区一个进程池，设了时区的配置文件的标签页用对应的池，脚本里改写 `Date` 和 `Intl` 的代码删掉。方法不存在或没生效时，这个配置文件不加载网页并提示原因（失败即关闭），CI 在当前系统版本上找不到这个方法时直接失败。③ 噪声（Canvas、WebGL 读像素、音频）：WebKit 没有往 Worker 里注入脚本的接口；把 `Worker` 构造函数换成带补丁的 blob 会改变 Worker 的地址、弄坏相对路径的 `importScripts`，也容易被识别，所以不做。Worker 里的 OffscreenCanvas 读到的是真实画布，自检页把页面和 Worker 并排列出。④ WebKit 的高级指纹保护（Safari 无痕浏览那套）：噪声的盐（`Page::noiseInjectionHashSaltForDomain`）按页面、按域名随机生成，不能按配置文件固定，只记结论，不用。⑤ `hardwareConcurrency` 在 Worker 里也读得到，脚本改不了 Worker，所以保持真实值；去掉语言、WebGL 厂商和渲染器的设置。⑥ 结果：同类设备之间网页能读到的差别都不能一致地改，模板实际上只剩名字；指纹现在实际改的是时区、页面和框架里的噪声、地理位置。CreepJS 的结果报给你，再定新建配置文件默认开哪些项、模板这一层还要不要。⑦ CreepJS（CI 运行 49482563935，模拟器，带指纹的配置文件固定种子、时区 America/New_York）：默认配置文件和 Safari 基本一致，差别是多报一个摄像头、没有 Service Worker（navigator 少一个属性，window 少 5 个键）、存储配额不同。带指纹的配置文件：时区在页面和 Worker 里都是 America/New_York，CreepJS 没看出矛盾；但画布被标成“1% rgba noise”，音频的 trap 值从 0.09 变成 15.3（噪声被察觉），headless 从 0% 变成 33%、stealth 从 0% 变成 20%，还报告检测到扩展；屏幕、字体、DOMRect、SVGRect 读到的值不变，哈希却变了（CreepJS 认为这些接口被改过）。结论：引擎层设的时区看不出破绽，脚本加的噪声和替换的函数能被识别 |
| D39 网页上的入口（2026-12-16，M5、M6） | 你让我自己决定。视频列表、扩展商店页的“添加到 Totus”和以后扩展的按钮，都放在网页右下角的浮动按钮里，不放进地址栏：上游地址栏的状态由宏生成 `copy()`，`#if TOTUS` 里加的字段每次状态更新都会被清掉，放进地址栏只能复制约 380 行上游代码或不加开关直接改上游。按钮只在这一页有视频、页面受保护或是扩展商店的详情页时出现，带数量；全是 Totus 自己的代码，上游只加一处挂载 |
| D40 TS 分片的转封装（2026-12-16，M7，取代 D8 里 FFmpeg 的倾向） | 不引入 FFmpeg。TS 用 Swift 自己解复用（PAT、PMT、PES，H.264 和 HEVC 从 Annex B 转成长度前缀并取出参数集，AAC 去掉 ADTS 头并生成 AudioSpecificConfig），再交给系统的 `AVAssetWriter` 原样写进 MP4，不重新编码。fMP4 的 HLS、DASH 直接拼接；画面和声音分开的也用 `AVAssetWriter` 合成。其他编码（MP3、AC-3 等）不转，按原样把分片拼成 `.ts` 保存并说明。理由：不带第三方二进制，不需要 LGPL 的动态库、重新链接说明和工程文件改动，App 不变大；代码全部可以单元测试 |
| D41 新建配置文件的指纹默认值（2026-12-16，M4，#79） | 你让我自己决定。CreepJS 证实脚本加的噪声和替换过的函数能被识别，引擎层设的时区看不出破绽（D38）。所以：噪声改成每个配置文件单独的开关，新建的配置文件默认关，打开时说明网站可能察觉；时区默认跟随本机，位置默认“询问”（和 Safari 一样），都由你按需改；设备模板不出现在界面上（只剩名字，数据里保留）。早先保存过指纹设置的配置文件保留噪声（读入时没有这一项按打开处理）。指纹功能的开关改为默认打开 |
| D42 扩展包的解压（2026-12-16，M5） | 你让我自己决定。基于系统 Compression 框架自己写最小的 ZIP 读取器：只支持“存储”和 Deflate，检查中央目录、本地文件头和大小上限，拒绝绝对路径、`..` 和符号链接，不引入第三方库、不改工程文件 |
| D43 网页 Service Worker 的替代（2026-12-16） | 不做替代实现。没有 `web-browser` 权限时网页没有 Service Worker（D16），帮助页和 README 写明影响；扩展的后台按 M5 改写成后台脚本 |
| D44 扩展的窗口、权限和管理页（2026-12-16，M5） | 你让我自己决定。App 的一个窗口在扩展看来是普通和无痕两个窗口，扩展要求新窗口时在当前窗口里开标签页（iPhone 上没有多窗口，iPad 的新窗口要经过系统场景，扩展无法控制）。扩展运行中请求的权限和网站，允许后记进扩展列表，下次启动和这个扩展所在的其他配置文件都生效；管理页可以逐项撤销，扩展需要时可以再次询问。选项页在新标签页里打开：扩展在当前配置文件里运行就用当前配置文件，否则用它运行的第一个配置文件。手动检查更新只用于从扩展商店安装的扩展，只在点按时连接商店，经过当前窗口的配置文件的代理，不带 Cookie；商店的版本号和已装的相同就提示已是最新，不同就弹出确认页（列出新版本的权限和网站），确认后替换文件：ID、存储、运行的配置文件和已授予的权限都保留，新版本必需的权限一并授予；保存失败时恢复原来的文件。管理页不显示扩展来自哪个商店。安装和管理的入口都有了，功能开关 `webExtensions` 改为默认打开（没装扩展时网页里没有扩展接口） |
| D45 视频下载任务和界面（2026-12-16，M7） | 你让我自己决定。视频流在视频列表里按清晰度下载，下载前第一次提醒只下载有权保存的内容。任务一次跑一个，只在前台跑：切到后台停下，回到前台或重新启动后从已下载的分片接着下（不用后台 `URLSession`，分片多且要转封装）。每个请求经过任务所在配置文件的代理和 Cookie，带标签页的 UA 和网页会带的 Referer；配置文件被删除时任务一起删除，代理连不上就失败，不改直连。任务列表存在 `Application Support/Totus/MediaDownloads/tasks.json`（版本 1，不进备份）；无痕标签页的任务不写进列表，结束无痕浏览时删除。设备第一次解锁前读不到列表时不删任何分片，之后再读；列表损坏时从空列表重新开始。“下载”页把任务放在文件列表上面（表格的头部视图，比在上游的分区里插一个分区改动少）；MP4、M4V、MOV 用 App 里的 `AVPlayerViewController` 播放，可以分享、存到相册（只请求“添加照片”权限）、存到“文件”。`.ts` 文件照旧交给分享。界面都有了，功能开关 `mediaSniffing` 改为默认打开 |
| D46 移除配置文件代理（2026-12-20，v0.1.0-alpha.2，PR #3） | 提交 de23f8d7 删掉配置文件的 HTTP、HTTPS 和 SOCKS5 代理设置、认证和转发逻辑，网页、扩展和下载都用系统网络设置，取代 D34 里有代理时的规则。列表格式升到版本 3，迁移时去掉代理；旧列表里有代理时，所有网页和下载先暂停，确认后才联网，那些配置文件的 WebRTC 保持关闭。为从旧版升级的用户保留：迁移、联网提示、清理钥匙串里的 `totus.proxy-credential`、导入旧文件时忽略 `proxy`，以及配置文件不可用时断网的 `TotusProfileRoutes` |
| D47 清理不实用的功能（2027-01-01） | 你要求找出并列出不实用、做不好的功能，说可能需要删掉其中一部分。这一批删什么是我选的，还没有经你确认，单独一个提交，可以整个撤销；其余候选等你决定。删的是本项目自己的测试已经证明达不到目的的：画布、WebGL 和音频噪声，连同随机种子和“重新生成噪声”（CreepJS 能认出噪声，headless 从 0% 升到 33%、stealth 从 0% 升到 20%，Worker 里读到的仍是真实画布，见 D38）；只剩名字的 44 个设备模板。取代 D33、D35 和 D41 里相应的部分。时区和位置保留。旧数据里的 `templateID`、`seed`、`addsNoise` 读取时忽略，下次保存时去掉，列表和导出文件的版本不变；以前开着噪声的配置文件，网页改为读到真实值。另外补上 D7 和 D16 漏掉的入口，只隐藏，代码保留：设置里的“设为默认浏览器”和“通知”、首页主菜单的默认浏览器横幅、空书签页的“登录同步服务”、搜索设置的“搜索同步的标签页”、分享扩展的“发送到设备” |

协议约束的补充：不引入 GPL 协议的**代码**依赖；过滤列表这类随附的**数据文件**可以是 GPL 或 CC 协议，但要单独存放并写明协议。

## 5. 已知问题

开发和 CI 里还没查清、先记下来的问题。面向用户的限制写在帮助页的“已知限制”里，发布前必须解决的写在 `scripts/totus/release-blockers.txt`。

| 问题 | 现在的处理 | 什么时候再看 |
| --- | --- | --- |
| `TabWebViewTests` 的泄漏检查在 Totus 上失败得比上游原版多（`-test-iterations 25` 的对照里 4.0% 对 1.75%）。查过不是泄漏，是 WebKit 等到下一次 Core Animation 提交才放开网页视图（见 CHANGELOG）。Totus 里在测试等待的 1 秒内就收到第一次图层树的网页视图更多，原因没查清 | 相关的 4 个测试按规则列在 `upstream-flaky-tests.txt` | 下次同步上游时：在新基线和 Totus 上各用 `totus-baseline.yml` 跑 25 次 `TabWebViewTests` 对比，差距还在就继续查 |
| CI 的 User-Agent 对照一步慢：xcodebuild 要 6 到 13 分钟才开始跑测试，这段时间几乎不打印日志 | 不影响结果，先不查 | M3 验收以后 |
| 装好后第一次启动时，网页要等拦截列表编译完才显示：CI 运行 49234493041 里 iPhone 和 iPad 被链接冷启动后，页面响应到提交隔了 15 和 16 秒，正好是 App 编译 8 个 Disconnect 列表的时间（12 秒），之后的访问只隔 0.5 到 2 秒 | 记录；真机上分别测第一次启动和以后的冷启动 | 真机结果出来以后：只有第一次慢就按上游的行为记下，以后的冷启动也慢再查 |
| GitHub 托管的 macOS 运行器有时分不到：2026-12-14 内部测试包的运行 49249412763 里，打包任务排队约 15 分钟后被取消（“The job was not acquired by Runner of type hosted even after multiple attempts”）。同一时段别的 macOS 任务照常运行，不是这个仓库的并发上限。同一天第二次：快速检查 49262048425 的模拟器任务排队 15 分钟后同样被取消，同时手动启动的针对性测试 49262204223 等了 5 分钟就分到了运行器。第三次：针对性测试 49329385717 排队 15 分钟后被取消。2026-12-16：完整 CI 49773101423 的模拟器任务连续两次（UTC 10:17 和 10:40 开始排队）各等 15 分钟后被取消，同一时段内部测试包 49773105656 照常分到运行器 | 重新触发（运行 49252354447 正常分到了运行器；49262048425 和 49329385717 重新运行失败的任务，马上分到） | 再出现时记下时间；经常出现就把等待时间算进反馈周期里汇报 |
| 测试框架：XCUITest 在链接预览的网页视图上读界面很慢。抓包的代理场景长按测试图片（图片在链接里，WebKit 只给链接出菜单）后，“拷贝图像”“存储图像”的点按在通过的运行 49445355295 里各等了约 110 秒；2026-12-15 的运行 49482563935 和 49493374643 机器更慢，点“存储图像”时读界面超时（Failed to get matching snapshots），后面的 WebRTC、HTTP/3、自检和语言几段没跑到。关掉链接预览后（运行 49501357183）每次长按仍要约 130 秒，下载提示 30 秒没等到。运行 49508752485 加了每分钟一次的负载记录：宿主的平均负载 200 到 470，最忙的是模拟器的系统进程（Family、diagnosticd、健康和新闻的小组件）和 WebKit 进程，不是 Totus 在空转 | 代理场景用启动参数 `TotusTestNoLinkPreviews` 关掉链接预览，长按只出菜单；下载提示和整段的等待从 30 秒放宽到 90 秒。所有检查不变。预览的网页视图用的是标签页的配置（同一个数据存储和代理），`tab_requests.py` 本来也不查预览的请求。运行 49508752485 整段通过 | 上游或 Xcode 更新后 |
| 测试框架：上游的全局标签页事件处理器整次测试只建一次，用第一个建标签页管理器的测试的 profile。测试的 `MockProfile` 带同步账户，`AccountSyncHandler` 就在以后每个标签页事件 5 秒后去依赖容器里取 `WindowManager`，容器已被下一个测试重置时测试宿主崩溃（运行 49262048425、49262204223、49274629722，崩溃报告里的调用栈是 `storeTabs()` ← `performClientsAndTabsSync()` ← `MainActorDebouncer`） | 已修：ClientTests 的主类 `TotusTestBundle` 在任何测试之前用没有同步账户的 profile 建好这些处理器，回归测试 `TotusTestBundleTests`；App 代码不变 | 再有测试宿主崩溃时先看 CI 打印的崩溃报告 |
| `TotusDataScopeTests/testCookiesClearable_forAProfile_clearsOnlyItsStore` 只跑 Totus 测试时用了 529、786 和 968 秒（运行 49262204223、49262048425、49274629722），其余 Totus 测试加起来约 12 分钟。主线程没有卡住，测试没有失败，等的是 WebKit（非持久数据存储的 cookie 读写和清除只经过网络进程）。只跑这一个类也慢（运行 49320756567：725 秒，第一次写 cookie 506 秒，第二次 7 秒，清除 191 秒，读 19 秒和 1 秒），所以和前面跑过的测试无关，每次调用网络进程都可能等很久。同样只跑这一个类，运行 49329385717 只用了 45.5 秒（写 cookie 0.1 秒，清除 44.3 秒，读 0.5 秒），没到打印 WebKit 日志的 120 秒，所以还没有日志。时间相差很大，看不出规律。快速检查 49534856120 里又用了 724.6 秒（第一次写 cookie 652 秒），超过新加的单个测试时间上限（600 秒）判为失败，单独重跑通过 | 查明之前照常运行，断言不变：这个测试查的是按 profile 清除 cookie，属于数据隔离，不能跳过。测试按步骤记时，CI 打印用了 120 秒以上的单元测试运行期间 WebKit 的日志。CI 给 ClientTests 加了单个测试的时间上限（默认 600 秒，最多 1800 秒），用来发现卡住的测试；这个测试自己设 `executionTimeAllowance = 1800`，断言不变 | 下一次快速检查和只跑 `TotusDataScopeTests` 的针对性测试出结果以后 |
| 测试框架：快速检查 49692187886 里 `TotusWebExtensionEvaluationTests/testStorageLocal_isSeparatePerControllerIdentifierAndKeptAcrossLoads` 第一次失败、重试通过：第二个控制器的后台 65 秒没加载完。它前面同一个类的 Service Worker 评估测试故意只给 `background.service_worker`，后台加载失败（WebKit 报 “The background content failed to load”）而 `loadBackgroundContent` 一直不返回；重试时只跑存储这一个测试，每次加载约 1 秒。卸载控制器时模拟器还报 “Failed to terminate process … Client not entitled”，通过和失败的那次都有 | Service Worker 评估只在手动开 `extension_checks` 的运行里跑（它只打印结果，没有断言；结论已记在 M5）。App 里不会有只带 Service Worker 后台的扩展：安装时都改写成后台脚本。存储测试和它的断言不变 | 存储测试再失败就单独查，看是不是卸载控制器本身的问题 |
