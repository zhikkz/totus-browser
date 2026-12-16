# Totus

> [!WARNING]
> **项目还在开发中，没有正式版。** Releases 里只有开发测试版，功能没有完成，请勿日常使用。
>
> **Totus 与 Mozilla 无关联。** 它基于 Firefox for iOS 源码修改，不是 Mozilla 的产品，也没有得到 Mozilla 的认可。

Totus 是一款 iOS 和 iPadOS 浏览器，网页由系统的 WebKit（WKWebView）渲染。

基于 Firefox for iOS 源码修改，与 Mozilla 无关联。Firefox 是 Mozilla 基金会的商标。

目前完成到 M7：开发者工具、多配置文件和代理、指纹设置、浏览器扩展、视频嗅探和下载都已写好，正在做发布前的检查和真机测试，之后发布 v0.1.0。进度见 [CHANGELOG.md](CHANGELOG.md)，整体方案见 [docs/totus/PLAN.md](docs/totus/PLAN.md)。

## 功能

保留上游的标签页、书签、历史、密码管理和下载，另外新增：

| 功能 | 状态 |
| --- | --- |
| 开发者工具：页面内的 Eruda 控制台，原生面板查看响应头、源代码、Cookie（含 HttpOnly）、存储，运行 JavaScript，网页检查器开关。见[帮助](docs/help.md#developer-tools) | 已完成（M2） |
| 多配置文件：每个配置文件有独立的网站数据、历史、书签和代理（HTTP、HTTPS、SOCKS5），代理连不上时不直连；用代理时网页里没有 WebRTC 和 WebTransport。见[帮助](docs/help.md#profiles) | 已完成（M3） |
| 指纹设置：按配置文件设时区、位置和画布、WebGL、音频噪声，附隐私自检页，用于隐私保护和兼容性测试。见下面的“指纹功能的能力和局限” | 已完成，待真机测试（M4） |
| 浏览器扩展（WKWebExtension）：从扩展商店的详情页或本地文件安装，按配置文件启用，管理权限，手动检查更新。见[帮助](docs/help.md#extensions) | 已完成，待真机测试（M5） |
| 视频嗅探和下载：整段文件、HLS、DASH，分段合并成一个文件，TS 原样转成 MP4；受 DRM 保护的内容不支持下载。见[帮助](docs/help.md#video-downloads) | 已完成，待真机测试（M6、M7） |
| 外部 Agent 控制（MCP）：电脑上的 Agent 通过 USB 端口转发操作 Totus 的标签页，默认关闭，按配置文件逐个授权 | 计划中（M9，v0.1.0 之后） |

## 视频下载使用提醒

- 只下载你有权保存的视频。很多网站的服务条款和所在地的版权法不允许下载，是否可以下载由你自己确认并负责。
- 受 DRM 保护的内容（FairPlay、Widevine、PlayReady 等，或网页用了 EME）一律不读取、不下载，只显示“受保护内容，不支持下载”。Totus 不破解任何加密，也不实现任何网站专用的签名算法或接口。
- 读取和下载都经过视频所在标签页的配置文件（代理、Cookie、UA），只在你点了按钮之后发出请求。视频流只在 Totus 开着时下载。

## 指纹功能的能力和局限

- 能改的：每个配置文件的时区（由 WebKit 设定，页面、frame 和 Worker 一致）、位置（询问、始终拒绝或固定位置），以及可选的画布、WebGL 和音频噪声。默认配置文件始终用本机的真实值。
- 不改的：屏幕尺寸、User-Agent、语言、处理器核心数和图形芯片名称。它们在页面、Worker 和请求头里都读得到，只改一部分反而更容易被识别。
- 局限：噪声能被察觉（Worker 里读到的画布没有噪声，被替换的函数能被 CreepJS 这类检测识别）；网站还能从 IP 地址、TLS 和 HTTP/2 的握手特征、网页里没有 Service Worker 等地方区分设备和浏览器。Totus 不保证你不被识别。
- 只用于隐私保护和兼容性测试。设置只保存在本机，不上传。

## 扩展兼容性

下表是 CI 在 Xcode 27.1 的 iOS 模拟器里实测的结果（2026-12-16，运行 49754141390）：按“添加到 Totus”的流程从两个扩展商店下载、安装到一个配置文件，再看后台能不能启动、按钮和弹出页在不在。这只说明扩展能装上、能启动；在网页上的实际效果（拦广告、深色、跳过赞助片段、登录和填充密码）还要在真机上确认，见 [docs/totus/DEVICE-TEST.md](docs/totus/DEVICE-TEST.md)。检查用的测试在 `firefox-ios/firefox-ios-tests/Tests/ClientTests/Totus/TotusExtensionStoreChecks.swift`，手动运行 CI 时选 `extension_checks` 就会跑。

| 扩展 | Chrome 网上应用店 | Firefox 附加组件 | 说明 |
| --- | --- | --- | --- |
| uBlock Origin Lite | 可以安装，后台正常（2026.1214.1444） | 可以安装，后台正常（2026.1214.1444） | 用 `declarativeNetRequest` 拦截。WebKit 不支持 `userScripts`（Chrome 版还有 `offscreen`），依赖它们的功能不能用 |
| Dark Reader | 可以安装，后台正常（4.9.135） | 可以安装，后台正常（4.9.137） | 在测试页上没有看到网页变暗，要在真机上确认 |
| SponsorBlock | 可以安装，后台正常（6.1.6） | 可以安装，后台正常（6.1.7） | 只在 YouTube 上起作用 |
| Bitwarden | 不能安装（2026.11.1） | 能装上，但后台启动出错（2026.11.1） | Chrome 版的 Service Worker 后台没法改成后台页面运行。Firefox 版的后台在 30 秒内没有启动完，报错 `this.device` 为空，目前不能用 |
| 1Password | 能装上，后台启动时报错（8.12.50.20） | 能装上，后台启动时报错（8.12.48.25） | WebKit 没有 `chrome.notifications` 接口，后台启动时报错，能否登录和填充要在真机上确认 |

说明：

- Chrome 版的扩展大多只用 Service Worker 做后台，Totus 安装时改成后台页面运行（见[帮助](docs/help.md#extensions)）。Firefox 版的第 2 版扩展原本让后台一直运行，iOS 上后台空闲时会停下，安装时改成这种方式。确认页会写明这些改动。
- WebKit 不支持阻塞式 `webRequest`，靠它拦截请求的扩展不能拦截。

## 隐私

- 没有遥测、崩溃上报、统计分析和广告，也没有远程配置和远程实验。
- App 只访问你打开的网页，以及你选择的搜索引擎（输入时的搜索建议）。不连接开发者或 Mozilla 的任何服务器。
- 依赖 Mozilla 服务的功能（账号与同步、推送、首页故事、Suggest、VPN、Relay、翻译、云端 AI 摘要和快问快答等）都已关闭，入口隐藏。
- 系统的端侧页面摘要保留：在支持 Apple Intelligence 的设备上由系统模型在本机生成，Totus 不为它发出网络请求；可以在“设置 → AI 控制”里屏蔽。设备上没有可用的 AI 功能时不显示“AI 控制”。见[帮助](docs/help.md#ai-features)。
- CI 每次构建都会在模拟器里抓包，从第一次启动开始记录 App 访问的域名，出现 Mozilla 或遥测服务的域名就判定失败。场景包括第一次和第二次启动、浏览网页、进后台再回来、逐个打开设置页、新建无痕标签、使用开发者工具；每个连接都记下发出它的进程和所在场景，App 和它的网页视图访问了场景页面以外的域名会给出警告。脚本在 `scripts/totus/ci/network_hosts.py` 和 `process_traffic.py`。

## 已知限制

Totus 以未签名的安装包发布、由用户自己签名，拿不到只有 App Store 浏览器才有的系统权限：

- 不能设为默认浏览器。
- 网页不能使用 Service Worker（网页里没有 `navigator.serviceWorker`），离线使用、网页推送通知和离线的主屏幕网页应用都不能用。网站可以通过这一点察觉到不是 Safari。
- 不支持系统的通行密钥（Passkey）。

用代理的配置文件里网页没有 WebRTC 和 WebTransport（它们的连接不经过代理，会暴露真实 IP），网页视频通话用不了。完整说明见[帮助](docs/help.md#known-limitations)。

## 安装

在 [Releases](https://github.com/zhikkz/totus-browser/releases) 下载 `Totus-<版本>.ipa`，用自己的 Apple ID 签名后安装，例如 [AltStore](https://altstore.io) 或 [Sideloadly](https://sideloadly.io)。每个版本附带 SHA-256，下载后可以核对。

v0.1.0 发布以后，也可以在 AltStore 里添加源 `https://raw.githubusercontent.com/zhikkz/totus-browser/main/altstore/source.json`，以后的正式版本会出现在源里（测试版不进源）。源文件由发布工作流在每次发布后更新。

- 系统要求：iOS / iPadOS 18.4 及以上。
- 安装包没有签名证书，只带一个 ad-hoc 签名，用来告诉签名工具需要哪些权限（App Group）。
- 免费 Apple ID 签名的 App 7 天后需要重新签名。Totus 只带一个分享扩展，占用的 App ID 较少。
- 名字为 `rust-components-*` 的 Release 是构建用的依赖镜像，不是 App 安装包。

## 从源码构建

需要 macOS 和 Xcode 27.1。

```bash
./bootstrap.sh firefox
open firefox-ios/Client.xcodeproj
```

- Scheme：`TotusDebug`（调试）或 `Totus`（发布配置）。
- 用自己的开发者账号签名：在 `firefox-ios/Client/Configuration/` 下新建 `TotusLocal.xcconfig`（已加入 `.gitignore`），写入 `TOTUS_DEVELOPMENT_TEAM = <你的 Team ID>`；如果 Bundle ID 被占用，再加一行 `TOTUS_BUNDLE_ID_PREFIX = <你自己的前缀>`。
- 改了 `firefox-ios/Client/Frontend/UserContent/UserScripts` 下的 JavaScript 以后，运行 `npm run build`。
- 打包无证书的 IPA：见 `.github/workflows/totus-release.yml` 和 `scripts/totus/ci/package_ipa.sh`。推送 `v*` 标签会自动构建并发布到 Releases。`scripts/totus/release-blockers.txt` 里还有未解决的问题时，标签不会发布。

## 反馈问题

用本仓库的 [Issues](https://github.com/zhikkz/totus-browser/issues/new/choose) 报告问题或提建议。**Totus 与 Mozilla 无关，请勿向 Mozilla 报告 Totus 的问题。** 安全问题不要公开提交，见 [安全说明](.github/SECURITY.md)。功能说明见 [帮助](docs/help.md)。

## 跟进上游

`scripts/totus/sync-upstream.sh` 合并 Firefox for iOS 的最新代码。Totus 对上游文件的改动都用 `TOTUS` 编译开关包起来，清单和合并步骤见 [docs/totus/UPSTREAM-PATCHES.md](docs/totus/UPSTREAM-PATCHES.md)。有意删除的上游文件（上游的工作流、CODEOWNERS、问题模板等）列在 `scripts/totus/upstream-removed.txt`，合并时脚本会自动处理它们的冲突。

## 协议

- 代码使用 [Mozilla Public License 2.0](LICENSE)。上游文件保留原有的协议头，Totus 新增的文件同样使用 MPL-2.0。
- 第三方组件的版本、来源和协议见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- **追踪保护列表不能商用：** 增强型追踪保护使用的 Disconnect 列表采用 CC BY-NC-SA 4.0 协议（非商业性使用）。如果以后商用 Totus，需要先替换这份列表，或者向 Disconnect 取得商业授权。
- 广告拦截使用 EasyList 列表（GPL-3.0 或 CC BY-SA 3.0 及更新版本，双协议），作为数据文件和协议文件一起单独存放在 `firefox-ios/Client/Totus/BlockLists/EasyList`。
- 开发者工具里的 [Eruda](https://github.com/liriliri/eruda)（MIT）随 App 打包，不从网上加载；版本和改动见 THIRD_PARTY_NOTICES.md，更新用 `scripts/totus/update_eruda.py`。
- 所有拦截列表都随 App 打包，运行时不联网更新。发版前运行 “Totus update block lists” 工作流（`scripts/totus/update_block_lists.py`）下载最新列表并提交。

## English

Totus is a WebKit browser for iPhone and iPad, modified from the Firefox for iOS source code. It is not affiliated with Mozilla. Firefox is a trademark of the Mozilla Foundation. Totus has no telemetry, crash reporting or analytics, and its CI checks the app's network traffic on every build. Its developer tools combine the bundled Eruda console in the page with a native panel for response headers, source, cookies (HttpOnly included), storage and running JavaScript; see docs/help.md. Profiles give each profile its own site data, history, bookmarks and proxy, with no direct fallback when the proxy fails. Per-profile fingerprint settings (time zone set by WebKit, location, optional canvas, WebGL and audio noise) are for privacy and compatibility testing only and stay on the device; the noise can be detected, and sites can still tell devices apart by IP address, TLS and HTTP/2 handshakes and the missing Service Workers, so Totus does not promise that you cannot be identified. Extensions (WKWebExtension) install from a store's detail page or a file and are enabled per profile. In the simulator (CI run 49754141390), uBlock Origin Lite, Dark Reader and SponsorBlock install from both the Chrome Web Store and Firefox Add-ons and their backgrounds start; Bitwarden cannot be installed from the Chrome Web Store and its Firefox build does not start; 1Password installs but its background reports that WebKit has no `chrome.notifications`. What they do on pages still has to be checked on a device. Video sniffing finds whole files, HLS and DASH streams and downloads them through the tab's profile, joining segments into one file; download only videos you have the right to keep, and DRM-protected content (FairPlay, Widevine, PlayReady, EME) is never read or downloaded. After v0.1.0 the AltStore source https://raw.githubusercontent.com/zhikkz/totus-browser/main/altstore/source.json lists releases. Because Totus is not distributed through the App Store, it cannot be the default browser, pages cannot use Service Workers (sites can detect this), and system passkeys are unavailable; pages of a profile with a proxy have no WebRTC or WebTransport, whose connections would bypass the proxy and reveal the real IP address, so video calls in web pages do not work there. Unsigned IPAs are published on the Releases page. Report Totus issues in this repository, not to Mozilla. Code is MPL-2.0; see THIRD_PARTY_NOTICES.md for third-party licences. The bundled Disconnect tracker lists are CC BY-NC-SA 4.0 and must be replaced before any commercial use. The bundled EasyList ad-block list is GPL-3.0+ or CC BY-SA 3.0+ and is stored with its licence in firefox-ios/Client/Totus/BlockLists/EasyList. Block lists are never downloaded at run time; run the "Totus update block lists" workflow before each release.
