// SPDX-License-Identifier: GPL-3.0-only
import 'dart:math' as math;
import 'package:prism_ui/icons/icons.dart';

/// 1:1 复刻 Awe 的 SF Symbol 语义，并直接复用 FlClash AppGlyphs (GPL-3.0) 的
/// 高精度矢量 Glyph 定义，原生支持 GlyphIcon、AnimatedGlyph 填充动画与 NavigationDock 透镜放大。
abstract final class AweGlyphs {
  static const search = Glyphs.search;
  static const back = Glyphs.chevronBack;
  static const chevronForward = Glyphs.chevronForward;
  static const chevronDown = Glyphs.chevronDown;
  static const close = Glyphs.close;
  static const more = Glyphs.more;
  static const check = Glyphs.check;

  /// 首页瀑布流 / square.grid.2x2（复用 FlClash AppGlyphs.dashboard）
  static const dashboard = Glyph([
    GlyphBox(3.5, 3.5, 10.5, 11.5, 2),
    GlyphBox(13.5, 3.5, 20.5, 9.5, 2),
    GlyphBox(3.5, 14.5, 10.5, 20.5, 2),
    GlyphBox(13.5, 12.5, 20.5, 20.5, 2),
  ]);
  static const wall = dashboard;
  static const grid = dashboard;

  /// 向上箭头 / arrow.up（复用 FlClash AppGlyphs.arrowUp）
  static const arrowUp = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 5),
      GlyphVertex(12, 19),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5.5, 11.5),
      GlyphVertex(12, 5, 0.4),
      GlyphVertex(18.5, 11.5),
    ], role: GlyphRole.line),
  ]);

  /// 视频流 / play.fill
  static const play = Glyph([
    GlyphPolyline([
      GlyphVertex(7.5, 5.2, 1.8),
      GlyphVertex(19.0, 12.0, 1.4),
      GlyphVertex(7.5, 18.8, 1.8),
    ], closed: true),
  ]);

  /// 暂停
  static const pause = Glyph([
    GlyphBox(6.5, 5.0, 10.0, 19.0, 1.5),
    GlyphBox(14.0, 5.0, 17.5, 19.0, 1.5),
  ]);

  /// 快进（SpeedHold）
  static const forward = Glyph([
    GlyphPolyline([
      GlyphVertex(4.5, 6.2, 1.2),
      GlyphVertex(12.0, 12.0, 1.0),
      GlyphVertex(4.5, 17.8, 1.2),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(12.5, 6.2, 1.2),
      GlyphVertex(20.0, 12.0, 1.0),
      GlyphVertex(12.5, 17.8, 1.2),
    ], closed: true),
  ]);

  /// 锁定 / lock（复用 FlClash AppGlyphs.lock）
  static const lock = Glyph([
    GlyphBox(5, 10.5, 19, 20.8, 2.5),
    GlyphPath('M8.5 10.5V7A3.5 3.5 0 0 1 15.5 7V10.5', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 14.4),
      GlyphVertex(12, 17),
    ], role: GlyphRole.detail),
  ]);

  /// 解锁 / lock.open（复用 FlClash AppGlyphs.lockOpen）
  static const lockOpen = Glyph([
    GlyphBox(5, 10.5, 19, 20.8, 2.5),
    GlyphPath('M8.5 10.5V7A3.5 3.5 0 0 1 15.5 7', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 14.4),
      GlyphVertex(12, 17),
    ], role: GlyphRole.detail),
  ]);

  /// 工具滑杆 / slider.horizontal.3（复用 FlClash AppGlyphs.sliders）
  static const sliders = Glyph([
    GlyphPolyline([
      GlyphVertex(3.2, 5.5),
      GlyphVertex(10.4, 5.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(18.6, 5.5),
      GlyphVertex(20.8, 5.5),
    ], role: GlyphRole.line),
    GlyphCircle(14.5, 5.5, 2.5),
    GlyphPolyline([
      GlyphVertex(3.2, 12),
      GlyphVertex(4.4, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.6, 12),
      GlyphVertex(20.8, 12),
    ], role: GlyphRole.line),
    GlyphCircle(8.5, 12, 2.5),
    GlyphPolyline([
      GlyphVertex(3.2, 18.5),
      GlyphVertex(11.4, 18.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.6, 18.5),
      GlyphVertex(20.8, 18.5),
    ], role: GlyphRole.line),
    GlyphCircle(15.5, 18.5, 2.5),
  ]);

  /// 刷新 / arrow.clockwise（复用 FlClash AppGlyphs.refresh）
  static const refresh = Glyph([
    GlyphArc(
      12,
      12,
      7.78,
      math.pi * 0.19,
      math.pi * 1.666,
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(19, 5),
      GlyphVertex(19, 8.6, 0.4),
      GlyphVertex(15.4, 8.6),
    ], role: GlyphRole.line),
  ]);

  /// 倍速仪表盘 / gauge.with.dots.needle.67percent（复用 FlClash AppGlyphs.speed）
  static const speed = Glyph([
    GlyphPath(
      'M6.759 19.057 Q5.259 19.057 4.396 17.83 A8.8 8.8 0 1 1 19.604 17.83 '
      'Q18.741 19.057 17.241 19.057 Z',
    ),
    GlyphCircle(12, 13.4, 1.4, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(12, 13.4),
      GlyphVertex(15.47, 9.26),
    ], role: GlyphRole.detail),
  ]);

  /// 删除 / trash（复用 FlClash AppGlyphs.delete）
  static const delete = Glyph([
    GlyphPolyline([
      GlyphVertex(5.8, 6.8),
      GlyphVertex(18.2, 6.8),
      GlyphVertex(17.2, 21, 2.5),
      GlyphVertex(6.8, 21, 2.5),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(10, 10.5),
      GlyphVertex(10, 17.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(14, 10.5),
      GlyphVertex(14, 17.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(3.8, 6.8),
      GlyphVertex(20.2, 6.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9, 6.8),
      GlyphVertex(9, 3.2, 1.4),
      GlyphVertex(15, 3.2, 1.4),
      GlyphVertex(15, 6.8),
    ], role: GlyphRole.line),
  ]);
  static const trash = delete;

    /// 单张图片 / photo（对应 Awe Shared/Composer.swift:50）
  static const photo = Glyph([
    GlyphBox(3.2, 4.6, 20.8, 19.4, 2.8),
    GlyphPolyline([
      GlyphVertex(3.4, 15.8),
      GlyphVertex(8.2, 11.2, 0.9),
      GlyphVertex(12.6, 15.4, 0.8),
      GlyphVertex(15.2, 13.0, 0.8),
      GlyphVertex(20.6, 17.6),
    ], role: GlyphRole.detail),
    GlyphCircle(15.6, 9.2, 1.5, role: GlyphRole.detail, solid: true),
  ]);

  /// 图集 / photo.on.rectangle（复用 FlClash AppGlyphs.photos）
  static const photos = Glyph([
    GlyphBox(3, 6.4, 17.6, 21, 2.6),
    GlyphPolyline([
      GlyphVertex(6.4, 3),
      GlyphVertex(21, 3, 2.6),
      GlyphVertex(21, 17.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(3, 17.2),
      GlyphVertex(7.8, 12.4, 0.8),
      GlyphVertex(12.2, 16.8, 0.8),
      GlyphVertex(14, 15, 0.8),
      GlyphVertex(17.6, 18.6),
    ], role: GlyphRole.detail),
    GlyphCircle(13.4, 10.6, 1.4, role: GlyphRole.detail, solid: true),
  ]);

  /// 星光 / sparkles（复用 FlClash AppGlyphs.sparkle）
  static const sparkle = Glyph([
    GlyphPolyline([
      GlyphVertex(10, 6.4, 0.9),
      GlyphVertex(11.48, 12.32, 3),
      GlyphVertex(17.4, 13.8, 0.9),
      GlyphVertex(11.48, 15.28, 3),
      GlyphVertex(10, 21.2, 0.9),
      GlyphVertex(8.52, 15.28, 3),
      GlyphVertex(2.6, 13.8, 0.9),
      GlyphVertex(8.52, 12.32, 3),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(17.8, 2.9, 0.6),
      GlyphVertex(18.58, 5.42, 1.2),
      GlyphVertex(21.1, 6.2, 0.6),
      GlyphVertex(18.58, 6.98, 1.2),
      GlyphVertex(17.8, 9.5, 0.6),
      GlyphVertex(17.02, 6.98, 1.2),
      GlyphVertex(14.5, 6.2, 0.6),
      GlyphVertex(17.02, 5.42, 1.2),
    ], closed: true),
  ]);

  /// 云下载（复用 FlClash AppGlyphs.cloudDownload）
  static const cloudDownload = Glyph([
    GlyphPath(
      'M7 19.4A4.2 4.2 0 0 1 5.06 11.47A6 6 0 1 1 16.95 9.83A4.8 4.8 0 0 1 16.4 19.4Z',
    ),
    GlyphPolyline([
      GlyphVertex(12, 8.4),
      GlyphVertex(12, 16),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(9, 13),
      GlyphVertex(12, 16, 0.4),
      GlyphVertex(15, 13),
    ], role: GlyphRole.detail),
  ]);

  /// 保存到相册 / square.and.arrow.down（对应 Awe WatchTools.swift）
  static const download = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 3.8),
      GlyphVertex(12, 14.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.2, 10.6),
      GlyphVertex(12, 14.4, 0.5),
      GlyphVertex(15.8, 10.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(7.5, 9.2),
      GlyphVertex(5.0, 9.2, 2.0),
      GlyphVertex(5.0, 19.6, 2.0),
      GlyphVertex(19.0, 19.6, 2.0),
      GlyphVertex(19.0, 9.2, 2.0),
      GlyphVertex(16.5, 9.2),
    ], role: GlyphRole.line),
  ]);

  /// 听抖音 / headphones（对应 Awe WatchTools.swift）
  static const headphones = Glyph([
    GlyphPath('M4.5 14.5V12A7.5 7.5 0 0 1 19.5 12V14.5', role: GlyphRole.line),
    GlyphBox(3.5, 13.5, 7.8, 19.5, 2.0),
    GlyphBox(16.2, 13.5, 20.5, 19.5, 2.0),
  ]);

  /// 清晰度 / sparkles.tv（对应 Awe WatchTools.swift）
  static const sparklesTv = Glyph([
    GlyphBox(3.0, 5.5, 21.0, 17.5, 2.4),
    GlyphPolyline([
      GlyphVertex(8.5, 20.2),
      GlyphVertex(15.5, 20.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 7.8, 0.4),
      GlyphVertex(12.9, 10.6, 1.0),
      GlyphVertex(15.7, 11.5, 0.4),
      GlyphVertex(12.9, 12.4, 1.0),
      GlyphVertex(12.0, 15.2, 0.4),
      GlyphVertex(11.1, 12.4, 1.0),
      GlyphVertex(8.3, 11.5, 0.4),
      GlyphVertex(11.1, 10.6, 1.0),
    ], closed: true, role: GlyphRole.detail),
  ]);

  /// 不感兴趣 / hand.thumbsdown（对应 Awe WatchTools.swift）
  static const thumbsDown = Glyph([
    GlyphBox(17.5, 4.5, 20.8, 13.2, 1.2),
    GlyphPolyline([
      GlyphVertex(16.2, 4.8, 1.0),
      GlyphVertex(7.4, 4.8, 2.0),
      GlyphVertex(5.2, 11.6, 2.0),
      GlyphVertex(5.2, 13.4, 1.6),
      GlyphVertex(10.8, 13.4, 0.8),
      GlyphVertex(9.8, 18.8, 1.6),
      GlyphVertex(11.8, 19.6, 1.2),
      GlyphVertex(16.2, 13.0, 1.0),
    ], closed: true),
  ]);

  /// 收藏书签
  static const bookmark = Glyph([
    GlyphPolyline([
      GlyphVertex(6.5, 4.5, 1.8),
      GlyphVertex(17.5, 4.5, 1.8),
      GlyphVertex(17.5, 20.0, 0.8),
      GlyphVertex(12.0, 15.8, 0.8),
      GlyphVertex(6.5, 20.0, 0.8),
    ], closed: true),
  ]);

  /// 分享
  static const share = Glyph([
    GlyphPolyline([
      GlyphVertex(12.0, 15.5),
      GlyphVertex(12.0, 4.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.0, 8.2),
      GlyphVertex(12.0, 4.2, 0.8),
      GlyphVertex(16.0, 8.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5.5, 13.0),
      GlyphVertex(5.5, 19.0, 1.8),
      GlyphVertex(18.5, 19.0, 1.8),
      GlyphVertex(18.5, 13.0),
    ], role: GlyphRole.line),
  ]);

  /// 直播间转发箭头 / arrowshape.turn.up.right.fill
  static const shareFill = Glyph([
    GlyphPolyline([
      GlyphVertex(14.0, 4.8, 0.9),
      GlyphVertex(20.6, 10.6, 0.9),
      GlyphVertex(14.0, 16.4, 0.9),
      GlyphVertex(14.0, 12.8, 0.6),
      GlyphVertex(8.4, 13.2, 2.8),
      GlyphVertex(4.0, 19.2, 0.8),
      GlyphVertex(5.6, 10.8, 3.6),
      GlyphVertex(14.0, 8.2, 0.6),
    ], closed: true),
  ]);

  /// 消息气泡 / bubble
  static const message = Glyph([
    GlyphPolyline([
      GlyphVertex(4.0, 5.5, 2.5),
      GlyphVertex(20.0, 5.5, 2.5),
      GlyphVertex(20.0, 16.5, 2.5),
      GlyphVertex(10.0, 16.5, 1.0),
      GlyphVertex(5.2, 20.2, 0.8),
      GlyphVertex(5.2, 16.5, 1.2),
      GlyphVertex(4.0, 16.5, 2.5),
    ], closed: true),
  ]);

  /// 我 / 个人中心 / person
  static const person = Glyph([
    GlyphCircle(12.0, 8.2, 3.8),
    GlyphPolyline([
      GlyphVertex(5.0, 19.8, 1.2),
      GlyphVertex(6.5, 15.8, 2.8),
      GlyphVertex(12.0, 14.2, 2.0),
      GlyphVertex(17.5, 15.8, 2.8),
      GlyphVertex(19.0, 19.8, 1.2),
    ], role: GlyphRole.line),
  ]);

  /// 点赞爱心 / heart.fill
  static const heart = Glyph([
    GlyphPolyline([
      GlyphVertex(12.0, 20.0, 0.8),
      GlyphVertex(4.5, 13.0, 2.5),
      GlyphVertex(4.2, 8.2, 2.5),
      GlyphVertex(7.8, 5.2, 2.2),
      GlyphVertex(12.0, 8.2, 0.8),
      GlyphVertex(16.2, 5.2, 2.2),
      GlyphVertex(19.8, 8.2, 2.5),
      GlyphVertex(19.5, 13.0, 2.5),
    ], closed: true),
  ]);

  /// 设置 / gearshape（复用 FlClash AppGlyphs.settings 八齿齿轮）
  static const settings = Glyph([
    GlyphPolyline([
      GlyphVertex(9.87, 5.44, 0.6),
      GlyphVertex(10.09, 3, 0.9),
      GlyphVertex(13.91, 3, 0.9),
      GlyphVertex(14.13, 5.44, 0.6),
      GlyphVertex(16.62, 6.87, 0.6),
      GlyphVertex(18.84, 5.84, 0.9),
      GlyphVertex(20.75, 9.16, 0.9),
      GlyphVertex(18.75, 10.57, 0.6),
      GlyphVertex(18.75, 13.43, 0.6),
      GlyphVertex(20.75, 14.84, 0.9),
      GlyphVertex(18.84, 18.16, 0.9),
      GlyphVertex(16.62, 17.13, 0.6),
      GlyphVertex(14.13, 18.56, 0.6),
      GlyphVertex(13.91, 21, 0.9),
      GlyphVertex(10.09, 21, 0.9),
      GlyphVertex(9.87, 18.56, 0.6),
      GlyphVertex(7.38, 17.13, 0.6),
      GlyphVertex(5.16, 18.16, 0.9),
      GlyphVertex(3.25, 14.84, 0.9),
      GlyphVertex(5.25, 13.43, 0.6),
      GlyphVertex(5.25, 10.57, 0.6),
      GlyphVertex(3.25, 9.16, 0.9),
      GlyphVertex(5.16, 5.84, 0.9),
      GlyphVertex(7.38, 6.87, 0.6),
    ], closed: true),
    GlyphCircle(12, 12, 3, role: GlyphRole.detail),
  ]);

  /// 清屏 / 专注
  static const clean = Glyph([
    GlyphPolyline([
      GlyphVertex(4.5, 9.0),
      GlyphVertex(4.5, 4.5, 1.5),
      GlyphVertex(9.0, 4.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15.0, 4.5),
      GlyphVertex(19.5, 4.5, 1.5),
      GlyphVertex(19.5, 9.0),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.5, 15.0),
      GlyphVertex(19.5, 19.5, 1.5),
      GlyphVertex(15.0, 19.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.0, 19.5),
      GlyphVertex(4.5, 19.5, 1.5),
      GlyphVertex(4.5, 15.0),
    ], role: GlyphRole.line),
  ]);

  /// 向上展开
  static const expand = Glyph([
    GlyphPolyline([
      GlyphVertex(6.5, 14.5),
      GlyphVertex(12.0, 9.0, 1.2),
      GlyphVertex(17.5, 14.5),
    ], role: GlyphRole.line),
  ]);

  /// 收藏五角星 / star（复用 FlClash AppGlyphs.star）
  static const star = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 3.2, 1.2),
      GlyphVertex(14.41, 9.48, 0.6),
      GlyphVertex(21.13, 9.83, 1.2),
      GlyphVertex(15.9, 14.07, 0.6),
      GlyphVertex(17.64, 20.57, 1.2),
      GlyphVertex(12, 16.9, 0.6),
      GlyphVertex(6.36, 20.57, 1.2),
      GlyphVertex(8.1, 14.07, 0.6),
      GlyphVertex(2.87, 9.83, 1.2),
      GlyphVertex(9.59, 9.48, 0.6),
    ], closed: true),
  ]);

  /// 表情 / face.smiling（评论区输入框）
  static const smile = Glyph([
    GlyphCircle(12, 12, 8.6),
    GlyphCircle(9.0, 10.0, 1.0, role: GlyphRole.detail, solid: true),
    GlyphCircle(15.0, 10.0, 1.0, role: GlyphRole.detail, solid: true),
    GlyphArc(12, 11.4, 4.6, math.pi * 0.18, math.pi * 0.64, role: GlyphRole.detail),
  ]);

  /// 音量开启 / speaker.wave.2
  static const volumeOn = Glyph([
    GlyphPolyline([
      GlyphVertex(4.0, 9.5, 0.8),
      GlyphVertex(7.8, 9.5, 0.6),
      GlyphVertex(12.2, 5.6, 0.9),
      GlyphVertex(12.2, 18.4, 0.9),
      GlyphVertex(7.8, 14.5, 0.6),
      GlyphVertex(4.0, 14.5, 0.8),
    ], closed: true),
    GlyphArc(12.6, 12.0, 3.6, -0.85, 1.7, role: GlyphRole.line),
    GlyphArc(12.6, 12.0, 6.8, -0.85, 1.7, role: GlyphRole.line),
  ]);

  /// 静音 / speaker.slash
  static const volumeOff = Glyph([
    GlyphPolyline([
      GlyphVertex(4.0, 9.5, 0.8),
      GlyphVertex(7.8, 9.5, 0.6),
      GlyphVertex(12.2, 5.6, 0.9),
      GlyphVertex(12.2, 18.4, 0.9),
      GlyphVertex(7.8, 14.5, 0.6),
      GlyphVertex(4.0, 14.5, 0.8),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(15.6, 9.0),
      GlyphVertex(20.4, 15.0),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(20.4, 9.0),
      GlyphVertex(15.6, 15.0),
    ], role: GlyphRole.line),
  ]);

  /// @ 艾特 / at（评论区输入框）
  static const at = Glyph([
    GlyphCircle(12, 12, 3.6),
    GlyphArc(12, 12, 8.2, math.pi * 0.25, math.pi * 1.75, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15.6, 9.2),
      GlyphVertex(15.6, 13.8, 1.6),
      GlyphVertex(18.6, 14.8, 1.4),
      GlyphVertex(20.2, 12.0),
    ], role: GlyphRole.line),
  ]);
}
