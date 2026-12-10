# Totus 帮助 / Totus Help

Totus 是基于 Firefox for iOS 源码修改的浏览器，与 Mozilla 无关联。请不要向 Mozilla 报告 Totus 的问题，问题请提到本仓库的 Issues。

Totus 不收集任何使用数据，不上传崩溃报告，也不连接开发者的服务器；它只访问你打开的网页。你的书签、历史、密码和下载都只保存在本机。

Totus is a browser modified from the Firefox for iOS source code. It is not affiliated with Mozilla: please report Totus problems in this repository's Issues, not to Mozilla. Totus collects no usage data, sends no crash reports and contacts no developer server; it only loads the pages you open. Bookmarks, history, passwords and downloads stay on your device.

- [追踪保护 / Tracking protection](#tracking-protection)
- [广告拦截 / Ad blocking](#block-ads)
- [无痕浏览 / Private browsing](#private-browsing)
- [密码与自动填充 / Passwords and autofill](#passwords)
- [下载 / Downloads](#downloads)
- [开发者工具 / Developer tools](#developer-tools)
- [“连接不安全”提示 / “Connection not secure”](#connection-not-secure)

<a id="tracking-protection"></a>
## 追踪保护 / Tracking protection

增强型跟踪保护会拦截已知的跟踪器，例如社交网络跟踪器、跨站跟踪 Cookie、加密货币挖矿和指纹识别脚本。在“设置 → 隐私 → 跟踪保护”里可以选择保护等级：

- **标准**：拦截大多数跟踪器，同时尽量不影响网站功能。
- **严格**：拦截更多跟踪器和跟踪内容，页面可能更快，但部分网站的视频、评论或登录可能无法正常工作。

如果某个网站不正常，轻点地址栏里的挂锁图标，可以只对这个网站关闭跟踪保护。

拦截名单是随 App 一起发布的 Disconnect 名单（协议 CC BY-NC-SA 4.0），App 运行时不会联网更新，名单随 Totus 的新版本更新。跟踪保护能减少跟踪，但不能阻止所有跟踪方式，网站仍然能看到你的 IP 地址。

Enhanced Tracking Protection blocks known trackers such as social media trackers, cross-site tracking cookies, cryptominers and fingerprinters. Choose a level in Settings → Privacy → Tracking Protection: **Standard** blocks most trackers while keeping sites working; **Strict** blocks more, which can break video, comments or sign-in on some sites. If a site misbehaves, tap the padlock in the address bar to turn protection off for that site only. The block lists are the Disconnect lists (CC BY-NC-SA 4.0) bundled with the app; they are never downloaded at run time and are updated with each Totus release. Tracking protection reduces tracking but cannot stop every technique, and sites still see your IP address.

<a id="block-ads"></a>
## 广告拦截 / Ad blocking

广告拦截器默认关闭，在“设置 → 浏览”里打开。它使用随 App 一起发布的 [EasyList](https://easylist.to/) 名单（协议 GPL-3.0 或 CC BY-SA 3.0），拦截广告和与广告相关的跟踪器。名单同样不在运行时联网更新，随 Totus 的新版本更新。第一次打开后，Totus 需要几秒钟编译名单，之后打开的网页才开始拦截。如果网站功能异常，可以关闭广告拦截器，或者轻点地址栏的锁形图标，对这个网站关闭保护（同时关闭跟踪保护和广告拦截）。

The ad blocker is off by default; turn it on in Settings → Browsing. It uses the [EasyList](https://easylist.to/) list (GPL-3.0 or CC BY-SA 3.0) bundled with the app to block ads and ad-related trackers. The list is not downloaded at run time and is updated with each Totus release. After you turn it on, Totus takes a few seconds to compile the list before pages start being filtered. If a site breaks, turn the ad blocker off, or tap the padlock in the address bar to turn protection off for that site (this turns off both tracking protection and ad blocking there).

<a id="private-browsing"></a>
## 无痕浏览 / Private browsing

在标签页列表里切换到“无痕”，新建的标签就是无痕标签。无痕标签不写入浏览历史；关闭全部无痕标签后，Totus 会丢弃它们的 Cookie、网站数据和缓存。

无痕浏览**不会**让你匿名上网：

- 你访问的网站、你的网络运营商、公司或学校的网络管理员仍然能看到你的访问；
- 你在无痕标签里登录的账号，网站照样知道是你；
- 下载的文件和新建的书签会保留下来。

Switch to Private in the tab list to open private tabs. They are not added to your history, and once all of them are closed Totus discards their cookies, site data and cache. Private browsing does **not** make you anonymous: the sites you visit, your network provider and your employer's or school's network can still see your traffic; sites still know who you are once you sign in; and downloads and bookmarks you create are kept.

<a id="passwords"></a>
## 密码与自动填充 / Passwords and autofill

登录网站时，Totus 会询问是否保存密码；保存后，下次在同一网站可以自动填充。在“设置 → 密码”里可以查看、编辑和删除已保存的密码。

- 查看密码需要设备已经设置锁屏密码，并通过面容 ID、触控 ID 或锁屏密码验证。
- 密码加密保存在本机，Totus 不提供同步。
- Totus 不能为其他 App 自动填充密码（没有安装密码自动填充扩展）。

When you sign in to a site, Totus offers to save the password and fills it in next time. View, edit and delete saved passwords in Settings → Passwords; viewing them requires a device passcode and Face ID, Touch ID or the passcode. Passwords are stored encrypted on the device and are not synced. Totus cannot fill passwords in other apps.

<a id="downloads"></a>
## 下载 / Downloads

在网页上轻点下载链接，或者长按链接选择下载，文件会保存到 Totus 的下载文件夹。在 Totus 的“下载”列表里可以打开、分享和删除文件；在“文件”App 的“我的 iPhone/iPad → Totus”里也能找到它们。无痕标签里下载的文件同样会保留。

Tap a download link, or long-press a link and choose to download it, and the file is saved to the Totus downloads folder. Open, share or delete files from the Downloads list in Totus, or find them in the Files app under On My iPhone/iPad → Totus. Files downloaded in private tabs are kept too.

<a id="developer-tools"></a>
## 开发者工具 / Developer tools

在网页上打开主菜单，选“开发者工具”，会弹出一个面板，内容都是这个标签页当前网页的：

- **响应**：主文档的地址、状态码、MIME 类型和全部响应头。
- **页面源代码**：“当前 DOM”是脚本运行后的页面；“原始 HTML”要轻点“加载原始 HTML”，Totus 会用这个标签页的 Cookie 和 User-Agent 再请求一次这个地址，等于再访问一次，打开时会改变数据的页面（例如提交订单后的页面）不要用。
- **Cookie**：这个网站的 Cookie，包括网页脚本读不到的 HttpOnly Cookie；可以修改、删除和添加。
- **存储**：localStorage、sessionStorage 和 IndexedDB（每个对象仓库最多显示 50 条）；localStorage 和 sessionStorage 的条目可以修改和删除。
- **运行 JavaScript**：在网页自己的环境里运行代码，和 Safari 的控制台一样；写表达式会显示它的值，写语句可以用 `return` 和 `await`。代码只运行一次。

面板里的“在页面中显示 Eruda”会在网页里打开 [Eruda](https://github.com/liriliri/eruda)，它有控制台、元素、网络、资源、源代码等面板，另有一个 Totus 面板列出主文档的响应和页面资源的计时。打开过 Eruda 的标签页，之后打开的网页也会自动启动它，直到关闭这个标签页或退出 Totus。连接键盘时，⌘⌥I 显示或隐藏 Eruda。

“设置 → 开发者工具”里有三个开关：

- **在每个网页启动**（默认关）：每个网页开始加载时就启动 Eruda，控制台能记下网页最早的输出。
- **显示悬浮按钮**（默认开）：在运行 Eruda 的网页上显示它的按钮。
- **允许网页检查器**（默认关）：允许连接的 Mac 上的 Safari 从“开发”菜单检查 Totus 的网页。

需要知道的限制：

- Eruda 运行在网页里，网页**可以检测到它**（例如看到它添加的元素、被替换的 `console` 方法）。只在需要时打开它。
- Eruda 随 App 打包，不从网上加载任何东西。它的界面是英文的，设置只在当前页面有效，换页后恢复默认。
- 有内容安全策略（CSP）的网站上，Eruda 的样式会经过特别处理才能显示；网站如果收集 CSP 违规报告，可能会收到 Eruda 的内联样式产生的报告。所以主文档的 CSP（包括只报告不拦截的）带 `report-uri` 或 `report-to` 时，Eruda 不随网页自动启动；手动打开前会提示“这个网站可能会收到违规报告”，确认后才打开，只对当前这个网页有效。这个判断只看响应头里的 CSP，不保证网站收不到报告，也不能让网站完全察觉不到 Eruda。
- 网页拿不到资源的响应内容和部分状态码，所以 Eruda 的网络面板只显示它能看到的请求；Totus 面板里的资源列表来自浏览器的资源计时。主文档的响应头里，设置 Cookie 的头不交给网页里的 Eruda，只在原生面板里显示。
- 网页不能调用 Totus：只有 Totus 调用网页里的 Eruda，入口是一个每次启动随机命名、不可枚举的属性。原生面板读取 DOM、存储和 Cookie 时在 Totus 自己的脚本环境里进行，网页的脚本改变不了读到的内容。

Open the main menu on a web page and choose Developer Tools to see, for the current page of this tab: the **Response** (address, status, MIME type and all headers of the main document); the **Page Source**, either the current DOM or the original HTML, which Totus requests again with this tab's cookies and user agent (this visits the page again, so do not use it on pages that change data when opened); **Cookies**, including HttpOnly ones the page's scripts cannot read, which you can edit, delete and add; **Storage** (localStorage, sessionStorage, and up to 50 records of each IndexedDB object store); and **Run JavaScript**, which runs code once in the page's own environment like Safari's console: an expression shows its value, and statements can use `return` and `await`.

Show Eruda in Page opens [Eruda](https://github.com/liriliri/eruda) inside the page, with console, elements, network, resources and sources panels, plus a Totus panel listing the main document's response and the timing of the page's resources. Once opened in a tab, Eruda starts on the next pages of that tab too, until the tab is closed or Totus quits. With a keyboard, ⌘⌥I shows or hides it. Settings → Developer Tools has three switches: **Start on Every Page** (off by default) starts Eruda as each page begins to load, so its console records the earliest output; **Show Floating Button** (on) shows Eruda's button on pages where it runs; **Allow Web Inspector** (off) lets Safari on a connected Mac inspect Totus's pages from its Develop menu.

Limitations: Eruda runs inside the page, so **pages can detect it**; open it only when you need it. It is bundled with the app and loads nothing from the network. Its interface is in English and its settings last only for the current page. On sites with a Content Security Policy, Eruda's styles need special handling to show, and a site that collects CSP violation reports may receive reports caused by Eruda's inline styles. So when the main document's CSP (report-only included) has `report-uri` or `report-to`, Eruda does not start with the page, and opening it asks first ("This Site May Receive Violation Reports"); the answer holds for that page only. Only the CSP response headers are checked, so this does not guarantee that no report is sent. Pages cannot read response bodies or some status codes, so Eruda's network panel shows only what it can see, and the Totus panel's resource list comes from the browser's resource timing; cookie-setting headers of the main document are kept from Eruda and shown only in the native panel. Pages cannot call into Totus: only Totus calls Eruda, through a non-enumerable property with a random name for each launch, and the native panel reads the DOM, storage and cookies from Totus's own script environment, which the page's scripts cannot change.

<a id="connection-not-secure"></a>
## “连接不安全”提示 / “Connection not secure”

当网站的安全证书无法验证时（证书过期、域名不匹配、由不受信任的机构签发，或者有人在拦截你的网络连接），Totus 会显示“连接不安全”，不加载这个页面。

通常的处理办法：检查设备的日期和时间是否正确；换一个网络（例如从公共 Wi-Fi 换到移动数据）再试；稍后再访问。不要在这样的页面上输入密码或银行卡信息。

Totus shows “Connection not secure” instead of loading a page when the site's certificate cannot be verified: it has expired, is for another domain, was issued by an untrusted authority, or someone is intercepting the connection. Check that the device date and time are correct, try another network (for example mobile data instead of public Wi-Fi), or try again later. Do not enter passwords or card details on such a page.
