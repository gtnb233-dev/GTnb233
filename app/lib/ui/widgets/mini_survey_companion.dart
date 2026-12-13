import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:survey_core/survey_core.dart';

import '../../l10n/survey_strings.dart';
import '../../state/activity_tracker.dart';
import '../../state/control_points.dart';
import '../../state/settings.dart';
import '../../theme/tokens.dart';
import 'overlays.dart';

/// Shows the compact Mini Surveying Quick-Calc Companion popup (Windows Ctrl+Shift+M
/// or tapping the optional pixel-art surveying badge).
Future<void> showMiniSurveyCompanion(BuildContext context) {
  return SurveyModal.show<void>(context, title: '迷你测绘快捷窗', subtitle: '快速算式 · 度分秒 · 两点反算 · 控制点速查', maxWidth: 460, child: const _MiniCompanionBody());
}

class _MiniCompanionBody extends StatefulWidget {
  const _MiniCompanionBody();

  @override
  State<_MiniCompanionBody> createState() => _MiniCompanionBodyState();
}

class _MiniCompanionBodyState extends State<_MiniCompanionBody> {
  int _tab = 0; // 0: expr/dms, 1: quick inverse, 2: control points
  final _exprCtrl = TextEditingController();
  final _ax = TextEditingController(text: '1000');
  final _ay = TextEditingController(text: '2000');
  final _bx = TextEditingController(text: '1120.5');
  final _by = TextEditingController(text: '2085.3');
  final _cpQuery = TextEditingController();
  String _exprResult = '';
  String _dmsPreview = '';

  @override
  void dispose() {
    _exprCtrl.dispose();
    _ax.dispose();
    _ay.dispose();
    _bx.dispose();
    _by.dispose();
    _cpQuery.dispose();
    super.dispose();
  }

  void _evalExpr(String raw) {
    final text = raw.trim();
    if (text.isEmpty) {
      setState(() {
        _exprResult = '';
        _dmsPreview = '';
      });
      return;
    }
    try {
      final v = ExpressionEvaluator.evaluate(text);
      setState(() {
        _exprResult = fmt(v, 6);
        _dmsPreview = fmtAngle(v, secDigits: 1);
      });
    } catch (_) {
      try {
        final deg = parseAngle(text, mode: AngleInputMode.dmsCompact);
        setState(() {
          _exprResult = '${fmt(deg, 6)}°';
          _dmsPreview = fmtAngle(deg, secDigits: 1);
        });
      } catch (_) {
        setState(() {
          _exprResult = '';
          _dmsPreview = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cpStore = ControlPointScope.maybeOf(context);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedButton<int>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            ButtonSegment(value: 0, label: Text(context.tr('快算/度分秒'))),
            ButtonSegment(value: 1, label: Text(context.tr('两点快反算'))),
            ButtonSegment(value: 2, label: Text(context.tr('控制点速查')))
          ],
          selected: {_tab},
          onSelectionChanged: (v) => setState(() => _tab = v.first)),
      const SizedBox(height: Insets.m),
      if (_tab == 0) ...[
        TextField(
            key: const ValueKey('mini-companion-expr'),
            controller: _exprCtrl,
            autofocus: true,
            decoration: InputDecoration(isDense: true, labelText: context.tr('算式或紧凑度分秒 (如 35.1739 或 sqrt(3^2+4^2))')),
            onChanged: _evalExpr),
        if (_exprResult.isNotEmpty) ...[
          const SizedBox(height: Insets.s),
          Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(10)),
              child: Row(children: [
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SelectableText(_exprResult,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: scheme.primary, fontFeatures: const [FontFeature.tabularFigures()])),
                  Text('DMS: $_dmsPreview', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))
                ])),
                IconButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _exprResult));
                      SurveyToast.success(context, '已复制结果');
                    },
                    icon: const Icon(Icons.copy_outlined, size: 18))
              ]))
        ]
      ] else if (_tab == 1) ...[
        Row(children: [
          Expanded(child: TextField(controller: _ax, decoration: const InputDecoration(isDense: true, labelText: 'XA'), onChanged: (_) => setState(() {}))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _ay, decoration: const InputDecoration(isDense: true, labelText: 'YA'), onChanged: (_) => setState(() {})))
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: TextField(controller: _bx, decoration: const InputDecoration(isDense: true, labelText: 'XB'), onChanged: (_) => setState(() {}))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _by, decoration: const InputDecoration(isDense: true, labelText: 'YB'), onChanged: (_) => setState(() {})))
        ]),
        const SizedBox(height: Insets.s),
        Builder(builder: (_) {
          final ax = double.tryParse(_ax.text);
          final ay = double.tryParse(_ay.text);
          final bx = double.tryParse(_bx.text);
          final by = double.tryParse(_by.text);
          if (ax == null || ay == null || bx == null || by == null) {
            return Text(context.tr('请输入完整坐标'), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant));
          }
          final inv = inverse(Point2(ax, ay), Point2(bx, by));
          final summary = 'D = ${fmt(inv.distance, 3)} m  ·  α = ${fmtAzimuth(inv.azimuthDeg)}';
          return Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(10)),
              child: Row(children: [
                Expanded(
                    child: SelectableText(summary,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: scheme.primary, fontFeatures: const [FontFeature.tabularFigures()]))),
                IconButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: summary));
                      SurveyToast.success(context, '已复制反算成果');
                    },
                    icon: const Icon(Icons.copy_outlined, size: 18))
              ]));
        })
      ] else ...[
        TextField(
            controller: _cpQuery,
            decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 18), hintText: context.tr('搜索点名或分组')),
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 8),
        SizedBox(
            height: 160,
            child: Builder(builder: (_) {
              final q = _cpQuery.text.trim().toLowerCase();
              final pts = (cpStore?.points ?? const <ControlPoint>[]).where((p) => q.isEmpty || p.name.toLowerCase().contains(q) || p.group.toLowerCase().contains(q)).toList();
              if (pts.isEmpty) {
                return Center(child: Text(context.tr('暂无匹配控制点'), style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)));
              }
              return ListView.builder(
                  itemCount: pts.length,
                  itemBuilder: (_, i) {
                    final p = pts[i];
                    final line = '${p.name}, ${fmt(p.x, 3)}, ${fmt(p.y, 3)}${p.h != null ? ', ${fmt(p.h!, 3)}' : ''}';
                    return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(p.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        subtitle: Text('X=${fmt(p.x, 3)}  Y=${fmt(p.y, 3)}', style: const TextStyle(fontSize: 11.5)),
                        trailing: IconButton(
                            iconSize: 16,
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: line));
                              SurveyToast.success(context, '已复制 ${p.name}');
                            },
                            icon: const Icon(Icons.copy_outlined)));
                  });
            }))
      ]
    ]);
  }
}

/// Pure CustomPainter 12x12 pixel-art surveying instrument badge (Zero raster assets).
class PixelInstrumentBadge extends StatelessWidget {
  const PixelInstrumentBadge({super.key, required this.badge, this.size = 36, this.toleranceOk});

  final SurveyCompanionBadge badge;
  final double size;
  final bool? toleranceOk;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ringColor = switch (toleranceOk) { true => const Color(0xFF10B981), false => const Color(0xFFEF4444), null => scheme.primary };
    return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            shape: BoxShape.circle,
            border: Border.all(color: ringColor, width: 2),
            boxShadow: [BoxShadow(color: ringColor.withValues(alpha: 0.25), blurRadius: 8)]),
        padding: EdgeInsets.all(size * 0.18),
        child: CustomPaint(painter: _PixelArtPainter(badge: badge, primary: ringColor, ink: scheme.onSurface)));
  }
}

class _PixelArtPainter extends CustomPainter {
  const _PixelArtPainter({required this.badge, required this.primary, required this.ink});

  final SurveyCompanionBadge badge;
  final Color primary;
  final Color ink;

  static const Map<SurveyCompanionBadge, List<String>> _sprites = {
    SurveyCompanionBadge.totalStation: [
      '....PPPP....',
      '...PCCCCP...',
      '...PCCCCP...',
      '..PPPPPPPP..',
      '....IIII....',
      '....IIII....',
      '...I.II.I...',
      '..I..II..I..',
      '.I...II...I.',
      'I....II....I'
    ],
    SurveyCompanionBadge.level: [
      '............',
      '..PPPPPPPP..',
      '.PPCCCCCCPP.',
      '..PPPPPPPP..',
      '....IIII....',
      '...I.II.I...',
      '..I..II..I..',
      '.I...II...I.',
      'I....II....I',
      '............'
    ],
    SurveyCompanionBadge.rtk: [
      '....PPPP....',
      '...PPPPPP...',
      '....CCCC....',
      '.....II.....',
      '.....II.....',
      '....IIII....',
      '.....II.....',
      '.....II.....',
      '.....II.....',
      '....IIII....'
    ],
    SurveyCompanionBadge.theodolite: [
      '.....PP.....',
      '...PPCCPP...',
      '..PPCCCCPP..',
      '...PPPPPP...',
      '....IIII....',
      '...I.II.I...',
      '..I..II..I..',
      '.I...II...I.',
      'I....II....I',
      '............'
    ]
  };

  @override
  void paint(Canvas canvas, Size size) {
    final grid = _sprites[badge];
    if (grid == null) return;
    final rows = grid.length;
    final cols = grid.first.length;
    final pw = size.width / cols;
    final ph = size.height / rows;
    final paint = Paint();
    for (var r = 0; r < rows; r++) {
      final line = grid[r];
      for (var c = 0; c < cols; c++) {
        final ch = line[c];
        if (ch == '.') continue;
        paint.color = ch == 'P' ? primary : (ch == 'C' ? Colors.amberAccent : ink);
        canvas.drawRect(Rect.fromLTWH(c * pw, r * ph, pw + 0.3, ph + 0.3), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelArtPainter old) => old.badge != badge || old.primary != primary || old.ink != ink;
}

/// Optional floating companion badge overlay (renders nothing when badge == none).
class SurveyCompanionOverlay extends StatefulWidget {
  const SurveyCompanionOverlay({super.key, required this.child});
  final Widget child;

  @override
  State<SurveyCompanionOverlay> createState() => _SurveyCompanionOverlayState();
}

class _SurveyCompanionOverlayState extends State<SurveyCompanionOverlay> {
  Offset _offset = const Offset(16, 120);

  @override
  Widget build(BuildContext context) {
    final badge = SettingsScope.maybeOf(context)?.companionBadge ?? SurveyCompanionBadge.none;
    if (badge == SurveyCompanionBadge.none) return widget.child;
    return Stack(children: [
      widget.child,
      Positioned(
          right: _offset.dx,
          bottom: _offset.dy,
          child: ValueListenableBuilder<bool?>(
              valueListenable: SurveyActivityTracker.instance.liveToleranceOk,
              builder: (context, ok, _) => GestureDetector(
                  key: const ValueKey('survey-companion-badge'),
                  onPanUpdate: (d) => setState(() {
                        _offset = Offset((_offset.dx - d.delta.dx).clamp(8.0, 260.0), (_offset.dy - d.delta.dy).clamp(72.0, 420.0));
                      }),
                  onTap: () => showMiniSurveyCompanion(context),
                  child: PixelInstrumentBadge(badge: badge, size: 42, toleranceOk: ok))))
    ]);
  }
}
