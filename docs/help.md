# Totus 帮助 / Totus Help

Totus 是基于 Firefox for iOS 源码修改的浏览器，与 Mozilla 无关联。请不要向 Mozilla 报告 Totus 的问题，问题请提到本仓库的 Issues。

Totus 不收集任何使用数据，不上传崩溃报告，也不连接开发者的服务器；它只访问你打开的网页。你的书签、历史、密码和下载都只保存在本机。

Totus is a browser modified from the Firefox for iOS source code. It is not affiliated with Mozilla: please report Totus problems in this repository's Issues, not to Mozilla. Totus collects no usage data, sends no crash reports and contacts no developer server; it only loads the pages you open. Bookmarks, history, passwords and downloads stay on your device.

- [追踪保护 / Tracking protection](#tracking-protection)
- [广告拦截 / Ad blocking](#block-ads)
- [无痕浏览 / Private browsing](#private-browsing)
- [配置文件和代理 / Profiles and proxies](#profiles)
- [指纹 / Fingerprint](#fingerprint)
- [密码与自动填充 / Passwords and autofill](#passwords)
- [下载 / Downloads](#downloads)
- [视频下载 / Video downloads](#video-downloads)
- [开发者工具 / Developer tools](#developer-tools)
- [扩展 / Extensions](#extensions)
- [AI 功能 / AI features](#ai-features)
- [“连接不安全”提示 / “Connection not secure”](#connection-not-secure)
- [已知限制 / Known limitations](#known-limitations)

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

<a id="profiles"></a>
## 配置文件和代理 / Profiles and proxies

在“设置 → 配置文件”里可以新建、编辑、复制和删除配置文件，也可以直接在某个配置文件里打开新标签页。每个配置文件有自己的：

- Cookie、网站数据和缓存，以及无痕标签的存储（无痕标签也用它所在配置文件的代理）；
- 浏览历史、最近搜索、主页上的常用网站和“最近关闭的标签页”；
- 网站图标和网站图片的缓存（无痕标签的只放在内存里，无痕浏览结束时清掉）；
- 代理（HTTP、HTTPS 或 SOCKS5，可以带用户名和密码）；
- “欺诈网站警告”开关；
- 书签、固定的常用网站和阅读列表（默认如此，见下面的“书签和固定网站”）。

保存的密码、银行卡和地址、下载的文件、跟踪保护例外和所有设置由所有配置文件共用。所以在一个配置文件里保存的密码，在其他配置文件的网站上也会提示填充。

**书签和固定网站**：默认配置文件以外的每个配置文件，在编辑页里有“书签和固定网站”一项，可以选“独立”（默认）或“与默认配置文件共用”。默认配置文件始终用自己的书签。

- 独立：这个配置文件有自己的书签、固定的常用网站和阅读列表，从空开始，不从别的配置文件复制。
- 共用：这个配置文件显示并修改默认配置文件的书签、固定网站和阅读列表。
- 来回切换不会合并或丢失任何东西：改成共用后，它自己的书签还在，只是不显示；改回独立后重新显示。
- 书签面板、主页上的书签和常用网站、地址栏的书签建议、阅读模式的“加入阅读列表”和长按菜单里的“加入书签”“固定”都按当前窗口的配置文件走。有两个以上配置文件时，书签面板顶部写明当前用的是哪一份：“本配置文件独立的书签”“与默认配置文件共用的书签”或“默认配置文件的书签”。
- 删除配置文件时，如果它有自己的书签、固定网站或阅读列表，确认框里会写明各有几项，会一起删掉。复制配置文件只复制这个设置，不复制书签。导出和导入配置文件时带上这个设置，不带书签内容。
- 从其他浏览器导入的书签，以及在别的 App 里用“分享”加入的书签和阅读列表，放进默认配置文件。

**书签和常用网站的图标**：显示书签和固定网站时，Totus 先用这个配置文件自己的图标缓存。缓存里没有时，只有这个配置文件的历史里访问过同一个网站（主机名完全相同），才经过它的代理去取图标，而且只请求网站的根地址（比如 `https://example.com/`），不请求书签的完整网址；否则显示首字母图标。这样共用的书签不会让一个配置文件去访问它从没去过的网站，或者请求另一个身份专属的网址。访问过这个网站以后，下次显示时就会换成网站自己的图标。

新标签页属于最后选中的标签页所在的配置文件。iPad 上每个窗口分别记住自己的配置文件。默认配置文件就是安装 Totus 以来原有的数据，不能删除。删除其他配置文件时，它的标签页、网站数据、网站图标、历史、自己的书签、固定网站和阅读列表以及代理密码都会从设备上删除。

**代理**：这个配置文件的网页，以及 Totus 替它发出的请求（搜索建议、网站图标、下载、长按保存图片等），都经过代理，网站的域名也交给代理解析，Totus 不在本机查询。代理连不上、密码错误或设置不完整时，网页和请求会失败，**不会改用直接连接**。代理的用户名和密码只存在这台设备的钥匙串里，不同步，导出配置文件时也不包含。

Totus 替某个标签页发的请求（下载、打开链接里的文档和 PDF、Wallet 卡券、长按图片保存/分享/复制、连接详情页的证书、开发者工具的原始 HTML）用这个标签页的 Cookie、UA 和它所在配置文件的缓存，服务器在响应里设置或删除的 Cookie 会写回这个标签页，和网页自己请求时一样。长按图片只带网页所在网站的 Cookie。无痕标签页的这些缓存只在内存里，无痕浏览结束时清掉；清除某个配置文件的缓存或删除配置文件时，它的这些缓存也一起删除。

改了代理后，这个配置文件已经打开的网页会关掉再重新加载，避免旧连接绕过新代理。正在进行的下载继续用改之前的代理下完；暂停后再继续的下载改用新的代理。

**标签页列表**：有两个以上配置文件时，标签页列表顶部显示当前配置文件的颜色和名字，列表里只有这个配置文件的标签页（无痕标签页也一样）。点开它可以换成别的配置文件，当前窗口随之切换到那个配置文件（选中它最近用过的标签页，没有就新开一个）；也可以选“全部”，列出所有配置文件的标签页，每个标签页角上标着所属配置文件的颜色和名字，点开别的配置文件的标签页时窗口切换过去，并提示“已切换到配置文件 X”。工具栏和 iPad 顶部标签栏上的标签数、在地址栏上左右滑动、切换标签页的快捷键都只算当前配置文件的标签页。“关闭全部”和“关闭较早的标签页”只关列表里显示的标签页；关掉一个配置文件的最后一个标签页时，会在这个配置文件里新开一个。在只显示一个配置文件时拖动排序，位置按所有标签页的顺序调整。

**清除数据**：“设置 → 数据管理”顶部的“清除范围”默认是当前窗口的配置文件，可以改成其他配置文件或“所有配置文件”。历史、缓存、Cookie 和网站数据只清所选配置文件的，清除浏览历史时也清掉这个配置文件的网站图标；下载的文件和跟踪保护例外由所有配置文件共用，只在选“所有配置文件”时出现。确认框里会列出要清除的配置文件。“网站数据”页顶部也可以选择配置文件。

**导出和导入**：配置文件页的“更多”菜单里可以导出和导入配置文件（名称、颜色、备注、代理服务器、“欺诈网站警告”和“书签和固定网站”两项设置，不含书签内容）。代理的用户名和密码从不导出，导入后需要重新填写；只有打开“包含 Cookie”才导出 Cookie，文件里会有网站的登录状态，只在你信任的设备之间传输，用完删除。

<a id="profile-list"></a>
**配置文件列表读不出来时**：配置文件列表记着每个配置文件用哪个代理。Totus 读不出这个列表时，就不知道网页该走哪个代理，所以所有网页都暂停加载，不会不经代理直接连网。这期间打开的网页显示 Totus 自己的说明页，不显示普通的网络错误。重新打开 Totus 时，恢复的标签页可能还显示着缓存里上次的内容，这些内容没有联网加载；刷新或打开链接时同样显示说明页。列表能读出来以后，说明页会自动打开原来的网页。Totus 每次回到前台时都会再读一次列表。分三种情况：

- **设备重启后还没解锁过**：设备第一次解锁前读不到列表。Totus 不弹提示，网页保持暂停，解锁后自动恢复。
- **列表来自更新版本的 Totus**（比如装回了旧版本）：提示“配置文件列表来自更新版本的 Totus，请安装新版本”，只有“重试”，不能重置，以免删掉新版本的数据。装回新版本后一切照旧。
- **列表确实损坏**：提示说明为了避免不经代理直接连网，所有网页都已暂停加载，可以“重试”或“重置配置文件…”。重置前会再确认一次：重置后只剩默认配置文件，它不使用代理，网页会直接连网；其他配置文件连同它们的数据（Cookie、历史、书签、代理密码）都会删除。读不出来的列表文件改名为 `profiles-unreadable-<时间>.json` 留在 Totus 的数据里，便于排查。

Totus 更新后如果列表的格式变了，旧格式的列表会自动转换，转换前原文件另存为 `profiles-v<版本>-<时间>.json`。

需要知道的限制：

- **网页读到的语言跟随 App，不能按配置文件改**：网站从请求头 Accept-Language 和脚本里的 `navigator.language` 两处读语言。请求头由 WebKit 的网络进程生成，所有配置文件共用这一个进程，Totus 没有办法按配置文件改它；只改脚本读到的值会和请求头对不上，网站一比就知道，所以两处都保持 App 的语言。想让网页看到别的语言，可以在 iOS 的“设置 → Totus → 语言”里给 Totus 单独设语言：请求头和脚本读到的值会一起变，对所有配置文件都生效（在模拟器上测过：设成简体中文后，请求头是 `zh-CN,zh-Hans;q=0.9`，网页和 Worker 都读到 `zh-CN`）。
- **用代理的配置文件里网页没有 WebRTC 和 WebTransport，网页视频通话用不了**：WebRTC 的连接（STUN、TURN）和 WebTransport（走 UDP 上的 QUIC）由 WebKit 直接从设备发出，不经过代理，会向网页暴露你的真实 IP 地址；WebKit 也不能把这些连接交给代理，所以没有“经过代理的 WebRTC”。只要配置文件设了代理，Totus 就在 WebKit 的设置里把这两样关掉，网页的所有框架（包括 `about:blank`、`srcdoc` 和脚本新建的 iframe）和 Worker 里都没有这些接口，视频通话、部分网页游戏、远程协助等用到它们的网站在这里不能用。没有“知道风险仍然打开”的选项。编辑配置文件时，WebRTC 一项在设了代理时显示为“开了代理时始终关闭”；去掉代理后恢复这个配置文件自己的设置（开或关）。没设代理的配置文件可以开 WebRTC，这时它从本机直连，和 Safari 一样。如果某个 iOS 版本的 WebKit 没有关掉它们的方法，用代理的配置文件不加载任何网页并提示原因，而不是只靠脚本删掉接口（脚本挡不住所有框架）。网页的 HTTP/3 也走 QUIC：经过 HTTP 或 SOCKS5 代理时 WebKit 只用 TCP，CI 抓包确认开着代理时没有任何直连的 UDP。想自己确认，可以在“设置 → 配置文件”里长按一个配置文件，选“打开隐私自检”：它在这个配置文件的新标签页里检查主页面、几种 iframe 和 Worker 里能不能用 WebRTC 和 WebTransport，不连任何网站。用代理的配置文件还会挡住另外几类绕过代理的请求：跨站的 WebAuthn 关联来源请求，以及网页的 DNS 预取、预连接和 `<a ping>`（iOS 27.2 之前 DNS 预取不经过代理）。
- **欺诈网站警告不经过代理**：检查由系统的安全浏览服务完成（和 Safari 相同），它的联网不走配置文件的代理。不想让这些检查从你的真实网络发出，可以在配置文件里关掉“欺诈网站警告”。
- 日历文件（.ics）在 Totus 里直接处理：确认添加后，Totus 经过这个标签页的配置文件（代理、Cookie 和 User-Agent）下载文件，读出里面的日程；有多个日程时先列出来让你选，然后逐个在系统的日历编辑器里打开，由你检查并选日历后保存。Totus 不需要日历权限，也读不到你的日历。系统日历表达不了的重复规则（例如“每月第一个周一”）不会导入，这样的日程只添加一次，列表里会注明。文件读不出来时，可以把它存储到“文件”，再用其他 App 打开。描述文件（.mobileconfig）要交给 Safari 安装，而 Safari 不经过 Totus 的代理，所以在用代理的配置文件里，Totus 不会把它交给 Safari，会提示“无法在 Safari 中打开”；请换一个不使用代理的配置文件打开这个链接。
- 设置里打开的帮助页等网页不保存任何数据，走当前窗口的配置文件的代理。
- 配置文件把网站数据和代理分开，但不改变设备本身的特征。网站仍然可以用屏幕尺寸、系统版本、字体等信息把不同配置文件联系起来。

In Settings → Profiles you can add, edit, duplicate and delete profiles, or open a new tab in one directly. Each profile has its own cookies, site data and cache (private tabs get their own store too, and use the profile's proxy); its own history, recent searches, top sites on the home page and recently closed tabs; its own cache of site icons and images (private tabs keep theirs in memory only, until private browsing ends); its own proxy (HTTP, HTTPS or SOCKS5, with an optional username and password); its own Fraudulent Website Warning switch; and, unless set otherwise, its own bookmarks, pinned top sites and reading list. Saved passwords, cards and addresses, downloaded files, tracking protection exceptions and all settings are shared, so a password saved in one profile is offered on that site in every profile. A new tab belongs to the profile of the last selected tab; on iPad each window remembers its own profile. The default profile is the data you had before profiles existed and cannot be deleted; deleting another profile removes its tabs, site data, site icons, history, its own bookmarks, pinned sites and reading list, and its proxy password from the device.

**Bookmarks and pinned sites**: every profile other than the default has a “Bookmarks and Pinned Sites” choice in its editor: Separate (the default) or Shared with Default Profile. The default profile always uses its own. A separate profile has its own bookmarks, pinned top sites and reading list, which start empty: nothing is copied from another profile. A shared profile shows and changes the default profile's. Switching never merges or loses anything: while a profile shares, its own bookmarks stay but are hidden, and they show again when it is set back to Separate. The bookmarks panel, the bookmarks and top sites on the home page, bookmark suggestions in the address bar, Add to Reading List in reader mode, and Add Bookmark and Pin in the long-press menus all follow the window's profile; with more than one profile, the top of the bookmarks panel says which bookmarks it shows (“This profile’s own bookmarks”, “Bookmarks shared with the default profile” or “The default profile’s bookmarks”). When you delete a profile with bookmarks, pinned sites or a reading list of its own, the confirmation says how many of each are deleted with it. Duplicating a profile copies the choice but no bookmarks; exporting and importing a profile carries the choice but no bookmarks. Bookmarks imported from another browser, and bookmarks and reading list items added from other apps with Share, go to the default profile.

**Icons of bookmarks and top sites**: the icon of a bookmark or a pinned site comes from the profile's own icon cache. When it is not there, Totus fetches it through the profile's proxy only if the profile's history has a visit to the same host (the exact host name), and then only from the site's root address (such as `https://example.com/`), never the bookmarked address; otherwise the site gets a letter. A shared bookmark therefore never makes a profile contact a site it has never been to, or request an address that belongs to another identity. Once the profile has visited the site, its own icon shows the next time.

**Proxy**: the profile's pages, and the requests Totus makes for it (search suggestions, site icons, downloads, saving images and so on), go through its proxy, which also resolves the site names; Totus does not look them up on the device. When the proxy cannot be reached, rejects the password or is not fully set up, pages and requests fail and **never fall back to a direct connection**. The proxy's username and password are kept only in this device's keychain, are not synced and are never exported. The requests Totus makes for a tab (downloads, documents and PDFs opened from links, Wallet passes, saving, sharing or copying an image, the certificates on the connection details page, the original HTML in the developer tools) use the tab's cookies and User-Agent and its profile's cache, and the cookies the server sets or deletes in its response go back to the tab, as when the page makes the request itself. Saving an image sends only the cookies of the page's site. For private tabs this cache is kept in memory only, until private browsing ends; clearing a profile's cache or deleting the profile deletes it too. After a proxy change, the profile's open pages are closed and loaded again so that no old connection bypasses the new proxy. A download in progress finishes through the proxy it started with; a paused download uses the new proxy when it resumes.

**Tab tray**: with more than one profile, the top of the tab tray shows the current profile's color and name, and lists only that profile's tabs (private tabs too). Tap it to pick another profile, which switches the window to it (its most recently used tab is selected, or a new tab opens), or All Profiles, which lists every profile's tabs with the profile's color and name on each; opening a tab of another profile switches the window to it and says “Switched to profile X”. The tab count on the toolbar and on the iPad tab bar, swiping on the address bar and the tab shortcuts only count the current profile's tabs. Close All and closing older tabs close only the tabs listed; closing the last tab of a profile opens a new one in it. Dragging a tab while one profile is listed moves it among all the tabs.

**Clearing data**: in Settings → Data Management, “Clear data of” defaults to the window's profile and can be changed to another profile or to all profiles. History, cache, cookies and site data are cleared only for the chosen profiles, and clearing history also clears the profile's site icons; downloaded files and tracking protection exceptions are shared, so they appear only for all profiles. The confirmation lists the profiles to be cleared. The Website Data page has its own profile choice too.

**Export and import**: the More menu of the Profiles page exports and imports profiles (name, color, note, proxy server, and the Fraudulent Website Warning and Bookmarks and Pinned Sites choices, but no bookmarks). Proxy usernames and passwords are never exported and must be entered again after import. Cookies are exported only with Include Cookies, which puts your sign-ins in the file: move it only between devices you trust and delete it afterwards.

**When the profile list can't be read**: the profile list records which proxy each profile uses. While Totus cannot read it, it cannot tell which proxy a page must use, so every page is paused rather than loaded without a proxy. A page opened meanwhile shows a Totus page that says why, not an ordinary network error, and opens the page it stands for once the list can be read again. Totus reads the list again each time it comes back to the foreground. There are three cases:

- **The device has not been unlocked since it restarted**: the list cannot be read before the first unlock. Totus shows no prompt, keeps pages paused and carries on by itself after the unlock.
- **The list comes from a newer version of Totus** (for example after going back to an older version): Totus says “The profile list comes from a newer version of Totus. Please install the new version.” and offers only Try Again, never a reset, so the newer version's data is not deleted. Everything works again once the newer version is installed.
- **The list is damaged**: Totus says that every page is paused so that nothing connects without a proxy, and offers Try Again and Reset Profiles…. Resetting asks first: afterwards only the default profile is left, it uses no proxy and pages connect directly; every other profile is deleted with its data (cookies, history, bookmarks, proxy passwords). The unreadable list is kept in Totus's data as `profiles-unreadable-<time>.json`, to help find out what happened.

When an update changes the list's format, Totus converts the older list by itself, after saving the original as `profiles-v<version>-<time>.json`.

Limitations: **The language pages read follows the app, not the profile**: sites read it from the Accept-Language request header and from `navigator.language` in scripts. WebKit's network process writes the header and every profile shares that one process, so Totus has no way to change it per profile; changing only what scripts read would contradict the header, which a site can compare, so both keep the app's language. To show sites another language, set Totus's own language in iOS Settings → Totus → Language: the header and what scripts read change together, for every profile (tested in the simulator: with Simplified Chinese the header is `zh-CN,zh-Hans;q=0.9` and pages and workers read `zh-CN`). **Pages of a profile with a proxy have no WebRTC or WebTransport, so video calls in web pages do not work there**: WebKit makes WebRTC's connections (STUN, TURN) and WebTransport's (QUIC over UDP) straight from the device, outside the proxy, which would reveal your real IP address to pages, and it cannot hand them to a proxy. So as long as a profile has a proxy, Totus turns both off in WebKit's settings: no frame of its pages (including `about:blank`, `srcdoc` and frames scripts add) and no worker has these interfaces, and sites that need them (video calls, some web games, remote support) do not work there. There is no option to turn them on anyway. In the profile editor WebRTC then reads “Always Off with a Proxy”; once the proxy is removed, the profile's own setting (on or off) applies again. A profile without a proxy can have WebRTC on, and it then connects directly, as in Safari. If WebKit on some iOS version has no way to turn them off, a profile with a proxy opens no pages and says why, rather than relying on a script to remove the interfaces, which cannot reach every frame. HTTP/3 also runs over QUIC: through an HTTP or SOCKS5 proxy WebKit uses TCP only, and CI's capture confirms that nothing goes out over UDP directly while a proxy is on. To check for yourself, long-press a profile in Settings → Profiles and choose Open Privacy Self-Check: in a new tab of that profile it checks whether the page, several kinds of iframe and a worker can use WebRTC and WebTransport, without connecting to any site. Such profiles also block other requests that bypass the proxy: cross-site WebAuthn related-origin requests, and pages' DNS prefetching, preconnect hints and `<a ping>` (before iOS 27.2 DNS prefetching does not use the proxy). **The Fraudulent Website Warning does not use the proxy**: the checks are made by the system's Safe Browsing service, as in Safari, so turn the warning off in the profile if they must not leave from your own network. Calendar files (.ics) are handled in Totus itself: once you confirm, Totus downloads the file through the tab's profile (its proxy, cookies and User-Agent) and reads its events; when there are several it lists them so you can choose, then opens each in the system's calendar editor, where you check it and pick the calendar before saving. Totus needs no calendar permission and cannot read your calendars. Repeat rules the system calendar cannot express (such as “first Monday of each month”) are not imported: such an event is added once, and the list says so. When a file can't be read, you can save it to Files and open it with another app. Configuration profiles (.mobileconfig) must be installed by Safari, which does not use Totus's proxies, so profiles with a proxy do not hand them to Safari and say “Can’t Open in Safari” instead; open the link in a profile that doesn't use a proxy. Help and other pages opened from Settings keep no data and use the proxy of the window's profile. Profiles separate site data and proxies but do not change the device itself: sites can still link profiles through the screen size, system version, fonts and similar details.

<a id="fingerprint"></a>
## 指纹 / Fingerprint

配置文件编辑页里的“指纹”一节，可以改这个配置文件的网页读到的几项值。默认配置文件始终用本机的真实值。新建的配置文件默认打开这一节，但每一项都和本机一样，直到你去改：

- **时区**：默认“跟随本机”。选了别的时区后，这个配置文件的页面、所有 frame 和 Worker 里的 `Date`、`Intl` 都用这个时区。时区由 WebKit 在网页进程里设定，不靠脚本改写，所以各处读到的一致。但网站仍可以拿它和你的 IP 地址所在地比较，时区和代理所在地对不上时容易被看出来。这台设备的 WebKit 设不了时区时，这个配置文件不加载网页，并说明原因。
- **位置**：默认“询问”，和 Safari 一样由系统问你。也可以选“始终拒绝”，或者“固定位置”（填纬度和经度，网页读到这个位置，权限显示为已允许）。
- **画布、WebGL 和音频噪声**：默认关。打开后，网页读画布、WebGL 像素和音频数据时，会得到这个配置文件固定不变的一点改动：同一个配置文件每次一样，不同配置文件不同；“重新生成噪声”换一组。网站能察觉噪声：Worker 里读到的画布没有噪声（Totus 不能往 Worker 里注入脚本），被替换的函数也能被 CreepJS 这类检测识别出来。

屏幕尺寸、User-Agent、语言、处理器核心数和图形芯片名称始终是本机的真实值。这些值在页面、Worker 和请求头里都读得到，Totus 不能让它们处处一致，只改一部分反而更容易被识别。

想看效果，可以在“设置 → 配置文件”里长按一个配置文件，选“打开隐私自检”：它把页面和 Worker 读到的时区、语言、核心数、User-Agent、画布和 WebGL 并排列出，并附有 BrowserLeaks、CreepJS 的链接。

指纹功能只用于隐私保护和兼容性测试，设置只保存在本机。它不能保证你不被识别：网站还能从 IP 地址、TLS 和 HTTP/2 的握手特征、网页里没有 Service Worker 等地方区分设备和浏览器。

The Fingerprint section of a profile's editor changes a few values the profile's pages read. The default profile always uses this device's own values. New profiles have the section on, but every value stays this device's own until you change it. **Time zone**: This Device’s by default. With another time zone, `Date` and `Intl` use it in the profile's pages, all their frames and workers. WebKit sets it in the web content process rather than a script rewriting it, so they all read the same one; sites can still compare it with where your IP address is, and a time zone that does not match the proxy's location stands out. If WebKit on this device cannot set it, the profile opens no pages and says why. **Location**: Ask by default, so the system asks you, as in Safari; or Always Deny, or Fixed (pages read the latitude and longitude you enter, and the permission reads as granted). **Canvas, WebGL and Audio Noise**: off by default. On, pages reading canvas, WebGL pixels and audio data get a small change that stays the same for the profile and differs between profiles; New Noise picks another. Sites can notice the noise: workers read the canvas without it (Totus cannot add scripts to workers), and checks such as CreepJS can detect the changed functions. The screen size, User-Agent, language, number of processor cores and graphics chip always stay this device's own: pages, workers and request headers all read them, Totus cannot keep a changed value the same everywhere, and changing only some places is easier to detect. To see the result, long-press a profile in Settings → Profiles and choose Open Privacy Self-Check: it lists the time zone, language, cores, User-Agent, canvas and WebGL as the page and a worker read them, with links to BrowserLeaks and CreepJS. The fingerprint settings are for privacy and compatibility testing, and stay on this device. They do not make you unrecognizable: sites can still tell devices and browsers apart by the IP address, the TLS and HTTP/2 handshakes, the missing Service Workers and more.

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

<a id="video-downloads"></a>
## 视频下载 / Video downloads

网页播放视频时，右下角出现悬浮按钮，显示这一页找到的视频个数，点开是视频列表。整段的视频文件点“下载”，和其他下载一样保存；HLS、DASH 视频流先点“读取清晰度”，再点要下载的清晰度。第一次下载前会提醒：只下载你有权保存的视频，很多网站的条款和版权法不允许下载，请先确认。

**受保护的内容**：网页用了 DRM（FairPlay、Widevine、PlayReady 等，或者用了 EME），或者播放列表用了标准 AES-128 以外的加密，这一页只显示“受保护内容，不支持下载”，Totus 不读取也不下载它的视频。直播不支持下载。

**请求**：点“读取清晰度”或下载之前不发任何请求。读取和下载都经过视频所在标签页的配置文件：它的代理、Cookie 和 UA，并带上网页会带的 Referer。代理连不上时下载失败，不会改成直连。

**任务**：视频流的下载放在“下载”页上方的“视频下载任务”里，可以暂停、继续、重试和删除。一次下载一个，只在 Totus 开着（在前台）时下载；切到后台会停下，回来后从停下的地方接着下载，关掉 App 再打开也一样。无痕标签页的任务不写进任务列表，结束无痕浏览时连同下载的分段一起删除；删除配置文件时，它的任务也一起删除。

**文件**：分段下载完后合并成一个文件放进“下载”。fMP4 分段直接拼接；TS 分段里的 H.264、HEVC 和 AAC 原样写进 MP4，不重新编码；画面和声音分开的合成一个 MP4。其他编码（例如 MP3、AC-3）或有多路声音的 TS 存成 `.ts` 文件，Totus 的播放器放不了，可以分享给别的 App。在“下载”里点 MP4、M4V、MOV 文件，用 Totus 的播放器播放，右上角可以分享、存到相册或存到“文件”。

When a page plays a video, a floating button at its bottom right shows how many videos Totus found on the page; tap it for the video list. Download a whole video file with Download, like any other download. For an HLS or DASH stream, tap Read Versions, then the version to download. Before the first download Totus reminds you to download only videos you have the right to keep: many sites' terms and copyright law do not allow it. **Protected content**: on a page that uses DRM (FairPlay, Widevine, PlayReady and the like, or EME), or whose playlist uses encryption other than standard AES-128, the list only says that protected content cannot be downloaded; Totus neither reads nor downloads its videos. Live streams cannot be downloaded. **Requests**: nothing is requested until you tap Read Versions or a download. Reading and downloading go through the profile of the video's tab, with its proxy, cookies and User-Agent and the Referer the page would send; when the proxy cannot be reached the download fails rather than connecting directly. **Tasks**: stream downloads are listed under Video Downloads at the top of Downloads, where you can pause, resume, retry and delete them. One downloads at a time, only while Totus is open in the foreground; it stops in the background and carries on from where it stopped when you come back, also after the app was closed. Tasks from private tabs are not saved and are deleted with their segments when private browsing ends; deleting a profile deletes its tasks. **Files**: the downloaded segments are joined into one file in Downloads. fMP4 segments are put one after the other; H.264, HEVC and AAC in TS segments are written into an MP4 without re-encoding; separate picture and sound are combined into one MP4. TS streams in other codecs (such as MP3 or AC-3) or with several audio tracks are saved as one `.ts` file, which Totus's player cannot play; share it to another app. Tap an MP4, M4V or MOV file in Downloads to play it in Totus's player, which can share it or save it to Photos or Files.

<a id="developer-tools"></a>
## 开发者工具 / Developer tools

在网页上打开主菜单，选“开发者工具”，会弹出一个面板，内容都是这个标签页当前网页的：

- **响应**：主文档的地址、状态码、MIME 类型和全部响应头。
- **页面源代码**：“当前 DOM”是脚本运行后的页面；“原始 HTML”要轻点“加载原始 HTML”，Totus 会用这个标签页的 Cookie 和 User-Agent 再请求一次这个地址，等于再访问一次，打开时会改变数据的页面（例如提交订单后的页面）不要用。
- **Cookie**：这个网站的 Cookie，包括网页脚本读不到的 HttpOnly Cookie；可以修改、删除和添加。
- **存储**：localStorage、sessionStorage 和 IndexedDB（每个对象仓库最多显示 50 条）；localStorage 和 sessionStorage 的条目可以修改和删除。
- **运行 JavaScript**：在网页自己的环境里运行代码，和 Safari 的控制台一样；写表达式会显示它的值，写语句可以用 `return` 和 `await`。代码只运行一次。

面板里的“在页面中显示 Eruda”会在网页里打开 [Eruda](https://github.com/liriliri/eruda)，它有控制台、元素、网络、资源、源代码等面板，另有一个 Totus 面板列出主文档的响应和页面资源的计时。打开过 Eruda 的标签页，之后打开的网页也会自动启动它，直到在面板里关闭 Eruda、关闭这个标签页或退出 Totus。连接键盘时，⌘⌥I 显示或隐藏 Eruda。

Eruda 在当前标签页运行时，面板里还有两个操作：

- **隐藏 Eruda 面板**：收起网页里的 Eruda 面板，Eruda 仍在运行。关掉“显示悬浮按钮”又没接键盘时，用它收起面板。
- **关闭 Eruda**：把 Eruda 从当前网页移除，并把它替换过的 `console`、`fetch`、`XMLHttpRequest` 等恢复原样；这个标签页之后的网页不再自动启动它，直到再次手动打开。有没能恢复的（例如网页在 Eruda 运行期间又包装了 `console`），Totus 会列出来并重新加载网页。打开了“在每个网页启动”时，关闭只对当前标签页有效，其他标签页照常启动；App 重新启动后也恢复成每个网页都启动。

“设置 → 开发者工具”里有三个开关：

- **在每个网页启动**（默认关）：每个网页开始加载时就启动 Eruda，控制台能记下网页最早的输出。
- **显示悬浮按钮**（默认开）：在运行 Eruda 的网页上显示它的按钮。
- **允许网页检查器**（默认关）：允许连接的 Mac 上的 Safari 从“开发”菜单检查 Totus 的网页。

需要知道的限制：

- Eruda 运行在网页里，网页**可以检测到它**（例如看到它添加的元素、被替换的 `console` 方法）。只在需要时打开它。
- Eruda 随 App 打包，不从网上加载任何东西。它的界面是英文的，设置只在当前页面有效，换页后恢复默认。
- 有内容安全策略（CSP）的网站上，Eruda 的样式会经过特别处理才能显示；网站如果收集 CSP 违规报告，可能会收到 Eruda 的内联样式产生的报告。所以主文档的 CSP（包括只报告不拦截的）带 `report-uri` 或 `report-to` 时，Eruda 不随网页自动启动；手动打开前会提示“这个网站可能会收到违规报告”，确认后才打开，只对当前这个网页有效。这个判断只看响应头里的 CSP，不保证网站收不到报告，也不能让网站完全察觉不到 Eruda。
- 网页拿不到资源的响应内容和部分状态码，所以 Eruda 的网络面板只显示它能看到的请求；Totus 面板里的资源列表来自浏览器的资源计时。主文档的响应头里，设置 Cookie 的头不交给网页里的 Eruda，只在原生面板里显示。
- 网页不能调用 Totus：只有 Totus 调用网页里的 Eruda，入口是一个每次启动随机命名、不可枚举的属性，关闭 Eruda 时一并删除。原生面板读取 DOM、存储和 Cookie 时在 Totus 自己的脚本环境里进行，网页的脚本改变不了读到的内容。

Open the main menu on a web page and choose Developer Tools to see, for the current page of this tab: the **Response** (address, status, MIME type and all headers of the main document); the **Page Source**, either the current DOM or the original HTML, which Totus requests again with this tab's cookies and user agent (this visits the page again, so do not use it on pages that change data when opened); **Cookies**, including HttpOnly ones the page's scripts cannot read, which you can edit, delete and add; **Storage** (localStorage, sessionStorage, and up to 50 records of each IndexedDB object store); and **Run JavaScript**, which runs code once in the page's own environment like Safari's console: an expression shows its value, and statements can use `return` and `await`.

Show Eruda in Page opens [Eruda](https://github.com/liriliri/eruda) inside the page, with console, elements, network, resources and sources panels, plus a Totus panel listing the main document's response and the timing of the page's resources. Once opened in a tab, Eruda starts on the next pages of that tab too, until you close it in the panel, close the tab or quit Totus. With a keyboard, ⌘⌥I shows or hides it. While Eruda runs in the current tab, the panel also has **Hide Eruda Panel**, which folds Eruda's panel away while it keeps running (use it when the floating button is off and there is no keyboard), and **Close Eruda**, which removes Eruda from the page, puts back the `console`, `fetch`, `XMLHttpRequest` and other functions it replaced, and stops the tab's next pages from starting it until you open it again. If something cannot be put back (for example the page wrapped `console` while Eruda ran), Totus lists it and reloads the page. With Start on Every Page on, closing applies to the current tab only, until the app restarts; other tabs keep starting Eruda. Settings → Developer Tools has three switches: **Start on Every Page** (off by default) starts Eruda as each page begins to load, so its console records the earliest output; **Show Floating Button** (on) shows Eruda's button on pages where it runs; **Allow Web Inspector** (off) lets Safari on a connected Mac inspect Totus's pages from its Develop menu.

Limitations: Eruda runs inside the page, so **pages can detect it**; open it only when you need it. It is bundled with the app and loads nothing from the network. Its interface is in English and its settings last only for the current page. On sites with a Content Security Policy, Eruda's styles need special handling to show, and a site that collects CSP violation reports may receive reports caused by Eruda's inline styles. So when the main document's CSP (report-only included) has `report-uri` or `report-to`, Eruda does not start with the page, and opening it asks first ("This Site May Receive Violation Reports"); the answer holds for that page only. Only the CSP response headers are checked, so this does not guarantee that no report is sent. Pages cannot read response bodies or some status codes, so Eruda's network panel shows only what it can see, and the Totus panel's resource list comes from the browser's resource timing; cookie-setting headers of the main document are kept from Eruda and shown only in the native panel. Pages cannot call into Totus: only Totus calls Eruda, through a non-enumerable property with a random name for each launch, which closing Eruda deletes, and the native panel reads the DOM, storage and cookies from Totus's own script environment, which the page's scripts cannot change.

<a id="extensions"></a>
## 扩展 / Extensions

Totus 可以安装为桌面浏览器写的 WebExtension 扩展，能用的功能以 iOS 的 WebKit 支持的为准。

**安装**：在支持的扩展商店里打开扩展的详情页，点网页右下角的“添加到 Totus”（只有支持的商店页面上才出现）；也可以在“设置 → 扩展”里从文件安装（`.zip`、`.crx`、`.xpi`）。确认页列出扩展要求的权限和网站、在 Totus 里不能用的功能，并让你选在哪些配置文件里运行、是否在无痕标签里运行，点“添加”才安装。只有点了按钮才会连接扩展商店，下载经过当前标签页的配置文件（代理）。

**使用**：扩展的按钮放在网页右下角的悬浮按钮里，只有一个扩展时点一下就执行，有多个时是菜单。扩展运行中要更多权限或网站时会弹窗询问，允许后记住。

**配置文件**：每个配置文件里的扩展互相分开：扩展存的数据按配置文件分开；扩展自己的页面（后台、弹出页、选项页）用这个配置文件的代理和网站数据；扩展只看到这个配置文件的标签页。扩展默认不在无痕标签里运行。修改代理或网页设置、开关扩展时，相关配置文件已打开的网页会重新加载。

**管理**：在“设置 → 扩展”里点开一个扩展，可以开关它、选运行的配置文件和无痕标签、逐项撤销已授予的权限和网站（扩展需要时可以再次询问）、打开选项页、检查更新和删除。删除时扩展在各个配置文件里存的数据一起删掉。从扩展商店安装的扩展只能手动检查更新：点“检查更新”才连接商店，经过当前配置文件的代理，不带 Cookie；更新后扩展存的数据和设置都保留。从文件安装的扩展不能检查更新，可以删除后安装新文件。

需要知道的限制：

- Totus 没有 App Store 浏览器才有的系统权限，只用 Service Worker 做后台的扩展，安装时改成后台页面运行。依赖 Service Worker 特有功能的扩展可能不正常；用字符串以外的方式加载脚本的后台不能安装。
- iOS 上扩展的后台空闲时会停下，需要时再启动。原本设计成一直运行的后台（多见于第 2 版的扩展）安装时改成这种方式，确认页会注明；只把数据放在内存里的扩展可能会丢失这些数据。
- WebKit 不支持阻塞式 `webRequest`，靠它拦截请求的扩展不能拦截；广告拦截请用基于 `declarativeNetRequest` 的版本（例如 uBlock Origin Lite）。
- 扩展能读取和修改你允许的网站上的内容，也可能连接它自己的服务器，这由扩展决定，不由 Totus 控制。只安装你信任的扩展。
- 有的密码管理器扩展会在网页里提供通行密钥。同一时间只启用一个密码管理器扩展，两个同时开会互相争抢网页的通行密钥接口。

Totus can install WebExtensions written for desktop browsers, with the features iOS's WebKit supports. **Installing**: open an extension's page in a supported extension store and tap Add to Totus at the bottom right of the page (it appears only on supported stores), or install a file (`.zip`, `.crx`, `.xpi`) from Settings → Extensions. The sheet lists the permissions and sites it asks for and what will not work in Totus, and lets you pick the profiles it runs in and whether it runs in private tabs; nothing is installed until you tap Add. Totus connects to the store only when you tap the button, and downloads through the current tab's profile and proxy. **Using**: extensions' buttons are in the floating button at the bottom right of the page; with one extension a tap runs it, with several it is a menu. When an extension asks for more permissions or sites while it runs, Totus asks you and remembers what you allow. **Profiles**: extensions are kept apart in each profile: what they store is separate for each profile, their own pages (background, popup, options) use the profile's proxy and website data, and they see only the profile's tabs. Extensions do not run in private tabs by default. Changing a profile's proxy or page settings, or turning an extension on or off, reloads the open pages of the profiles concerned. **Managing**: in Settings → Extensions, open an extension to turn it on or off, choose its profiles and private tabs, revoke permissions and sites one by one (it can ask again when it needs them), open its options page, check for an update, or remove it, which deletes what it stored in every profile. Extensions from a store are only updated when you tap Check for Update, which connects to the store through the current profile's proxy, without cookies; an update keeps what the extension stored and its settings. Extensions installed from a file cannot check for updates: remove them and install the new file. Limitations: Totus lacks the system permissions of App Store browsers, so an extension whose background is only a Service Worker gets a background page instead on install; extensions that rely on what only Service Workers can do may not work, and backgrounds that load scripts other than by literal names cannot be installed. On iOS an extension's background stops when idle and starts again when needed; a background made to keep running (common in manifest version 2) is changed to work this way on install, as the sheet notes, and extensions that keep data only in memory may lose it. WebKit does not support blocking `webRequest`, so extensions that block requests with it cannot block; for ad blocking use a `declarativeNetRequest` version such as uBlock Origin Lite. Extensions can read and change the sites you allow and may contact their own servers; that is up to the extension, not Totus, so install only extensions you trust. Some password manager extensions provide passkeys in pages; enable only one password manager extension at a time, as two would compete for the page's passkey interface.

<a id="ai-features"></a>
## AI 功能 / AI features

Totus 没有云端 AI：上游的云端页面摘要和快问快答，以及要从网上下载模型的翻译，都已关闭，网页内容不会发到任何服务器。

唯一的 AI 功能是系统的端侧页面摘要：在网页的主菜单里选“生成页面摘要”（也可以左右摇动设备），iOS 自带的 Apple Intelligence 模型在本机生成摘要。需要：

- 支持 Apple Intelligence 的设备和语言，并且在系统设置里打开了 Apple Intelligence；
- 网页是英语、法语、德语、西班牙语、意大利语、葡萄牙语或日语的；其他语言（包括中文）的网页目前不能摘要。

摘要只用网页上已经加载的文字，生成摘要的指令随 App 打包，Totus 不为摘要发出任何网络请求。模型本身由系统下载和更新，不经过 Totus。

关掉它的方法：“设置 → 页面摘要”里可以关掉页面摘要或者只关掉摇动手势；“设置 → AI 控制”里打开“屏蔽 AI 增强功能”，页面摘要会关掉，入口也隐藏。设备上没有可用的 AI 功能时，设置里不显示“AI 控制”。

Totus has no cloud AI: upstream's cloud page summaries and quick answers, and translation, which downloads its models from the network, are turned off, and page content is never sent to a server. The only AI feature is the system's on-device page summary: choose Summarize Page in a page's main menu (or shake the device), and the Apple Intelligence model built into iOS writes the summary on the device. It needs a device and language that support Apple Intelligence, with Apple Intelligence turned on in the system settings, and a page in English, French, German, Spanish, Italian, Portuguese or Japanese; pages in other languages, Chinese included, cannot be summarized yet. The summary uses only the text the page has loaded, its instructions are bundled with the app, and Totus makes no network request for it; the model itself is downloaded and updated by the system, not by Totus. To turn it off, use Settings → Page Summaries (for the summary or just the shake gesture), or turn on Block AI Enhancements in Settings → AI Controls, which turns the summary off and hides it. When the device has no AI feature available, Settings does not show AI Controls.

<a id="connection-not-secure"></a>
## “连接不安全”提示 / “Connection not secure”

当网站的安全证书无法验证时（证书过期、域名不匹配、由不受信任的机构签发，或者有人在拦截你的网络连接），Totus 会显示“连接不安全”，不加载这个页面。

通常的处理办法：检查设备的日期和时间是否正确；换一个网络（例如从公共 Wi-Fi 换到移动数据）再试；稍后再访问。不要在这样的页面上输入密码或银行卡信息。

Totus shows “Connection not secure” instead of loading a page when the site's certificate cannot be verified: it has expired, is for another domain, was issued by an untrusted authority, or someone is intercepting the connection. Check that the device date and time are correct, try another network (for example mobile data instead of public Wi-Fi), or try again later. Do not enter passwords or card details on such a page.

<a id="known-limitations"></a>
## 已知限制 / Known limitations

Totus 以未签名的安装包发布，由你用自己的 Apple ID 签名安装，拿不到只有 App Store 浏览器才有的系统权限，所以：

- **不能设为默认浏览器**：其他 App 里的链接仍会用系统的默认浏览器打开。
- **网页不能使用 Service Worker**：网页里没有 `navigator.serviceWorker`，靠它的离线使用、网页推送通知和“添加到主屏幕”后的离线应用都不能用；只用它做缓存的网站一般仍能打开。网站可以通过这一点察觉到你用的不是 Safari。
- **不支持系统的通行密钥（Passkey）**：iOS 只允许 App 为自己关联的域名使用通行密钥。有的密码管理器扩展可以在网页里提供通行密钥，见[扩展](#extensions)。

其他限制：

- 用代理的配置文件里网页没有 WebRTC 和 WebTransport（网页视频通话用不了），欺诈网站警告的检查不经过代理，见[配置文件和代理](#profiles)。
- 网页由系统的 WebKit 渲染，WebKit 自己的限制（例如支持的视频格式）在 Totus 里同样存在。

Totus is published as an unsigned app that you sign with your own Apple ID, so it cannot get the system permissions reserved for browsers distributed on the App Store. As a result, **it cannot be the default browser**: links in other apps still open in the system's default browser. **Pages cannot use Service Workers**: `navigator.serviceWorker` is missing, so offline use, web push notifications and offline home-screen web apps do not work; sites that use Service Workers only for caching usually still load. Sites can tell from this that you are not using Safari. **System passkeys are not available**: iOS allows an app to use passkeys only for its own associated domains; some password manager extensions can provide passkeys in pages; see [Extensions](#extensions). Pages of a profile with a proxy have no WebRTC or WebTransport (video calls in web pages do not work there), and the Fraudulent Website Warning's checks do not use the proxy; see [Profiles and proxies](#profiles). Pages are rendered by the system's WebKit, so WebKit's own limits (such as the video formats it plays) apply in Totus too.
