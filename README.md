# Awe Flutter Android（1:1 复用 FlClash `prism_ui`）

完全移除 `BackdropFilter` 占位和 Material 依赖，100% 接入 FlClash 开源组件库 [`prism_ui`](https://github.com/chen08209/prism_ui)（`shaders/liquid_glass.frag` + iOS 27 实测弹簧物理）。

## 已 1:1 接入的 `prism_ui` 模块与动效
- **根框架**：`PrismApp(liquidGlass: LiquidGlassQuality.ultra)`（自动挂载 `LiquidGlassScope`、`HeroController`、`ThemeCrossFade`、`BannerHost`、`KeyboardInsetHold`）。
- **单次离屏背景捕获**：`LiquidGlassHost` 包裹滚动列表与视频画布，让所有浮层玻璃共享一次纹理捕获（Android Impeller 高帧率关键，对齐 FlClash `home.dart:576`）。
- **液态黏连融合**：`WallScreen` 顶部胶囊按钮使用 `LiquidGlassGroup` + `GooSurface` + `GooPane`，按压膨胀时产生液态颈部融合。
- **弹性按压与触控光晕**：`ElasticPress`（`stiffness: 311, ratio: 0.593`, 边际拉伸 + 缩放）+ `LiquidGlassGlow` 实时跟随手指。
- **卡片原地缩放转场**：`CardWall` 卡片使用 `OpenContainer(transition: OpenContainerTransition.zoom)` 直接展开到 `WatchScreen` 并支持下拉/侧滑缩回。
- **全屏跟手侧滑返回**：所有子页面使用 `CardPageRoute`（含 `DragBackRouteMixin`：`80ms` 跟手弹簧 / `300ms` 释放弹簧）。
- **等面积拉伸透镜分段条**：`StreamTabs` 与设置页选项直接使用 `SegmentedControl`。
- **两段吸附作品面板**：`PostPanel` 使用 `SnapSheetRoute`（`snapSheetDetents = [9/16, 0.9]`）。
- **清屏原地变形与心跳脉冲**：`GlassBar` 沿用原版清屏宽度（`256 / 132 / 44`）配 `dropletSpring` 过渡；点赞图标使用 `riseAndFall` 脉冲曲线。
- **悬浮底部导航预览**：设置页开关可开启 FlClash 原版 `NavigationDock`（带拖拽放大透镜与果冻形变）。

## 本地构建步骤（仅 `arm64-v8a`）
仓库已包含完整的 `android/` 工程（applicationId `com.mahiru.awe`），`prism_ui` 直接使用 pub.dev 发布版 `^0.2.0`，无需再克隆到 `plugins/`。

```bash
# 需要 Flutter >= 3.47.0（stable 即可）、Dart >= 3.10.0、JDK 17
flutter pub get
flutter analyze
flutter build apk --release --split-per-abi --target-platform android-arm64
# 产物：build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

推送到 `main` 或手动触发 GitHub Actions 工作流 **Build ARM64 APK** 也会构建，并把 arm64 APK 作为 artifact 上传。

> 注意：仓库未包含正式签名 keystore，release 包默认使用 debug 签名，可直接安装，但不能用于应用商店上架或覆盖正式签名版本。

## 许可说明
本项目沿用 Awe、FlClash 与 `prism_ui` 的 **GPL-3.0** 协议。
