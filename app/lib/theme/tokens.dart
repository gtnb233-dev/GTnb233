import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

const double kSidebarNavigationMinWidth = 720;
const double kTopBarTopInset = 12;
const double kTopBarHeight = 44;
const double kTopBarButtonSize = 40;
const double kSidebarExpandedWidth = 280;
const double kSidebarIconSlotWidth = 24;
const TextHeightBehavior kSurveyTextHeightBehavior = TextHeightBehavior(
  applyHeightToFirstAscent: false,
  applyHeightToLastDescent: false,
  leadingDistribution: TextLeadingDistribution.even,
);

/// Survey GT 设计系统的 4dp 间距网格。
abstract final class Insets {
  static const double xxs = 2;
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;

  /// 内容最大宽度：桌面上避免卡片被拉成长条。
  static const double contentMaxWidth = 1080;
}

/// Unslop 嵌套圆角档位（R_inner = R_outer - Padding，最小不低于 4）。
///
/// 键帽/小标签 6 · 输入框/按钮/列表行 8 · 卡片 12 · 面板/弹窗 16。
abstract final class Radii {
  static const double chip = 6;
  static const double field = 8;
  static const double card = 12;
  static const double sheet = 16;
  static const double dock = 24;
  static const double pushAside = 28;
  static const double pill = 999;

  static double concentric(double outer, double padding, {double min = 6.0}) =>
      math.max(outer - padding, min);

  static BorderRadius concentricBorder(
    double outer,
    double padding, {
    double min = 6.0,
  }) =>
      BorderRadius.circular(concentric(outer, padding, min: min));

  static ContinuousRectangleBorder continuousShape(
    double radius, {
    BorderSide side = BorderSide.none,
  }) =>
      ContinuousRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: side,
      );
}

/// Atrium 文字层级透明度。
abstract final class TextOpacity {
  static const double primary = 0.94;
  static const double secondary = 0.70;
  static const double muted = 0.52;
}

/// 工具页三级字号阶梯（每页最多 3 个字号层级）。
abstract final class ToolTextScale {
  static const double title = 17.0;
  static const double body = 14.0;
  static const double meta = 12.0;
}

/// Unslop Graphite 中性色阶与克制语义色（Chrome 安静中性，仅图表与核心读数突出色彩）。
abstract final class IosColors {
  static const Color tealLight = Color(0xFF0D9488);
  static const Color tealDark = Color(0xFF2DD4BF);

  static Color teal(Brightness b) =>
      b == Brightness.dark ? tealDark : tealLight;

  /// 唯一主交互强调色：测绘蓝 #1D63ED / 深色 #4F8BFF
  static const Color systemBlueLight = Color(0xFF1D63ED);
  static const Color systemBlueDark = Color(0xFF4F8BFF);

  /// 语义色（收敛到 Graphite 体系内）：合格 / 预警 / 超限
  static const Color systemGreenLight = Color(0xFF16A34A);
  static const Color systemGreenDark = Color(0xFF4CC38A);

  static const Color systemOrangeLight = Color(0xFFD97706);
  static const Color systemOrangeDark = Color(0xFFF59E0B);

  static const Color systemRedLight = Color(0xFFDC2626);
  static const Color systemRedDark = Color(0xFFE5484D);

  static const Color systemIndigoLight = Color(0xFF52525B);
  static const Color systemIndigoDark = Color(0xFFA1A1AA);

  static const Color systemPurpleLight = Color(0xFF52525B);
  static const Color systemPurpleDark = Color(0xFFA1A1AA);

  /// Graphite 阶梯表面：浅色 #FAFAFA / 深色 #141415（侧栏最深层 #18181A）
  static const Color lightGroupedBg = Color(0xFFFAFAFA);
  static const Color darkGroupedBg = Color(0xFF141415);
  static const Color darkSidebarBg = Color(0xFF18181A);

  /// 哑光卡片层：浅色纯白 #FFFFFF / 深色 #1C1C1E
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color darkCard = Color(0xFF1C1C1E);

  /// 抬升/输入凹槽层：浅色 #F4F4F5 / 深色 #232325
  static const Color lightFill = Color(0xFFF4F4F5);
  static const Color lightTertiary = Color(0xFFECECEE);
  static const Color darkTertiary = Color(0xFF232325);
  static const Color darkQuaternary = Color(0xFF2C2C30);

  /// 8% 低透明度细线描边（Hairline）
  static const Color lightSeparator = Color(0x14171717);
  static const Color darkSeparator = Color(0x14EDEDED);

  /// 三级中性文字：Primary / Secondary / Muted
  static const Color _lightLabelBase = Color(0xFF101828);
  static const Color _darkLabelBase = Color(0xFFEDEDED);
  static const Color lightSecondaryLabel = Color(0xFF525252);
  static const Color darkSecondaryLabel = Color(0xFFA1A1A6);
  static const Color lightMutedLabel = Color(0xFF737373);
  static const Color darkMutedLabel = Color(0xFF85858B);

  static Color labelPrimary(Brightness b) =>
      (b == Brightness.dark ? _darkLabelBase : _lightLabelBase)
          .withValues(alpha: TextOpacity.primary);

  static Color labelSecondary(Brightness b) =>
      (b == Brightness.dark ? _darkLabelBase : _lightLabelBase)
          .withValues(alpha: TextOpacity.secondary);

  static Color labelMuted(Brightness b) =>
      (b == Brightness.dark ? _darkLabelBase : _lightLabelBase)
          .withValues(alpha: TextOpacity.muted);

  /// 键盘/输入聚焦框（无外发光）
  static const Color focusHaloLight = Color(0x241D63ED);
  static const Color focusHaloDark = Color(0x2E4F8BFF);

  static Color focusHalo(Brightness b) =>
      b == Brightness.dark ? focusHaloDark : focusHaloLight;

  static Color blue(Brightness b) =>
      b == Brightness.dark ? systemBlueDark : systemBlueLight;

  static Color green(Brightness b) =>
      b == Brightness.dark ? systemGreenDark : systemGreenLight;

  static Color orange(Brightness b) =>
      b == Brightness.dark ? systemOrangeDark : systemOrangeLight;

  static Color red(Brightness b) =>
      b == Brightness.dark ? systemRedDark : systemRedLight;

  static Color indigo(Brightness b) =>
      b == Brightness.dark ? systemIndigoDark : systemIndigoLight;

  static Color purple(Brightness b) =>
      b == Brightness.dark ? systemPurpleDark : systemPurpleLight;

  static Color separator(Brightness b) =>
      b == Brightness.dark ? darkSeparator : lightSeparator;
}

/// 物理临界阻尼弹簧曲线（k = 380, ζ = 1.00，零过冲、收口干脆）。
class _CriticallyDampedSpringCurve extends Curve {
  const _CriticallyDampedSpringCurve();

  static final SpringSimulation _sim = SpringSimulation(
    SpringDescription.withDampingRatio(
      mass: 1.0,
      stiffness: 380.0,
      ratio: 1.0,
    ),
    0.0,
    1.0,
    0.0,
  );

  @override
  double transformInternal(double t) {
    // 归一化 0..1 映射到 0..0.34s 物理收敛窗口，末端精确锁 1.0。
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    return _sim.x(t * 0.34).clamp(0.0, 1.0);
  }
}

/// 统一临界阻尼物理动效常量（k = 380, ζ = 1.00，零过冲工具感）。
abstract final class Motion {
  static const Duration quick = Duration(milliseconds: 140);
  static const Duration base = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 280);
  static const Duration enter = Duration(milliseconds: 220);
  static const Duration exit = Duration(milliseconds: 140);
  static const Duration sheetEnter = Duration(milliseconds: 260);
  static const Duration sheetExit = Duration(milliseconds: 150);
  static const Duration draftToastHold = Duration(milliseconds: 1600);
  static const Curve ease = _CriticallyDampedSpringCurve();
  static const Curve spring = _CriticallyDampedSpringCurve();
  static const Curve exitCurve = Curves.easeOutCubic;

  /// 供原生物理动画控制器直接使用的临界阻尼弹簧参数。
  static final SpringDescription criticalSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 380.0,
    ratio: 1.0,
  );
}

const String kSurveyMono = 'JetBrains Mono';

/// 数字文本样式：等宽数位，避免数值跳动时字符宽度变化。
TextStyle monoNumber(
  BuildContext context, {
  double size = 22,
  FontWeight weight = FontWeight.w600,
  Color? color,
}) {
  final theme = Theme.of(context);
  return (theme.textTheme.titleLarge ?? const TextStyle()).copyWith(
    fontFamily: kSurveyMono,
    fontFamilyFallback: const ['Noto Sans SC'],
    fontSize: size,
    fontWeight: weight,
    color: color ?? theme.colorScheme.onSurface,
    fontFeatures: const [FontFeature.tabularFigures()],
    letterSpacing: -0.2,
    leadingDistribution: TextLeadingDistribution.even,
  );
}
