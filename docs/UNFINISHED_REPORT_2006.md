# Awe Flutter Android v1.1.1 (2006) 修复说明与未完成报告

> 范围：保留 V1 的"无感切换"，逐文件对照 iOS `Awe-1.1.1/Awe` 与 FlClash / prism_ui 后完成的第 4 轮修复。
> 原则：所有液态玻璃与动画均走 `plugins/prism_ui`（`LiquidGlass` / `LiquidGlassFade` / `ElasticPress` /
> `AnchoredPopupRoute` / `PopupMenu` / `SpringCurve` 等），未引入 `BackdropFilter` / `ImageFilter` / `ShaderMask`。

## 一、本轮已修复

| 问题 | 修复内容 | 涉及文件 |
| --- | --- | --- |
| 视频顶部/底部留白、裁切、显示异常 | 真实作品改为从 `video.width/height`（回退 `play_addr` 宽高）解析真实宽高比 `aspect`，不再默认 0.75；Web/桥接解析不再把 `aspect` 写死 0.72 或 clamp 到 1.35；`AweVideoView._mediaSize` 竖屏允许最多裁 22% 铺满整屏（`1/0.78`），横屏沿用 iOS 的 `1/0.9`，并保留"面积 ≥85% 才裁切"的兜底；底色 Ambient 改为 96px 缩略图 + 压暗层，避免黑边与二次整屏渲染 | `lib/core/app_feed.dart`、`lib/core/douyin_bridge.dart`、`lib/screens/watch/video_view.dart` |
| 离开视频页 / 切推荐页 / 切设置页仍出声 | `WatchScreen` 用 `ModalRoute.isCurrent` 驱动 `playing`、弹幕层、时钟计时器与横屏锁，被任何页面盖住立即暂停并退出横屏；`AweVideoView` 对被替换/取消的 controller 一律 `dispose()`；`ListenScreen` 用 `didChangeDependencies` 监听路由 `isCurrent`，被设置/搜索等页面盖住立即 `pause()`，返回后按需续播，生命周期恢复也尊重路由可见性 | `lib/screens/watch/watch_screen.dart`、`lib/screens/watch/video_view.dart`、`lib/screens/listen/listen_screen.dart` |
| 清屏放大卡顿 / 从头播放 | 缩放与平移改为 `ValueNotifier<({scale, offset})>`，只让画布 `Transform` 局部重建（`ValueListenableBuilder`），不再 `setState` 整页、不重建 `AweVideoView`、不重新初始化 controller；播放进度完全保留；仅在跨过 1.04× 放大阈值时重建一次以更新 GlassBar 文案 | `lib/screens/watch/watch_screen.dart` |
| 左右切换上下一条视频 | `GestureDetector` 改为 start/update/end 累计位移（`dx <= -48` 或速度 `v < -260` 下一条，反向 `-1` 上一条），期间 `_channelSwiping=true` 驱动左上 `ChannelBar` 展开；切换后 `_streamCtrl` 360ms 弹簧 + 侧滑过渡；图集、清屏、评论区、工具条、倍速轮盘打开时不抢手势 | `lib/screens/watch/watch_screen.dart` |
| 搜索 / 横屏全屏入口时有时无 | 播放页右上角改为常驻「横屏全屏」圆钮 + 「搜索」圆钮（不再只对 `isMain` 或 `wideVideo` 显示，竖屏视频也能强制横屏铺满）；工具条保留「横屏全屏」与「清屏」；频道栏改为常驻左上（`isMain`） | `lib/screens/watch/watch_screen.dart` |
| 推荐页顶栏按钮平铺 | 右上角只保留「搜索 + 圆形液态玻璃…」两个入口（对齐 iOS 图八），点「…」用 prism `PopupAnchor` + `PopupMenu` 弹簧展开「消息（带未读数）/ 我」玻璃菜单（对齐 iOS 图九 / FlClash 顶栏菜单） | `lib/screens/wall/wall_screen.dart` |
| 设置页按钮颜色与质感 | 设置页局部主题主色改为 iOS 蓝（深色 `#0A84FF` / 浅色 `#007AFF`），返回胶囊图标、账号入口、清除缓存/导出诊断/反馈/检查更新等操作行、许可链接、频道上下移箭头统一蓝色；卡片、操作行、箭头按钮改用 prism `PressRegion` 按压状态层；`Switch` / `SegmentedControl` 跟随蓝色主题并沿用 prism 原生玻璃/透镜效果 | `lib/theme/palette.dart`、`lib/screens/profile/settings_screen.dart` |
| 深色模式液态玻璃观感差 | 深色主题 `surfaceContainer` 改为墨蓝卡片色 `#1D1F2A`（High `#262938`、Highest `#313548`），使 prism 深色玻璃 tint 按墨蓝色系提亮 7 阶（半透明 0.48/0.62），不再发灰发脏；浅色保持 prism 固定白霜（`0x8AFDFDFD` / `0x93F4F4F4`），两套明暗玻璃由同一 `ColorScheme` 明确区分 | `lib/theme/palette.dart` |
| 上滑展开评论区生硬 / 没效果 | 底栏上滑与 GlassBar 上滑均走 `_openCommentPanel()`（任一命中即可打开，修复手势竞技场被内层吞掉的问题）；展开改为 560ms prism `droplet` 弹簧：先长高度（54 → 62% 屏），再淡入并上移 14px 内容，半径/左右边距/底部与 0.28 暗幕同步插值；松手吸附改 460ms `droplet` 弹簧；可按 0.62 / 0.90 两档拖拽 | `lib/screens/watch/watch_screen.dart`、`lib/screens/watch/post_panel.dart` |
| 长按展开框 | 评论长按由旧 `AlertDialog` 改为 prism `ContextMenuRegion`（与 FlClash 同一套 `LongPress → AnchoredPopupRoute + PopupMenu` 玻璃菜单，按压点弹簧展开），菜单项对齐 iOS：拷贝 / 回复 / 删除（删除为危险项） | `lib/screens/watch/post_panel.dart` |

## 二、仍未完成 / 待接入清单

### P0（影响核心功能完整度）
1. **直播间真实播放**：`LiveRoomScreen` 仍是示例直播间（静态礼物/观众/聊天展示），未接真实直播拉流、直播弹幕与礼物动效；首页「直播」频道真实卡片可点进但无真实流。
2. **私信聊天真实收发**：`ChatScreen` 为本地演示会话（回显），需接入 `DYNativeIM` 通道、会话同步、未读与发送状态。
3. **评论配图与表情**：评论输入条「发图」仅提示 `ImageX 上传（待接入）`，「表情」仅提示 `EmoticonField（待接入）`；表情面板与图片发送链路未完成。
4. **保存到相册**：`_savePost` 仅提示"暂未接入系统相册权限"，未做媒体下载 + 相册写入（Android MediaStore / 权限）。
5. **分享面板**：`PostPanel` 的分享是对话框文案，未接 Android 原生分享（微信/QQ/复制链接调起 `Intent`）。

### P1（与 iOS 1.1.1 对齐缺口）
6. **设置页弹幕细分项**：iOS 有字号、不透明度、位置、颜色选择器、行数步进器；当前仅有"默认开启弹幕 + 轨道数"。播放页的 `DanmakuSwitch` 仅能切换少量颜色模式，字号/透明度/位置未落盘到 `AppRouter`。
7. **设置页系统项**：缓存大小实时显示（iOS 显示如 62.6 MB）未做；反馈项未跳转 GitHub/外部链接（仅复制诊断信息 + 弹窗）；退出登录未做独立红色/蓝色行；「悬浮 NavigationDock 预览」实验项与 iOS 不对应，建议移除或保留为开发者选项。
8. **搜索页 / 消息页 / 个人主页的按压反馈**：这些页面还有大量裸 `GestureDetector`（搜索历史词、热榜词、结果行、会话行、个人主页操作行等），尚未全部替换为 prism `PressRegion` / `Pressable` 状态层；本轮已替换设置页、推荐页顶栏、评论区长按、ChannelBar。
9. **长按菜单覆盖范围**：iOS `ChatScreen`、`SearchHome` 也有 `.contextMenu`；当前仅评论接入 `ContextMenuRegion`，聊天消息与搜索历史长按菜单未接。
10. **弹幕设置面板**：`DanmakuSwitch` 面板只有轨道数与颜色模式，字号/速度/透明度/位置缺项；弹幕输入条 @ 提及已接 `fetchAtFriends`，但评论输入条的 @ 仅做本地列表弹窗（`post_panel.dart` `_openAtList`）。
11. **图集（Gallery）**：真实图集的缩放/翻页手势、长按菜单、保存/分享未补齐；无图时仍回退渐变占位。

### P2（体验与动效打磨）
12. **列表卡片未上液态玻璃**：设置页/推荐页卡片保持实色 `Surface`（避免列表滚动时多块玻璃每帧重捕获导致掉帧）；如需要 iOS 27 卡片玻璃感，建议只对顶部/悬浮层使用 `LiquidGlass`，列表卡片用 prism `Surface` 分级色。
13. **个别动画曲线未统一为 prism 弹簧**：`AweGlassFade` 220ms `easeOutCubic`、`GlassBar` 进度 250ms `linear`、若干 `AnimatedSwitcher/AnimatedSize` 仍用 ease 曲线，可继续按场景替换为 `SpringCurve(AweMotion.droplet/travel)`。
14. **音频后台播放**：`ListenScreen` 仅用 `video_player` 播放音源，未接 `audio_service` / MediaSession（锁屏与通知栏控制、音频焦点、蓝牙耳机按键未接）；"音响播放效果"目前依赖系统混音与 `setPlaybackSpeed`，未做均衡/音量增益。
15. **清晰度切换**：`QualityPicker` 切换后是重新挂新 URL 初始化播放器，存在短暂黑帧；可做同链路预热或保留上一帧封面遮罩。
16. **页面进入/返回动画**：全局路由已用 prism `CardPageRoute` / `OpenContainer(zoom)`；但播放页内 `GlassBar` 宽度变化、工具条、Danmaku 面板等局部弹簧时长可继续微调（本轮评论区已放慢到 560ms）。
17. **横屏 theater 退出/进入系统旋转** 依赖系统转屏动画；强制横屏后返回竖屏有 700ms 锁定期，期间状态栏/导航栏显隐用 `immersiveSticky`，部分厂商 ROM 可能不立即恢复。

## 三、本轮真机验证建议
1. 竖屏/横屏视频：上下无黑边、无二次画面；左右滑动切流；点击右上「全屏」进入横屏；清屏双指放大不重播、不卡顿。
2. 从播放页打开设置/搜索/消息/首页：视频与声音立即停止；返回播放页恢复。
3. 播放页底部 GlassBar 上滑 / 评论文字区域上滑：评论面板以 560ms 弹簧展开到 62%，可继续上拉到 90%，下拉或拖手柄关闭。
4. 评论区长按：弹出 prism 玻璃菜单（拷贝 / 回复 / 删除），菜单在按压点附近弹出。
5. 推荐页右上：「搜索」+ 圆形玻璃「…」；点「…」展开「消息 / 我」。
6. 设置页：主色蓝色、操作行/箭头蓝色、按压有状态层；深色模式下玻璃返回胶囊/顶部栏为墨蓝玻璃而不是灰白脏色。

---

## 四、第六轮（2008）追加：动态玻璃 / 性能 / 横屏 / 透明度

| 问题 | 修复内容 | 涉及文件 |
| --- | --- | --- |
| 液态玻璃不跟随视频实时变化 | `LiquidGlassHost` 改为内容签名 token 驱动重捕获（pane 自身状态/透明度立即捕获；视频底图等内容变化约 15fps 节流）；`AweVideoView` 在真实视频层下垫不可见的小尺寸 `RawImage` 捕获源（每 100ms `toImageSync` 约 128dp 宽帧，旧帧保留 4 帧后释放），使视频页全部玻璃实时折射视频颜色 | `plugins/prism_ui/lib/liquid_glass*.dart`、`lib/screens/watch/video_view.dart` |
| 卡顿、发热 | 弹幕层从 120Hz `Ticker` 改为 30fps `Timer.periodic(33ms)`；玻璃捕获 66ms 节流 + pane `_revision` 变更通知；`top -H` 实测 raster 约 90% → 28%、Impeller 资源管理 ~41% → 7% | `lib/screens/watch/danmaku_layer.dart`、`plugins/prism_ui/lib/liquid_glass*.dart` |
| 横屏切不回竖屏 / 一直跳回横屏 / 进入不稳定 | 根因是 `didChangeAppLifecycleState` 把 `inactive` 当后台导致刚进横屏就被 `_leaveTheater()`；改为只认 paused/hidden/detached。横屏改为纯手动：只有点「横屏全屏」进入，只有常驻退出按钮或返回键退出（`PopScope`），删除 `didChangeMetrics` 自动进出与过渡定时器；非横屏恒锁 `portraitUp` | `lib/screens/watch/watch_screen.dart` |
| 透明度不可调 / 无色场景反射固定颜色 | 新增 `LiquidGlassTuning` + `AweGlassTuning`：设置页 prism `Slider` 拖动 `glassTransparency`（0 厚实 ~ 1 通透，持久化）实时作用于所有玻璃；深色 tint 改中性墨黑 `0xFF121317`，深色 contrast -0.05 / saturation 1.55，不再反射固定蓝绿 | `plugins/prism_ui/lib/liquid_glass.dart`、`lib/shared/glass_surface.dart`、`lib/app/router.dart`、`lib/screens/profile/settings_screen.dart` |

真机验证（2008）：横屏进入后 `orientation=1 / 2800×1260`，退出后 0.7s 内回到竖屏并稳定 8s+，`requestedOrientation=PORTRAIT`；CPU 采样与跨帧玻璃 diff 见 `docs/BUG_LIST_VS_IOS.md` 第六轮。版本 `1.1.1+2008`，`flutter analyze` 无任何问题。

## 五、第七轮（2018）追加：实时动态玻璃 / 材质统一 / 推荐流 / 手势动效

| 问题 | 修复内容 | 涉及文件 |
| --- | --- | --- |
| 2017 版实时动态液态玻璃被关闭、卡顿发热 | 恢复 `glassQuality` 默认 `ultra` 并迁移 v1 降级设置；视频背景板恢复 `toImageSync`（112dp / 80ms），删除每 33ms GPU 回读的异步 `toImage`；删除 `pauseCapture`，评论区/工具条/清晰度/轮盘/清屏时玻璃继续实时跟随；prism 内容重捕获节流恢复 66ms | `lib/app/router.dart`、`lib/screens/watch/video_view.dart`、`lib/screens/watch/watch_screen.dart`、`plugins/prism_ui/lib/liquid_glass_capture.dart` |
| 液态玻璃参数不统一 | 全部玻璃容器统一使用进度条 `GlassBar` 的 `LiquidGlassStyle.regular(scheme)` 材质（去掉 pill/banner/tinted 预设），形状和圆角按用途保留，通透度仍由 `AweGlassTuning` 全局调节 | `lib/shared/glass_surface.dart`、`lib/screens/watch/video_wheel.dart` |
| 推荐流内容偏中老年 / 刷新不换 | `refresh_index` 改回与 iOS 一致的进程内单调递增；未登录优先匿名 App 推荐流、登录后用网页推荐流；过滤广告 | `lib/core/douyin_bridge.dart`、`lib/core/app_feed.dart`、`lib/app/router.dart` |
| 视频推流/清晰度异常 | 过滤 dash、ByteVC2(_2)、弱网档，播放/清晰度地址优先 `/aweme/v1/play/` 重定向 | `lib/core/douyin_bridge.dart`、`lib/core/app_feed.dart` |
| 手势/动效缺失 | GlassBar 点击打开评论面板；倍速 bouncy 过渡与倍率胶囊缩放淡入；工具条开合 spring；圆形玻璃按钮弹性按压；爱心弹簧弹出 + 延迟上飘 | `lib/screens/watch/glass_bar.dart`、`corner_buttons.dart`、`danmaku_layer.dart`、`lib/shared/poke_gesture.dart` |

参考源码（已下载到 `C:/Users/Rem/Desktop/Awe/refs/`）：`prism_ui-upstream`（chen08209/prism_ui v0.2.0 及实时捕获管线）、`FlClash-upstream`（chen08209/FlClash，液态玻璃组件用法）、`liquid_glass_renderer`、`liquid_glass_widgets`、`flutter_liquid_glass`、`motor`（弹簧/手势动效库）。版本 `1.1.1+2018`，`flutter analyze` 无问题。

## 六、第八轮（2019）追加：真机反馈修复

| 问题 | 修复内容 | 涉及文件 |
| --- | --- | --- |
| 双指放大清屏卡顿、不回弹、视频从 0 重播 | 清屏切换时保持 `_VideoCanvas` 树结构稳定（播放器不再被重建）；进入清屏/捏合退出/松手/退出清屏/还原全部走弹簧动画；放大态进度条提供「还原」按键 | `watch_screen.dart`、`glass_bar.dart` |
| 首页「回到刚才的视频」工具变少、没回到原视频 | 新增 `AppRoute.feed(index)` 与 `AppRouter.resumeWatching`，回到上次的流并以 `isMain: true` 主播放页停在原作品；侧边工具条任何播放页都显示完整功能 | `router.dart`、`wall_screen.dart`、`watch_screen.dart` |
| 推荐页封面能拖动 | 卡片与按钮的 `ElasticPress` 统一 `pullPastEdges: true`，不再跟手位移 | `card_wall.dart`、`wall_screen.dart`、`glass_surface.dart` |
| 液态玻璃不随视频动态 | 封面移出 `_videoKey` 捕获边界，`_videoKey` 内只留视频层，实时帧小图覆盖封面进入捕获；prism `_token` 跳过 pane 子树，玻璃内部动画不再触发背板重捕获 | `video_view.dart`、`liquid_glass_capture.dart` |

### 参考项目（全部已下载源码到 `C:/Users/Rem/Desktop/Awe/refs/`）

- `PiliPlus`（bggRGjQaUbCoE/PiliPlus，2.3 万星，Flutter 第三方 B 站客户端，media_kit + 弹幕 + 手势/图片查看器，缩放拖拽用 ScaleGesture + FrictionSimulation 惯性回弹）
- `Tiktok-Flutter`（EatFans/Tiktok-Flutter，2025 更新的 1:1 抖音 UI，preload_page_view + video_player）
- `tiktok_flutter`（jianleepb/tiktok_flutter）、`flutter_douyin`（lucis-yg/flutter_douyin，预加载 5 个视频、评论弹出时视频上顶缩放、双击爱心）
- `flutter_bilibili`（wkl007/flutter_bilibili，B 站客户端课程项目，播放器/弹幕组件化）、`flutter_tiktok`（mjl0602）、`tiktok_gestures`（ditclear）、`flutter_video_feed`
- 早前：`prism_ui-upstream`、`FlClash-upstream`、`liquid_glass_renderer`、`liquid_glass_widgets`、`flutter_liquid_glass`、`motor`

版本 `1.1.1+2019`，`flutter analyze` 无问题。

## 七、第九轮（2021）追加：导航模型 / 胶囊缩回动画

- 根路由由播放页改为卡片墙 `WallScreen`；启动首帧后无动画压入主播放页（对齐 iOS `path = [.feed]`），列表页返回/右滑直接退出，不再露出视频页。
- 新增 prism `ZoomOriginPageRoute`：主播放页进出场以底部「回到刚才的视频」胶囊为源做 zoom 放大/缩回（内容淡入 + 底色补实 + 圆角收拢，复用 CardRouteMixin 弹簧与返回手势）；`_ResumePill` 发布实时屏幕矩形 `resumePillRect`。
- 「首页」工具统一 `router.pop()`（主播放页缩回胶囊、卡片打开的播放页缩回卡片）。
- `resumeWatching` 校验作品 id 跨流定位、空流回退；`WatchScreen` 首帧即上报观看作品。
- 真机（10AE4X2TN6000UX）验证：启动进入播放页；播放页返回/首页 → 缩小落到卡片墙（连拍抓到缩小中间帧）；列表页返回退出应用；点胶囊回到原作品主播放页（频道栏/完整工具）；再返回 → 卡片墙带胶囊；列表页右滑不再出现视频页。
- 版本 `1.1.1+2021`，`flutter analyze` 无问题，arm64 release 桌面副本 `awe_v1.1.1_2021_arm64.apk`。

## 八、第十轮（2022–2024）追加：转场落点 / 清屏手势 / 移除横屏 / 流畅度

- 胶囊缩放转场改为按矩形四边插值（x/y 分别缩放、底边锚定胶囊），退出时顶边向下收拢到胶囊、进入时从胶囊向上展开；胶囊矩形每帧从全局锚点实时测量。
- prism `CardRouteMixin` 新增 `slidesCoveredPage`（ZoomOrigin 路由为 false），被覆盖的卡片墙不再横向视差滑动，去掉「页面向右滑一下」的附着感。
- `_VideoCanvas` 恒保留 `Transform` 层，进出清屏不再改变子树结构，修复视频从头播放与清屏瞬间卡顿。
- 双指清屏手势拆分：首次张开仅进入清屏并回弹到 1.0×；抬手后再次张开才在清屏内放大并松手固定，捏合回 1× 退出清屏；「还原」恢复 1×。
- 删除全部横屏播放逻辑：`_theater` 系列状态/方法、顶部展开按钮、工具条「横屏全屏」、方向切换调用；`main()` 与 AndroidManifest 全局锁竖屏。
- 流畅度：参考 `refs/flutter_video_feed` 的 3 路控制器缓存，前后相邻页均预加载；`dart format` 全量整理，`flutter analyze` 无问题。
- 真机（10AE4X2TN6000UX，root）验证：首屏与工具条已无横屏入口；用 `sendevent` 注入双指张开——首次进入清屏且页面为 1.0×、播放进度从 00:50 继续到 01:05（不从头播放）；再次张开放大并保持、「还原」按钮出现、进度继续；返回键退出清屏后恢复常规界面。
- 版本 `1.1.1+2024`，桌面副本 `awe_v1.1.1_2024_arm64.apk`。

## 九、第十一轮（2025）追加：转场静止 / 清屏回弹 / 玻璃显隐 / 评论 zoom / Ambient

- `CardRouteMixin` 对被 zoom 转场覆盖的下层页关闭 uncovered 条带裁切与暗幕（`slidesCoveredPage=false` 时 `_uncoveredRegions` 返回空、不画暗幕），修复「向右翻一下」的附着感。
- 双指清屏：加强误触门限（跨度、倍率、增长、时长、双指向外）；清屏内双指可自由放大 1×~3×，松手弹簧回弹 1× 且保持清屏；起始≈1× 时捏合向内退出清屏。
- 新增 `AweGlassReveal`（prism BarItemPresence 同参数弹簧 1.2→1 + LiquidGlassFade），用于播放页搜索钮/频道栏/工具胶囊显隐；听抖音页顶栏补 `LiquidGlassGroup` + `BarItemPresence`。
- 评论面板从 GlassBar 矩形做四边插值放大（同 ZoomOriginPageRoute 思路），内部版式 FittedBox 缩放 + 内容淡入。
- 视频留边背景按 iOS Ambient 逻辑：24px 封面放大为柔色块 + 60/40 降饱和 + 压暗；无封面用页面底色。
- 版本 `1.1.1+2025`，`flutter analyze` 无问题。

## 十、第十二轮（2026）追加：交互修正 / 弹层动画 / Ambient / prism 演示应用

- **点击底部不再打开评论**：`GlassBar` 删除 `onTap -> onOpenPanel`；只有底部上滑手势展开评论区。
- **双指清屏不再误触换流/翻页**：`_multiGesture` 从出现第二指锁定到全部手指抬起，期间横拖 start/update/end 全忽略；多指按下/抬起立即 `setState` 让 `PageView` 锁页生效。
- **评论区收起加速**：`reverseDuration` 300ms + `easeOutCubic`；展开动画保持不变。
- **弹层动画**：弹幕设置面板、清晰度档位条改为常驻挂载 + `AweGlassReveal` 玻璃弹簧显隐（开/关都有动画）。
- **Ambient 背景**：8px 源图放大 + 50/50 柔和降饱和，更糊更柔；检查 prism `LiquidGlass` 采样链路确认底部玻璃条本身已取到柔色背景。
- **prism_ui 独立演示应用**：新建 `C:/Users/Rem/Desktop/Awe/prism_gallery`（依赖 `awe_flutter_framework/plugins/prism_ui`），页面涵盖液态玻璃、弹簧显隐、控件、弹层/横幅/长按菜单、Sheet、CardPageRoute 转场与 Glyph 图标；release arm64 产物 `prism_ui_demo_0.2.0_arm64.apk`。
- **产物与安装**：`awe_v1.1.1_2026_arm64.apk`（versionCode 4026）与 `prism_ui_demo_0.2.0_arm64.apk`（versionCode 2001）均在桌面，已 `adb push` + `pm install -r` 到 10AE4X2TN6000UX；启动 prism 演示应用进程存活、logcat 无 Flutter 异常。Awe 2026 版的视频交互仍待用户真机审计（未用 root 注入手势/截图验收）。

## 十一、第十三轮（v1.1.2+2027）：对齐 AWE v1.1.2 源码补齐 P0/P1/P2

> 源码蓝本：`C:/Users/Rem/Desktop/Awe/Awe-1.1.2/huami1314-Awe-3eb1f52`。用户明确不需要的横屏观看能力不引入。

### 本轮补齐

- **P0 直播真实化**：`live_im.dart` 无 schema protobuf / gzip 解析直播帧；`live_chat.dart` 隐藏 WebView 登录取流、拦截 IM、发言确认、点赞合批、DOM 兜底；`live_room_screen.dart` 多线路真实拉流重试、弹幕列表、礼物横幅、输入条、分享/关注/在线人数/观众头像/下播；面墙 `fetchLiveRooms()` 真实列表与加载/空/错误态；watch 直播入口带房间对象。
- **P0 私信 DYNativeIM**：`native_im.dart`（2043/301/610/2002/603/701/921/1001 + 用户资料补齐）、`inbox.dart`（会话/陌生人/未读/节流刷新/本地置顶免打扰排序）、消息页与聊天页重写（陌生人区块、会话长按菜单、消息长按菜单、时间分隔、已读上报、未读联动首页角标）；发送按 iOS 现状提示「完善中，暂时不能发送」。
- **P0 评论发图/表情与保存/分享**：评论输入条真实相册选图 → ImageX 上传 → 本地带图预览；表情包面板与 `[code]` 内联；@ 列表接关注用户；保存视频/图集到相册（MediaStore）；分享面板系统分享 Intent。
- **P1 设置页**：弹幕字号/不透明度/位置/行数步进器/8 色板+随机+彩虹，全部持久化并与播放页双侧同步；缓存大小实时显示（临时目录递归 + 图片缓存）；反馈跳 GitHub Issues；独立退出登录行（确认框）；移除 NavigationDock 预览实验项。
- **P1 交互与菜单**：搜索页历史/热门/猜你想搜全部 prism `PressRegion`；搜索历史补齐初始 4 条 + 展开/收起 + 清空确认 + 长按 `ContextMenuRegion` 删除；频道 tab 改 `PressRegion`；图集每页长按菜单（保存/分享），缩放曲线 prism 弹簧。
- **P2 动效/音频**：新增 `AweMotion.clampedSpringCurve` 并统一 AweGlassFade/AweGlassStyleTween/GlassBar/视频首帧/频道文字/卡片墙切换/搜索取消按钮/弹幕切换等曲线；接入 `audio_service` + `audio_session` 后台媒体会话（锁屏/通知栏/耳机按键控制），ListenScreen 作为播放代理并发布元数据/进度/倍速，Android 前台服务与 `AudioServiceActivity` 配置完成；清晰度切换继续用封面垫底 + 弹簧淡入避免黑帧。

### 仍未完成 / 需真机复测

1. 直播真实拉流与弹幕、私信列表/聊天/未读、评论发图与表情、保存到相册、系统分享、设置页新弹幕项——逻辑与编译已通过，需真机登录账号复测（尤其抖音风控/接口变动可能影响 WebView 拦截与 IM 直连）。
2. 听抖音后台/锁屏/通知栏控制需真机实测（Android 13+ 媒体通知豁免一般无需手动授权；部分厂商 ROM 可能需在设置里允许自启动/后台运行）。
3. 直播/私信存在账号风控与接口字段漂移风险；`imapi.douyin.com` 若返回签名或版本校验错误，优先检查 `X-Argus`/cookie 与 `version_code`。
4. 列表卡片仍为实色 Surface（性能取舍）；如需玻璃感只建议作用于悬浮层。
5. 版本 `1.1.2+2027`，桌面副本 `awe_v1.1.2_2027_arm64.apk`，已安装至 10AE4X2TN6000UX。

## 十二、第十四轮（v1.1.2+2028）：私信真实发送 + 图片私信

- 新增 `lib/core/im_chat_page.dart`：隐藏 WebView 打开官方私信网页 `www.douyin.com/chat`，移植 iOS `DYChatPage` / `DYWebScripts`：切会话（或按 uid 由官方 adapter 开会话）、通过官方编辑器写文字、点官方发送按钮并等输入框清空确认；图片私信走官方上传框（`.semi-upload-hidden-input` + 确认弹窗）。所有异步结果用 JS 通道回传，单次发送绝不自动重发。
- `messages_screen.dart` 聊天页：移除「完善中，暂时不能发送」，接入真实发送（文字 + 图片），本地乐观消息气泡（发送中…/发送失败，长按可重发/未确认是否送达），提交后轮询服务器确认并替换为真实消息；发送后刷新会话列表；长按本地消息支持拷贝/重发/删除；网页随聊天页生命周期预热与释放。
- 版本 `1.1.2+2028`，`flutter analyze` 0 issues，release APK 22.7MB（`C:/Users/Rem/Desktop/Awe/awe_v1.1.2_2028_arm64.apk`）。

### 待真机复测 / 风险

1. 发送时真机 adb 列表为空（设备未连接），APK 尚未安装；插上 `10AE4X2TN6000UX` 后安装验证版本 `1.1.2 (2028)`。
2. 私信发送依赖官方网页内部结构（fiber `editor`、`.e2e-send-msg-btn`、`conversationStore`、上传弹窗类名），抖音改版会失效；若报「官方输入框不可用 / 发送按钮不可用 / 找不到会话」，把界面提示与 `chrome://inspect` 或 logcat 反馈即可针对性修脚本。
3. 图片发送受官方网页上传弹窗节奏影响，可能出现「图片确认框未出现」，选图失败时会明确提示且不发出任何内容。
