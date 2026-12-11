# 更新日志 / Changelog

Totus 的所有重要变更都记录在这里。格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

## [未发布]

### M3：多配置文件和代理（进行中）

- 配置文件的数据模型和存储：`TotusProfile`（名称、颜色、备注、代理、创建时间），列表存在配置文件目录下的 `totus/profiles.json`，带版本号，默认配置文件总在第一位，不能删除。读不了的文件挪到一边保留，不覆盖。默认配置文件就是原来的数据，标签页的配置文件为空即属于它；其他配置文件的数据放在以 ID 命名的目录里。
- 代理用户名和密码只存钥匙串（每个配置文件一项，仅本机、不同步），JSON 里只记“有没有凭据”。
- `TotusProxyConfigurations` 按配置文件生成 `ProxyConfiguration`（HTTP、HTTPS、SOCKS5），每一个都设 `allowFailover = false`。代理设置无效、或要凭据却读不出时，改用一个连不上的代理，请求失败而不直连。`TotusProxyRoutes` 按配置文件记录这些配置，供网页视图之外的请求使用；没登记过的配置文件同样连不上。
- 每个配置文件有自己的网站数据和代理：默认配置文件用原来的数据（`WKWebsiteDataStore.default()`），其他配置文件用 `WKWebsiteDataStore(forIdentifier:)`，无痕标签用各配置文件自己的非持久存储，但沿用它的代理。标签页记下所属的配置文件（`TabData.profileID`，旧数据没有这个字段，属于默认配置文件）。新标签页属于打开它的标签页的配置文件，否则属于窗口里最后选中的标签页的配置文件。
- App 在网页视图之外替配置文件发的请求（搜索建议、热门搜索、网站图标、读 HTML、文档和 PDF、Wallet 卡券、下载、长按图片、证书详情、开发者工具里的“原始 HTML”）都用它的 `ProxyConfiguration`（`URLSessionConfiguration.proxyConfigurations`），Cookie、缓存和凭据存储不和别的会话共用。不属于某个标签页的请求用前台标签页的配置文件；配置文件不明时用连不上的代理。代理改了以后，旧会话发不出请求，换成新的会话；网页视图先关掉，改完再恢复选中的标签页，避免旧连接绕过新代理。删除配置文件时先关掉它的标签页，再删网站数据、钥匙串里的密码和数据库目录。
- 代理的测试：单元测试在本机起 HTTP CONNECT 和 SOCKS5 测试代理（可要求密码），目标网站的域名只有代理认识。检查配置文件的 URL 会话和网页视图（普通和无痕）都经过代理、域名交给代理解析，密码错误或代理停掉后请求失败。CI 抓包新增代理场景：`test_proxy.py` 在运行器上起代理，目标 example.net 的地址在抓包开始前用独立的 DNS 查询拿到，代理自己从不查 DNS。场景里先后经过 HTTP 代理和带密码的 SOCKS5 代理打开目标网站，再停掉代理。这些阶段里 App 和网页视图进程在抓包里不能有任何连接或 DNS 查询，任何进程都不能查询目标的域名；代理停掉后网页必须打不开。同一场景记录开着代理时网页能拿到的 WebRTC ICE 候选地址，M4 再处理。
- 每个配置文件有自己的浏览历史：默认配置文件用原来的历史库，其他配置文件各用一个 `places.db`，放在它以 ID 命名的目录里，第一次用时创建，App 进后台时和原来的数据库一样关闭。标签页的访问记录写进它所属配置文件的历史；历史面板（列表、搜索、删除、“清除最近历史”）、地址栏的历史建议、最近搜索和主页的常用网站都用前台标签页的配置文件。“清除最近历史”同时清这个配置文件的网站数据。书签和固定的常用网站仍是所有配置文件共用。删除配置文件时先关掉它的历史库再删目录，之后也不会再打开。
- 最近关闭的标签页按配置文件分开：每条记录带上标签页所属的配置文件（以前的记录没有这一项，算默认配置文件），每个配置文件各留最近 10 个。“最近关闭的标签页”只列窗口当前配置文件的记录，重新打开时回到那个配置文件；⌘⇧T 重开选中标签页所在配置文件最近关掉的一个。历史面板里的“清除最近历史”只清面板所在窗口的配置文件的历史、网站数据和最近关闭的标签页，选“全部”时也只重置这个配置文件的标签页的前进后退记录。删除配置文件时一起删掉它的记录。
- “设置 → 数据管理”按配置文件清除：页面顶部显示清除范围，默认是当前窗口的配置文件（显示名称），可以改成其他配置文件或“所有配置文件”。历史、缓存、Cookie 和网站数据只清所选配置文件的；下载的文件和跟踪保护例外由所有配置文件共用，只在选“所有配置文件”时出现。确认框里列出要清除的配置文件。“网站数据”页顶部可以选配置文件，默认是当前窗口的配置文件（从数据管理页进入时跟随那里选的配置文件）。追踪保护面板里“清除 Cookie 和网站数据”也改成只清当前标签页所属配置文件（无痕标签清它的无痕存储），以前清的是默认配置文件的数据。
- 配置文件设置里加了“欺诈网站警告”开关（默认打开，对应 WebKit 的安全浏览检查），按配置文件分别生效；改了以后这个配置文件的网页视图会关掉重开。说明里写明检查由系统的安全浏览服务完成（和 Safari 相同），它的联网不经过配置文件的代理；代理的说明里也加了这一句。导出和导入的配置文件带上这个开关，以前导出的文件导入后是打开的。
- 设置里加了“配置文件”页：列出每个配置文件的颜色、名称、代理和备注，可以新建、编辑、复制、删除（默认配置文件不能删，删除前会确认），也可以直接在某个配置文件里打开新标签页并关掉设置。编辑页里填名称、颜色、备注和代理（类型、服务器、端口、用户名、密码），用户名和密码只进钥匙串；复制配置文件时连同代理密码一起复制，但不复制任何网站数据。代理说明里写明代理连不上时不会直连，以及目前 WebRTC 仍可能暴露真实 IP。这一页受功能开关 `profiles` 控制，关掉后隐藏，已有配置文件的标签页照常使用自己的数据和代理。
- 配置文件可以导出和导入：在配置文件页的“更多”菜单里选“导出…”，勾选要导出的配置文件，存成一个 JSON 文件（名称、颜色、备注和代理服务器）。代理的用户名和密码从不导出；Cookie 只在打开“包含 Cookie”时导出，旁边提示文件里有登录状态。配置文件的 ID 也不导出。“导入…”把文件里的每个配置文件加成新的配置文件（连同 Cookie），不覆盖已有的，包括默认配置文件；需要密码的代理导入后要重新填写用户名和密码，导入结果里会说明。导出和导入都用系统的文件面板，不联网。
- App 替标签页发的请求（下载、链接里的文档和 PDF、Wallet 卡券、长按图片保存/分享/复制、连接详情页的证书、开发者工具的原始 HTML）用这个标签页网页视图的 UA：标签页显示桌面版网站时用桌面版，否则用 WebKit 的移动版。以前它们都用移动版，iPad 上（默认桌面版）或请求了桌面版网站的标签页会对不上。不属于任何标签页的请求（搜索建议、热门搜索、网站图标）用新标签页的默认模式：iPad 上是桌面版，iPhone 上是移动版。连接详情页取证书改走选中标签页的配置文件的代理，以前是前台配置文件的。
- 帮助页新增“配置文件和代理”（每个配置文件分开和共用的数据、代理不直连、改代理后网页重新加载、进行中的下载沿用旧代理而暂停后继续的改用新代理、按配置文件清除数据、导出导入，以及 WebRTC、欺诈网站警告不经过代理等限制）和“已知限制”（不能设为默认浏览器、网页不能用 Service Worker 且网站能察觉、不支持系统的通行密钥）。README 也加了“已知限制”。
- CI 抓包新增配置文件场景：在设置里新建配置文件，再在其中打开新标签页。设置页遍历只打开配置文件页，不点它的行（行会打开编辑页或新标签页）。
- WebRTC 记录：CI 代理场景里开着 SOCKS5 代理，页面拿到 2 个 ICE 候选地址，其中 1 个 server reflexive、0 个 relay（运行 48629685527 和 48660338401）。抓包里网页视图进程直接在本机查询了 STUN 服务器 stun.l.google.com 的域名，并直接向它的 UDP 19302 端口发包（运行 48660338401）。也就是 STUN 请求没有经过代理，页面能拿到真实公网 IP。M4 修好之前不发布任何版本。
- CI：UA 对照的回显服务器按页面里带的访问序号记下脚本的回报。App 为找网站图标会自己请求一次页面，以前这次请求可能抢走脚本的回报；现在它单独记一条，并且也必须用 Safari 在同一台模拟器上发过的 UA。测试代理记下每条隧道的连接时间、上下行字节数和客户端第一次发数据的时间；代理场景记下每个页面多久加载出来。example.net 改了网页文字（不再有“Example Domain”），代理场景改为等页面正文开头“This domain is for use in”，改版前后都能对上。ClientTests 的时间线改写到标准错误、每行一次写入，以前写在标准输出里会被系统日志从中间截断；`timeline.py` 也能处理被截断的行：没有结束记录的测试算到下一个测试开始为止。
- CI：UA 对照测试在运行 48691489147 里第一次失败、重试才通过。刚抹掉重启的 iPhone 模拟器上，Safari 第一次打开的页面 90 秒内没有回报；重试时又直接算上了第一次留下的访问，等于少测了一次。现在测试从服务器上已有的访问数往上数；Safari 打开页面后 40 秒没有回报就再打开一次，最多三次，失败时写明服务器收到过几次页面请求。回显服务器的请求日志带上时间、去掉测试的轮询，打印在 CI 日志里。Totus 自己打开页面不重试。
- CI：`timeline.py` 加了 `--classes`，汇总指定测试类的用时和主线程卡顿；卡顿总数后面加上总时长。Totus 基线工作流也按顺序跑测试（和 Totus CI 一样），对带时间线的提交打印同样的汇总，用来在全新的运行器上对比上游原版和 Totus。
- `TranslationsSchemeHandlerTests/test_start_validModelsRequest_sendsResponseAndFinishes` 列入 `upstream-flaky-tests.txt`：上游原版完整跑 ClientTests 时它也失败过（对照运行 48625713050 两次尝试都失败，48625727465 通过），它只等 1 秒主线程上的任务，整套测试负载高时会超时。
- 发布前检查：`scripts/totus/release-blockers.txt` 列出发布前必须解决的问题，Release 工作流在标签上遇到未解决的条目就失败，不打包也不发布（手动运行只给警告）。现在的条目是开着代理时 WebRTC 可能暴露真实 IP，M4 修好后删除。

### M2 汇报后的调整

**帮助链接**

- 帮助页的锚点改用 Totus 自己的名字（`#block-ads`、`#tracking-protection`、`#private-browsing`、`#passwords`、`#connection-not-secure`），不再沿用带 firefox 字样的上游话题名。`TotusSupportUtils` 里的对照表列出代码用到的每个上游话题：要么对应一个锚点，要么明确指向帮助页开头。
- 新增 `help_links.py`：代码里用到的话题必须都在对照表里，表里的锚点必须在帮助页里存在，锚点不能含 firefox、mozilla，目录链接不能断。品牌扫描新增 `--docs` 模式检查 `docs/`：所有 Markdown 文件的锚点，以及 App 里会打开的帮助页的正文（写明“与 Mozilla 无关联”的段落除外）。只改文档时由新的 “Totus docs” 工作流检查。

**User-Agent**

- “请求桌面版网站”的对照对象改为同一台模拟器上 Safari 的“请求桌面版网站”（iPad 上是“请求移动版网站”），连版本号在内必须完全一致；不再和 Mac 上的 Safari 比较。
- App 在网页视图之外发的请求（搜索建议、热门搜索、网站图标和头图、下载、打开链接里的文档、Wallet 卡券、长按图片保存/分享/复制、连接详情页的证书、开发者工具的原始 HTML）都经过新的 `TotusNetwork`：用 WebKit 生成并缓存的 UA，还没读到时等着，读不到就不发。以前学到 UA 之前用的是按上游模板拼的临时 UA，现在没有请求会带着它发出去；读网站 HTML 不再用写死的 Mac Safari 16，取证书不再用 CFNetwork 的默认 UA，头图也不再交给自己发请求的 `LPMetadataProvider`。
- iPad 上新开的标签页，第一个请求的 UA 头是移动版，网页里的 `navigator.userAgent` 却是桌面版：WebKit 发新网页视图的第一个请求时，导航回调还没来得及设置 UA。现在新建网页视图和 `loadRequest` 之前就按这个标签页要桌面版还是移动版设好 UA。这是和 Safari 对比时发现的（iPad 上 Safari 默认用桌面版）。
- 读取 UA 改为带超时、最多 3 次，并发的调用者共用一次读取。`testLearner_readsMobileSafarisUserAgentFromWebKit` 以前偶尔要重试才通过，原因是单元测试的宿主 App 拿不到 WebKit 的进程断言（日志里的 “Client not entitled”），屏幕外网页视图的内容进程在繁忙的运行器上 30 秒内没有回答。测试现在打印 WebKit 回答用了多久。
- 新增 `request_sites.py` 和 `request-sites.txt`：列出代码里所有能在网页视图之外发请求的文件，每个都要注明经过 `TotusNetwork`、已关闭（写明关在哪里）、只读本地文件还是辅助代码。上游合并进来新的发请求的地方，没记进清单前 CI 不通过。这份清单也是 M3 让代理覆盖所有请求的依据。

**抓包**

- 新增“页面摘要”场景：在一篇维基百科文章上用苹果本机模型生成摘要。生成摘要的这段时间里，App 和网页视图访问文章网站以外的任何地址都判定失败；没有 Apple Intelligence 的环境跳过。CI 的模拟器报告模型可用，但实际生成时出错，所以 CI 只能证明点“摘要”后 App 不连其他地址；摘要真正生成出来要在真机上确认。测试打印出错页面上的文字并跳过，不再判定失败。
- 新增“追踪器拦截”场景：CI 用本机服务器提供一个页面，从 Disconnect 指纹识别和挖矿列表里的 4 个域名、以及维基百科各加载一张图片。维基百科的图片必须加载成功，任何进程查询或连接这 4 个域名都判定失败。`test_tracker_page.py` 用随包的列表核对这些域名在标准和严格两种模式下都会被拦截。
- `process_traffic.py` 新增 `--strict-phase`（指定场景里访问意料之外的地址判定失败，并列出这个场景里的全部连接）和 `--forbid`（任何进程都不能查询或连接的域名）。

**开发者工具**

- 主文档的 CSP（包括 `Content-Security-Policy-Report-Only`）带 `report-uri` 或 `report-to` 时，Eruda 不随网页自动启动（“在每个网页启动”和打开过 Eruda 的标签页都一样），用户脚本在文档开始前拿掉。从面板或 ⌘⌥I 打开前先提示“这个网站可能会收到违规报告”，确认后才打开，只对当前网页有效。单元测试用测试进程里的本机 HTTP 服务器提供带 CSP 响应头的网页，检查 Eruda 在这样的网页上不启动、确认后能打开、换到没有报告的网页又自动启动。（最初用的是自定义 scheme，但 WebKit 交给导航回调的自定义 scheme 响应不带响应头，测试每次都失败。）

**Mozilla 服务（D7）**

- 连点 5 次版本号不再打开上游的调试菜单。里面有强制同步远程设置、换远程设置服务器、按输入的地址加载实验等项，会连 Mozilla 服务，或者绕过 App 的 UA 和以后的代理设置。
- Mozilla 账号的登录链接、配对二维码和打开账号设置页的链接不再处理。

**测试**

- Totus 自己的测试（类名以 Totus 开头的，以及在上游测试类里用 `#if TOTUS` 加的）只要需要重跑才通过，“Check flaky tests” 就失败；上游测试仍按“10 次里 3 次”的规则。
- UI 测试启动参数 `TOTUS_ADD_TEST_CREDIT_CARD` 先存一张测试银行卡，设置页遍历遇到系统密码时自动输入，能打开“付款方式”里的卡。CI 上系统密码框要过十几秒才出来，遍历原来只等 3 秒，所以一直没进去；现在“付款方式”这一行最多等 30 秒，没打开就判定失败，每个设置页的行也都打印出来。
- 和 Safari 对比 UA 时，iPhone 上 Safari 页面菜单里的“请求桌面版网站”在一屏之外，测试现在先滚动再点。

### M2：开发者工具

**原生面板**

- 网页的主菜单新增“开发者工具”，打开当前标签页的面板：
  - 响应：主文档的地址、状态码、MIME 类型和全部响应头（在 `decidePolicyFor navigationResponse` 里记录）；
  - 页面源代码：当前 DOM（不含 Eruda 加进去的元素）和原始 HTML（用这个标签页的 Cookie 和 UA 再请求一次，按响应的字符集解码）；
  - Cookie：读写 `WKHTTPCookieStore`，包括 HttpOnly，可以修改、删除和添加；
  - 存储：localStorage、sessionStorage 和 IndexedDB（每个对象仓库前 50 条），Web Storage 可以修改和删除；
  - 运行 JavaScript：在页面环境里运行，先只做语法检查判断是表达式还是语句，代码只运行一次；语句里可以用 `return` 和 `await`。
- DOM、存储和 Cookie 在 App 自己的脚本环境（`.defaultClient`）里读取，网页的脚本改不了读到的内容。

**Eruda**

- 随包附带 Eruda 3.4.3（MIT），不从网上加载。面板里的“在页面中显示 Eruda”在网页里打开它；打开过的标签页，之后的网页也会自动启动。
- Eruda 作为局部模块加载，不写 `window.eruda`，也不留下容器的 id；App 调用它的接口挂在每次启动随机命名、不可枚举、不可改写的属性上。加载时临时换成内存里的 localStorage 和 sessionStorage，Eruda 的设置不写进网站的存储。
- 新增 Totus 面板：主文档的响应头（设置 Cookie 的头不交给网页）、来自资源计时的子资源列表，并写明拿不到响应内容。
- 在内容安全策略严格的网站上也能显示：样式改用构造的样式表，Shadow DOM 里的样式同样处理，data: 字体改用 `FontFace` 加载；`update_eruda.py` 关掉 Eruda 构建里会触发 `unsafe-eval` 报告的 `new Function`，并关掉它从 CDN 加载插件的入口。仍会产生的违规报告见帮助页的限制。
- 连接键盘时 ⌘⌥I 显示或隐藏 Eruda。

**设置**

- 新增“设置 → 开发者工具”：在每个网页启动（默认关）、显示悬浮按钮（默认开）、允许网页检查器（默认关）。上游的网页视图总是可以被 Mac 上的 Safari 检查，Totus 改为只在开关打开时允许。改设置后立即作用于已经打开的标签页。
- 新增 Totus 功能开关 `TotusFeatureFlags`（存在默认配置文件的 prefs 里，不经过 Nimbus），开发者工具可以整个关掉。

**桥接**

- 没有新增页面可以调用的消息处理器：只有 App 调用页面里的 Eruda，页面无法调用 App。

**测试**

- 新增 `TotusDevToolsTests`：设置和功能开关、响应头记录、脚本拼装、注入条件，以及在真实网页视图里验证 Eruda 在严格 CSP 页面上启动并显示早期日志、不暴露 `window.eruda`、不改网站存储；面板读写存储、Cookie（含 HttpOnly）、DOM 源代码不含 Eruda、表达式和语句只运行一次。
- 抓包场景新增“使用开发者工具”：逐个打开面板的每一页、加载原始 HTML、运行代码、打开 Eruda，确认 Eruda 不访问页面以外的地址。
- 抓包按进程归类时，Mac 上的 `ps` 对正在退出的进程只给出 `(Client)` 这样的名字，以前会把 App 和它的网页进程记成运行器的进程；现在保留之前记下的完整路径。设置页遍历不再打开 Siri 页里的条目：它们会弹出 iOS 的“添加到 Siri”界面，离开设置。
- PKTAP 那份抓包会被内核丢包（主抓包没有丢包），按进程的报告就可能漏掉连接。PKTAP 的缓冲区加大到和主抓包一样的 64 MiB；`process_traffic.py` 把主抓包里每个发出的连接和 DNS 查询与 PKTAP 的记录对照，报告“PKTAP 记录了其中多少个”，没记录到的单独列为“(not in the PKTAP capture)”并给出警告，不再无声地漏掉。
- 抓包场景和 UA 对比这两组 UI 测试用的 Smoketest 测试计划会把失败的测试自动重跑一次，以前重跑后通过不会提示。现在和单元测试一样写进运行摘要并给出警告，计入最近 10 次运行的统计。例如有一次运行里，`test1BrowsePublicPages` 第一次等 wikipedia.org 显示链接超过了 60 秒，重跑后通过。
- 上游对照运行（`totus-baseline.yml`）也列出 xcodebuild 自动重试后才通过的测试，以前只列两次都失败的，看不出上游是否同样偶发失败。
- 整套运行里的新失败单独重跑时，按每个测试实际的结果记录（`test_summary.py --reran`）。以前只看 xcodebuild 的退出码，测试跳过自己也算“单独重跑后通过”：例如上游的 `TestHistory/testRandomThreading` 一开头就跳过自己，整套运行里却被同一个类里别的测试迟到的断言记成失败。现在记为“单独重跑时跳过”；单独重跑失败或根本没运行，这一步就失败。
- `scripts/totus/tests/test_update_eruda.py` 检查打包的 Eruda 文件和 THIRD_PARTY_NOTICES 里记录的哈希、版本一致。

**文档**

- 帮助页新增“开发者工具”一节，写明用法和限制（网页可以检测到 Eruda、CSP 违规报告、原始 HTML 会再请求一次等）。

### M1 汇报后的调整

**帮助链接**

- “了解更多”等帮助链接改为指向本仓库的 `docs/help.md`：`SupportUtils` 由 `TotusSupportUtils.swift` 取代，按上游的话题名对应到帮助页里的显式锚点（追踪保护、广告拦截、无痕浏览、密码与自动填充、密码锁、“连接不安全”），没有说明的话题指向帮助页开头。设置里的“帮助”打开这个帮助页；已隐藏功能的“了解更多”跟着功能一起隐藏。调试用的测试标签页改为 example.com。
- 锚点沿用上游话题名，所以有的网址片段里带 firefox 字样（例如 `#block-ads-firefox-ios`）。

**版本号**

- App 版本改为 0.1.0（M8 之前的测试包都用这个），构建号取 CI 的运行编号。上游基线版本（163.0）写进 Info.plist 的 `TotusUpstreamVersion`，版本比较、升级判断、Nimbus 定向、搜索引擎配置和远程设置上下文都用它；只有显示的地方用 Totus 的版本号，关于页同时显示上游基线。发布工作流检查标签和版本号一致，预发布标签用 `v0.1.0-alpha.N`。

**User-Agent**

- 和 Safari 一致，去掉 FxiOS。网页视图只补上 Safari 的结尾（`Version/… Mobile/15E148 Safari/604.1`），设备和系统部分交给 WebKit 生成：iOS 26 起 WebKit 自己冻结系统版本，和同一台设备上的 Safari 一样。请求桌面版网站时用 Mac Safari 的字符串（WebKit 没有公开接口设置桌面版的结尾），并像 Safari 一样切到桌面内容模式（`navigator.platform` 为 `MacIntel`）。网页视图以外的请求（搜索建议、图片下载等）用 WebKit 在本机生成后缓存的同一个字符串。去掉上游按域名的 UA 例外表。
- CI 新增对比：本地服务器记录 UA，在 iPhone 和 iPad 模拟器上分别用 Safari 和 Totus 打开同一个页面，Totus 再切换一次桌面版/移动版，最后用 Mac 上的 Safari 打开；逐项比较请求头、`navigator.userAgent` 和 `navigator.platform`。
- 刚抹掉的 iPad 模拟器上，Safari 第一次加载会发出另一种字符串（Mac 的平台部分加上 `Mobile/15E148 Safari/604.1`），之后的加载才是 `Safari/605.1.15`，和 Totus 一样。对比改为在 Safari 里打开两次，取最后一次。

**仓库文件**

- 删除上游的 `CODEOWNERS`、问题模板、PR 模板，以及把贡献、行为准则和安全问题指向 Mozilla 的 `CONTRIBUTING.md`、`CODE_OF_CONDUCT.md`、`SECURITY.md`。换成 Totus 自己的问题模板（问题报告、功能建议，开头注明“Totus 与 Mozilla 无关，请勿向 Mozilla 报告 Totus 的问题”）、PR 模板和安全说明。l10n 配置和 `taskcluster/` 等不起作用的目录保留。
- 有意删除的上游文件列在 `scripts/totus/upstream-removed.txt`。`sync-upstream.sh` 合并上游时，自动删除上游改动过或加回来的这些文件（`upstream_removed.py`），其余冲突照常留给人工处理。

**广告拦截**

- 按 D4 的办法恢复广告拦截（默认关闭，在“设置 → 浏览”里打开）。EasyList 列表随 App 打包，和它的协议文件一起单独存放在 `firefox-ios/Client/Totus/BlockLists/EasyList`；App 运行时不联网获取。上游只在远程设置同步后编译这份列表，Totus 改为启动时编译：广告拦截打开、规则库里还没有这一版的列表时才编译，之后的启动直接复用。
- 新增 `scripts/totus/update_block_lists.py`：从远程设置下载 Disconnect 和 EasyList 列表，校验 SHA-256 和大小，按列表名放到各自协议所在的目录；出现没有登记协议的新列表、或服务器上已经没有的列表时报错，等人确认。新增 “Totus update block lists” 工作流（手动运行）：下载、提交到当前分支，再启动一次 CI。发布工作流在打 `v*` 标签时检查列表是否最新，不是最新就不发布。
- 合并上游时，Disconnect 列表的冲突自动取上游版本（`scripts/totus/upstream-regenerated.txt`），发版前再重新下载。

**测试名单和偶发失败**

- 已知失败名单的每一条都写明测试名、上游基线提交、对照运行的链接、核对日期和原因（`test_lists.py` 检查格式）。上游也只是偶发失败的测试移到新的“上游偶发”名单 `upstream-flaky-tests.txt`：照常运行，失败只给警告。目前已知失败 4 个，上游偶发 2 个：`HistoryDeletionUtilityTests/testDeletingAllItemsInHistoryUsingLastTwentyFourHours`，三次对照运行只失败过一次；`TabManagerTests/testSelectTab_lazyMode_atFirstIndex_preloadsSelectedAndRightNeighbourOnly`，Totus 最近 10 次运行里有 3 次要 xcodebuild 重试才通过，上游两次对照运行里也有一次（只等 1 秒截图预加载，整套运行负载高时超时）。合并上游后用 `test_lists.py names` 列出的测试在新基线上重新对照，上游已通过的删掉。
- 所有“重跑后通过”的测试都写进 CI 运行摘要，并给出警告：包括整套运行时 xcodebuild 自动重试后通过的（以前不提示，例如 `TabManagerTests` 里只等 1 秒的两个懒加载测试），和单独再跑一次通过的。新增 “Check flaky tests” 一步：统计最近 10 次运行，名单外的测试被警告 3 次及以上就失败，直到做了上游对照——上游也不稳定就移进上游偶发名单，上游稳定通过就当作 Totus 的 bug 修好，修复提交记进 `fixed-flaky-tests.txt`。
- 单元测试本来就串行运行（测试计划没有打开并行，日志里没有克隆的模拟器），所以没有更低的并行度可以对比；CI 显式加上 `-parallel-testing-enabled NO`。1 秒超时出在运行器负载上，不是并行测试互相影响。

**抓包**

- 按进程归属每个连接：CI 在原来的抓包之外再通过 macOS 的 PKTAP 接口抓一份带进程名和进程号的记录，配合定时的进程列表，分出 App 本身（含扩展）、它的网页视图进程、模拟器的系统进程和运行器上的其他进程。主机名取自 DNS 应答和 TLS 握手里的 SNI。结果按进程、主机、场景列在运行摘要里（`process_traffic.py`）：任何进程访问被禁止的域名都判定失败；App 或网页视图访问了场景页面以外的域名先给警告。用 PKTAP 而不是定时采样 `nettop`、`lsof`，是因为采样会漏掉短连接。
- 新增场景：第二次启动；进后台 30 秒再回来；逐个打开设置的每一页和下一级页面（不打开离开设置、要求验证身份或会弹出系统提示的条目，开关不动，最多 18 分钟）；新建无痕标签。每个场景开始时打标记，摘要里可以看到连接发生在哪个场景。
- User-Agent 对比改从主菜单切换桌面版（工具栏上已经没有刷新按钮），并等页面因内容拦截器就绪而重新加载结束后再切换；比较时取切换后的最后一次访问。

**测试**

- 三个上游测试类仍期望 Mozilla 的链接（小调查的隐私声明、VPN 的“了解更多”、Relay 账号管理），改为期望帮助页。`TotusUserAgentTests` 读取 WebKit 生成的 UA 时，等待时间从 30 秒放宽到 120 秒：CI 运行器负载高时启动网页内容进程超过了 30 秒。
- CI 日志列出每个 Totus 测试的结果。

**其他**

- 不再探测 Focus、Klar 是否安装，Info.plist 的 `LSApplicationQueriesSchemes` 删掉对应条目。Info.plist 的版本号和这项改动都由 `patch_plists.py` 生成，合并上游后重跑即可。

### M1：改名、去 Mozilla 化、CI 出安装包

**名称和身份**

- App 名称改为 Totus，Bundle ID `io.github.zhikkz.totus`，App Group `group.io.github.zhikkz.totus`，URL scheme `totus://`，最低系统 iOS 18.4。新增 `Totus`（发布）和 `TotusDebug`（调试）两个 scheme。
- 所有语言的界面文字里的 Firefox、Mozilla（含各语言音译）替换为 Totus，只改值不改键，网址不动（`scripts/totus/rebrand_strings.py`）。
- 原创的占位图标和 Logo（圆环里一个 T），替换所有带狐狸或 Firefox 字样的图片和引导视频；只保留一个 App 图标，不提供备用图标。替换方法见 `docs/totus/BRANDING.md`。
- 只打包分享扩展，去掉操作扩展、密码自动填充、通知服务、小组件和贴纸（免费 Apple ID 每周只能注册 10 个 App ID）。签名设置交给 `Totus.xcconfig`，可以用本地的 `TotusLocal.xcconfig` 换成自己的开发者账号。

**遥测和 Mozilla 服务（D1、D7）**

- Glean 照常初始化，但上传从第一次启动起关闭，上报地址是无效的 `https://telemetry.invalid`，ping 交给丢弃数据的上传器，以 UI 测试方式启动时也一样；设置里的数据收集开关不再调用 Glean。Sentry 没有 DSN，不启动。Nimbus 只用 App 里的默认值，不拉取远程实验。Rust 组件的网络层（Viaduct）不初始化。
- 关闭并隐藏：账号与同步（含同步标签面板和引导页的同步卡片）、推送、首页故事和赞助内容、Suggest、Relay、VPN、AI 摘要和快速回答、翻译、网页兼容性报告、小调查、在线壁纸、数据泄露提醒、分享菜单里的“发送到设备”、隐私政策和支持链接、App 图标设置。
- 远程设置不再同步，任何集合都拿不到客户端；追踪保护只用 App 里的 Disconnect 列表。广告拦截的列表只能从远程设置获取，所以广告拦截一并关闭。
- 引导页不依赖 Nimbus 的定向规则：只显示标为“总是显示”的卡片。
- 内置搜索引擎：Google、Bing、DuckDuckGo、百度（中国大陆地区默认百度，其余地区默认 Google），不从网络获取引擎列表。

**依赖和协议（D4、D5）**

- Rust 组件包（application-services 164.0.20261206050325）改从本仓库的 Release 下载，checksum 与上游一致。`scripts/totus/mirror_rust_components.py` 负责下载、校验、上传和改写地址，`Package.swift` 变化时由工作流自动上传。
- 新增 `THIRD_PARTY_NOTICES.md`，列出所有第三方组件的版本、来源和协议。确认随包的 Disconnect 列表协议为 CC BY-NC-SA 4.0（非商业性使用），写进声明、App 内许可页和列表目录下的 `LICENSE.md`，README 注明商用需替换。
- App 内许可页的标题不再出现 Firefox、Mozilla，新增 Disconnect 列表和密码规则数据的协议。

**CI 和发布**

- 删除上游的 35 个 GitHub 工作流（它们会在本仓库里按计划运行 Mozilla 的任务）；`sync-upstream.sh` 合并上游时自动删除新出现的上游工作流。
- `totus-ci.yml`：编译模拟器版本（ad-hoc 签名，带上钥匙串和 App Group 权限）；运行 ClientTests（失败的测试重跑一次，排除偶发的时序问题），崩溃的测试也逐个列出；在未修改的上游代码上同样失败的测试记在 `scripts/totus/ci/known-test-failures.txt`，照常运行和列出，但不让 CI 失败；名单外的新失败不超过 5 个时单独再跑一次，通过的记为偶发失败并给出警告；扫描编译出的 App 包，可见文字里出现 Firefox、Mozilla 就失败；在模拟器里抓包（先正常首次启动并空闲 2 分钟，再由一个 UI 测试跳过引导页，通过 App 的链接打开 example.com 和 wikipedia.org），出现 Mozilla 或遥测服务的域名、页面没有打开或抓包丢包都算失败；运行脚本测试。
- 新增 `totus-release.yml`：推送 `v*` 标签时用发布配置编译真机版本，打包成只带 ad-hoc 签名的 IPA，附 SHA-256 发布到 Releases；手动运行时只保存为构建产物。打包后同样扫描品牌文字；发布版不再带 UI 测试用的网页。
- 新增 `totus-baseline.yml`（手动运行）：在指定提交（默认是未修改的上游基线）上跑选定的 ClientTests 或整套 ClientTests，签名方式默认和 CI 相同，用来判断失败是 Totus 引起的，还是上游代码在这些运行器上本来就有。
- 新增 `docs/totus/UPSTREAM-PATCHES.md`，列出所有改过的上游文件和合并上游的步骤。上游测试里写死 `firefox://` 和 Firefox 名称的改成读取 App 自己的值；强行打开已关闭功能的用 `#if !TOTUS` 跳过并注明原因。

### M0：原版跑通与方案

- 以 `mozilla-mobile/firefox-ios` 的 `main`（提交 `0061391675`）为基线导入完整历史，便于以后合并上游。
- 新增 `docs/totus/M0-code-structure.md`（代码结构笔记）和 `docs/totus/PLAN.md`（整体方案和待决策事项）。
- 新增 `.github/workflows/totus-ci.yml`：在 `xcode-27` 运行器上用 Xcode 27.1 编译原版 `Fennec` scheme（模拟器、不签名），在模拟器里启动并截图，日志和截图作为构建产物上传。
