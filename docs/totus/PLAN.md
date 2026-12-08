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
3. **功能开关**：Totus 的新功能不走 Nimbus，用本地的 `TotusFeature` 枚举（存在 UserDefaults，有默认值），设置里有“实验功能”页面可以切换。
4. **同步上游**：仓库保留上游完整历史。本地加 `upstream` remote（`scripts/totus/sync-upstream.sh` 负责添加和合并），定期把上游 `main` 合并进来，不做 rebase。
5. **并发与代码风格**：新代码遵守 Swift 6 严格并发（UI 和 WebKit 相关代码标 `@MainActor`，跨线程的模型实现 `Sendable`），沿用仓库的 `.swiftlint.yml`，新文件都加 MPL-2.0 协议头。界面文字全部放进 `Client/Totus/Resources/{en,zh-Hans}.lproj/Totus.strings`。
6. **编译验证**：我这边是 Linux 容器，没有 Xcode。编译、单元测试和模拟器验证都通过 GitHub Actions 的 `xcode-27` 运行器（Xcode 27.1）完成；真机验证需要你在自己的设备上做，每个里程碑都会附一份真机检查清单。

## 2. 各里程碑方案

### M1 改名、去 Mozilla 化、精简 App 扩展、CI 出 IPA

- **ID 与签名**：新建 `firefox-ios/Client/Configuration/Totus.xcconfig`，集中定义
  `TOTUS_BUNDLE_ID_PREFIX = io.github.zhikkz.totus`，由它派生 `MOZ_BUNDLE_ID`、App Group（`group.io.github.zhikkz.totus`）、钥匙串组、`MOZ_PUBLIC_URL_SCHEME = totus`、内部 scheme、显示名 `Totus`；`Fennec.xcconfig` 和 `Firefox.xcconfig` 末尾各 include 一行。工程里写死的 `DEVELOPMENT_TEAM = 43AQ936H96` 改成空，由使用者在 Xcode 里选自己的 Team。另加 `Totus`（Release）和 `TotusDebug` 两个 scheme。
- **最低系统**：App 目标的 `IPHONEOS_DEPLOYMENT_TARGET` 改成 18.4。BrowserKit 包的 platform 不动，新模块用 `@available(iOS 18.4, *)`。
- **App 扩展**：只从 `Client` 的 “Embed App Extensions” 和依赖里拿掉 ActionExtension、CredentialProvider、NotificationService、WidgetKitExtension、Sticker。目标本身先留在工程里，以减少 pbxproj 冲突。Entitlements 删掉 `aps-environment`、`web-browser`、`browser.app-installation`、`autofill-credential-provider`、`multipath`、`associated-domains`；Info.plist 删掉 SKAdNetwork、归因端点、Sentry、Nimbus、LiteLLM、后台任务标识、`remote-notification` 后台模式。
- **改名**：`scripts/totus/rebrand_strings.py` 批量处理所有 `.strings`/`.stringsdict`（只改值，不改键）、`Strings.swift` 的英文默认值和 `InfoPlist.strings`；`AppName.shortName` 在 `#if TOTUS` 下返回 “Totus”。只用在已关闭功能里的字符串（Mozilla 账号、Pocket、Relay 等）也一起替换，保证即使漏关某个入口也不显示 Mozilla。做完抽查 zh-CN、zh-TW、en、ja、de、ru，然后用脚本扫一遍整个 `.app` 包，确认没有残留的 “Firefox”/“Mozilla” 可见文字。
- **图标**：原创的占位 Totus 图标（几何字母 T），覆盖 `AppIcons.xcassets`、`LiquidGlassAppIcons`、wordmark、首页 logo、启动页、关于页。`firefox-ios/Client/Assets/README.md` 写明各图尺寸。删掉其余带狐狸的备选图标。
- **切断后端**（都放在 `#if TOTUS` 下）：
  - 不调用 `Viaduct.shared.initialize`，这是 Rust 组件所有网络请求的总闸，加单元测试保证它不会被调用；
  - Glean 永不初始化，`TelemetryWrapper` 改成空实现，设置里的“发送使用数据”等开关隐藏；
  - BrowserKit 去掉 sentry-cocoa 依赖，`SentryWrapper` 改成空实现；
  - Nimbus 用 `NimbusDisabled`（只用 FML 里的默认值），首个版本按需要用本地覆盖值打开或关闭个别上游功能；
  - Remote Settings 从不同步，追踪保护列表、密码规则等只用 App 包里的内置数据；
  - 隐藏并关闭：账号与同步、推送、首页故事和赞助内容、Firefox Suggest、Relay、Mozilla VPN、AI 摘要和快速回答、翻译、网页兼容性报告、小调查、在线壁纸、热门搜索；
  - 搜索：新增 `TotusSearchEngineProvider: SearchEngineProvider`，内置 Google、Bing、DuckDuckGo、百度（图标随包），自定义引擎沿用上游已有功能。
- **CI**：
  - `totus-ci.yml`：推送到开发分支时在模拟器上编译并运行 Totus 单元测试，然后在模拟器里启动 App 截图；
  - `totus-release.yml`：推送 `v*` 标签时用 `xcodebuild archive CODE_SIGNING_ALLOWED=NO` 打包，生成 `Totus-<版本>.ipa` 和 SHA-256，上传到 Release。
- **抓包验证**：在 CI 的模拟器里用 mitmproxy 代替 Proxyman 或 Charles。脚本化地完成启动、空闲 2 分钟、打开 example.com 等几个页面，然后断言没有访问 mozilla.org、mozilla.com、mozilla.net、firefox.com、mozaws.net、mozgcp.net、sentry.io、adjust 等域名。日志作为 CI 产物保存。你也可以在 Mac 上用 Proxyman 复核。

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

### M3 多配置文件和代理（涉及数据结构，开工前要你确认，见 D2、D3）

- **模型**：`BrowsingProfile { id: UUID, name, color, note, fingerprint, proxy, createdAt }`，存成 App Group 里的 `totus/profiles.json`。代理密码存钥匙串，不写进 JSON。“默认配置文件”使用原来的 `WKWebsiteDataStore.default()` 和原来的数据库，所以老数据不用迁移。其他配置文件使用 `WKWebsiteDataStore(forIdentifier: id)`。
- **标签**：`TabData` 增加可选字段 `profileID`（旧数据解码为 nil，即默认配置文件）。`TabConfigurationProvider` 按标签所属的配置文件选数据存储和 WebExtension 控制器。标签托盘和 iPad 顶部标签栏显示配置文件颜色。
- **历史**：每个非默认配置文件一份独立的 Rust Places 库（`profile.profile/totus/<id>/places.db`）。新增 `ProfileScopedPlaces`，按配置文件返回对应的 `RustPlaces`，上游约 40 处 `profile.places` 调用中涉及历史的改成通过它取。书签默认仍读写默认库，即全局共享；设置里打开“按配置文件隔离书签”后改用各自的库。
- **删除和复制**：删除时关闭该配置文件的标签，调用 `WKWebsiteDataStore.remove(forIdentifier:)`，再删掉它的库文件和钥匙串条目。复制时新建 UUID，复制指纹参数和代理，不复制 Cookie。
- **导入导出**：JSON 格式，带版本号。勾选“包含 Cookie”后才导出 Cookie，并弹窗说明其中有登录凭据。
- **代理**：用 Network 框架的 `ProxyConfiguration(httpCONNECTProxy:)` 和 `ProxyConfiguration(socksv5Proxy:)`，再调用 `applyCredential(username:password:)`。切换代理的流程：保存该配置文件下所有标签的 `interactionState` → 销毁这些 WebView → 设置新的 `proxyConfigurations`，并沿用上游 VPN 代码里追加 OHTTP 配置、强制重建连接池的做法 → 重建 WebView 并恢复状态。下载器的 URLSession 也使用同一个代理（`URLSessionConfiguration.proxyConfigurations`）。

### M4 指纹参数和自检页

- `TotusFingerprint` 模块里放：设备模板库（iPhone、iPad、桌面 Safari；每个模板包含型号、系统版本、屏幕尺寸、像素比、UA、`platform`、`maxTouchPoints`、`hardwareConcurrency` 等）、由配置文件种子决定的随机数生成器，以及一致性校验（UA 和 `platform`、触点数、屏幕要匹配，时区和语言要合法等）。单元测试覆盖所有模板和随机生成的结果。
- 注入脚本 `atDocumentStart`、所有 frame、`.page` world：
  - 被改写的函数用 Proxy 包装原生函数，同时改写 `Function.prototype.toString`，让它们返回 `[native code]`；属性描述符照原生复制，getter 挂在原型上；
  - 对 `about:blank`、`srcdoc` 和动态创建的 iframe，在 `contentWindow` 第一次被访问时同步补上覆盖；
  - 时区：改写 Intl 和 Date 的相关方法，并保证它们彼此一致；
  - Canvas、WebGL readPixels、音频：加由种子决定的噪声；
  - WebRTC 两种模式：禁用；或只允许经过代理的候选地址（过滤非 relay 的 ICE candidate）；
  - 地理位置：拒绝，或返回固定坐标。
- `customUserAgent` 在原生层设置，保证请求头和 `navigator.userAgent` 一致；界面写明 Accept-Language 改不了。
- 自检页 `internal://local/totus/fingerprint`：列出当前生效的各项值，附 browserleaks 和 CreepJS 链接，并写明这项功能的局限（Worker 里读到的是真实值；TLS、HTTP/2、IP、DNS 由系统决定）。

### M5 浏览器扩展

- 每个配置文件一个 `WKWebExtensionController`，用 `WKWebExtensionController.Configuration(identifier: profileID)` 建持久化配置，让扩展自己的存储也按配置文件隔离。这一点需要先在模拟器上写一个小测试确认：两个控制器加载同一个扩展，`storage.local` 是否真的分开。
- 让 `Tab` 实现 `WKWebExtensionTab`，用一个窗口适配器实现 `WKWebExtensionWindow`；标签打开、关闭、激活、加载完成时调用控制器的 `didOpenTab`、`didCloseTab`、`didActivateTab`、`didChangeTabProperties`。实现 `WKWebExtensionControllerDelegate` 处理新建标签、打开选项页、显示弹出页和权限请求。
- 安装：`.zip`、`.xpi` 直接解压，`.crx` 去掉 CRX2 或 CRX3 文件头再解压，然后解析 manifest、检查兼容性（列出不支持的接口，例如阻塞式 `webRequest`），弹出权限确认，解压到 `Application Support/Totus/Extensions/<id>/`，再用 `WKWebExtension(resourceBaseURL:)` 加载。
- 商店：识别 Chrome 应用商店（`chromewebstore.google.com/detail/*/<id>`）和 Firefox 附加组件网站（`addons.mozilla.org/*/addon/<slug>`）的详情页，在地址栏旁显示“添加到 Totus”。CRX 从 Google 公开的 `clients2.google.com/service/update2/crx` 地址下载；XPI 先通过 AMO 公开 API 查到下载地址再下载。这些都只在用户点了按钮之后才发请求。
- 扩展管理页：启用或停用、按配置文件启用、查看和修改权限、选项页、删除、显示 MV2 或 MV3。扩展默认不在隐私标签中运行。只做手动检查更新。

### M6 视频嗅探和直链下载 / M7 HLS、DASH 和下载管理

- 嗅探脚本放在隔离 world 运行，负责扫描 DOM 和 MutationObserver、PerformanceObserver。改写 `fetch`、`XMLHttpRequest.open`、`HTMLMediaElement.src`、`MediaSource`/`SourceBuffer.appendBuffer`、`requestMediaKeySystemAccess` 的钩子必须在页面环境，通过带令牌的桥接把结果传给隔离 world。
- 原生层：在 `navigationResponse` 里按 MIME 类型把视频主文档直接交给下载器；地址栏旁显示视频数量角标。
- 受保护内容：页面调用了 EME、出现 `WebKitMediaKeys`，或者 m3u8 里有 `KEYFORMAT="com.apple.streamingkeydelivery"` 或其他非 AES-128 的 `#EXT-X-KEY`，就标记为“受保护内容，不支持下载”，并立即停止对这个页面的收集。
- `TotusMedia` 模块：M3U8 解析（主播放列表、媒体播放列表、`EXT-X-MAP`、`EXT-X-KEY`、`EXT-X-BYTERANGE`、`ENDLIST`）、MPD 解析（SegmentTemplate、SegmentList、SegmentBase）、标准 AES-128-CBC 解密（CommonCrypto）、分片调度（并发数可调、重试、进度持久化）、fMP4 拼接。所有解析器都有单元测试。
- 直链：后台 `URLSession`，用 resumeData 断点续传。HLS 和 DASH 在前台下载；每个分片写完就记录进度，App 回到前台后接着下。
- 封装：分片是 TS 时，用自己编译的 LGPL FFmpeg（动态 xcframework，只启用 mpegts、mov、mp4、hls、dash 的解封装和封装，以及 aac、h264、hevc 的 parser；`--disable-gpl --disable-nonfree`），只做 `-c copy` 转封装。FFmpeg 的编译脚本、源码地址和协议都随仓库提供（满足 LGPL 的要求）。
- 下载管理页：在上游 `DownloadsPanel` 的基础上加一个“任务”分区，支持暂停、继续、重试、删除；内置 AVPlayer 播放；可以导出到“文件”、存到相册、分享。第一次使用时弹出使用提醒。

### M8 README、侧载源、v0.1.0

- 中英文 README，包括安装、限制、隐私、视频下载使用提醒、指纹功能的能力和局限、扩展兼容性表格。
- AltStore 格式的源文件 `altstore/source.json`，由 Release 工作流自动更新后提交回仓库。

## 3. 测试策略

- BrowserKit 里的 `Totus*` 模块：XCTest 单元测试，CI 用 `xcodebuild test -scheme BrowserKit-Package` 运行。纯逻辑的部分（M3U8 和 MPD 解析、CRX 解包、指纹一致性）我在 Linux 上也会用 swift 工具链先跑一遍。
- `ClientTests` 里新增 `TotusTests` 组：配置文件隔离、桥接令牌校验、搜索引擎列表、Viaduct 和 Glean 没有被初始化。
- 注入脚本：用 Node 加 jsdom 写单元测试（`npm run test:totus`），覆盖 toString 伪装、时区一致性、DRM 检测等。
- 端到端：CI 模拟器里的 XCUITest 冒烟测试，加上 M1 的抓包验证。真机部分附清单由你执行。

## 4. 待你决定的事项

| 编号 | 问题 | 选项 | 我的建议 |
|---|---|---|---|
| D1 | 遥测和统计怎么“删除” | A. 让它们失效：不初始化 Glean、Nimbus 不联网、不初始化 Viaduct、删掉 Sentry 依赖、隐藏设置项，上游的打点代码留在原处但永远不上报。B. 物理删除：删掉全部遥测代码和 Glean 生成的代码（几百个文件、上千处调用） | **A**。B 会让以后几乎没法合并上游，而 A 也能用抓包和单元测试证明不会发出任何数据。Glean 的库作为 Rust 组件的依赖仍会被链接进来，但不会初始化 |
| D2 | 配置文件的历史和书签怎么存（涉及新增数据库文件和 `TabData` 新字段） | A. 默认配置文件沿用原数据库，其他配置文件各自一份 `places.db`；书签默认读写默认库，可选按配置文件隔离。B. 所有配置文件共用一个库，按标记区分（要改 Rust 的数据结构，做不到） | **A**。老数据不用迁移；`TabData.profileID` 是可选字段，旧版本数据可以直接读取 |
| D3 | 标签托盘怎么显示多个配置文件 | A. 托盘顶部有配置文件切换器，默认只显示当前配置文件的标签，另有“全部”视图，用颜色区分。B. 始终显示全部标签，只用颜色区分 | **A**，符合“打开的标签按配置文件隔离” |
| D4 | 内置的 Disconnect 追踪拦截列表协议是 CC BY-NC-SA 4.0，不在 MIT、BSD、Apache、LGPL 范围内 | A. 保留，在 THIRD_PARTY_NOTICES 写明协议和“非商业”限制。B. 删除，追踪拦截改为依赖扩展（如 uBlock Origin Lite），或者换一份协议宽松的列表 | 倾向 **B**，严格符合你的协议约束；但这会去掉上游原有的增强型追踪保护，属于删除较大原有功能，所以需要你确认 |
| D5 | Rust 组件的 XCFramework 构建时从 Mozilla CI 下载，旧产物可能过期 | A. 把当前版本的 zip 镜像到本仓库的 Release，`Package.swift` 改为指向它（校验和不变）。B. 在 CI 里从 application-services 源码自己编译。C. 保持原样 | **A**，简单，可以复现，以后同步上游时再更新镜像 |
| D6 | 仓库目前是私有的，私有仓库的 macOS 运行器按 10 倍计费分钟数，完整编译一次大约 30 到 60 分钟 | A. 尽快改成公开（标准运行器免费）。B. 先保持私有，CI 只在打标签或手动时运行 | 取决于你；公开前我会先完成 M1 的去品牌化 |
| D7 | 依赖 Mozilla 服务、需要删除或隐藏的较大上游功能：账号与同步、凭据提供扩展、小组件、通知、Mozilla VPN、Relay、AI 摘要和快速回答、翻译（模型从 Mozilla 下载）、首页故事、在线壁纸、网页兼容性报告 | A. 用编译开关和功能开关隐藏，代码留在原处。B. 删除代码 | **A**，原因同 D1 |
| D8 | FFmpeg 来源 | A. 自己写脚本编译 LGPL 版的动态 xcframework。B. 用社区维护的分支 | **A**，组件和协议完全可控（到 M7 再定细节） |
