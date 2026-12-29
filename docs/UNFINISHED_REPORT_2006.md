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
