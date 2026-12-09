# 第三方组件声明 / Third-party notices

Totus 基于 [Firefox for iOS](https://github.com/mozilla-mobile/firefox-ios) 源码修改，与 Mozilla 无关联。本文件列出 Totus 源码和安装包里所有第三方组件的来源和协议。App 内“设置 → 关于 → 许可”页（`firefox-ios/Client/Assets/About/Licenses.html`）附有随 App 分发组件的协议全文。

协议规则：代码依赖只用与 MPL-2.0 兼容的协议（MIT、BSD、Apache-2.0、zlib、动态链接的 LGPL），不用 GPL 代码。随附的数据文件（如过滤列表）可以是 GPL 或 CC 协议，但要单独存放并在这里写明。

“随包”表示编进或打进 Totus 安装包；“仅构建”和“仅测试”表示只在编译或测试时使用，不进安装包。

## 1. 上游源码

| 组件 | 版本 | 协议 | 说明 |
| --- | --- | --- | --- |
| [Firefox for iOS](https://github.com/mozilla-mobile/firefox-ios) | `main` 提交 `0061391675`，之后按 `scripts/totus/sync-upstream.sh` 合并 | MPL-2.0 | Totus 的基础代码。原文件保留 MPL-2.0 文件头；Totus 新增的文件同样使用 MPL-2.0。修改过的上游文件见 [docs/totus/UPSTREAM-PATCHES.md](docs/totus/UPSTREAM-PATCHES.md) |

## 2. 预编译的二进制组件

### application-services（Rust 组件）

| 项目 | 内容 |
| --- | --- |
| 包 | `MozillaRustComponents.xcframework`（随包，静态链接） |
| 版本 | 164.0.20261206050325 |
| 源码 | https://github.com/mozilla/application-services ，提交 [`98dd39c8720641ca4330edacbfa5ebb7c01365f4`](https://github.com/mozilla/application-services/tree/98dd39c8720641ca4330edacbfa5ebb7c01365f4) |
| 协议 | MPL-2.0。其中静态链接的 Rust crate 各有协议（MIT、Apache-2.0、BSD-2-Clause、BSD-3-Clause、ISC、Zlib、CC0-1.0、Unicode-3.0），清单见 [megazords/ios-rust/DEPENDENCIES.md](https://github.com/mozilla/application-services/blob/98dd39c8720641ca4330edacbfa5ebb7c01365f4/megazords/ios-rust/DEPENDENCIES.md) |
| 下载地址 | 本仓库的 Release [`rust-components-164.0.20261206050325`](https://github.com/zhikkz/totus-browser/releases/tag/rust-components-164.0.20261206050325)。文件是 Mozilla 构建的原样拷贝，SHA-256 与上游 `Package.swift` 里的 checksum 一致；更新方法见 `scripts/totus/mirror_rust_components.py` |

同一个 Release 里的 `FocusRustComponents` 只供仓库里的 Focus 项目使用，不进 Totus 安装包。

## 3. Swift 包

版本以 `firefox-ios/Client.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` 为准。

| 组件 | 版本 | 协议 | 用途 |
| --- | --- | --- | --- |
| [A-Star](https://github.com/Dev1an/A-Star) | 3.0.0-beta-1 | MIT | 随包 |
| [Dip](https://github.com/AliSoftware/Dip) | 7.1.1 | MIT | 随包 |
| [Down](https://github.com/johnxnguyen/Down) | 0.11.0 | MIT | 随包 |
| [Fuzi](https://github.com/nbhasin2/Fuzi) | 提交 `04170682baf5` | MIT | 随包 |
| [GCDWebServer](https://github.com/nbhasin2/GCDWebServer) | 提交 `0039b4d37787` | BSD-3-Clause | 随包 |
| [Glean](https://github.com/mozilla/glean-swift) | 71.0.0 | MPL-2.0 | 随包。按 D1 照常初始化，但上传关闭、上报地址无效，不发送任何数据 |
| [Kingfisher](https://github.com/onevcat/Kingfisher) | 8.17.1 | MIT | 随包 |
| [Sentry](https://github.com/getsentry/sentry-cocoa) | 9.32.0 | MIT | 随包。没有配置 DSN，不会启动 |
| [swift-asn1](https://github.com/apple/swift-asn1) | 1.7.0 | Apache-2.0 | 随包 |
| [swift-certificates](https://github.com/apple/swift-certificates) | 1.19.3 | Apache-2.0 | 随包 |
| [swift-crypto](https://github.com/apple/swift-crypto) | 3.15.1 | Apache-2.0 | 随包 |
| [SwiftDraw](https://github.com/swhitty/SwiftDraw) | 0.29.0 | zlib | 随包 |
| [SwiftyBeaver](https://github.com/SwiftyBeaver/SwiftyBeaver) | 2.1.1 | MIT | 随包（只写本地日志） |
| [ModifiedCopyMacro](https://github.com/WilhelmOks/ModifiedCopyMacro) | 提交 `d020bf8c6432` | MIT | 仅构建（Swift 宏） |
| [swift-syntax](https://github.com/swiftlang/swift-syntax) | 603.0.2 | Apache-2.0 | 仅构建（Swift 宏） |
| [KIF](https://github.com/kif-framework/KIF) | 3.8.9 | Apache-2.0 | 仅测试 |
| [MappaMundi](https://github.com/mozilla-mobile/MappaMundi) | 提交 `f56a6e483163` | MPL-2.0 | 仅测试 |

## 4. 仓库内附带的源码

| 组件 | 位置 | 协议 | 用途 |
| --- | --- | --- | --- |
| Deferred | 代码已并入上游源码，协议文件在 `firefox-ios/ThirdParty/Deferred` | MIT | 随包 |
| Result | 代码已并入上游源码，协议文件在 `firefox-ios/ThirdParty/Result` | MIT | 随包 |
| UIImage+ImageEffects（Apple 示例代码） | `firefox-ios/ThirdParty/Apple` | Apple 示例代码许可（宽松许可，见文件头） | 随包 |
| 表单自动填充脚本（来自 Gecko） | `firefox-ios/Client/Assets/CC_Script` | MPL-2.0 | 随包 |

`firefox-ios/ThirdParty/sentry-cli` 是上游用来上传崩溃符号的命令行工具，Totus 的构建不调用它，也不打包它。`firefox-ios/ThirdParty/UIImageViewAligned` 只剩协议文件，代码已不在仓库里。

## 5. 注入网页的 JavaScript 库

由 `npm run build` 打进 App 的用户脚本里，版本以 `package-lock.json` 为准。

| 组件 | 版本 | 协议 | 用途 |
| --- | --- | --- | --- |
| [@mozilla/readability](https://github.com/mozilla/readability) | 0.6.0 | Apache-2.0 | 随包（阅读模式） |
| [Dark Reader](https://github.com/darkreader/darkreader) | 4.9.89 | MIT | 随包（网页深色模式） |
| [DOMPurify](https://github.com/cure53/DOMPurify) | 3.4.17 | MPL-2.0 或 Apache-2.0（二选一） | 随包 |
| [page-metadata-parser](https://github.com/mozilla/page-metadata-parser) | 1.1.4 | MPL-2.0 | 随包 |

webpack、Babel 等 `devDependencies` 仅构建。

### Eruda（开发者工具，随包）

| 项目 | 内容 |
| --- | --- |
| 文件 | `firefox-ios/Client/Totus/Resources/DevTools/eruda.min.js`，SHA-256 `c6ae111d700c1d6e94760cdbaf33c6ef7fbfc7aa0dd4e9800187634708d472ee` |
| 版本 | [Eruda](https://github.com/liriliri/eruda) 3.4.3，npm 包 `eruda` 的 `eruda.js`（integrity `sha512-J2TsF4dXSspOXev5bJ6mljv0dRrxj21wklrDzbvPmYaEmVoC+2psylyRi70nUPFh1mTQfIBsSusUtAMZtUN+/w==`） |
| 协议 | MIT。打包在里面的 licia、chobitsu、luna-*、@babel/runtime、css-loader、path2d-polyfill 也都是 MIT，版权声明和协议全文见同目录的 `Eruda-LICENSE.md` |
| 修改 | 由 `scripts/totus/update_eruda.py` 下载并校验，改了两处：关闭插件加载器（原本从 CDN 加载脚本），去掉 licia 里用 `new Function` 命名构造函数的写法（避免在禁止 eval 的网站上产生 CSP 违规报告） |

## 6. 随附的数据文件

这些文件不是代码，各自单独存放，协议与 Totus 的代码协议无关。

### Disconnect 追踪保护列表（随包）

| 项目 | 内容 |
| --- | --- |
| 文件 | `firefox-ios/Client/Assets/RemoteSettingsData/attachments/tracking-protection-lists-ios/disconnect-block-*.json`（10 个） |
| 来源 | [Disconnect](https://github.com/disconnectme/disconnect-tracking-protection) 的追踪器列表，由 Mozilla 转换为 WebKit 内容拦截规则（[mozilla-services/shavar-prod-lists](https://github.com/mozilla-services/shavar-prod-lists)），随上游代码分发 |
| 协议 | **CC BY-NC-SA 4.0**（署名—非商业性使用—相同方式共享 4.0 国际）。版权：Copyright 2010-2026 Disconnect, Inc. |
| 依据 | 文件本身没有附带协议文本。Disconnect 的仓库 README 和 LICENSE 写明列表使用 CC BY-NC-SA 4.0，商业使用需另行向 Disconnect 申请授权；Mozilla 的 shavar-prod-lists 仓库 LICENSE 同样把 Disconnect 列表文件定为 CC BY-NC-SA 4.0。以前一些地方把这份列表标为 GPLv3，但这两个仓库现在都不这样写 |
| 更新 | Totus 不在运行时从网络更新列表（远程设置同步已关闭）。发版前运行 `scripts/totus/update_block_lists.py` 下载最新版本，随 App 发版更新 |

**注意：** 这份列表不允许商业使用。如果以后商用 Totus，需要先替换这份列表，或向 Disconnect 取得商业授权。Disconnect 的标识和商标不在这份授权范围内。

### 密码规则（随包）

| 项目 | 内容 |
| --- | --- |
| 文件 | `firefox-ios/Client/Assets/RemoteSettingsData/RemotePasswordRules.json` |
| 来源 | Apple [password-manager-resources](https://github.com/apple/password-manager-resources) 的 `quirks/password-rules.json`，经 Mozilla 远程设置转换格式后随上游代码分发 |
| 协议 | MIT，Copyright 2020 - 2026 Apple Inc. |

### EasyList 广告拦截列表（随包）

| 项目 | 内容 |
| --- | --- |
| 文件 | `firefox-ios/Client/Totus/BlockLists/EasyList/ad-block.json`，协议文件 `EasyList-LICENSE.md` 放在同一目录，两者都打包进 App |
| 来源 | [EasyList](https://easylist.to/) 的过滤规则（源码见 [easylist/easylist](https://github.com/easylist/easylist)），由 Mozilla 转换为 WebKit 内容拦截规则，发布在远程设置 `tracking-protection-lists-ios` 集合的 `ad-block` 记录 |
| 协议 | GPL-3.0 或更新版本，或 CC BY-SA 3.0 或更新版本（双协议，任选其一）。署名：The EasyList authors (https://easylist.to/)。App 内许可页也有这份声明（`firefox-ios/Client/Assets/About/LicenseFiles/EasyList.txt`） |
| 说明 | 这是随包的数据文件，不是代码依赖：App 只把它当作规则数据交给 WebKit 编译，单独存放，不并入 MPL-2.0 的代码。Totus 不修改文件内容，编译前只在末尾追加用户关闭了保护的网站的例外规则 |
| 更新 | App 运行时不联网获取。发版前运行 `scripts/totus/update_block_lists.py`（或 “Totus update block lists” 工作流）从远程设置下载并校验 SHA-256；发布工作流在打标签时检查列表是否最新 |

上游自带的 `firefox-ios/Client/Assets/RemoteSettingsData/attachments/tracking-protection-lists-ios/ad-block.json` 是同一份列表的旧副本，保留在仓库里减少合并冲突，不进安装包。

### 常用网站图标（随包）

`BrowserKit/Sources/SiteImageView/BundledTopSitesFavicons.xcassets` 里是上游附带的常用网站图标，商标归各网站所有。

## 7. 计划引入的组件

- **FFmpeg**（M7）：自编译的最小化 LGPL 版本，动态链接。编译脚本放进仓库，CI 可复现。引入时在这里补充版本、配置参数和源码地址。
