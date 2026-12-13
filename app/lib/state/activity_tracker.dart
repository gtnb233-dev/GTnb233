import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local offline surveyor activity & tolerance telemetry store.
///
/// Tracks daily calculation counts (365-day heatmap), station/point counts,
/// tool usage breakdown, and tolerance pass rates completely offline.
class SurveyActivityTracker extends ChangeNotifier {
  SurveyActivityTracker._();

  static final SurveyActivityTracker instance = SurveyActivityTracker._();

  static const String _kStorageKey = 'survey_activity_v1';

  final Map<String, int> _dailyCounts = <String, int>{};
  final Map<String, int> _toolCounts = <String, int>{};
  int _totalCalculations = 0;
  int _totalStationsProcessed = 0;
  int _tolerancePassed = 0;
  int _toleranceTotal = 0;
  bool _loaded = false;

  /// Live tolerance status for optional companion badge:
  /// null = neutral/idle, true = within tolerance, false = exceeded.
  final ValueNotifier<bool?> liveToleranceOk = ValueNotifier<bool?>(null);

  bool get loaded => _loaded;
  int get totalCalculations => _totalCalculations;
  int get totalStationsProcessed => _totalStationsProcessed;
  int get tolerancePassed => _tolerancePassed;
  int get toleranceTotal => _toleranceTotal;
  double? get tolerancePassRate => _toleranceTotal == 0 ? null : _tolerancePassed / _toleranceTotal;
  Map<String, int> get dailyCounts => Map<String, int>.unmodifiable(_dailyCounts);
  Map<String, int> get toolCounts => Map<String, int>.unmodifiable(_toolCounts);
  int get exploredToolCount => _toolCounts.keys.length;

  int get estimatedBytes => utf8.encode(jsonEncode(_toJson())).length;

  static String dayKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> load() async {
    if (_loaded) return;
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_kStorageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final map = jsonDecode(raw);
        if (map is Map) {
          _totalCalculations = (map['totalCalc'] as num?)?.toInt() ?? 0;
          _totalStationsProcessed = (map['totalStations'] as num?)?.toInt() ?? 0;
          _tolerancePassed = (map['tolPassed'] as num?)?.toInt() ?? 0;
          _toleranceTotal = (map['tolTotal'] as num?)?.toInt() ?? 0;
          final daily = map['daily'];
          if (daily is Map) {
            _dailyCounts
              ..clear()
              ..addAll({
                for (final e in daily.entries)
                  if (e.value is num) e.key.toString(): (e.value as num).toInt()
              });
          }
          final tools = map['tools'];
          if (tools is Map) {
            _toolCounts
              ..clear()
              ..addAll({
                for (final e in tools.entries)
                  if (e.value is num) e.key.toString(): (e.value as num).toInt()
              });
          }
        }
      } catch (_) {}
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> recordCalculation({required String toolId, int stations = 1, bool? toleranceOk, DateTime? at}) async {
    final key = dayKey(at ?? DateTime.now());
    _dailyCounts[key] = (_dailyCounts[key] ?? 0) + 1;
    _toolCounts[toolId] = (_toolCounts[toolId] ?? 0) + 1;
    _totalCalculations++;
    if (stations > 0) _totalStationsProcessed += stations;
    if (toleranceOk != null) {
      _toleranceTotal++;
      if (toleranceOk) _tolerancePassed++;
      liveToleranceOk.value = toleranceOk;
    }
    // Keep last 400 days to bound local storage tightly.
    if (_dailyCounts.length > 400) {
      final sortedKeys = _dailyCounts.keys.toList()..sort();
      for (final old in sortedKeys.take(_dailyCounts.length - 400)) {
        _dailyCounts.remove(old);
      }
    }
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setString(_kStorageKey, jsonEncode(_toJson()));
  }

  /// Current consecutive active days ending today or yesterday.
  int currentStreakDays([DateTime? now]) {
    final today = now ?? DateTime.now();
    var cursor = DateTime(today.year, today.month, today.day);
    if ((_dailyCounts[dayKey(cursor)] ?? 0) == 0) {
      cursor = cursor.subtract(const Duration(days: 1));
    }
    var streak = 0;
    while ((_dailyCounts[dayKey(cursor)] ?? 0) > 0) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  int longestStreakDays() {
    if (_dailyCounts.isEmpty) return 0;
    final days = _dailyCounts.entries.where((e) => e.value > 0).map((e) => DateTime.tryParse(e.key)).whereType<DateTime>().toList()..sort();
    if (days.isEmpty) return 0;
    var best = 1;
    var cur = 1;
    for (var i = 1; i < days.length; i++) {
      final diff = days[i].difference(days[i - 1]).inDays;
      if (diff == 1) {
        cur++;
        if (cur > best) best = cur;
      } else if (diff > 1) {
        cur = 1;
      }
    }
    return best;
  }

  List<MapEntry<String, int>> topTools({int limit = 3}) {
    final list = _toolCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return list.take(limit).toList();
  }

  Future<void> clearAll() async {
    _dailyCounts.clear();
    _toolCounts.clear();
    _totalCalculations = 0;
    _totalStationsProcessed = 0;
    _tolerancePassed = 0;
    _toleranceTotal = 0;
    liveToleranceOk.value = null;
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.remove(_kStorageKey);
  }

  Map<String, dynamic> _toJson() => <String, dynamic>{
        'totalCalc': _totalCalculations,
        'totalStations': _totalStationsProcessed,
        'tolPassed': _tolerancePassed,
        'tolTotal': _toleranceTotal,
        'daily': _dailyCounts,
        'tools': _toolCounts
      };
}
