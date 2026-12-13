import 'package:flutter/material.dart';

import '../../l10n/survey_strings.dart';
import '../../theme/tokens.dart';

/// Captures a stable pre-edit calculation snapshot so users can see
/// before/after deltas and undo trial edits with a single tap.
class CalculationDiffSnapshot {
  const CalculationDiffSnapshot({required this.summary, required this.fields, this.ok});

  final String summary;
  final Map<String, String> fields;
  final bool? ok;
}

/// Compact banner showing before/after calculation delta with one-click undo.
class CalculationDiffBanner extends StatelessWidget {
  const CalculationDiffBanner({super.key, required this.previousSummary, required this.currentSummary, required this.onUndo, this.previousOk, this.currentOk});

  final String previousSummary;
  final String currentSummary;
  final bool? previousOk;
  final bool? currentOk;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final improved = previousOk == false && currentOk == true;
    final regressed = previousOk == true && currentOk == false;
    final tint = improved ? const Color(0xFF10B981) : (regressed ? scheme.error : scheme.primary);
    return Container(
        key: const ValueKey('calc-diff-banner'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: tint.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: tint.withValues(alpha: 0.25))),
        child: Row(children: [
          Icon(improved ? Icons.trending_up_rounded : (regressed ? Icons.warning_amber_rounded : Icons.compare_arrows_rounded), size: 16, color: tint),
          const SizedBox(width: 8),
          Expanded(
              child: Text('${context.tr('试改对比')}: $previousSummary → $currentSummary',
                  style: TextStyle(fontSize: 12, color: scheme.onSurface, height: 1.3), maxLines: 2, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 6),
          TextButton(
              key: const ValueKey('calc-diff-undo-btn'),
              onPressed: onUndo,
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              child: Text(context.tr('撤销试改'), style: const TextStyle(fontSize: 12)))
        ]));
  }
}

/// Diagnostic banner surfaced when leveling or traverse closure exceeds tolerance.
class BlunderDiagnosisBanner extends StatelessWidget {
  const BlunderDiagnosisBanner({super.key, required this.diagnosisText, required this.suspectLabel, this.onLocate});

  final String diagnosisText;
  final String suspectLabel;
  final VoidCallback? onLocate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
        key: const ValueKey('blunder-diagnosis-banner'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
            color: scheme.errorContainer.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(12), border: Border.all(color: scheme.error.withValues(alpha: 0.35))),
        child: Row(children: [
          Icon(Icons.troubleshoot_rounded, size: 18, color: scheme.error),
          const SizedBox(width: 8),
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('粗差自动定位诊断'), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.error)),
            const SizedBox(height: 2),
            Text(diagnosisText, style: TextStyle(fontSize: 12.5, color: scheme.onSurface, height: 1.35))
          ])),
          if (onLocate != null) ...[
            const SizedBox(width: Insets.xs),
            FilledButton.tonal(
                key: const ValueKey('blunder-locate-btn'),
                onPressed: onLocate,
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), minimumSize: const Size(0, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                child: Text(suspectLabel, style: const TextStyle(fontSize: 12)))
          ]
        ]));
  }
}

/// Auto-advances focus when a field reaches its target digit length
/// (e.g., 4-digit mm staff reading like "1571" or 2-digit DMS minute/second).
void maybeAutoAdvanceField({required BuildContext context, required String value, required int targetDigits, required bool enabled, FocusNode? nextFocus}) {
  if (!enabled) return;
  final trimmed = value.trim();
  if (trimmed.length != targetDigits) return;
  for (var i = 0; i < trimmed.length; i++) {
    final c = trimmed.codeUnitAt(i);
    if (c < 48 || c > 57) return;
  }
  if (nextFocus != null) {
    nextFocus.requestFocus();
  } else {
    FocusScope.of(context).nextFocus();
  }
}

/// Clean progressive-disclosure container for secondary calculation tables,
/// station breakdowns, and detailed steps. Collapsed by default so calculation
/// pages stay uncluttered and scannable; tap to expand full details on demand.
class CollapsibleDetailCard extends StatefulWidget {
  const CollapsibleDetailCard({
    super.key,
    required this.title,
    required this.child,
    this.badge,
    this.subtitle,
    this.icon = Icons.table_rows_outlined,
    this.trailing,
    this.initiallyExpanded = false,
    this.contentPadding = const EdgeInsets.fromLTRB(Insets.m, 0, Insets.m, Insets.m),
  });

  final String title;
  final String? badge;
  final String? subtitle;
  final IconData icon;
  final Widget? trailing;
  final Widget child;
  final bool initiallyExpanded;
  final EdgeInsetsGeometry contentPadding;

  @override
  State<CollapsibleDetailCard> createState() => _CollapsibleDetailCardState();
}

class _CollapsibleDetailCardState extends State<CollapsibleDetailCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final border = scheme.outlineVariant.withValues(alpha: isDark ? 0.32 : 0.55);
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: border, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Insets.m, vertical: 11),
              child: Row(
                children: [
                  Icon(widget.icon, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              context.tr(widget.title),
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (widget.badge != null && widget.badge!.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  widget.badge!,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.primary,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                        ),
                        if (widget.subtitle != null && widget.subtitle!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              context.tr(widget.subtitle!),
                              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (widget.trailing != null && _expanded) ...[
                    const SizedBox(width: 6),
                    widget.trailing!,
                  ],
                  const SizedBox(width: 6),
                  Text(
                    context.tr(_expanded ? '收起' : '展开明细'),
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(width: 2),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Divider(height: 1, thickness: 0.6, color: border),
                const SizedBox(height: Insets.s),
                Padding(padding: widget.contentPadding, child: widget.child),
              ],
            ),
            crossFadeState: _expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 180),
            sizeCurve: Curves.easeOutCubic,
          ),
        ],
      ),
    );
  }
}
