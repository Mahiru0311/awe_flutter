// SPDX-License-Identifier: GPL-3.0-only
import 'package:prism_ui/icons/icons.dart';

/// 仿 FlClash AppGlyphs：基于 prism_ui 的矢量 Glyph 定义，
/// 原生支持 GlyphIcon、AnimatedGlyph 填充动画与 NavigationDock 透镜放大。
abstract final class AweGlyphs {
  static const search = Glyphs.search;
  static const back = Glyphs.chevronBack;
  static const chevronForward = Glyphs.chevronForward;
  static const chevronDown = Glyphs.chevronDown;
  static const close = Glyphs.close;
  static const more = Glyphs.more;
  static const check = Glyphs.check;

  /// 首页瀑布流
  static const wall = Glyph([
    GlyphBox(3.5, 3.5, 10.5, 12.5, 2.2),
    GlyphBox(13.5, 3.5, 20.5, 9.5, 2.2),
    GlyphBox(13.5, 12.5, 20.5, 20.5, 2.2),
    GlyphBox(3.5, 15.5, 10.5, 20.5, 2.2),
  ]);

  /// 视频流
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

  /// 锁定（SpeedHold 下滑锁定）
  static const lock = Glyph([
    GlyphBox(5.5, 10.5, 18.5, 20.0, 2.5),
    GlyphPolyline([
      GlyphVertex(8.2, 10.5),
      GlyphVertex(8.2, 7.2, 3.2),
      GlyphVertex(15.8, 7.2, 3.2),
      GlyphVertex(15.8, 10.5),
    ]),
  ]);

  /// 工具滑杆（CornerButtons 顶部按钮）
  static const sliders = Glyph([
    GlyphPolyline([GlyphVertex(4.0, 7.0), GlyphVertex(20.0, 7.0)]),
    GlyphPolyline([GlyphVertex(4.0, 12.0), GlyphVertex(20.0, 12.0)]),
    GlyphPolyline([GlyphVertex(4.0, 17.0), GlyphVertex(20.0, 17.0)]),
    GlyphCircle(9.0, 7.0, 1.8, role: GlyphRole.detail),
    GlyphCircle(15.5, 12.0, 1.8, role: GlyphRole.detail),
    GlyphCircle(10.5, 17.0, 1.8, role: GlyphRole.detail),
  ]);

  /// 刷新（SearchHome 换一换）
  static const refresh = Glyph([
    GlyphPolyline([
      GlyphVertex(18.5, 9.0, 6.0),
      GlyphVertex(12.0, 4.5, 6.0),
      GlyphVertex(5.2, 10.5, 6.0),
      GlyphVertex(9.5, 18.5, 6.0),
      GlyphVertex(17.8, 15.8, 3.0),
    ]),
    GlyphPolyline([
      GlyphVertex(15.5, 9.2),
      GlyphVertex(19.0, 9.2),
      GlyphVertex(19.0, 5.8),
    ]),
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
    ]),
    GlyphPolyline([
      GlyphVertex(8.0, 8.2),
      GlyphVertex(12.0, 4.2, 0.8),
      GlyphVertex(16.0, 8.2),
    ]),
    GlyphPolyline([
      GlyphVertex(5.5, 13.0),
      GlyphVertex(5.5, 19.0, 1.8),
      GlyphVertex(18.5, 19.0, 1.8),
      GlyphVertex(18.5, 13.0),
    ]),
  ]);

  /// 消息气泡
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

  /// 我 / 个人中心
  static const person = Glyph([
    GlyphCircle(12.0, 8.2, 3.8),
    GlyphPolyline([
      GlyphVertex(5.0, 19.8, 1.2),
      GlyphVertex(6.5, 15.8, 2.8),
      GlyphVertex(12.0, 14.2, 2.0),
      GlyphVertex(17.5, 15.8, 2.8),
      GlyphVertex(19.0, 19.8, 1.2),
    ]),
  ]);

  /// 点赞爱心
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

  /// 设置
  static const settings = Glyph([
    GlyphCircle(12.0, 12.0, 8.2),
    GlyphCircle(12.0, 12.0, 3.2, role: GlyphRole.detail),
  ]);

  /// 清屏 / 专注
  static const clean = Glyph([
    GlyphPolyline([
      GlyphVertex(4.5, 9.0),
      GlyphVertex(4.5, 4.5, 1.5),
      GlyphVertex(9.0, 4.5),
    ]),
    GlyphPolyline([
      GlyphVertex(15.0, 4.5),
      GlyphVertex(19.5, 4.5, 1.5),
      GlyphVertex(19.5, 9.0),
    ]),
    GlyphPolyline([
      GlyphVertex(19.5, 15.0),
      GlyphVertex(19.5, 19.5, 1.5),
      GlyphVertex(15.0, 19.5),
    ]),
    GlyphPolyline([
      GlyphVertex(9.0, 19.5),
      GlyphVertex(4.5, 19.5, 1.5),
      GlyphVertex(4.5, 15.0),
    ]),
  ]);

  /// 向上展开
  static const expand = Glyph([
    GlyphPolyline([
      GlyphVertex(6.5, 14.5),
      GlyphVertex(12.0, 9.0, 1.2),
      GlyphVertex(17.5, 14.5),
    ]),
  ]);
}
