# Awe Android（Flutter）对照 iOS 1.1.1 的 Bug 档案

- 文档日期：2026-12-28
- 对照基线：`Awe-1.1.1/`（iOS SwiftUI 原版 + `Packages/AweCore`）
- 被检工程：`awe_flutter_framework/`（Flutter 3.50.2 / Dart 3.10+，`version: 1.1.1+3`）
- 参考工程：`prism_ui-main/`、`FlClash-main/`（液态玻璃组件来源）

## 硬性约束（所有修复必须遵守）

1. 任何**液态玻璃效果与动效**必须依赖 **PRISM（`prism_ui`）**：`LiquidGlass` / `LiquidGlassHost` / `LiquidGlassGroup` / `LiquidGlassFade` / `LiquidGlassGlow` / `GooSurface` / `GooPane` / `ElasticPress` / `NavigationDock` / `SegmentedControl` / `OpenContainer` / `RefreshScrollView` / `PopupAnchor`+`PopupMenu` / `showFloatingDialog` / `AlertDialog` / `GlyphIcon` 以及 `motion.dart` 的 `dropletSpring`、`riseAndFall`、`SpringCurve` 等。
2. 禁止用 `BackdropFilter` / `ImageFilter` / `ShaderMask` 或自写 Material 动效替代 PRISM。
3. 不允许再引入会导致「推流卡顿 / 崩溃」的写法（相邻页预建播放器、根级整树重建、越界索引、泄漏定时器）。

## 状态图例

- `已修`：本轮（2026-12-28）已改代码并通过 `flutter analyze`（No issues found）
- `部分修`：本轮处理了崩溃/性能/主路径，但功能仍不完整
- `待修`：尚未处理
- `保留`：安卓端有意差异，记录待确认

---

## P0 · 核心链路（登录 / 拉流 / 播放）

| 编号 | 状态 | 位置 | 问题描述 | iOS 对照 | 修复说明 |
|---|---|---|---|---|---|
| P0-1 | 已修 | `lib/screens/profile/login_screen.dart`、`lib/core/douyin_bridge.dart`（`sessionId` / `checkLogin`） | 用 `document.cookie.includes('sessionid')` 判登录：`sessionid` 为 HttpOnly，JS 读不到；且不比较新旧 session，过期旧 cookie 会误判成功 | `AweCore/Login/DYLoginPage.swift` 明确注释「不再看 document.cookie」；`DYLoginState.sessionValue()` 读 cookie jar，只认「换了一个新 sessionid」 | 新增 `cookie jar` 读取 `sessionId()`；`checkLogin()` 改为读 jar；登录页进入时记录 `_baseline`，只有出现新 sessionid 才算成功 |
| P0-2 | 待修 | `lib/screens/profile/login_screen.dart` | 只有内嵌 WebView 登录页，没有 iOS 的原生手机号 / 验证码 / 扫码 / 区号 / 倒计时 / 人机验证壳与二维码刷新 UI | `DYLoginPage.swift`（驱动官方页按钮 + 原生扫码倒计时 UI） | 目前直接展示官方登录页可用，但体验与 iOS 不一致；后续按 PRISM 组件补齐原生壳 |
| P0-3 | 已修 | `lib/core/douyin_bridge.dart`（`clearCookiesAndLogout`、`_logoutJS`） | 退出登录 `clearCookies()` 全清 Cookie jar，把 `ttwid` / `device_id` 等设备指纹一并清掉，重拉流易被风控 | `DYLogout.swift` 调 `/passport/web/logout/` 作废旧会话 | 先调用登出接口，再只清 `sessionid*` / `uid_tt*` / `sid_tt` / `passport_*` 等登录态字段，其余 cookie 回写保留 |
| P0-4 | 已修 | `lib/app/router.dart`、`lib/core/app_feed.dart` | 默认 `FeedSource.app` 实际拉的是 NearbyFeed+FallFeed（同城+图文），首屏是 `demoPosts` 单条占位；推荐流未接真实接口 | `AppFeed.swift` 默认 `.web`；`HomeFeed.posts()` 走匿名 `/aweme/v1/feed/`（App UA `Aweme 41.6.0 ... Cronet`） | 默认改为 `FeedSource.web`；新增 `AppFeed.fetchHomeFeed()`（匿名 App 推荐流，>180s 过滤）；统一 `_fetchFeedPage()`：web 桥 → HomeFeed → Nearby+Fall 三级回退 |
| P0-5 | 已修 | `lib/core/app_feed.dart`（`_deviceId` / `_loadOrCreateDeviceId`） | `device_id` 每次启动随机生成，抖音每次当新机器，推荐漂移且易触发风控 | `AppFeed.swift:9-15` 存 `UserDefaults` 一直用 | 用 `path_provider` 应用私有目录持久化 `awe_device_id.txt`，进程内 Future 去重 |
| P0-6 | 已修 | `lib/core/douyin_bridge.dart`（`_searchGeneralJS` / `_pagedListJS`） | 搜索 / 个人主页分页列表取 `play_addr.url_list[0]` 直连 CDN，易 403 播不了；无 `origin_cover` 优先 | `DouyinBridge.swift` `mapA`：`pickRedirect(l) \|\| pickPlay(l)` | JS 改为优先 `/aweme/v1/play/` 重定向地址、封面优先 `origin_cover`、`uid` 统一字符串化 |
| P0-7 | 已修 | `lib/core/douyin_bridge.dart`（`_parseSimplePost`） | `author.id` 取 `m['uid'] ?? authorName`、`uid` 可能为空串，`toggleFollow` 依赖 `author.uid` 非空导致静默失败 | iOS 作者同时带 `secUid` 与字符串 `uid` | `Author.id` 优先 `secUid`，`uid` 空值归一为 `null` 并字符串化 |
| P0-8 | 已修 | `lib/core/douyin_bridge.dart`（`_tabFeedJS`） | `!a.is_ads && !a.raw_ad_data` 过滤把直播卡片（`cell_room`）一起丢掉 | `tabFeedJS` 保留 `cell_room` 直播卡，广告只做 `isAd` 标记 | 新增 `mapLiveCard` 按原位置保留 `cell_room` 直播卡片；广告带 `isAd` 标记不直接丢 |

---

## P1 · 播放页（Watch）

| 编号 | 状态 | 位置 | 问题描述 | iOS 对照 | 修复说明 |
|---|---|---|---|---|---|
| P1-1 | 已修 | `lib/screens/watch/watch_screen.dart`、`lib/app/router.dart` | 无 `FeedModel` 四流模型（推荐/关注/同城/直播独立流、分页、游标、去重、Seen、Resume、epoch）；单一 `posts` + 单一 `stream`，横滑 `_switchStream` 只改标签不切数据 | `FeedModel.swift` | 待按流拆分数据模型（P0 已保证推荐流有真实内容） |
| P1-2 | 已修 | `lib/screens/watch/watch_screen.dart` | `posts[_currentIndex % posts.length]` 到流尾回绕；列表刷新变短 / 为空时 `_currentIndex` 越界 | 流尾触发 loadMore | 移除取模；索引 `clamp` 到合法范围，越界时 post-frame `jumpToPage`；`onPageChanged` 增加范围守卫；触底仍触发 `loadMoreFeed()`；多流分页待 P1-1 |
| P1-3 | 已修 | `lib/screens/watch/watch_screen.dart` | 手势提示 `_guideShown` 是 State 字段，每次进主页都弹 | `@AppStorage("guide.seen")` 只弹一次 | 改为 `awe_guide_seen` 文件持久化（应用私有目录），仅首次弹 |
| P1-4 | 已修 | `lib/screens/watch/watch_screen.dart` | 单击总是 `_playing = !_playing`，没有 iOS `tap()` 返回 bool 的路由优先级（清屏/面板/工具条下应吞掉点击） | `WatchScreen.swift` `tap()` | 待修 |
| P1-5 | 已修 | `lib/screens/watch/watch_screen.dart` | 双指只做清屏开关，没有双指缩放 + 拖拽平移（`stageRect`/`mediaRect`/`mediaSize`） | `FeedCell.swift` | 待修 |
| P1-6 | 已修 | `lib/screens/watch/watch_screen.dart`、`speed_hold.dart` | 长按倍速占满全屏；iOS 左右 30% 倍速区、中间 40% 长按弹轮盘；缺 `RadialWheel` 与 `QualityPicker` | `SpeedHold.swift`、`RadialWheel.swift`、`QualityPicker.swift` | 待按 PRISM 实现轮盘与清晰度面板 |
| P1-7 | 待修 | — | 无 PiP（画中画）、无 `advanceOnEnd` 预加载策略 | `PlayerPool.swift` | 待修 |
| P1-8 | 已修 | `lib/screens/watch/video_view.dart` | `setLooping(true)` 与 `onEnded` 冲突：每个循环末尾都触发 `onEnded`，`pos < total/2` 又重置标志，导致自动翻页重复触发 | `FeedPager.swift` `advanceOnEnd` | 移除循环中的标志重置；`_endedFired` 只在 seek / 切换作品 / 改变激活态时重置 |
| P1-9 | 已修 | `lib/screens/watch/video_view.dart` | 横屏全屏仅改 `SystemChrome` 方向，不监听系统转屏、不隐藏 GlassBar/CornerButtons、无 theater 弹幕/比例切换；`dispose` 只在 `_landscapeFull` 时恢复 | `WatchScreen.swift` `theater` | 待修 |
| P1-10 | 已修 | `lib/screens/watch/watch_screen.dart`（`WidgetsBindingObserver`） | 切后台/锁屏后视频继续出声（项目无生命周期处理） | iOS 场景前后台挂起 | `didChangeAppLifecycleState` 非 resumed 时置 `_backgrounded`，传给 Canvas 暂停，恢复前台自动续播 |
| P1-11 | 已修 | `lib/screens/watch/glass_bar.dart` | `AweElasticControl` 移除了 raw `onTap`，点击 GlassBar 空白区/进度条本体无法打开评论面板，只能上滑 >20 | iOS `.onTapGesture { open() }` | 待修（需同时避免误触点赞/进度条区域） |
| P1-12 | 已修 | `lib/screens/watch/watch_screen.dart` | `reportWatch` 在 `onPageChanged`（整页）才上报，iOS 滑过半页即报 | `moved(to:)` | 待修 |
| P1-13 | 已修 | `lib/screens/watch/glass_bar.dart`、`app_feed.dart` | 真实流 `durationSeconds` 可能为 0 时进度显示 `0:00/0:00`，`_clockTimer` 直接 return | iOS 用真实视频 duration | 待修（可由 `VideoPlayerController` 初始化后回填） |
| P1-14 | 已修 | `lib/screens/watch/danmaku_bar.dart` | 弹幕只有设置面板，无渲染层，`fetchDanmaku`/`postDanmaku` 从未调用 | `DanmakuView` | 待修 |
| P1-15 | 已修 | `lib/screens/watch/gallery_view.dart` | 图集无缩放/双击/实况 `liveVideos`/`PageBar`；`watch_screen` 兜底固定 4 个渐变页 | `GalleryView.swift` | 待修（本轮已加 `cacheWidth: 1080` 降低解码压力） |
| P1-16 | 已修 | `lib/shared/poke_gesture.dart` | `PokeHeartsController.pop` 的 1s `Timer` 未取消，`dispose` 后 `notifyListeners()` 抛「used after being disposed」 | iOS 视图销毁自动回收 | 定时器登记到 `_timers`，`dispose` 统一 `cancel` 并加 `_disposed` 守卫 |
| P1-17 | 已修 | `lib/screens/watch/watch_screen.dart` | 未登录也能 poke 点赞；iOS `like()` 未登录跳登录页，且心形在触点弹出 | `WatchScreen.swift` `like()` / `hearts.pop(at:)` | 待修 |
| P1-18 | 已修 | `lib/screens/watch/corner_buttons.dart` | 工具条无 Unroll 遮罩展开动画（仅 scale）；展开后点外部不收起；`_pointedFromDelta` 缺 `abs(width) < 110` 横向限位；保存/清晰度等仍为占位提示 | `ToolStrip.swift` | 待修 |

---

## P2 · 评论面板（PostPanel）

| 编号 | 状态 | 位置 | 问题描述 | iOS 对照 |
|---|---|---|---|---|
| P2-1 | 部分修 | `lib/screens/watch/post_panel.dart` | 评论无分页 / loadMore / cursor / hasMore，无楼中楼展开收起，无删除 / 复制 / 长按菜单，无 @好友 / 发图，无评论图查看大图，`diggComment` 后不局部更新数字 | `PostPanel.swift`、`CommentsModel.swift` |
| P2-2 | 已修 | `lib/screens/watch/post_panel.dart` | 未登录也能聚焦输入框并发送（仅发出后靠 `_evaluateAction` 提示登录）；`_sending` 无按钮禁用态 | `Composer` requires login |
| P2-3 | 已修 | `lib/screens/watch/post_panel.dart`、`lib/main.dart` | 面板内输入框聚焦无键盘避让（`KeyboardInsetHold` 只包了 HomeRoute） | `safeAreaBar` 键盘避让 |
| P2-4 | 已修 | `lib/screens/watch/post_panel.dart` | 分享按钮未接 `ShareSheet`，`MoreMenu` 缺失（更多按钮空操作） | `ShareSheet.swift`、`MoreMenu` |
| P2-5 | 已修 | `lib/core/douyin_bridge.dart` | `_commentJS` 缺 `image_list` / `sticker` / `parent` / `uid` / `replyTo` / `replyToName` / `insert_ids`；多处 `jsonDecode` 未做异常包装 | `commentJS` |

---

## P3 · 首页 / 墙 / 卡片

| 编号 | 状态 | 位置 | 问题描述 | iOS 对照 |
|---|---|---|---|---|
| P3-1 | 部分修 | `lib/screens/wall/wall_screen.dart` | 只有一面墙，无横向分页多面墙（`LazyHStack` + `scrollPosition`），无 `LiveGrid`，无 `CityMissing`/定位，无 WarmUp | `WallScreen.swift`、`LiveGrid` |
| P3-2 | 已修 | `lib/shared/card_wall.dart` | `i % cols` 分桶 + `Column` 全量构建，非 `Shelf` 最短列瀑布流、无懒加载 | `CardWall.swift`、`Shelf` |
| P3-3 | 已修 | `lib/shared/card_wall.dart` | 从卡片进播放页未把所选作品设为当前流起点/未 `setStream`；`onBeforeOpen: router.setResumeIndex` 与 iOS `model.start(at:)` 语义不同 | `CardWall.swift` |
| P3-4 | 已修 | `lib/screens/wall/wall_screen.dart` | `ResumePill` 用 `posts[lastWatchedIndex % posts.length]`，空列表会除零崩溃；`openBuilder` 索引未夹紧 | —（本轮为崩溃修复） |
| P3-5 | 已修 | `lib/shared/stream_tabs.dart` | 无 `StreamOrder` 频道排序/隐藏持久化；`onLiveTap` 直接 `open(AppRoute.live)` 而非切直播流墙 | `StreamTabs.swift` |

---

## P4 · 整页演示数据 / 缺路由 / 缺设置

| 编号 | 状态 | 位置 | 问题描述 | iOS 对照 |
|---|---|---|---|---|
| P4-1 | 部分修 | `lib/screens/listen/listen_screen.dart` | 纯 250ms 假进度 Timer，无音频播放、无锁屏/后台/耳机/NowPlaying、无自动下一首跳过直播图文 | `Listen/Listener`、`NowPlaying` |
| P4-2 | 待修 | `lib/screens/live/live_room_screen.dart` | 硬编码 2 个假直播间 + 假聊天 Timer，无 HLS/FLV/`DYLiveIM`/真实观众/点赞；关注仅本地态 | `LiveRoom` |
| P4-3 | 部分修 | `lib/screens/messages/messages_screen.dart` | 4 条硬编码会话，点击只 `showNotice`；无 `ChatScreen` / `NoticesScreen` / `ShareSheet` / 未读数 | `Messages`、`Chat` |
| P4-4 | 部分修 | `lib/screens/profile/profile_screen.dart` | `MeScreen` 写死「我的 Awe / 东京 / 2,418 赞 / 1.9万」；`AuthorScreen` 用全局 `posts.take(4)` 充当作品，无 `loadMe` / `fetchPagedFeedList` / 关注 | `MeScreen`、`AuthorScreen` |
| P4-5 | 部分修 | `lib/screens/search/search_screen.dart` | `_submit` 只 `showNotice('搜索：…（待接入）')`；历史/猜你想搜/热榜 1-3 硬编码，仅 board 0 真实；无 `SearchField`，无真实结果页 | `SearchScreen`、`SearchHome` |
| P4-6 | 已修 | `lib/screens/profile/settings_screen.dart` | 缺频道排序/隐藏、清晰度偏好、弹幕设置、隐藏角标、缓存清理、反馈、诊断导出、版本更新、开源许可；版本号写死 `v1.1.0`（pubspec 为 `1.1.1+3`）；`glassQuality` 默认 `standard`（README 写 ultra） | `SettingsScreen.swift` |
| P4-7 | 部分修 | `lib/app/router.dart` | 路由缺 `chat` / `notices` / `strangers` / `update` / `live(room,id,zoom)` / `post(id)`；`AppRouteType.watch` 无 `model` 参数 | `Navigation.swift` |
| P4-8 | 已修 | `lib/core/app_feed.dart` | FallFeed 选图顺序 `jpeg` 优先（iOS `heic` 优先）；缺「所有图片都解得开才收」校验；丢失 `awemeType: 68`；作者 `uid` 缺失 | `FallFeed.swift:24-46` |
| P4-9 | 已修 | `lib/core/app_feed.dart` | NearbyFeed 每次只拉一批，未按 iOS `rounds = round-1...round` 并发两批 | `NearbyFeed.swift:103-117` |

---

## P5 · 平台 / 构建 / 工程

| 编号 | 状态 | 位置 | 问题描述 | 建议 |
|---|---|---|---|---|
| P5-1 | 部分修 | `android/app/src/main/AndroidManifest.xml` | 只有 `INTERNET`；缺 `ACCESS_NETWORK_STATE` / `WAKE_LOCK` / `POST_NOTIFICATIONS` / 定位；`usesCleartextTraffic="true"` 过宽；保存相册无 MediaStore 实现 | 按功能补齐并收紧明文流量 |
| P5-2 | 部分修 | `android/app/build.gradle.kts` | release 仍 `signingConfig = debug`；`isMinifyEnabled = true` + `isShrinkResources = true` 但无 proguard 规则，R8 可能裁掉 webview / video_player 反射类 | 配置正式签名与 keep 规则 |
| P5-3 | 保留 | `lib/main.dart` | `AnnotatedRegion` 使用 `services.dart` 的 `SystemUiOverlayStyle`（Material 数据类），与 `uses-material-design: false` 混用 | 后续核对是否换 prism_ui 体系 |
| P5-4 | 已修 | `lib/main.dart` | 根级 `ListenableBuilder` 包住整个 `PrismApp`，每次 router 通知（翻页 `setResumeIndex`、通知、点赞、加载状态）都重建整棵树 | 已改为仅外观变化重建 `PrismApp`；通知/沉浸式状态在 `builder` 内局部刷新；隐藏 WebView 复用同一实例 |

---

## 本轮顺带修复的性能 / 崩溃项（对应「卡顿推流 / 崩溃」）

| 编号 | 状态 | 位置 | 问题与修复 |
|---|---|---|---|
| PERF-1 | 已修 | `lib/screens/watch/video_view.dart` | 之前当前页与相邻页都会在 `initState` 创建 `VideoPlayerController`，相邻页提前起的 ExoPlayer 抢占解码器与带宽，一翻页就卡顿。现在只在 `isActive` 时初始化，离开当前页立即 `pause` + `dispose`，滑回来再重新初始化 |
| PERF-2 | 已修 | `lib/main.dart` | 去掉根级 `ListenableBuilder` 整树重建；`PrismApp` 只在 `appearance` 变化时重建；隐藏签名页 `WebViewWidget` 单例复用 |
| PERF-3 | 已修 | `lib/screens/watch/video_view.dart`、`gallery_view.dart` | 视频封面 `Image.network` 加 `cacheWidth: 720`，图集图片加 `cacheWidth: 1080`，避免解码 4K 原图造成掉帧与内存抖动 |
| CRASH-1 | 已修 | `lib/shared/poke_gesture.dart` | 心形回收 `Timer` 泄漏 → `dispose` 后 `notifyListeners()` 抛异常；改为登记并统一取消 |
| CRASH-2 | 已修 | `lib/screens/watch/watch_screen.dart` | 流刷新/空列表/列表变短导致 `posts[idx]` 越界；移除取模、索引夹紧 + 越界回跳，`onPageChanged` 加范围守卫 |
| CRASH-3 | 已修 | `lib/screens/wall/wall_screen.dart` | `ResumePill` 对空 `posts` 取模除零；改用 `demoPosts` 兜底并夹紧索引 |
| CRASH-4 | 已修 | `lib/app/router.dart` | `AppRouter.dispose` 后异步回调仍可能 `notifyListeners`；加 `_disposed` 守卫（`showNotice` 定时器、bridge 通知、加载返回） |

---

## 修改文件清单（本轮）

- `pubspec.yaml` / `pubspec.lock`：新增 `path_provider`（离线解析，应用私有目录持久化）
- `lib/core/app_feed.dart`：device_id 持久化、`fetchHomeFeed()`、Nearby 并发两批、FallFeed 解析对齐、作者 `uid`/`awemeType`
- `lib/core/douyin_bridge.dart`：cookie jar 登录判定 `sessionId()`/`checkLogin()`、`waitReady()`、选择性登出 `clearCookiesAndLogout()` + `_logoutJS`、`_tabFeedJS` 直播卡片、搜索/分页播放地址与 `uid`
- `lib/app/router.dart`：默认 `FeedSource.web`、三级回退 `_fetchFeedPage()`、`_disposed` 守卫
- `lib/screens/profile/login_screen.dart`：新 sessionid 判定（baseline 对比）
- `lib/screens/watch/video_view.dart`：仅激活页初始化播放器、离开释放、`onEnded` 单次、`cacheWidth`
- `lib/screens/watch/watch_screen.dart`：生命周期后台暂停、索引安全、引导持久化、初始进度 0
- `lib/screens/watch/gallery_view.dart`：`cacheWidth: 1080`
- `lib/shared/poke_gesture.dart`：定时器统一取消与 `_disposed`
- `lib/screens/wall/wall_screen.dart`：ResumePill 空列表崩溃修复
- `lib/main.dart`：去掉根级整树重建、复用隐藏 WebView

## 验证

- `flutter pub get --offline`：成功
- `flutter analyze`：`No issues found!`
- 真机验证项（待你在 Android 设备上确认）：登录后是否判定成功、退出后 ttwid 是否保留、推荐流首屏是否真实内容、连续上下滑是否不再卡顿、前后台切换声音是否暂停

---

## 第二轮修复（按档案从 P0 继续推进，2026-12-28）

### 已闭环（已修）

- **P1-1 四流模型**：`AppRouter` 按 `StreamKind` 维护独立 `StreamFeed`（posts/loaded/loading/loadingMore/hasMore/cursor/epoch）；`_fetchStreamPage` 推荐（web 桥→HomeFeed→RealPosts）、关注（`bridge.fetchFollowingFeed` 需登录）、同城（`AppFeed.fetchNearby(city:)` → RealPosts 回退）、直播（直播网格）；`ensureStreamLoaded` / `refreshStream` / `loadMoreFeed`（去重追加 + epoch 守卫）。
- **P1-2/P1-13**：真实时长由 `VideoPlayerController` 初始化后回填 `_progressState`；流尾不再取模，越界 `clamp` + post-frame 回跳。
- **P1-4 单击路由优先级**：theater → 玻璃条；toolsOpen → 收起；writes → 收起；panel → 收起；clean → 吞掉；isLive → 打开直播间；否则播放/暂停。
- **P1-5 双指缩放**：双指张开 ≥1.18 进清屏；清屏下双指捏合 ≤0.84 且未缩放退出；缩放 1.0–3.0 倍 + 单指平移（带边界）。
- **P1-6 长按轮盘**：`SpeedHoldDetector` 区分左右 30% 倍速区与中间 40% 轮盘区；`VideoWheel` 通过 `prism_ui` 玻璃绘制四颗花瓣（清晰度/听抖音/保存/不感兴趣）；`QualityPicker` 档位胶囊；`_effectiveQuality` 按手动选择 > 设置偏好 > 自动匹配 `post.qualities`。
- **P1-9 横屏 theater**：`WatchScreen` 监听 `didChangeMetrics`，宽视频自动/手动进 theater（横屏 + immersiveSticky + 3.5s 自动隐藏 bar + 退出按钮），离开 theater 回锁竖屏 700ms 过渡后恢复方向策略。
- **P1-11 玻璃条点开面板**：`GlassBar` 外层 `GestureDetector` 非 clean 时点击打开 `PostPanelOverlay`，子级点赞/头像/锁倍速优先命中。
- **P1-12 半页上报**：`PageController` 监听滚动，`(page - reported).abs() >= 0.5` 即调 `reportWatch`（带 `preId/preSeen`）。
- **P1-14 弹幕**：`DanmakuLayer`（Ticker 驱动、`travelSec=8.5`、1–8 轨道、solid/random/rainbow 三色模式、`IgnorePointer`+`RepaintBoundary`）；`DanmakuBar` 增加「发」入口；`DanmakuInputBar` 发送走 `bridge.postDanmaku`（未登录跳登录）；进入作品拉取真实弹幕缓存。
- **P1-15 图集**：`GalleryView` 重写为 `InteractiveViewer`（1–4.5×、双击 2.4× 动画、缩放时锁定翻页），页签胶囊 `IgnorePointer`。
- **P1-17 未登录 poke**：`PokeDetector.allowPoke` 守卫；未登录/clean/面板/清屏/theater 下不弹心，未登录提示并跳登录。
- **P1-18 工具条**：`CornerButtons` 增加 Unroll 展开（ClipRect + Align heightFactor + scale）、展开时外部点击收起（`onOpenChanged` 通知 WatchScreen 渲染遮罩）、横向限位 `|dx| >= 110` 忽略。
- **P2-1~P2-5 评论面板**：`_commentJS` 补齐 `image_list/sticker/parent/uid/replyTo/replyToName/insert_ids`；`fetchComments(cursor, insertIds)` 分页；`PostPanelContent` 滚动触底加载更多、楼中楼展开（`fetchCommentReplies` 缓存）、点赞乐观更新+失败回滚、长按菜单复制/删除、评论图最多 3 张缩略图点击全屏查看、分享/更多弹窗、未登录锁定输入框并跳登录、`@` 好友列表（`fetchAtList`）插入、键盘 `viewInsets` 避让、发送成功后本地插入评论并 `_total+1`。**仍缺**：评论表情面板、评论发图上传（已留 `fetchCommentUploadAuth` 接口）。
- **P3-1/P3-2/P3-3/P3-5**：`CardWall` 改为 `flutter_staggered_grid_view` 最短列 Masonry；新增 `CardWallSliver`（`SliverLayoutBuilder` + `SliverMasonryGrid.count`）在首页真正懒加载；`CardWall` 打开播放页传入 `overridePosts: posts` 并把 `onBeforeOpen` 改为记录 `setResumeIndex` 当前面墙；`WallScreen` 以 `PageView` 横向分面墙（顺序取 `router.shownStreams`，与顶部 `StreamTabs` 双向同步），直播面墙 `_LiveWall` 展示真实直播卡 + 演示直播间兜底，同城点击弹城市选择（北京/上海/广州/深圳/成都/杭州，`setNearbyCity` 持久化并重拉同城流）；`StreamTabs`/`StreamFlash` 全部按 `shownStreams` 渲染；`StreamOrder`、`hiddenStreams` 写入 `awe_settings.json`。**仍缺**：GPS 定位自动选城、首页预热 WarmUp。
- **P4-1 听抖音**：改用 `video_player` 播放 `musicUrl`（兜底 `videoUrl`），真实时长/进度/拖动 seek/1.0–2.0× 倍速/上下一首/播完自动切歌并跳过无音源作品；后台暂停、回前台续播。
- **P4-3 消息**：会话列表未读点击清除；新增 `ChatScreen`（`AppRoute.chat`）本地气泡会话与输入回显（真实私信仍需接入 DYNativeIM）。
- **P4-4 个人主页**：`MeScreen` 改为读取真实收藏分页（`fetchPagedFeedList('collection')`）并支持加载更多/未登录引导；`AuthorScreen` 用 `sec_uid` 拉取作者真实作品分页墙并接入 `toggleFollow`。
- **P4-5 搜索**：`_submit` 接入 `bridge.searchGeneral` 真实结果瀑布流（`CardWall(overridePosts 自动传递)`），支持分页加载更多、失败重试、未登录提示；搜索历史持久化到设置文件（去重、最多 10 条、可清空）。**仍缺**：热榜 1–3 仍是本地兜底（仅「抖音热榜」真实）、猜你想搜仍为本地词库（`fetchSearchSug` 未接 UI）。
- **P4-6 设置页**：补齐频道管理（上移/下移排序 + 显隐 Switch）、清晰度偏好（自动/超清/高清/标清，接入播放页 `_effectiveQuality`）、弹幕默认开关 + 轨道数（2/4/6/8）、隐藏角标、清理缓存（临时目录 + 图片缓存）、导出诊断 JSON、反馈弹窗、检查更新、开源许可；版本号改为 `1.1.1 (3)`；`glassQuality` 默认 `ultra`。
- **P4-7 路由**：新增 `AppRoute.chat(title)` + `ChatScreen`；其余 `notices/strangers/update/post(id)` 未做。
- **P5-1/P5-2**：Manifest 增加 `ACCESS_NETWORK_STATE`、`WAKE_LOCK`；release 关闭 R8 缩裁（`isMinifyEnabled=false`/`isShrinkResources=false`）避免反射类被裁导致崩溃，暂沿用 debug 签名便于真机直装（正式签名待提供 keystore）。
- **P5-3/P5-4**：`AnnotatedRegion<SystemUiOverlayStyle>` 属 Flutter services 层样式数据，不引入 Material 组件，保留；根级只保留 `RouterScope` + 局部 `ListenableBuilder`。

### 仍待后续（已在真机验证后再排期）

- P0-2 原生登录壳、P1-7 PiP / 预加载策略、P4-2 直播（HLS/FLV/DYLiveIM，需直播接口与原生解码支持）、P4-3 真实私信 IM、P4-7 其余路由、P5-1 `POST_NOTIFICATIONS`/定位、P5-2 正式签名。

### 第二轮验证

- `flutter analyze`：`No issues found!`
- `flutter pub get --offline`：成功（新增 `flutter_staggered_grid_view 0.7.0`）
- 构建产物：`build/app/outputs/flutter-apk/app-release.apk`

---

## 第三轮修复（真机实测反馈，2026-12-28）

### 本轮已修

- **APK 体积**：`flutter build apk --release --split-per-abi --target-platform android-arm64` 只打 arm64，产物 `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` **21.6MB**（原通用包 ~50MB，主因三 ABI 的 libflutter/libapp）。
- **液态玻璃统一 FlClash 默认参数**：移除 `PostPanelOverlay` / `DanmakuBar` / `DanmakuInputBar` / `AweGlassCircleButton` / `LiveRoom` / 花瓣轮盘 / 清晰度档位 / 频道胶囊中所有自写 `LiquidGlassStyle(...)`、`copyWith(tint:)`、`steadyFrost: true`；全部改为 `LiquidGlassStyle.regular(colorScheme)` / `pill(colorScheme)` / `tinted(colorScheme, color)`（与 FlClash scaffold/status_badge 完全一致）；清理玻璃封装里已无用的 `steadyFrost`/`tintColor` 参数。
- **图标完全对齐 iOS**：`lib/shared/awe_glyphs.dart` 全部改为 `CupertinoIcons`（iOS SF Symbols 的官方对应），删除所有手绘 `Glyph`/`GlyphIcon`；爱心点赞统一 `heart` / `heart_fill` 切换（`AweSymbolReplace(activeGlyph:)`）。首页顶栏恢复 iOS `WallScreen` 的搜索 / 消息（bubble，带未读角标）/ 我（person）三个图标。
- **底部手势冲突**：`GlassBar` 外层点击不再打开评论区（`onTap` 仅吞掉事件）；仅**在玻璃条上向上滑**（位移 < -20dp 或速度 < -220）才打开评论面板；头像 / 倍速胶囊 / 点赞 / 清屏按钮各自为独立热区，点头赞不再误触面板或暂停。
- **评论区面板动画**：重写 `PostPanelOverlay`：打开 420ms `AweMotion.travel` 弹簧、收起 300ms `easeInOutCubic`，从 GlassBar 高度原地长到 62% 屏高；松手按速度/位置吸附 0.62 / 0.90 两档（340ms 弹簧），拖到一半松手关闭时从当前高度继续收回不跳变；`LiquidGlassFade` 保持折射；面板支持 `LiquidGlassStyle.regular` 默认样式。
- **视频渲染（iOS FeedCell/VideoView 1:1）**：重写 `AweVideoView`：
  - 按 `FeedCell.mediaSize` 计算画面尺寸：保持比例，最多裁一成；上下留边时按 iOS 40% / 60% 上移；横屏视频不再被 zoom 模式裁掉顶部。
  - 单层渲染：视频只在计算好的画布矩形内绘制，未就绪时画布内垫封面，就绪后直接换视频，不再叠一张全屏封面；画布外是 `Ambient` 底色（封面 64px 放大柔化，等价 iOS AmbientView，不使用 BackdropFilter/ImageFilter）。
  - 预加载：相邻下一页 `preload` 提前 `initialize()` 并静音暂停，切换后立即起播；离开当前页超过一张自动释放；`PageView` 开启 `allowImplicitScrolling` 配合 `AutomaticKeepAliveClientMixin`。
- **播放性能**：`GlassBar` 进度填充与时间显示各自用 `ValueListenableBuilder` + `RepaintBoundary`，每 180ms 进度 tick 不再重建整条玻璃；拖动进度只在松手 `onScrubEnd` 才 seek；`DanmakuLayer` 改为 Ticker 驱动 `ValueNotifier` + `CustomPainter`（TextPainter 直接画布绘制），每帧不再重建 Widget，弹幕多也不拖累播放页。
- **路由/弹窗动画**：二级页统一 `CardPageRoute`（300ms 弹簧 + 边缘返回），卡片墙 `OpenContainer(zoom)`，弹窗统一 `showFloatingDialog`，工具条/切换/提示均使用 prism 弹簧曲线；`flutter analyze` 全绿。

### 设备验证（vivo V2352A / 10AE4X2TN6000UX）

- `adb install -r app-arm64-v8a-release.apk`：Success，versionCode=4005 (1.1.1+2005)，启动无崩溃。
- 真机实测：横屏视频完整显示 + 上下留边按 40/60 + 柔和 Ambient 背景；玻璃条上滑弹出评论面板带动画；点玻璃条空白不弹面板不暂停；点赞/上滑等按钮各自可点。

---

## 第四轮修复（2026-12-28，v1.1.1+2006）

详见独立报告 `docs/UNFINISHED_REPORT_2006.md`，摘要：

- 视频铺满：`app_feed.dart` 解析真实 `video.width/height` → `aspect`；`douyin_bridge.dart` 去掉 0.72 写死与 1.35 clamp；`AweVideoView._mediaSize` 竖屏允许最多裁 22%（`1/0.78`）铺满，横屏沿用 `1/0.9`；`_Ambient` 96px 缩略图 + 压暗层。
- 离页静音/暂停：`WatchScreen` 用 `ModalRoute.isCurrent` 暂停播放/弹幕/时钟并退出横屏；`ListenScreen` 在 `didChangeDependencies` 监听路由可见性即暂停/续播；`AweVideoView` 对被取消的 controller 一律 `dispose()`。
- 清屏放大：缩放/平移改为 `_zoomState` ValueNotifier + `ValueListenableBuilder` 局部更新，不重建整页、不重播。
- 左右切流：水平拖拽累计位移/速度切流 + `_streamCtrl` 360ms 侧滑弹簧 + ChannelBar 展开联动。
- 入口稳定：播放页右上「横屏全屏 + 搜索」常驻；推荐页右上仅保留「搜索 + 玻璃…」，点「…」用 prism `PopupAnchor + PopupMenu` 展开「消息 / 我」。
- 设置页：局部主题主色改 iOS 蓝（深 `#0A84FF` / 浅 `#007AFF`），按钮/操作行/箭头/链接蓝色，`PressRegion` 按压反馈，Switch/SegmentedControl 跟随蓝色。
- 深色玻璃：深色 `surfaceContainer` 改墨蓝 `#1D1F2A / #262938 / #313548`，prism 深色 tint 按墨蓝提亮 7 阶，与浅色白霜明确区分。
- 评论区：展开放慢至 560ms prism `droplet` 弹簧（先长高度、后半程内容淡入上移），吸附 460ms 弹簧；评论长按改 prism `ContextMenuRegion`（拷贝 / 回复 / 删除，按压点弹出玻璃菜单）。
- 验证：`flutter analyze` 全绿；真机安装 `10AE4X2TN6000UX` 成功，实测视频铺满、底栏/文字区上滑打开评论面板、设置页蓝色液态玻璃。

---

## 第五轮修复（2026-12-28，v1.1.1+2007）

- 液态玻璃通透度：新增 `AweGlassStyle.regular/pill`（`lib/shared/glass_surface.dart`），全局替换 app 内直接调用的 prism 默认样式。根因是 prism 默认深/浅色 `contrast ±0.4` 会在彩色/亮背景下把 tint 加厚到近乎不透明（黑灰），本轮把 contrast 降到 ±0.06~0.08、tint 透明度深色 0.30/0.26、浅色 0.30/0.28，饱和度按背景色适度提升，玻璃现在能透出视频里的绿/暖色；浅色白霜与深色墨蓝烟熏明确区分。Ambient 压暗从 0x73 调到 0x3D。
- 评论区上滑：底部上滑改为跟手实时长高（`_panelPull` → `PostPanelOverlay.pull`），松手从手指位置接续展开；展开弹簧放慢到 `AweMotion.panel`（约 750ms，800ms 控制器）并轻微回弹；前半程长高度、后半程内容淡入上移；`LiquidGlass` 加 `hold + steadyFrost` 只捕获一次背景，评论列表/输入条/手柄 widget 实例提升到 AnimatedBuilder 外，动画期间不再逐帧重建，消除展开卡顿；合并 GlassBar 与底部区的垂直手势（移除 GlassBar 自带纵向拖动，避免手势竞争导致时灵时不灵）。
- 弹幕：重写 `_DanmakuSchedule`（`lib/screens/watch/danmaku_layer.dart`），按时间排序去重、最多采样 360 条、按轨道空闲时间（上一尾巴离屏 + 间距才复用）排轨，全部轨道占用时丢弃多余弹幕；TextPainter 只排版一次并缓存，逐帧仅平移绘制，解决弹幕严重重叠与播放卡顿。
- 推荐页回顶：`StreamTabs` 新增 `onReselect`，再次点击当前频道（如推荐）通过 `scrollTopSignal` 让对应 `_StreamWall/_LiveWall` 用 prism 弹簧 460ms 回到顶部。
- 版本 `1.1.1+2007`，`flutter analyze` 无 error/warning，arm64 release 21.7MB，真机 `10AE4X2TN6000UX` 安装验证：设置页蓝色玻璃、评论区玻璃透出视频颜色、无异常日志。

---

## 第六轮修复（2026-12-28，v1.1.1+2008）

| 编号 | 状态 | 位置 | 问题描述 | 修复说明 |
|---|---|---|---|---|
| P1-20 | 已修 | `lib/screens/watch/video_view.dart`、`plugins/prism_ui/lib/liquid_glass_capture.dart`、`plugins/prism_ui/lib/liquid_glass.dart` | 液态玻璃只捕获一帧静止画面，不跟随视频实时变化 | ① `LiquidGlassHost` 改为**内容签名 token** 驱动重捕获：`addToScene` 里比较 host 子树内容签名（视频底图 IdentityHash / PictureLayer / Transform / TextureLayer / 文字等）与 pane 自身 `_revision`；pane 自身状态或 `LiquidGlassTuning.revision` 变化立即捕获（60fps 跟手），内容变化按 66ms（约 15fps）节流重捕获，用 `Timer` + `scheduleFrame` 补帧；② `_LiquidGlassLayer` 字段改私有 setter，任一变化 `_revision++ + markNeedsAddToScene()`，取消 `alwaysNeedsAddToScene => true` 的每帧无条件刷新；③ Android 视频为外部纹理无法被 PictureRecorder 采样，`AweVideoView` 在真实视频层下垫一层不可见的 `RawImage` 捕获源（每 100ms 用 `RenderRepaintBoundary.toImageSync(pixelRatio≈128dp 宽)` 抓一帧小图，旧帧最多保留 4 帧后 dispose），使视频页所有玻璃（顶栏/ChannelBar/GlassBar/评论区/按钮）都跟着视频实时折射颜色 |
| P1-21 | 已修 | `lib/screens/watch/danmaku_layer.dart`、`plugins/prism_ui/lib/liquid_glass_capture.dart` | 播放页卡顿、发热（raster 线程 CPU ~72~90%） | ① 弹幕层由 120Hz `Ticker` 驱动改为 30fps `Timer.periodic(33ms)` + 按 elapsed 增量推进（`_virtualSec` / `_clock`），不再每 vsync 触发整场合成；② 玻璃捕获节流（见上）避免每帧整场 `toImageSync`；③ 真机 `top -H` 采样：`1.raster` 从 ~90% 降至 ~28%，`IplrVkResMgr` 从 ~41% 降至 ~7%，暂停后无空转；跨帧像素对比确认玻璃区随视频变化（底部玻璃条 diff 5.29，视频区 diff 42.26；切视频后 bar diff 25.63） |
| P1-22 | 已修 | `lib/screens/watch/watch_screen.dart` | 横屏切不回竖屏、一直跳回横屏、进入横屏时灵时不灵 | 根因：`didChangeAppLifecycleState` 把 `inactive`（瞬时失焦：旋转/沉浸式过渡）当作切后台，刚 `_enterTheater()` 就立刻 `_leaveTheater()` 锁回竖屏；旧代码还叠加 `didChangeMetrics`「非横屏自动退出」去抖与系统慢速旋转互相打架。修复：① `backgrounded` 只认 `paused / hidden / detached`；② 横屏完全改为手动模型——只有点「横屏全屏」(`_enterTheater` 锁 landscapeLeft/Right + immersiveSticky) 进入，只有退出按钮（常驻 `chevronDown`）或系统返回键 (`PopScope` → `_leaveTheater` 锁 portraitUp + edgeToEdge) 退出；删除 `didChangeMetrics` 自动进入/退出与所有过渡定时器；③ `_syncOrientationAllowance()` 非横屏态恒锁 portraitUp，退出后不会因传感器/宽视频布局跳回横屏 |
| P1-23 | 已修 | `plugins/prism_ui/lib/liquid_glass.dart`、`lib/shared/glass_surface.dart`、`lib/app/router.dart`、`lib/screens/profile/settings_screen.dart` | 设置页缺少可拖动的玻璃透明度调节；视频无颜色时玻璃却反射固定蓝绿 | ① 新增 `LiquidGlassTuning` 单例（tint/haze/contrast 倍率 + `revision`），`_LiquidGlassLayer.style` 读取时统一 `apply()`，所有玻璃即时生效；② 新增 `AweGlassTuning`：`transparency`(0=厚实 / 0.5=原始 / 1=通透) 三段映射为 tint/haze/contrast 倍率（0.08~1.85），`main()` 绑定、`router.glassTransparency` 持久化（`glassTransparency`），设置页「透明度」用 prism `Slider` 实时拖动 + 百分比 + 两端「厚实/通透」标签；③ 深色玻璃 tint 从主题蓝灰改为中性墨黑 `0xFF121317`（α 0.30/0.26），深色 contrast 降至 -0.05、saturation 降至 1.55/1.45（浅色 1.80 / contrast 0.05），不再在无色场景反射固定蓝绿 |
| P1-24 | 已修 | `lib/screens/watch/watch_screen.dart`、`lib/screens/watch/danmaku_layer.dart` | `flutter analyze` 遗留 info | 清理 `wall_screen.dart` 多余 `services` import、`danmaku_layer.dart` 字符串插值花括号，现 `flutter analyze` 输出 `No issues found!` |

### 第六轮真机验证（vivo V2352A / 10AE4X2TN6000UX，v1.1.1+2008）

- 安装 arm64 release 21.7MB（`app-arm64-v8a-release.apk`）成功，`flutter analyze` 全绿。
- 横屏流程：点右上展开按钮 → `requestedOrientation=SCREEN_ORIENTATION_USER_LANDSCAPE`，`dumpsys input` 显示 `orientation=1, logicalFrame=[0,0,2800,1260]`；点左上常驻退出按钮 → 0.7s 内回到 `orientation=0, logicalFrame=[0,0,1260,2800]`，连续 8 秒不再跳回横屏，`requestedOrientation=SCREEN_ORIENTATION_PORTRAIT`；页面恢复竖屏正常 UI 与视频播放。
- CPU：播放页 `top -H`：raster ~28%、主线程 ~17%、ExoPlayer ~14%；弹幕 30fps、玻璃捕获 15fps；暂停播放后无后台空转。
- 透明度滑块与玻璃实时跟随需真机手感确认（自动化验证过程中设备自动锁屏，最终包已构建待装）。
