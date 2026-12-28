// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 为 prism_ui 组件（PopupAnchor / Dialog / SearchField / 文本选择菜单等）
/// 提供必需的 UiLocalizations 中文实现，修复右上角 PopupAnchor 点击时因缺少 delegate 抛空指针导致无法展开的问题。
class AweUiLocalizations extends UiLocalizations {
  const AweUiLocalizations();

  static const LocalizationsDelegate<UiLocalizations> delegate =
      _AweUiLocalizationsDelegate();

  @override
  String get back => '返回';

  @override
  String get cancel => '取消';

  @override
  String get clearSearch => '清空搜索';

  @override
  String get close => '关闭';

  @override
  String get copy => '复制';

  @override
  String get cut => '剪切';

  @override
  String get dialog => '弹窗';

  @override
  String get hidePassword => '隐藏密码';

  @override
  String get more => '更多';

  @override
  String get noSearchResults => '暂无搜索结果';

  @override
  String get paste => '粘贴';

  @override
  String get reset => '重置';

  @override
  String get select => '选择';

  @override
  String get search => '搜索';

  @override
  String get selectAll => '全选';

  @override
  String get showLess => '收起';

  @override
  String get showMore => '展开';

  @override
  String get showPassword => '显示密码';

  @override
  String get sort => '排序';

  @override
  String get submit => '提交';
}

class _AweUiLocalizationsDelegate
    extends LocalizationsDelegate<UiLocalizations> {
  const _AweUiLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<UiLocalizations> load(Locale locale) =>
      SynchronousFuture<UiLocalizations>(const AweUiLocalizations());

  @override
  bool shouldReload(_AweUiLocalizationsDelegate old) => false;
}
