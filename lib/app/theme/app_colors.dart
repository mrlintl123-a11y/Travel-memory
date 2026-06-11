import 'package:flutter/material.dart';

/// 地图记忆感配色：全局稳定，行程颜色由回忆调色盘叠加。
class AppColors {
  AppColors._();

  // 主色 - 莫兰迪绿
  static const Color primary = Color(0xFF6B9080);
  static const Color primaryLight = Color(0xFFCFE1B9);
  static const Color primaryDark = Color(0xFF3A5A40);

  // 辅色
  static const Color secondary = Color(0xFFE2C275);
  static const Color accent = Color(0xFFE07A5F);

  // 中性色
  static const Color background = Color(0xFFF7F8F2);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceAlt = Color(0xFFEEF1EB);
  static const Color divider = Color(0xFFE3E8DF);
  static const Color paper = Color(0xFFFBFCF7);

  // 文字
  static const Color textPrimary = Color(0xFF1F2A24);
  static const Color textSecondary = Color(0xFF6B7568);
  static const Color textTertiary = Color(0xFFA5ADA1);
  static const Color textOnPrimary = Color(0xFFFFFFFF);

  // 状态
  static const Color success = Color(0xFF6B9080);
  static const Color warning = Color(0xFFE2C275);
  static const Color error = Color(0xFFCB6049);
  static const Color info = Color(0xFF7DA9C4);

  // 地图足迹
  static const Color footprintVisited = Color(0xFF6B9080);
  static const Color footprintPlan = Color(0xFFE2C275);
  static const Color footprintCurrent = Color(0xFFE07A5F);

  // 地图记忆感组件 token
  static const Color memoryPhotoBadge = Color(0xFFE2C275);
  static const Color memoryRoute = Color(0xFF7DA9C4);
  static const Color memorySticker = Color(0xFFFFF5D8);
  static const Color memoryMapTint = Color(0xFFEFF4EA);
  static const Color posterPaper = Color(0xFFFBFCF7);
}
