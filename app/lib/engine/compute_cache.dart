import 'dart:collection';
import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Fixed-capacity O(1) LRU memoization cache for pure surveying computations.
///
/// Keyed by deterministic content hashes / immutable request keys so repeated
/// widget rebuilds, tab switches, or identical batch queries return in ~0.01ms.
class ComputeMemoCache<K, V> {
  ComputeMemoCache({this.maxEntries = 128});

  final int maxEntries;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();
  int _hits = 0;
  int _misses = 0;

  int get hits => _hits;
  int get misses => _misses;
  int get length => _map.length;

  V? get(K key) {
    final value = _map.remove(key);
    if (value == null && !_map.containsKey(key)) {
      _misses++;
      return null;
    }
    if (value != null) {
      _map[key] = value;
      _hits++;
    }
    return value;
  }

  V put(K key, V value) {
    _map.remove(key);
    _map[key] = value;
    while (_map.length > maxEntries) {
      _map.remove(_map.keys.first);
    }
    return value;
  }

  V getOrCompute(K key, V Function() compute) {
    final existing = _map.remove(key);
    if (existing != null) {
      _map[key] = existing;
      _hits++;
      return existing;
    }
    _misses++;
    final created = compute();
    return put(key, created);
  }

  void clear() {
    _map.clear();
    _hits = 0;
    _misses = 0;
  }
}

/// Reusable native `double` scratch buffer arena to eliminate per-call
/// `calloc` / `free` churn on high-frequency or bulk Rust FFI invocations.
class Float64Arena {
  ffi.Pointer<ffi.Double> _ptr = ffi.nullptr;
  int _capacity = 0;

  ffi.Pointer<ffi.Double> reserve(int count) {
    if (count <= 0) return ffi.nullptr;
    if (count > _capacity) {
      if (_ptr != ffi.nullptr) {
        calloc.free(_ptr);
      }
      var next = _capacity == 0 ? 256 : _capacity;
      while (next < count) {
        next *= 2;
      }
      _ptr = calloc<ffi.Double>(next);
      _capacity = next;
    }
    return _ptr;
  }

  Float64List view(int count) {
    final p = reserve(count);
    return p.asTypedList(count);
  }

  void dispose() {
    if (_ptr != ffi.nullptr) {
      calloc.free(_ptr);
      _ptr = ffi.nullptr;
      _capacity = 0;
    }
  }
}

/// Bulk polar stakeout output item.
class BatchStakeoutItem {
  const BatchStakeoutItem({required this.distance, required this.targetAzimuthDeg, required this.horizontalAngleDeg});

  final double distance;
  final double targetAzimuthDeg;
  final double horizontalAngleDeg;
}

/// Automatic blunder diagnosis result for leveling routes.
class LevelingBlunderDiagnosis {
  const LevelingBlunderDiagnosis({required this.kind, required this.stationIndex, required this.estimatedBlunderMm, required this.confidence});

  /// 0 = none, 1 = single-face/constant blunder, 2 = whole-station blunder.
  final int kind;

  /// 0-based station index.
  final int stationIndex;

  /// Estimated blunder in mm.
  final double estimatedBlunderMm;

  /// Confidence score in [0, 1].
  final double confidence;

  bool get hasSuspect => kind > 0;

  String describeZh() => describeLocalized(true);

  String describeLocalized(bool isZh) {
    if (!hasSuspect) {
      return isZh
          ? '未定位到单一显著粗差站，请核查多站读数或已知高程'
          : 'No single suspect station isolated; review multiple readings or known elevations';
    }
    final st = stationIndex + 1;
    final sign = estimatedBlunderMm >= 0 ? '+' : '';
    final val = '$sign${estimatedBlunderMm.toStringAsFixed(1)} mm';
    final pct = (confidence * 100).round();
    if (kind == 1) {
      return isZh
          ? '疑似第 $st 站红/黑面或尺读数粗差约 $val（置信度 $pct%）'
          : 'Suspect station #$st face/reading blunder ~$val (confidence $pct%)';
    }
    return isZh
        ? '疑似第 $st 站整站高差/转点粗差约 $val（置信度 $pct%）'
        : 'Suspect station #$st whole-station/turning-point blunder ~$val (confidence $pct%)';
  }
}

/// Automatic blunder diagnosis result for traverse adjustment.
class TraverseBlunderDiagnosis {
  const TraverseBlunderDiagnosis({required this.kind, required this.index, required this.estimatedError, required this.residualM, required this.confidence});

  /// 0 = none, 1 = distance blunder on edge [index], 2 = angle blunder at vertex [index].
  final int kind;

  /// 0-based edge or station index.
  final int index;

  /// Distance error (m) if kind == 1; angle error (arcsec) if kind == 2.
  final double estimatedError;

  /// Residual linear misclosure (m) after removing the suspect blunder.
  final double residualM;

  /// Confidence score in [0, 1].
  final double confidence;

  bool get hasSuspect => kind > 0;

  String describeZh() => describeLocalized(true);

  String describeLocalized(bool isZh) {
    if (!hasSuspect) {
      return isZh
          ? '未定位到单一显著粗差，请核查已知起终边与各站观测值'
          : 'No single suspect blunder isolated; review known azimuths and observations';
    }
    final no = index + 1;
    final sign = estimatedError >= 0 ? '+' : '';
    final pct = (confidence * 100).round();
    if (kind == 2) {
      return isZh
          ? '疑似第 $no 站转折角 β$no 粗差约 $sign${estimatedError.toStringAsFixed(1)}″（扣后残差 ${residualM.toStringAsFixed(3)} m，置信度 $pct%）'
          : 'Suspect angle blunder at station #$no (~$sign${estimatedError.toStringAsFixed(1)}″, residual ${residualM.toStringAsFixed(3)} m, conf $pct%)';
    }
    return isZh
        ? '疑似第 $no 条边测距粗差约 $sign${estimatedError.toStringAsFixed(3)} m（扣后残差 ${residualM.toStringAsFixed(3)} m，置信度 $pct%）'
        : 'Suspect distance blunder on leg #$no (~$sign${estimatedError.toStringAsFixed(3)} m, residual ${residualM.toStringAsFixed(3)} m, conf $pct%)';
  }
}
