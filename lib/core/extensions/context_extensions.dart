import 'package:flutter/material.dart';

extension BuildContextExtension on BuildContext {
  /// 屏幕宽度
  double get screenWidth => MediaQuery.sizeOf(this).width;

  /// 屏幕高度
  double get screenHeight => MediaQuery.sizeOf(this).height;

  /// 顶部安全区
  double get topPadding => MediaQuery.paddingOf(this).top;

  /// 底部安全区
  double get bottomPadding => MediaQuery.paddingOf(this).bottom;

  /// 主题
  ThemeData get theme => Theme.of(this);

  /// 颜色
  ColorScheme get colors => Theme.of(this).colorScheme;

  /// 隐藏键盘
  void hideKeyboard() => FocusScope.of(this).unfocus();
}
