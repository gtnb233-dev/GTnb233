import 'package:flutter/material.dart';

import 'tokens.dart';
import 'ui_style.dart';

/// 桌面端与安卓端共享的 Graphite 石墨炭灰阶梯色域常量。
const Color kGraphiteDarkCanvas = Color(0xFF0B0C0E);
const Color kGraphiteDarkFrame = Color(0xFF141517);
const Color kGraphiteDarkGroup = Color(0xFF1C1C1E);
const Color kGraphiteDarkFill = Color(0xFF232325);
const Color kGraphiteDarkLine = Color(0xFF2B2C30);

const Color kGraphiteLightCanvas = Color(0xFFFAFAFB);
const Color kGraphiteLightFrame = Color(0xFFF1F2F4);
const Color kGraphiteLightGroup = Color(0xFFFFFFFF);
const Color kGraphiteLightFill = Color(0xFFF4F4F5);
const Color kGraphiteLightLine = Color(0xFFDADCE1);

/// 为默认经典风格（[UiStyle.classic] 且未启用莫奈取色）应用桌面端 Graphite 阶梯色域，
/// 消除安卓端纯黑死黑块并保持卡片 1px 细线描边；Miuix / Material 或莫奈 tonal 模式保持原色板。
ThemeData workspaceTheme(
  ThemeData theme, {
  UiStyle style = UiStyle.classic,
  bool monet = false,
}) {
  if (style.isTonal || monet) {
    return theme;
  }
  final dark = theme.brightness == Brightness.dark;
  final canvas = dark ? kGraphiteDarkCanvas : kGraphiteLightCanvas;
  final frame = dark ? kGraphiteDarkFrame : kGraphiteLightFrame;
  final group = dark ? kGraphiteDarkGroup : kGraphiteLightGroup;
  final fill = dark ? kGraphiteDarkFill : kGraphiteLightFill;
  final line = dark ? kGraphiteDarkLine : kGraphiteLightLine;
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(Radii.field),
    borderSide: BorderSide(color: line, width: 1.0),
  );
  return theme.copyWith(
    scaffoldBackgroundColor: canvas,
    colorScheme: theme.colorScheme.copyWith(
      surface: group,
      surfaceContainerLowest: frame,
      surfaceContainerLow: group,
      surfaceContainer: fill,
      outlineVariant: line,
    ),
    cardTheme: theme.cardTheme.copyWith(
      color: group,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: line, width: 1.0),
      ),
    ),
    dividerTheme: theme.dividerTheme.copyWith(color: line),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        elevation: 0,
        shape: const StadiumBorder(),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 40),
        elevation: 0,
        side: BorderSide(color: line, width: 1.0),
        shape: const StadiumBorder(),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: const StadiumBorder()),
    ),
    chipTheme: theme.chipTheme.copyWith(
      shape: const StadiumBorder(),
      side: BorderSide(color: line, width: 1.0),
    ),
    inputDecorationTheme: theme.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: fill,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
      ),
    ),
  );
}
