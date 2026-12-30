// SPDX-License-Identifier: GPL-3.0-only
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/widgets.dart';

/// iOS 端 SF Symbols 的 CupertinoIcons 一一映射（Flutter 官方 Apple 风格图标字体）。
/// 禁止手绘/自造图标：每个常量都标注了 Awe iOS 源码中对应的 symbol 名称。
abstract final class AweGlyphs {
  /// magnifyingglass
  static const IconData search = CupertinoIcons.search;

  /// chevron.backward
  static const IconData back = CupertinoIcons.chevron_back;

  /// chevron.forward
  static const IconData chevronForward = CupertinoIcons.chevron_forward;

  /// chevron.down
  static const IconData chevronDown = CupertinoIcons.chevron_down;

  /// chevron.up
  static const IconData chevronUp = CupertinoIcons.chevron_up;

  /// xmark
  static const IconData close = CupertinoIcons.xmark;

  /// ellipsis
  static const IconData more = CupertinoIcons.ellipsis;

  /// checkmark
  static const IconData check = CupertinoIcons.check_mark;

  /// square.grid.2x2
  static const IconData dashboard = CupertinoIcons.square_grid_2x2;
  static const IconData wall = dashboard;
  static const IconData grid = dashboard;

  /// arrow.up
  static const IconData arrowUp = CupertinoIcons.arrow_up;

  /// play.fill
  static const IconData play = CupertinoIcons.play_fill;

  /// pause.fill
  static const IconData pause = CupertinoIcons.pause_fill;

  /// forward.fill（倍速锁定）
  static const IconData forward = CupertinoIcons.forward_fill;

  /// lock.fill
  static const IconData lock = CupertinoIcons.lock_fill;

  /// lock.open
  static const IconData lockOpen = CupertinoIcons.lock_open;

  /// slider.horizontal.3
  static const IconData sliders = CupertinoIcons.slider_horizontal_3;

  /// arrow.clockwise
  static const IconData refresh = CupertinoIcons.arrow_clockwise;

  /// gauge.with.dots.needle.67percent
  static const IconData speed = CupertinoIcons.gauge;

  /// trash
  static const IconData trash = CupertinoIcons.trash;

  /// photo
  static const IconData photo = CupertinoIcons.photo;

  /// photo.on.rectangle
  static const IconData photos = CupertinoIcons.photo_on_rectangle;

  /// sparkles
  static const IconData sparkle = CupertinoIcons.sparkles;

  /// cloud.and.arrow.down
  static const IconData cloudDownload = CupertinoIcons.cloud_download;

  /// square.and.arrow.down
  static const IconData download = CupertinoIcons.square_arrow_down;

  /// headphones
  static const IconData headphones = CupertinoIcons.headphones;

  /// sparkles.tv
  static const IconData sparklesTv = CupertinoIcons.sparkles;

  /// hand.thumbsdown
  static const IconData thumbsDown = CupertinoIcons.hand_thumbsdown;

  /// bookmark.fill
  static const IconData bookmark = CupertinoIcons.bookmark_fill;

  /// square.and.arrow.up
  static const IconData share = CupertinoIcons.share;

  /// arrowshape.turn.up.right.fill
  static const IconData shareFill =
      CupertinoIcons.arrowshape_turn_up_right_fill;

  /// bubble
  static const IconData message = CupertinoIcons.bubble_left;

  /// person
  static const IconData person = CupertinoIcons.person;

  /// person.fill
  static const IconData personFill = CupertinoIcons.person_fill;

  /// heart
  static const IconData heartOutline = CupertinoIcons.heart;

  /// heart.fill
  static const IconData heart = CupertinoIcons.heart_fill;

  /// gearshape
  static const IconData settings = CupertinoIcons.gear_alt;

  /// eye.slash（清屏）
  static const IconData clean = CupertinoIcons.eye_slash;

  /// arrow.up.left.and.arrow.down.right
  static const IconData expand = CupertinoIcons.arrow_up_left_arrow_down_right;

  /// star.fill
  static const IconData star = CupertinoIcons.star_fill;

  /// face.smiling
  static const IconData smile = CupertinoIcons.smiley;

  /// speaker.wave.3.fill
  static const IconData volumeOn = CupertinoIcons.speaker_3_fill;

  /// speaker.slash.fill
  static const IconData volumeOff = CupertinoIcons.speaker_slash_fill;

  /// at
  static const IconData at = CupertinoIcons.at;

  /// bell.slash.fill
  static const IconData bellSlash = CupertinoIcons.bell_slash_fill;

  /// ellipsis.message / ellipsis.circle
  static const IconData ellipsisMessage = CupertinoIcons.ellipsis_circle;
  static const IconData moreCircle = CupertinoIcons.ellipsis_circle;

  /// arrow.up.right
  static const IconData arrowUpRight = CupertinoIcons.arrow_up_right;

  /// arrow.up.to.line
  static const IconData arrowUpToLine = CupertinoIcons.arrow_up_to_line;

  /// location
  static const IconData location = CupertinoIcons.location;

  /// waveform
  static const IconData waveform = CupertinoIcons.waveform;

  /// timer
  static const IconData timer = CupertinoIcons.timer;

  /// list.bullet
  static const IconData listBullet = CupertinoIcons.list_bullet;

  /// line.3.horizontal
  static const IconData lineHorizontal3 = CupertinoIcons.line_horizontal_3;

  /// line.3.horizontal.decrease
  static const IconData lineHorizontal3Decrease =
      CupertinoIcons.line_horizontal_3_decrease;

  /// 表情面板：从笑脸切回键盘
  static const IconData keyboard = CupertinoIcons.keyboard;

  /// 表情面板退格
  static const IconData deleteBackward = CupertinoIcons.delete_left;
}
