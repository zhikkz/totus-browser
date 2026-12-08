# Totus 品牌素材

目前的图标、Logo 和插画都是占位图，由 `scripts/totus/brand_assets.py` 生成：一个圆环里套一个 T，青色到靛蓝的渐变。这个图形是原创的，跟上游的狐狸 Logo 没有关系。正式设计出来以后，按下面的表格替换文件即可。

## 规则

- 文件名、格式和尺寸要跟表格一致。保持不变的话，代码和 `Contents.json` 都不用改。
- PDF 会按矢量或高分辨率位图使用，背景要透明。PNG 按标注的倍率提供。
- 标成“模板”的图片只用到 alpha 通道，颜色由代码着色。
- 换完以后不要再运行 `brand_assets.py`，否则会把新图覆盖回占位图。也可以先改脚本里的列表，把已经换掉的条目删掉。
- 合并上游以后，如果上游新加了带狐狸或 Firefox 字样的图片，把它加进脚本的列表，再运行一次。

## 应用图标

`firefox-ios/Client/Assets/Images.xcassets/TotusAppIcon.appiconset`

| 文件 | 尺寸 | 要求 |
| --- | --- | --- |
| `totus-icon.png` | 1024×1024 px | 浅色外观；不透明，不带 alpha，不要自己画圆角 |
| `totus-icon-dark.png` | 1024×1024 px | 深色外观；深色背景 |
| `totus-icon-tinted.png` | 1024×1024 px | 着色外观；黑底，图形用灰度，系统会再着色 |

Totus 构建只打包这一个图标，没有备用图标。上游的 `AppIcons.xcassets`、`AppIcon*.icon`（含狐狸的备用图标和 Liquid Glass 图标）在 Totus 的 Debug 和 Firefox 配置里通过 `EXCLUDED_SOURCE_FILE_NAMES` 排除，见 `scripts/totus/patch_xcodeproj.py`。以后想给 iOS 26 做 Liquid Glass 图标，可以用 Icon Composer 做一个 `TotusAppIcon.icon`，加到 Client target 的 Resources 里，名字跟图标集一样，Xcode 会在 iOS 26 上优先用它。

## Logo

| 用途 | 图片集 | 位置 | 尺寸 |
| --- | --- | --- | --- |
| 启动页 | `splash` | `firefox-ios/Client/Assets/Images.xcassets` | PNG 134/268/402 px（1x/2x/3x） |
| 首页、自动填充、条款页的圆形 Logo | `fxHomeHeaderLogoBall` | `firefox-ios/Client/Assets/Images.xcassets` | PDF 77.4×80 pt |
| 标签页预览的默认图标 | `faviconFox` | `firefox-ios/Client/Assets/Images.xcassets` | PNG 29/58/87 px（1x/2x/3x） |
| 引导页的圆形 Logo | `fxHomeHeaderLogoBall` | `BrowserKit/Sources/OnboardingKit/Media.xcassets` | PDF 77.4×80 pt |
| 引导页的启动动画 | `firefoxLoader` | `BrowserKit/Sources/OnboardingKit/Media.xcassets` | PDF 121×125 pt |
| 分享扩展 | `Icon-Small` | `firefox-ios/Extensions/ShareTo/Images.xcassets` | PNG 40×42/80×84/120×126 px（1x/2x/3x） |
| 日语区默认网站图标（Totus 不显示） | `firefox-jp` | `BrowserKit/Sources/SiteImageView/BundledTopSitesFavicons.xcassets` | PNG 180×180 px |
| 设置、分享扩展、摘要里的单色 Logo（模板） | `logoFirefoxLarge` | `firefox-ios/Client/Assets/Images.xcassets` 和 `firefox-ios/Extensions/ShareTo/Images.xcassets` | PDF 24×24 pt |
| 首页的文字 Logo（模板） | `fxHomeHeaderLogoText` | `firefox-ios/Client/Assets/Images.xcassets` | PDF 90.6×20 pt |

文字 Logo 用的是 Pillow 自带的 Aileron 字体（CC0）。

## 插画

占位插画是浅色圆底加 Logo。错误页和隐私面板的插画带一个状态角标：绿色对勾表示安全，橙色叹号表示警告；Logo 变灰表示已关闭。

| 图片集 | 位置 | 尺寸 |
| --- | --- | --- |
| `foxWithStars` | `firefox-ios/Client/Assets/Images.xcassets` | PDF 78×88 pt |
| `illSyncSignedInCamera` | 同上 | PDF 345×167 pt |
| `kitBookmarksEmpty` | 同上 | PDF 200×200 pt |
| `kitCheckmark` | 同上 | PDF 400×300 pt |
| `kitDefaultBrowserHomeMenu` | 同上 | PDF 156×106 pt |
| `kitPrivacyPanelNotSecure`、`kitPrivacyPanelOff`、`kitPrivacyPanelSecure` | 同上 | PDF 100×100 pt |
| `wallpaperEngagement` | 同上 | PDF 252×204 pt |
| `kitErrorExclamationMark` | `…/Images.xcassets/NativeErrorPage` | PDF 156×257 pt |
| `noInternetConnection` | 同上 | PDF 329×260 pt |
| `vpnConnectionError` | 同上 | PDF 329×189 pt |
| `kitCircle` | `…/Images.xcassets/Onboarding/ContinuousOnboarding` | PDF 56×56 pt |
| `kitOnboardingNotifications`、`kitOnboardingSync` | 同上 | PDF 393×364 pt，浅色和深色各一份 |
| `onboardingDock` | `…/Images.xcassets/Onboarding/Headers` | PDF 327×322 pt |
| `onboardingFoxyWindow` | 同上 | PDF 240×263 pt |
| `onboardingNotification` | 同上 | PDF 327×315 pt |
| `onboardingSearchWidget` | 同上 | PDF 323×322 pt |
| `onboardingSetDefaultSteps` | 同上 | PDF 389×387 pt |
| `onboardingWelcome` | 同上 | PDF 327×315 pt |
| `onboardingWelcomeBrandRefresh` | `BrowserKit/Sources/OnboardingKit/Media.xcassets` | PDF 172×201 pt |
| `onboardingWelcomeJapan` | 同上 | PDF 238×238 pt |

下面这些引导页截图，上游另有一份不带狐狸的同款，脚本直接拿那一份覆盖：

| 图片集 | 来源 |
| --- | --- |
| `onboardingSyncWithIconsBrandRefresh`、`onboardingSyncWithIconsJapan` | `onboardingSyncWithIcons` |
| `onboardingTrackersBrandRefresh`、`onboardingTrackersJapan` | `onboardingTrackers` |
| `onboardingToolbarIconTopJapanSelected` | `onboardingToolbarIconTopJapan` |
| `onboardingToolbarIconBottomJapanSelected` | `onboardingToolbarIconBottomJapan` |

## 其他

| 文件 | 用途 | 规格 |
| --- | --- | --- |
| `firefox-ios/Client/Assets/easterEggGif.gif` | 下拉刷新的彩蛋动画 | GIF 220×173 px，8 帧 |
| `BrowserKit/Sources/OnboardingKit/IntroVideo.mp4` | 引导页开场视频（Totus 默认不显示） | H.264，1080×1920，占位为 3 秒静帧，需要 ffmpeg 生成 |

## 不属于界面的部分

- 关于页的开源许可（`firefox-ios/Client/Assets/About/Licenses.html`）保留 Mozilla Public License 的原文和上游的版权署名，这是 MPL-2.0 的要求。
- 网页 User-Agent 里的 `Mozilla/5.0` 是所有浏览器都会带的固定前缀，不是品牌展示，保留。
