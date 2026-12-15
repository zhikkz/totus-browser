# Totus

> [!WARNING]
> **项目还在开发中，没有正式版。** Releases 里只有开发测试版，功能没有完成，请勿日常使用。
>
> **Totus 与 Mozilla 无关联。** 它基于 Firefox for iOS 源码修改，不是 Mozilla 的产品，也没有得到 Mozilla 的认可。

Totus 是一款 iOS 和 iPadOS 浏览器，网页由系统的 WebKit（WKWebView）渲染。

基于 Firefox for iOS 源码修改，与 Mozilla 无关联。Firefox 是 Mozilla 基金会的商标。

目前完成到 M2（开发者工具），M3（多配置文件和代理）进行中。进度见 [CHANGELOG.md](CHANGELOG.md)，整体方案见 [docs/totus/PLAN.md](docs/totus/PLAN.md)。

## 功能

保留上游的标签页、书签、历史、密码管理和下载。计划新增的功能：

| 功能 | 状态 |
| --- | --- |
| 开发者工具：页面内的 Eruda 控制台，原生面板查看响应头、源代码、Cookie（含 HttpOnly）、存储，运行 JavaScript，网页检查器开关。用法和限制见[帮助](docs/help.md#developer-tools) | 已完成（M2） |
| 多配置文件：每个配置文件有独立的网站数据、历史和代理（HTTP、HTTPS、SOCKS5），代理连不上时不直连。用法和限制见[帮助](docs/help.md#profiles) | 进行中（M3） |
| 指纹参数和自检页，用于隐私和兼容性测试 | 计划中（M4） |
| 浏览器扩展（WKWebExtension），支持 Chrome 应用商店、Firefox 附加组件站和本地文件 | 计划中（M5） |
| 视频嗅探和下载：直链、HLS、DASH；受 DRM 保护的内容不支持下载 | 计划中（M6、M7） |
| 外部 Agent 控制（MCP）：电脑上的 Agent 通过 USB 端口转发操作 Totus 的标签页，默认关闭，按配置文件逐个授权 | 计划中（M9，v0.1.0 之后） |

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
- 打包无证书的 IPA：见 `.github/workflows/totus-release.yml` 和 `scripts/totus/ci/package_ipa.sh`。推送 `v*` 标签会自动构建并发布到 Releases。`scripts/totus/release-blockers.txt` 里还有未解决的问题时（目前是开着代理时 WebRTC 可能暴露真实 IP），标签不会发布。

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

Totus is a WebKit browser for iPhone and iPad, modified from the Firefox for iOS source code. It is not affiliated with Mozilla. Firefox is a trademark of the Mozilla Foundation. Totus has no telemetry, crash reporting or analytics, and its CI checks the app's network traffic on every build. Its developer tools combine the bundled Eruda console in the page with a native panel for response headers, source, cookies (HttpOnly included), storage and running JavaScript; see docs/help.md. Profiles (in progress) give each profile its own site data, history and proxy, with no direct fallback when the proxy fails. Because Totus is not distributed through the App Store, it cannot be the default browser, pages cannot use Service Workers (sites can detect this), and system passkeys are unavailable; pages of a profile with a proxy have no WebRTC or WebTransport, whose connections would bypass the proxy and reveal the real IP address, so video calls in web pages do not work there. Unsigned IPAs are published on the Releases page. Report Totus issues in this repository, not to Mozilla. Code is MPL-2.0; see THIRD_PARTY_NOTICES.md for third-party licences. The bundled Disconnect tracker lists are CC BY-NC-SA 4.0 and must be replaced before any commercial use. The bundled EasyList ad-block list is GPL-3.0+ or CC BY-SA 3.0+ and is stored with its licence in firefox-ios/Client/Totus/BlockLists/EasyList. Block lists are never downloaded at run time; run the "Totus update block lists" workflow before each release.
