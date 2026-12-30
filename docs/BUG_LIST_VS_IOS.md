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

### 第七轮（v1.1.1+2018，基于 2017 迭代包）

| 编号 | 状态 | 涉及文件 | 问题 | 修复内容 |
| --- | --- | --- | --- | --- |
| P1-25 | 已修 | `lib/app/router.dart`、`lib/screens/watch/video_view.dart`、`lib/screens/watch/watch_screen.dart`、`plugins/prism_ui/lib/liquid_glass_capture.dart` | 2017 版又把实时动态液态玻璃关掉 / 变卡 | ① `glassQuality` 默认值恢复为 prism 完整质量 `ultra`，`glassQualityVersion` 升到 2 并把 v1 被强制降级的 `standard` 迁回 `ultra`（`off` 尊重用户关闭）；② `AweVideoView` 恢复 GPU 侧同步抓帧 `RenderRepaintBoundary.toImageSync`（约 112dp 宽、80ms 一帧），删除异步 `toImage`（每 33ms GPU→CPU 回读，卡顿/发热/掉帧的根因）与 33ms 抓帧；③ 删除 `pauseCapture` 逻辑：打开评论区/工具条/清晰度/轮盘/清屏时不再冻结背景板，玻璃始终实时跟随视频；④ prism `_contentGapUs` 由 32ms 回调到 66ms（≈15fps 重捕获），避免 30fps 整场重录 |
| P1-26 | 已修 | `lib/shared/glass_surface.dart`、`lib/screens/watch/video_wheel.dart` | 液态玻璃参数不一致（进度条 regular，胶囊/横幅/轮盘/档位条用 pill/banner/tinted） | 全项目统一以进度条 `GlassBar` 的 `LiquidGlassStyle.regular(scheme)` 为唯一材质：`AweGlassStyle.regular/pill` 都返回 `LiquidGlassStyle.regular`；`AweGlassBanner` 去掉 `banner` 预设；轮盘与清晰度档位的 `tinted` 选中态改为同材质 + 内部白色半透明蒙层/描边；通透度仍由设置页 `AweGlassTuning` 全局统一调节 |
| P1-27 | 已修 | `lib/core/douyin_bridge.dart`、`lib/core/app_feed.dart`、`lib/app/router.dart` | 推荐流“全是老年人视频”、下拉刷新内容不换 | ① 2017 的游标方案在每次刷新把 `refresh_index` 重置回 1、`pull_type=0`，永远拿同一批首屏；恢复 iOS `DouyinBridge.refreshIndex` / `HomeFeed.round` / `NearbyFeed.round` 的**进程内单调递增**（刷新不重置）；② 未登录时优先匿名 App 推荐流（竖屏短视频、内容多样），登录后用网页推荐流跟随账号喜好；③ 网页/App 推荐流过滤 `isAd` 广告 |
| P1-28 | 已修 | `lib/core/douyin_bridge.dart`、`lib/core/app_feed.dart` | 视频推流异常（切换清晰度/部分作品有声无画面、起播慢） | 对齐 iOS `withAudio/decodable/weakGear`：过滤 `format=dash`（无音轨）、末位 `_2` 的 ByteVC2 档、弱网档 `adapt_lowest/lower ≤1080p`，清晰度与默认播放地址优先 `/aweme/v1/play/` 重定向地址 |
| P1-29 | 已修 | `lib/screens/watch/glass_bar.dart`、`lib/screens/watch/corner_buttons.dart`、`lib/screens/watch/danmaku_layer.dart`、`lib/shared/poke_gesture.dart` | 部分手势与界面动效缺失 | ① GlassBar 点击空白重新打开评论面板（对齐 `GlassBar.swift` `.onTapGesture { open() }`，清屏态除外）；倍速态改用 `.bouncy(0.34, bounce 0.12)` + scale 0.5 过渡，倍率胶囊出现/消失缩放淡入；② 工具条收起也有 spring 回缩（0.34s bounce 0.14）、跟随高亮 spring(0.22)、按压胶囊缩放 0.95 + 触感；③ 圆形玻璃按钮补上 `ElasticPress` 弹性按压 + 高光；④ 狂戳爱心升级为 iOS 同款弹簧弹出（0.4→1 回弹）+ 延迟 0.45s easeIn 放大上飘 60 |

### 第八轮（v1.1.1+2019，真机反馈修复）

| 编号 | 状态 | 涉及文件 | 问题 | 修复内容 |
| --- | --- | --- | --- | --- |
| P1-30 | 已修 | `lib/screens/watch/watch_screen.dart`、`lib/screens/watch/glass_bar.dart` | 双指放大清屏时先卡一顿、不会回弹且卡在放大画面、视频从头播放 | ① 根因是 `_VideoCanvas` 在 `clean` 由 false 变 true 时把子树从 `ClipRect→Stack` 换成 `ClipRect→ValueListenableBuilder→Stack`，`AweVideoView` 被整体重建导致释放并重开播放器（从头播放+卡顿）；现改为**始终**套同一层 `ValueListenableBuilder`，进入/退出清屏树结构不变，播放器不重建；② 清屏缩放加入弹簧：进入清屏 0.92→1.0 弹性（iOS shrink spring），捏合向内（≤0.78）直接弹簧还原并退出（不必先缩到 1.04），松手残余缩放/位移橡皮筋回正，`退出清屏` 也弹簧缩回 1×；③ 清屏进度条按 iOS `cleanKeys` 在放大态显示「还原」按钮，点击弹簧回 1× 仍留在清屏 |
| P1-31 | 已修 | `lib/app/router.dart`、`lib/screens/wall/wall_screen.dart`、`lib/screens/watch/watch_screen.dart` | 首页点「回到刚才的视频」侧边工具变少、没回到原视频、要右滑才回去 | ① `AppRoute.feed` 支持带起始下标，`WatchScreen` 以 `isMain: true` 打开（频道栏、消息/首页/我 等完整工具）；② `AppRouter.resumeWatching(kind, index)` 对齐 iOS `Router.resume`：先切回上次的流，按 `lastWatchedPostId` 定位后 push 主播放页，回到同一条作品；③ 首页胶囊改为直接调用 `resumeWatching`（不再用 OpenContainer 另开 isMain=false 的播放页）；④ 侧边工具条去掉 `isMain` 才显示「刷新/首页/我」的限制，任何播放页都齐全（非主播放页的「首页」改为返回） |
| P1-32 | 已修 | `lib/shared/card_wall.dart`、`lib/screens/wall/wall_screen.dart`、`lib/shared/glass_surface.dart` | 推荐页刷视频时封面为什么能拖动 | 根因是卡片外层 `ElasticPress`（prism）默认 `pullPastEdges: false`，会把卡片跟着手指位移；现卡片/直播卡与按钮类弹性控件统一 `pullPastEdges: true`（只在越界按压时回弹，不再跟手拖动），列表滑动与封面不再被拖动 |
| P1-33 | 已修 | `lib/screens/watch/video_view.dart`、`plugins/prism_ui/lib/liquid_glass_capture.dart` | 液态玻璃依旧不随视频动态变化 | 根因：2017 版把 `_CoverFallback` 始终放在 `_videoKey`（玻璃实时帧抓取用的 RepaintBoundary）里，而 prism 的捕获重放只重放 PictureLayer、跳过 TextureLayer，于是每次抓帧都被上层的静态封面覆盖；现把封面移到 `_videoKey` 外的底层，`_videoKey` 内只留真正视频层，抓到的实时帧（RawImage 小图）覆盖封面进入玻璃捕获；并优化 prism 捕获令牌：跳过玻璃 pane 子树（进度条填充/按钮文字等玻璃内部内容永远不会进入背板捕获），避免条内动画（60fps 进度填充等）白白触发整面背板重捕获，降低发热与掉帧 |

### 第九轮（v1.1.1+2021，导航模型对齐 iOS + 胶囊 zoom 转场）

| 编号 | 状态 | 涉及文件 | 问题 | 修复内容 |
| --- | --- | --- | --- | --- |
| P1-34 | 已修 | `lib/main.dart`、`lib/app/router.dart` | 在卡片墙（推荐列表）按返回仍回到一个视频页；从「回到刚才的视频」回列表后右滑又露出视频页 | 根因是导航栈颠倒：根路由是播放页、卡片墙是被 push 的路由。对齐 iOS `RootView`（`NavigationStack` 根为 `WallScreen`，`Router.init` 的 `path = [.feed]`）：① 根路由改为卡片墙（首帧前只铺深色底，避免闪墙）；② 启动首帧后 `AppRouter.startFeed()` 以**无动画**方式压入主播放页 `AppRoute.feed(0)`（`ZoomOriginPageRoute.instant`）；③ `isImmersive` 改为仅当栈顶为 feed/watch/live 才沉浸（根墙不沉浸，状态栏图标正确）；④ 列表页已是根路由，返回/右滑直接退出应用，「回到刚才的视频」关闭后栈里不留视频页 |
| P1-35 | 已修 | `plugins/prism_ui/lib/zoom_origin_route.dart`（新增，`prism_ui.dart` 导出）、`lib/app/router.dart`、`lib/screens/wall/wall_screen.dart`、`lib/screens/watch/watch_screen.dart` | 进入列表页没有「缩回底部回到刚才的视频胶囊」的动画；点胶囊回视频没有从胶囊放大 | 新增 prism `ZoomOriginPageRoute`（继承 `CardPageRoute`，复用 CardRouteMixin 弹簧/返回手势/DeferredPush）：以底部胶囊矩形为源，按宽比缩放 + 圆角从胶囊半径收拢到 0，内容前 65% 行程淡入、底色前 32% 行程补实；打开从胶囊放大、关闭（返回键 / 首页工具 / 右滑返回）反向缩回胶囊；`_ResumePill` 改为 State 组件并把胶囊屏幕矩形实时发布到 `resumePillRect`，关闭时每帧解析胶囊当前位置保证落点准确；`instant` 仅跳过打开动画（启动首条），关闭仍有缩回动画；首页工具改为直接 `router.pop()`（收起工具条后下一帧再 pop，避免被 `PopScope` 拦截） |
| P1-36 | 已修 | `lib/app/router.dart`、`lib/screens/watch/watch_screen.dart`、`lib/screens/wall/wall_screen.dart` | 点「回到刚才的视频」有时落到别的频道（如同城占位页）而不是原作品 | ① `resumeWatching` 先按 `lastWatchedPostId` 在当前流查找，找不到则遍历其余已显示流，选中包含该作品的流；目标流为空（如未定位的同城）时退到有内容的流，避免打开占位页；② `WatchScreen` 初始作品在首帧后即上报 `setResumeIndex`（此前只在翻页后上报，未翻页就返回时胶囊停在旧作品） |

### 第十轮（v1.1.1+2022~2024：转场落点 / 底层页滑动 / 清屏手势 / 移除横屏 / 流畅度）

| 编号 | 状态 | 涉及文件 | 问题 | 修复内容 |
| --- | --- | --- | --- | --- |
| P1-37 | 已修 | `plugins/prism_ui/lib/zoom_origin_route.dart`、`lib/screens/wall/wall_screen.dart`、`lib/app/router.dart` | 退出到列表的缩小动画终点不是底部「回到刚才的视频」胶囊（按宽等比缩放导致终点又高又超出屏幕底部） | 改为整页按矩形四边插值：x/y 分别映射到胶囊矩形，底边锚定胶囊底边；关闭时顶边一路下落到胶囊顶边、打开时从胶囊向上撑满全屏；胶囊矩形改由全局锚点 `resumePillScreenRect()` 每帧实时测量，不再用构建时缓存值 |
| P1-38 | 已修 | `plugins/prism_ui/lib/page_transition.dart`、`plugins/prism_ui/lib/zoom_origin_route.dart` | 点「回到刚才的视频」与退出列表时，底层卡片墙都会明显横向滑动一下，附着不自然 | `CardRouteMixin` 新增 `slidesCoveredPage` 与 `_coveredStaysPut`；`ZoomOriginPageRoute` 覆盖为 `false`；被覆盖的下层页 `_dx` 不再叠加 `_coveredSlide` 视差，保持原地 |
| P1-39 | 已修 | `lib/screens/watch/watch_screen.dart` | 双指清屏时页面卡一顿，且视频从头播放 | 根因：`_VideoCanvas` 非清屏返回 `child`、清屏/放大返回 `Transform(child)`，树结构切换让 `AweVideoView` 被卸载重建、播放器重新初始化；改为始终包一层 `Transform`（恒等也保留），只更新矩阵 |
| P1-40 | 已修 | `lib/screens/watch/watch_screen.dart` | 双指清屏后同一次手势继续放大，回不到正常大小；清屏内再放大不能固定 | 清屏缩放分支在 `_pinchTriggered` 为 true 时直接 return：触发清屏的手势只负责进入清屏并弹回 1.0×，抬手后重新双指张开才缩放且松手保持；手势提示文案同步更新 |
| P1-41 | 已修 | `lib/screens/watch/watch_screen.dart`、`lib/main.dart`、`android/app/src/main/AndroidManifest.xml` | 删除横屏播放逻辑 | 移除 `_theater/_theaterBar`、`_enterTheater/_leaveTheater/_toggleTheaterBar/_revealTheaterBar`、顶部展开入口、工具条「横屏全屏」、方向切换 `SystemChrome` 调用与相关布局；`main()` 与 Manifest 全局锁竖屏；`_VideoCanvas` 移除无用 `clean` 参数 |
| P1-42 | 已修 | `lib/screens/watch/watch_screen.dart` | 滑动/回看流畅度 | 参考 `refs/flutter_video_feed` 的控制器缓存：前后相邻页都预热（`preload: idx == cur ± 1`），回滑上一页复用已初始化的播放器，不再现建 ExoPlayer；`dart format` 全量整理并清除 analyzer 提示 |

### 第十一轮（v1.1.1+2025：转场底层静止 / 清屏手感回弹 / 玻璃显隐 / 评论面板 zoom / Ambient）

| 编号 | 状态 | 涉及文件 | 问题 | 修复内容 |
| --- | --- | --- | --- | --- |
| P1-43 | 已修 | `plugins/prism_ui/lib/page_transition.dart` | 点「回到刚才的视频」与退出视频时仍有底层列表「向右翻/滑一下」的附着感 | 根因：`CardRouteMixin` 的覆盖层逻辑仍对下层卡片墙做 uncovered 条带裁切与暗幕（`_coveredByOpaque`），缩放转场期间墙面被逐步擦除/压暗，看起来像在横向翻页。修复：`_syncCoveredByOpaque` 增加 `next.slidesCoveredPage` 条件；`_uncoveredRegions` 与暗幕绘制在 `_stillCovered` 时全部跳过；底层墙保持完整静止，只由上层缩放页覆盖 |
| P1-44 | 已修 | `lib/screens/watch/watch_screen.dart` | 双指清屏误触；上一版双指放大不能回弹（或改后只能弹一下不能自由放大） | ① 清屏触发防误触：跨度须 >40dp、放大比 ≥1.28、两指间距增长 ≥48dp、持续 ≥60ms、且两指都向外移动 ≥12dp（普通双指滑动/轻点不触发）；② 还原上一版手感：清屏内双指可跟手撑到任意大小（1×~3×），松手统一弹簧回弹到 1×（300ms）并保持清屏；③ 清屏基准态捏合向内仍退出清屏（仅在起始≈1×时）；触发清屏的那次手势不继续缩放 |
| P1-45 | 已修 | `lib/shared/glass_surface.dart`、`lib/screens/watch/watch_screen.dart`、`lib/screens/listen/listen_screen.dart` | 液态玻璃出现/消失多为硬切，缺少 prism/FlClash 那种弹出淡入淡出 | 新增 `AweGlassReveal`（对齐 prism `BarItemPresence`：416ms / bounce 0.25 弹簧，1.2→1.0 + LiquidGlassFade 淡入淡出，保留实时折射）；播放页搜索圆钮、频道栏、右下角工具胶囊常驻挂载并切换显隐；听抖音页顶栏返回键 / 标题 / 倍速胶囊补 `LiquidGlassGroup` + `BarItemPresence` |
| P1-46 | 已修 | `lib/screens/watch/post_panel.dart` | 评论区展开只是高度拉伸，缺少与进出播放页一致的 zoom 展开感 | 评论面板改为从底部 GlassBar 屏幕矩形到展开矩形的四边插值（`Rect.lerp`），底边锚定、顶边上升、圆角 27→32；内部版式按展开尺寸布局后用 `FittedBox` 同步缩放，内容/手柄/输入条按进度淡入；展开/收起/拖动吸附逻辑保持 |
| P1-47 | 已修 | `lib/screens/watch/video_view.dart` | 视频未铺满时的 Ambient 背景像把一帧/封面直接当背景，细节可辨 | 对齐 `Awe/Shared/Ambient.swift`：无封面时纯 `#161823` 底色（去掉渐变）；有封面时用 24px 小图放大成纯色块，经 60% 原色 + 40% 亮度矩阵降饱和，再压暗到适合白字/玻璃条的亮度；不再出现可辨认画面 |

### 第十二轮（v1.1.1+2026：底部误开评论 / 双指清屏误触换流 / 评论收起加速 / 弹幕与清晰度弹层动画 / Ambient 更柔更糊）

| 编号 | 状态 | 涉及文件 | 问题 | 修复内容 |
| --- | --- | --- | --- | --- |
| P1-48 | 已修 | `lib/screens/watch/glass_bar.dart`、`lib/screens/watch/watch_screen.dart` | 点击底部玻璃条也会打开评论区 | 去掉 `GlassBar` 的 `onTap -> onOpenPanel`（及无用回调参数）；只有外层上滑手势（`onVerticalDrag` 上拉）能展开评论区，横向拖动仍为快进/图集翻图 |
| P1-49 | 已修 | `lib/screens/watch/watch_screen.dart` | 双指清屏容易误触左右滑换频道，顺带翻页 | 新增 `_multiGesture`（本次触摸出现双指即锁定到全部抬起）；双指按下/抬起时 `setState` 立即锁定/解锁 `PageView` 与 `PageView` physics；横向拖动 start/update/end 均检查 `_multiGesture` 或 `_activePointers.length > 1`，清屏触发时清空 `_hDragAccum` 与 `_channelSwiping` |
| P1-50 | 已修 | `lib/screens/watch/post_panel.dart` | 评论区收起太慢 | `_openCtrl.reverseDuration` 620ms → 300ms，收起曲线 `easeInOutCubic` → `easeOutCubic`（离手即快速缩回、尾部柔和落回 GlassBar）；展开保持原 780ms 慢弹簧不变 |
| P1-51 | 已修 | `lib/screens/watch/danmaku_bar.dart`、`lib/screens/watch/video_wheel.dart`、`lib/screens/watch/watch_screen.dart` | 弹幕设置面板 / 清晰度档位条点击展开、收起没有动画（硬切） | 弹幕面板改为常驻挂载 + `AweGlassReveal(visible: _open, scaleFrom: 0.86, alignment: bottomLeft, 360ms, bounce 0.22)`（同列表页右上角玻璃弹簧显隐，带 `LiquidGlassFade`）；`QualityPicker` 增加 `visible` 并在播放页常驻挂载，内部档位条走 `AweGlassReveal(0.86, 220ms bounce)` |
| P1-52 | 已修 | `lib/screens/watch/video_view.dart` | 视频未铺满时的 Ambient 背景还不够柔、不够模糊 | 封面源图 24px → 8px 双线性放大（只剩大色块），降饱和矩阵从 60/40 改为 50/50 更柔；暗幕保持 32%。已核对 prism `LiquidGlass` 采样整幅背景（含 Ambient 层），底部玻璃条原本就取到柔色，不需改材质 |

### 第十三轮（v1.1.2+2027：对齐 AWE v1.1.2 源码，补齐 P0/P1/P2 未完成功能）

参考源码：`C:/Users/Rem/Desktop/Awe/Awe-1.1.2/huami1314-Awe-3eb1f52`（相对 1.1.1 仅 iOS 横屏/Duo 修复，作为功能对齐蓝本；横屏能力的 Android 侧始终未加回）。

| 编号 | 状态 | 涉及文件 | 问题 | 修复内容 |
| --- | --- | --- | --- | --- |
| P0-1 | 已修（待真机账号复测） | `lib/core/live_im.dart`（新）、`lib/core/live_chat.dart`（新）、`lib/screens/live/live_room_screen.dart`、`lib/screens/wall/wall_screen.dart` | 直播间是静态示例，未接真实拉流/弹幕/礼物 | ① 隐藏 WebView 打开 `live.douyin.com/<webRid>` 并注入 hook 拦截 `/webcast/im/(push|fetch)` 的 WebSocket/fetch/XHR 帧，base64 回传 JS 通道 `AweLiveIM`，自写无 schema protobuf + gzip 解码；解析聊天/表情/礼物/进入/点赞/关注/下播/统计（在线人数、点赞总数、榜单一览头像）；② 真实直播流多线路 `VideoPlayerController.networkUrl` 逐线路重试、15s 超时、失败自动切下一线路并可点重试，`didUpdateWidget` 切房/失活停播；③ 弹幕区/礼物横幅（3.2s 弹簧入场）/说话输入条（官方 contenteditable + `/webcast/room/chat` 确认）/点赞（350ms 合批最多 15 次）/分享/清屏/关注/主播与观众胶囊/下播提示；④ 面墙真实直播列表 `fetchLiveRooms()`，带 loading/空/错误重试；watch 页直播入口携带 `LiveRoom` 直接进对应房间 |
| P0-2 | 已修（发送按 iOS 现状暂未开放） | `lib/core/native_im.dart`（新）、`lib/core/inbox.dart`（新）、`lib/screens/messages/messages_screen.dart`、`lib/app/router.dart`、`lib/core/douyin_bridge.dart` | 私信是本地回显演示，无真实会话/未读 | ① `NativeIm` 直连 `imapi.douyin.com` protobuf 信封（WebView Cookie + `_envelope` + seq），实现 2043 初始化同步、301 消息分页、610 会话刷新、2002 已读上报、603 删会话、701 删消息、921 置顶/免打扰、1001 陌生人会话、`fetchImUsers` 按 sec 批量补昵称头像；KICK/未登录识别并回退登录引导；② `Inbox` 统一会话/陌生人/未读合计，15s 轮询、节流、置顶优先与时间排序，路由 `allUnread` 与首页角标联动；③ 消息页重写：陌生人区块、会话行（头像/预览/时间/未读/置顶/免打扰）、长按 `ContextMenuRegion`（置顶/免打扰/删除+确认）、空/登录/错误态；聊天页初始/更早消息分页、6s 轮询新消息、按 5 分钟插入时间分隔、系统消息居中、文本/表情/视频/图片占位气泡、消息长按拷贝/删除、已读上报；按 iOS `Features.sendingEnabled=false` 发送时提示「完善中，暂时不能发送」 |
| P0-3 | 已修 | `lib/screens/watch/post_panel.dart`、`lib/core/comment_media.dart`、`lib/core/native_bridge.dart`、`lib/core/douyin_bridge.dart`、`lib/shared/awe_glyphs.dart` | 评论不能发图/表情，@ 仅本地 | ① 评论输入条重写：相册选图（`pickImage` + `CommentImageUploader.pickAndUpload`：ApplyImageUpload → 上传 → Commit，AWS4 签名 + CRC32，`uid` 随登录态），草稿 72×72 预览可移除，发送后本地评论带图/注释图预览（`Image.file` 临时文件）；② 表情面板走 `EmoticonService` 真实表情包（`Image.file`/代码文字），支持 `[code]` 内联渲染、退格整段删 `[xxx]`、键盘/表情切换；③ @ 列表接 `fetchAtList` 真实关注用户并按光标插入，未登录引导登录；④ 图集/视频保存相册接 `NativeBridge.savePostToGallery`（下载 + MediaStore 写入），图集可批量保存 N 张并提示结果；⑤ 分享面板补「系统分享」→ Android 原生 `ACTION_SEND` Chooser |
| P1-1 | 已修 | `lib/app/router.dart`、`lib/screens/profile/settings_screen.dart`、`lib/screens/watch/danmaku_bar.dart`、`lib/screens/watch/danmaku_layer.dart`、`lib/screens/watch/watch_screen.dart` | 设置页弹幕缺项，字号/不透明度/位置/颜色未持久化 | ① `AppRouter` 新增 `danmakuFontSize`(14~20) / `danmakuOpacity`(0.3~1) / `danmakuVertical`(-1~1) / `danmakuSolidColor` / `danmakuColorMode` 持久化与 setter；② 设置页「弹幕设置」补齐：行数步进器（— N ＋，1~10）、字号/不透明度/位置滑块（带数值/偏上居中偏下标签）、8 色取色板 + 随机 + 彩虹；关闭弹幕时隐藏细分项；③ `DanmakuSwitch` 弹出面板同款补齐全部选项并改用 `PressRegion`；④ `DanmakuLayer` 支持字号、不透明度、位置上下偏移、单色/随机/彩虹，排轨缓存 key 覆盖新参数 |
| P1-2 | 已修 | `lib/screens/profile/settings_screen.dart` | 设置页缺缓存大小、反馈链接、独立退出登录行、实验项不对应 | ① 设置页改 Stateful，进入即统计「沙盒临时目录递归大小 + 图片内存缓存」，清理缓存行副标题实时显示（如 `62.6 MB`/`KB`），清理后重新统计；② 反馈行复制诊断信息并用 `NativeBridge.openUrl` 打开 `https://github.com/huami1314/Awe/issues`（失败回退弹窗展示链接）；③ 已登录时底部独立「退出登录」红色行 + 确认弹窗，账号卡片登录态改为仅提示不再误触退出；④ 移除与 iOS 不对应的「悬浮 NavigationDock 预览」实验项（`useFloatingDock` 字段保留兼容旧配置）；⑤ 版本号/关于更新为 `1.1.2 (2027)` |
| P1-3 | 已修 | `lib/screens/search/search_screen.dart`、`lib/shared/stream_tabs.dart`、`lib/core/router`、`lib/screens/profile/settings_screen.dart`、`lib/screens/watch/danmaku_bar.dart` | 搜索页等仍有裸 `GestureDetector` 按压无状态层 | 搜索页清空/换一换/热榜 tab/热榜行/词条单元全部换 prism `PressRegion`（带按压层）；频道文字 tab 与频道胶囊内 tab 改 `PressRegion` 并去掉频道胶囊外层重复 `GestureDetector`；个人主页/消息页此前已全部使用 `PressRegion`/`AweGlassPill`。搜索历史按 iOS 补齐：初始 4 条 + 展开更多/收起、清空二次确认、单条长按（`ContextMenuRegion`）删除 |
| P1-4 | 已修 | `lib/screens/watch/gallery_view.dart`、`lib/screens/watch/watch_screen.dart` | 图集缺长按菜单/保存分享 | 图集每页加 `ContextMenuRegion` 长按菜单：保存到相册（保存全部，iOS `_savePost` 同链）、分享作品（原生分享）；`_animateTo` 缩放曲线改 prism `snappy` 弹簧；保留既有双指/双击缩放、放大后平移锁翻页、PageView 翻页与拖动进度条 `animateToPage` 实时翻图 |
| P2-1 | 已修 | `lib/shared/glass_surface.dart`、`lib/screens/watch/glass_bar.dart`、`lib/screens/watch/video_view.dart`、`lib/shared/stream_tabs.dart`、`lib/screens/wall/wall_screen.dart` | 个别动画仍是 ease 曲线 | 新增 `AweMotion.clampedSpringCurve`（prism 弹簧 + 0..1 限幅，避免透明度/颜色/材质插值越界）；`AweGlassFade`、`AweGlassStyleTween` 默认、GlassBar 状态切换、视频首帧淡入、频道文字颜色/下划线、卡片墙切频道 `animateToPage`、SearchField 取消按钮、弹幕切换等统一走 prism 弹簧；GlassBar 播放进度条保持 linear（与视频进度同步，不能弹簧抖动） |
| P2-2 | 已修（待真机锁屏/通知栏复测） | `lib/core/awe_audio_service.dart`（新）、`lib/screens/listen/listen_screen.dart`、`lib/main.dart`、`android/app/src/main/kotlin/com/huami/awe/MainActivity.kt`、`android/app/src/main/AndroidManifest.xml`、`pubspec.yaml` | 听抖音不能后台/锁屏播放，无媒体会话 | 接入 `audio_service ^0.18.19` + `audio_session ^0.2.4`：`AweAudioService` 初始化 MediaSession/AudioSession（music 配置），`ListenScreen` 作为 delegate 提供播放/暂停/seek/上一首/下一首/倍速，推送曲目元数据（标题/作者/封面/时长）、播放态、进度与倍速到通知栏/锁屏（~1s 节流）；Android 声明 `FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_MEDIA_PLAYBACK` / `POST_NOTIFICATIONS`，注册 AudioService 服务与 MediaButtonReceiver，`MainActivity` 改继承 `AudioServiceActivity`；切后台不再主动暂停，离开页面 dispose 时 detach + `stop()` 撤回通知；被应用内其它页面盖住仍按原逻辑暂停并恢复 |
| P2-3 | 已修（现状已具备遮罩） | `lib/screens/watch/video_view.dart` | 清晰度切换短暂黑帧 | 换 URL 时封面 `_CoverFallback` 始终垫在视频层下方、新视频首帧前透明度为 0，视频层 `AnimatedOpacity` 改 prism 限幅弹簧淡入，切换期间看到的是封面而不是黑帧；抓帧玻璃源在切换期间清空并由新流首帧重新填充 |
| P2-4 | 说明 | `lib/screens/profile/settings_screen.dart`、`lib/screens/watch/video_view.dart`、`lib/theme/palette.dart` | 列表卡片玻璃权衡 / 深色玻璃观感 | 列表卡片继续使用实色 `Surface`（避免滚动时每帧多块玻璃重捕获掉帧），仅悬浮层/顶栏/底栏/播放页用 `LiquidGlass`；深色墨蓝卡片与 prism 深色 tint 在上一轮已调校，本轮未回退 |

真机与构建验证（2027）：`flutter analyze` 0 issues；`flutter build apk --release --split-per-abi --target-platform android-arm64` 成功（22.7MB）；桌面副本 `awe_v1.1.2_2027_arm64.apk`，已通过 `adb push` + `pm install -r` 安装到 `10AE4X2TN6000UX`（versionName=1.1.2 / versionCode=4027 / targetSdk=36）；冷启动进程存活（pid 2675）、`topResumedActivity=com.huami.awe/.MainActivity`、logcat 无 `FATAL EXCEPTION` / `E/flutter` / `PlatformException`。按约束未用 root 注入手势/截图验收播放与直播逻辑；直播拉流/弹幕、私信列表与聊天、评论发图/表情、相册保存、后台媒体通知需用户真机账号复测。

### 第十四轮（v1.1.2+2028：私信真实发送补齐）

| 编号 | 状态 | 涉及文件 | 问题 | 修复内容 |
| --- | --- | --- | --- | --- |
| P0-2b | 已修（待真机账号复测） | `lib/core/im_chat_page.dart`（新）、`lib/screens/messages/messages_screen.dart` | 私信只能看不能发（上一轮沿用 iOS `Features.sendingEnabled=false` 只弹提示），也不能发图 | ① 1:1 移植 iOS `DYChatPage` + `DYWebScripts`：聊天页内嵌 1×1 透明隐藏 WebView 打开 `www.douyin.com/chat`（同 WebView cookie 已登录），JS 通道 `AweChatWeb` 异步回传；切到目标会话（`conversationStore.setCurConversation`，没有会话时用官方 adapter 按 uid 开新会话）、通过官方编辑器（fiber `memoizedProps.editor` + `replaceText`）写入文字、点官方 `.e2e-send-msg-btn` 并等输入框清空确认；绝不自动重发。② 发送按钮接真实链路：乐观插入本地消息（发送中…），返回 notSent 标「发送失败，长按可重新发送」；提交/未确认则轮询服务器消息确认并在到达后替换，结果不明提示勿重复发送；发送后刷新会话列表与未读。③ 输入条新增发图按钮：系统选图 → 隐藏页官方上传框（`DataTransfer` + `sendImage` 脚本）发送，本地先显示图片预览，失败可长按重发；长按本地消息菜单支持拷贝/重新发送/删除。④ 进入聊天页或聚焦输入框时预热网页，离开页面释放（加载 about:blank）。 |
| 版本 | 已更新 | `pubspec.yaml`、`lib/screens/profile/settings_screen.dart` | 版本号 | `1.1.2+2028` / 关于页 `1.1.2 (2028)`；`flutter analyze` 0 issues；arm64 release 22.7MB，桌面副本 `awe_v1.1.2_2028_arm64.apk`（构建时真机未连接，待插上后安装复测）。 |
