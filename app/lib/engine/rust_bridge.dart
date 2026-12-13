import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:survey_core/survey_core.dart';

import 'compute_cache.dart';

export 'compute_cache.dart';

/// 混合计算内核当前使用的后端类型。
enum ComputeBackend {
  /// 原生 Rust FFI 动态库内核。
  rustFfi,

  /// 纯 Dart 等价回退实现。
  dartFallback,
}

/// 解析后的 DXF 实体基类。
sealed class DxfEntityRecord {
  const DxfEntityRecord({required this.layer});

  /// 所属图层名称。
  final String layer;
}

/// DXF 点实体记录（`POINT`）。
class DxfPointRecord extends DxfEntityRecord {
  const DxfPointRecord({required super.layer, required this.x, required this.y, required this.z});

  /// DXF X 坐标（m）。
  final double x;

  /// DXF Y 坐标（m）。
  final double y;

  /// 高程 Z（m）。
  final double z;
}

/// DXF 直线段实体记录（`LINE`）。
class DxfLineRecord extends DxfEntityRecord {
  const DxfLineRecord({required super.layer, required this.x1, required this.y1, required this.z1, required this.x2, required this.y2, required this.z2});

  final double x1;
  final double y1;
  final double z1;
  final double x2;
  final double y2;
  final double z2;
}

/// DXF 二维轻量多段线实体记录（`LWPOLYLINE`）。
class DxfLwPolylineRecord extends DxfEntityRecord {
  const DxfLwPolylineRecord({required super.layer, required this.closed, required this.vertices});

  /// 是否闭合。
  final bool closed;

  /// 顶点 `(x, y)` 列表（m）。
  final List<(double x, double y)> vertices;
}

/// TIN 三维测点（平面 X/Y 及高程 Z，单位 m）。
class TinPoint3D {
  const TinPoint3D({required this.x, required this.y, required this.z});

  final double x;
  final double y;
  final double z;
}

/// TIN 棱柱体法土方计算结果（单位 m³ / m²）。
class TinEarthworkResult {
  const TinEarthworkResult({required this.cutVolume, required this.fillVolume, required this.netVolume, required this.planArea});

  /// 挖方总量（m³）。
  final double cutVolume;

  /// 填方总量（m³）。
  final double fillVolume;

  /// 净方量（挖方 − 填方，m³）。
  final double netVolume;

  /// 三角网有效平面投影面积（m²）。
  final double planArea;
}

/// DXF 导出点位（工程测量坐标：`x` 为北坐标、`y` 为东坐标、`z` 为高程）。
class DxfExportPoint {
  const DxfExportPoint({required this.name, required this.x, required this.y, this.z, this.layer = 'POINTS'});

  final String name;
  final double x;
  final double y;
  final double? z;
  final String layer;
}

/// DXF 导出二维多段线（工程测量坐标：顶点 `(x_north, y_east)`）。
class DxfExportPolyline {
  const DxfExportPolyline({required this.vertices, this.closed = false, this.layer = 'TRAVERSE'});

  final List<(double x, double y)> vertices;
  final bool closed;
  final String layer;
}

/// 静态门面封装，便于直接调用 Rust/Dart 混合 DXF 生成器。
abstract final class RustBridge {
  static String exportDxf({required List<DxfExportPoint> points, List<DxfExportPolyline> polylines = const []}) =>
      SurveyHybridEngine.instance.exportDxf(points: points, polylines: polylines);
}

/// 多边形几何汇总结果（面积、周长、形心）。
class PolygonMetricsResult {
  const PolygonMetricsResult({required this.signedArea, required this.area, required this.perimeter, required this.centroid});

  final double signedArea;
  final double area;
  final double perimeter;
  final Point2 centroid;
}

/// 平面最近邻测点匹配结果。
class NearestPointMatch {
  const NearestPointMatch({required this.index, required this.distance});

  /// 命中点在输入列表中的下标（0 起）。
  final int index;

  /// 到目标点的欧氏距离（m）。
  final double distance;
}

final class _TinNativeResult extends ffi.Struct {
  @ffi.Double()
  external double cut;
  @ffi.Double()
  external double fill;
  @ffi.Double()
  external double net;
  @ffi.Double()
  external double area;
}

typedef _TinNative = _TinNativeResult Function(ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Pointer<ffi.Uint32>, ffi.Uint32, ffi.Double);
typedef _TinCall = _TinNativeResult Function(ffi.Pointer<ffi.Double>, int, ffi.Pointer<ffi.Uint32>, int, double);
typedef _NearestNative = ffi.Int32 Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Double, ffi.Double);
typedef _NearestCall = int Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, double, double);
typedef _ParseDxfCall = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);

typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();
typedef _TraverseNative = ffi.Void Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Uint32);
typedef _TraverseCall = void Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, double, double, double, double, int);

final class _LevelingStationNative extends ffi.Struct {
  @ffi.Array(9)
  external ffi.Array<ffi.Double> values;
  @ffi.Uint32()
  external int issues;
}

typedef _LevelingNative = ffi.Void Function(ffi.Pointer<ffi.Double>, ffi.Pointer<_LevelingStationNative>, ffi.Uint32, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _LevelingCall = void Function(ffi.Pointer<ffi.Double>, ffi.Pointer<_LevelingStationNative>, int, double, double, double, double);

typedef _LevelingV2Native = ffi.Void Function(
    ffi.Pointer<ffi.Double>, ffi.Pointer<_LevelingStationNative>, ffi.Uint32, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _LevelingV2Call = void Function(ffi.Pointer<ffi.Double>, ffi.Pointer<_LevelingStationNative>, int, double, double, double, double, double, double);

final class _LevelingRouteSummaryNative extends ffi.Struct {
  @ffi.Double()
  external double sumDiffMm;
  @ffi.Double()
  external double expectedDiffMm;
  @ffi.Double()
  external double misclosureMm;
  @ffi.Double()
  external double limitMm;
  @ffi.Double()
  external double totalDistanceM;
  @ffi.Uint32()
  external int ok;
}

typedef _LevelingRouteNative = _LevelingRouteSummaryNative Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Double, ffi.Uint32, ffi.Double, ffi.Uint32,
    ffi.Double, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>);
typedef _LevelingRouteCall = _LevelingRouteSummaryNative Function(
    ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, double, int, double, int, double, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>);

typedef _GaussForwardBatchNative = ffi.Int32 Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Int32, ffi.Double, ffi.Double, ffi.Double);
typedef _GaussForwardBatchCall = int Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, int, double, double, double);

typedef _GaussInverseBatchNative = ffi.Int32 Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _GaussInverseBatchCall = int Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, double, double, double, double);

typedef _GeodesyBatchNative = ffi.Int32 Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Double, ffi.Double);
typedef _GeodesyBatchCall = int Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, double, double);

typedef _Helmert7BatchNative = ffi.Int32 Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Pointer<ffi.Double>);
typedef _Helmert7BatchCall = int Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, ffi.Pointer<ffi.Double>);

typedef _Similarity2DBatchNative = ffi.Int32 Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _Similarity2DBatchCall = int Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, double, double, double, double);

final class _PolygonMetricsNative extends ffi.Struct {
  @ffi.Double()
  external double signedArea;
  @ffi.Double()
  external double area;
  @ffi.Double()
  external double perimeter;
  @ffi.Double()
  external double centroidX;
  @ffi.Double()
  external double centroidY;
}

typedef _PolygonMetricsNativeFn = _PolygonMetricsNative Function(ffi.Pointer<ffi.Double>, ffi.Uint32);
typedef _PolygonMetricsCall = _PolygonMetricsNative Function(ffi.Pointer<ffi.Double>, int);

final class _GridVolumeSummaryNative extends ffi.Struct {
  @ffi.Double()
  external double cut;
  @ffi.Double()
  external double fill;
  @ffi.Double()
  external double net;
  @ffi.Uint32()
  external int splitCellCount;
}

final class _GridCellVolumeNative extends ffi.Struct {
  @ffi.Double()
  external double cut;
  @ffi.Double()
  external double fill;
  @ffi.Uint32()
  external int split;
}

typedef _GridEarthworkNative = _GridVolumeSummaryNative Function(ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Uint32, ffi.Double, ffi.Pointer<_GridCellVolumeNative>);
typedef _GridEarthworkCall = _GridVolumeSummaryNative Function(ffi.Pointer<ffi.Double>, int, int, double, ffi.Pointer<_GridCellVolumeNative>);

// ───────────────────── ABI v8 FFI 结构与签名 ─────────────────────

final class _TraverseSummaryNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Int32()
  external int angleConvention;
  @ffi.Double()
  external double angleSum;
  @ffi.Double()
  external double expectedAngleSum;
  @ffi.Double()
  external double angleMisclosureSec;
  @ffi.Double()
  external double angleLimitSec;
  @ffi.Double()
  external double fx;
  @ffi.Double()
  external double fy;
  @ffi.Double()
  external double linearMisclosure;
  @ffi.Double()
  external double totalLength;
  @ffi.Double()
  external double relativeDenominator;
  @ffi.Double()
  external double relativeLimitDenominator;
}

typedef _TraverseAdjustNative = _TraverseSummaryNative Function(
    ffi.Double,
    ffi.Double,
    ffi.Uint32,
    ffi.Double,
    ffi.Double,
    ffi.Double,
    ffi.Uint32,
    ffi.Double,
    ffi.Pointer<ffi.Double>,
    ffi.Uint32,
    ffi.Pointer<ffi.Double>,
    ffi.Uint32,
    ffi.Uint32,
    ffi.Uint32,
    ffi.Int32,
    ffi.Double,
    ffi.Double,
    ffi.Uint32,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>);
typedef _TraverseAdjustCall = _TraverseSummaryNative Function(
    double,
    double,
    int,
    double,
    double,
    double,
    int,
    double,
    ffi.Pointer<ffi.Double>,
    int,
    ffi.Pointer<ffi.Double>,
    int,
    int,
    int,
    int,
    double,
    double,
    int,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>,
    ffi.Pointer<ffi.Double>);

final class _Point2ResultNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Double()
  external double x;
  @ffi.Double()
  external double y;
}

typedef _AngularResectionNative = _Point2ResultNative Function(ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _AngularResectionCall = _Point2ResultNative Function(double, double, double, double, double, double, double, double);

final class _ForwardIntersectionNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Double()
  external double x;
  @ffi.Double()
  external double y;
  @ffi.Double()
  external double gammaDeg;
  @ffi.Double()
  external double distanceAp;
  @ffi.Double()
  external double distanceBp;
}

typedef _ForwardIntersectionNativeFn = _ForwardIntersectionNative Function(ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _ForwardIntersectionCall = _ForwardIntersectionNative Function(double, double, double, double, double, double);

final class _DistanceIntersectionNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Uint32()
  external int solutionCount;
  @ffi.Double()
  external double x1;
  @ffi.Double()
  external double y1;
  @ffi.Double()
  external double x2;
  @ffi.Double()
  external double y2;
}

typedef _DistanceIntersectionNativeFn = _DistanceIntersectionNative Function(ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _DistanceIntersectionCall = _DistanceIntersectionNative Function(double, double, double, double, double, double);

final class _CircularCurveNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Double()
  external double tangent;
  @ffi.Double()
  external double curveLength;
  @ffi.Double()
  external double externalDist;
  @ffi.Double()
  external double chordLength;
  @ffi.Double()
  external double midOrdinate;
  @ffi.Double()
  external double tangentDefect;
  @ffi.Double()
  external double zyStation;
  @ffi.Double()
  external double qzStation;
  @ffi.Double()
  external double yzStation;
}

typedef _CircularCurveNativeFn = _CircularCurveNative Function(ffi.Double, ffi.Double, ffi.Double);
typedef _CircularCurveCall = _CircularCurveNative Function(double, double, double);

final class _CurveOffsetNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Double()
  external double x;
  @ffi.Double()
  external double y;
}

typedef _CircularCurveOffsetNativeFn = _CurveOffsetNative Function(ffi.Double, ffi.Double);
typedef _CircularCurveOffsetCall = _CurveOffsetNative Function(double, double);

final class _ClothoidCurveNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Double()
  external double parameter;
  @ffi.Double()
  external double transitionAngleDeg;
  @ffi.Double()
  external double shiftP;
  @ffi.Double()
  external double tangentOffsetM;
  @ffi.Double()
  external double tangent;
  @ffi.Double()
  external double curveLength;
  @ffi.Double()
  external double circularLength;
  @ffi.Double()
  external double externalDist;
  @ffi.Double()
  external double tangentDefect;
  @ffi.Double()
  external double zhStation;
  @ffi.Double()
  external double hyStation;
  @ffi.Double()
  external double qzStation;
  @ffi.Double()
  external double yhStation;
  @ffi.Double()
  external double hzStation;
}

typedef _ClothoidCurveNativeFn = _ClothoidCurveNative Function(ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _ClothoidCurveCall = _ClothoidCurveNative Function(double, double, double, double);

typedef _ClothoidOffsetNativeFn = _CurveOffsetNative Function(ffi.Double, ffi.Double, ffi.Double);
typedef _ClothoidOffsetCall = _CurveOffsetNative Function(double, double, double);

final class _VerticalCurveNative extends ffi.Struct {
  @ffi.Double()
  external double gradeChange;
  @ffi.Double()
  external double tangent;
  @ffi.Double()
  external double curveLength;
  @ffi.Double()
  external double externalDist;
  @ffi.Double()
  external double bvcStation;
  @ffi.Double()
  external double bvcElevation;
  @ffi.Double()
  external double evcStation;
  @ffi.Double()
  external double evcElevation;
  @ffi.Uint32()
  external int isCrest;
}

typedef _VerticalCurveNativeFn = _VerticalCurveNative Function(ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _VerticalCurveCall = _VerticalCurveNative Function(double, double, double, double, double);

typedef _VerticalElevationNativeFn = ffi.Double Function(ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Double);
typedef _VerticalElevationCall = double Function(double, double, double, double, double, double, double, double, double, double);

final class _Similarity2DFitNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Double()
  external double dx;
  @ffi.Double()
  external double dy;
  @ffi.Double()
  external double scale;
  @ffi.Double()
  external double rotationRad;
  @ffi.Double()
  external double rms;
}

typedef _FitSimilarity2DNativeFn = _Similarity2DFitNative Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Uint32, ffi.Double, ffi.Pointer<ffi.Double>);
typedef _FitSimilarity2DCall = _Similarity2DFitNative Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, int, double, ffi.Pointer<ffi.Double>);

final class _Helmert7FitNative extends ffi.Struct {
  @ffi.Int32()
  external int status;
  @ffi.Double()
  external double dx;
  @ffi.Double()
  external double dy;
  @ffi.Double()
  external double dz;
  @ffi.Double()
  external double exArcSec;
  @ffi.Double()
  external double eyArcSec;
  @ffi.Double()
  external double ezArcSec;
  @ffi.Double()
  external double scalePpm;
  @ffi.Double()
  external double rms;
}

typedef _FitHelmert7NativeFn = _Helmert7FitNative Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Pointer<ffi.Double>);
typedef _FitHelmert7Call = _Helmert7FitNative Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, ffi.Pointer<ffi.Double>);

typedef _BatchStakeoutNative = ffi.Uint32 Function(ffi.Double, ffi.Double, ffi.Double, ffi.Double, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32);
typedef _BatchStakeoutCall = int Function(double, double, double, double, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int);

final class _LevelingBlunderNative extends ffi.Struct {
  @ffi.Uint32()
  external int kind;
  @ffi.Uint32()
  external int stationIndex;
  @ffi.Double()
  external double estimatedBlunderMm;
  @ffi.Double()
  external double confidence;
}

typedef _LevelingBlunderNativeFn = _LevelingBlunderNative Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Double);
typedef _LevelingBlunderCall = _LevelingBlunderNative Function(ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, ffi.Pointer<ffi.Double>, int, double);

final class _TraverseBlunderNative extends ffi.Struct {
  @ffi.Uint32()
  external int kind;
  @ffi.Uint32()
  external int index;
  @ffi.Double()
  external double estimatedError;
  @ffi.Double()
  external double residualM;
  @ffi.Double()
  external double confidence;
}

typedef _TraverseBlunderNativeFn = _TraverseBlunderNative Function(
    ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Pointer<ffi.Double>, ffi.Uint32, ffi.Double, ffi.Double, ffi.Double, ffi.Uint32);
typedef _TraverseBlunderCall = _TraverseBlunderNative Function(ffi.Pointer<ffi.Double>, int, ffi.Pointer<ffi.Double>, int, double, double, double, int);

/// Rust + Flutter 混合计算内核桥接层。
///
/// 运行时优先探测 `survey_rust_core` 动态库（Windows `.dll` / Android `.so`）；
/// 若当前构建尚未编译 Rust 产物，则自动切换为同精度纯 Dart 等价实现，
/// 确保桌面端与移动端在任何环境下均可零故障运行。
class SurveyHybridEngine {
  SurveyHybridEngine._() {
    _probeNative();
  }

  static final SurveyHybridEngine instance = SurveyHybridEngine._();
  SurveyHybridEngine.dartFallback();

  /// 只传值快照和顶层函数。动态库、符号与原生内存都归执行计算的 isolate。
  static Future<R> runInBackground<Q, R>(Q request, R Function(SurveyHybridEngine, Q) solve) =>
      Isolate.run(() => solve(SurveyHybridEngine.instance, request), debugName: 'survey-${request.runtimeType}');

  @visibleForTesting
  SurveyHybridEngine.fromLibraryPath(String libraryPath) {
    _bindLibrary(ffi.DynamicLibrary.open(libraryPath));
  }

  ComputeBackend _backend = ComputeBackend.dartFallback;
  int _nativeAbiVersion = 0;
  _TinCall? _tin;
  _NearestCall? _nearest;
  _ParseDxfCall? _parseDxf;
  _ParseDxfCall? _generateDxf;
  void Function(ffi.Pointer<Utf8>)? _freeDxf;
  _LevelingCall? _levelingCheck;
  _LevelingV2Call? _levelingCheckV2;
  _LevelingRouteCall? _levelingRouteAdjust;
  _BatchStakeoutCall? _batchStakeoutBulk;
  _LevelingBlunderCall? _diagnoseLevelingBlunder;
  _TraverseBlunderCall? _diagnoseTraverseBlunder;

  final Float64Arena _inArena = Float64Arena();
  final Float64Arena _outArena = Float64Arena();
  final ComputeMemoCache<int, Object> memoCache = ComputeMemoCache<int, Object>(maxEntries: 128);
  _TraverseCall? _distributeTraverse;
  _GaussForwardBatchCall? _gaussForwardBatch;
  _GaussInverseBatchCall? _gaussInverseBatch;
  _GeodesyBatchCall? _blhToEcefBatch;
  _GeodesyBatchCall? _ecefToBlhBatch;
  _Helmert7BatchCall? _helmert7ApplyBatch;
  _Similarity2DBatchCall? _similarity2DApplyBatch;
  _PolygonMetricsCall? _polygonMetrics;
  _GridEarthworkCall? _gridEarthwork;
  _TraverseAdjustCall? _traverseAdjust;
  _AngularResectionCall? _angularResection;
  _ForwardIntersectionCall? _forwardIntersection;
  _DistanceIntersectionCall? _distanceIntersection;
  _CircularCurveCall? _circularCurve;
  _CircularCurveOffsetCall? _circularCurveOffset;
  _ClothoidCurveCall? _clothoidCurve;
  _ClothoidOffsetCall? _clothoidOffset;
  _VerticalCurveCall? _verticalCurve;
  _VerticalElevationCall? _verticalElevationAt;
  _FitSimilarity2DCall? _fitSimilarity2D;
  _FitHelmert7Call? _fitHelmert7;

  (List<double>, List<double>)? distributeLargeTraverse(
      List<double> dx, List<double> dy, List<double> distances, double fx, double fy, double targetX, double targetY, MisclosureDistribution distribution) {
    final distribute = _distributeTraverse;
    final count = distances.length;
    if (distribute == null || count < 256) return null;
    final input = calloc<ffi.Double>(count * 3);
    final output = calloc<ffi.Double>(count * 2);
    try {
      final values = input.asTypedList(count * 3);
      for (var i = 0; i < count; i++) {
        values[i * 3] = dx[i];
        values[i * 3 + 1] = dy[i];
        values[i * 3 + 2] = distances[i];
      }
      distribute(input, output, count, fx, fy, targetX, targetY, distribution == MisclosureDistribution.byCoordinateComponent ? 1 : 0);
      final result = output.asTypedList(count * 2);
      return (List.generate(count, (i) => result[i * 2]), List.generate(count, (i) => result[i * 2 + 1]));
    } finally {
      calloc.free(output);
      calloc.free(input);
    }
  }

  List<DoubleStaffStationResult> checkLeveling(List<DoubleStaffObservation> observations,
      {required double distanceLimit,
      required double sightLimit,
      required double heightLimit,
      double constantToleranceMm = kDoubleStaffConstantToleranceMm,
      double cumulativeToleranceM = kDoubleStaffCumulativeToleranceM,
      double minSightHeightMm = kDoubleStaffMinSightHeightMm}) {
    final checkV2 = _levelingCheckV2;
    final checkV1 = _levelingCheck;
    if (observations.isEmpty) {
      return const <DoubleStaffStationResult>[];
    }
    // ABI v7 原生支持二/三/四等、电子直读 K=0 与任意限差；
    // 旧版 ABI v5/v6 仅固定 3.0 mm / 10.0 m 光学检核，其余安全回退 Dart survey_core。
    final useV2 = checkV2 != null && _nativeAbiVersion >= 7;
    if (!useV2) {
      final hasElectronic = observations.any((o) => o.kBack == 0 && o.kFront == 0 && (o.backDirectM != null || o.frontDirectM != null));
      final needsDartFallback = hasElectronic ||
          (constantToleranceMm - kDoubleStaffConstantToleranceMm).abs() > 1e-9 ||
          (cumulativeToleranceM - kDoubleStaffCumulativeToleranceM).abs() > 1e-9 ||
          (minSightHeightMm - kDoubleStaffMinSightHeightMm).abs() > 1e-9;
      if (checkV1 == null || _nativeAbiVersion < 5 || needsDartFallback) {
        return doubleStaffLeveling(observations,
                constantToleranceMm: constantToleranceMm,
                distanceDiffToleranceM: distanceLimit,
                cumulativeToleranceM: cumulativeToleranceM,
                sightLimitM: sightLimit,
                minSightHeightMm: minSightHeightMm,
                heightDifferenceLimitMm: heightLimit)
            .stations;
      }
    }
    const stride = 14;
    final input = calloc<ffi.Double>(observations.length * stride);
    final output = calloc<_LevelingStationNative>(observations.length);
    try {
      final data = input.asTypedList(observations.length * stride);
      for (var index = 0; index < observations.length; index++) {
        final o = observations[index];
        final offset = index * stride;
        data.setAll(offset, [
          o.backDirectM ?? (o.backUpper - o.backLower).abs() * .1,
          o.frontDirectM ?? (o.frontUpper - o.frontLower).abs() * .1,
          o.backBlack,
          o.backRed,
          o.frontBlack,
          o.frontRed,
          o.kBack,
          o.kFront,
          o.backUpper,
          o.backLower,
          o.frontUpper,
          o.frontLower,
          o.backDirectM != null ? 1.0 : 0.0,
          o.frontDirectM != null ? 1.0 : 0.0
        ]);
      }
      if (useV2) {
        checkV2(input, output, observations.length, constantToleranceMm, distanceLimit, cumulativeToleranceM, sightLimit, heightLimit, minSightHeightMm);
      } else {
        checkV1!(input, output, observations.length, distanceLimit, sightLimit, heightLimit, minSightHeightMm);
      }
      return List.generate(observations.length, (index) {
        final station = output[index];
        final v = station.values;
        bool ok(int bit) => station.issues & (1 << bit) == 0;
        final cumWarning = (station.issues & (1 << 7)) != 0;
        final isElectronic = (station.issues & (1 << 8)) != 0;
        return DoubleStaffStationResult(
            index: index + 1,
            backDistanceM: v[0],
            frontDistanceM: v[1],
            distanceDiffM: v[2],
            cumulativeDistanceDiffM: v[3],
            backConstantDiffMm: v[4],
            frontConstantDiffMm: v[5],
            blackDiffMm: v[6],
            redDiffMm: v[7],
            meanDiffMm: v[8],
            backConstantOk: ok(0),
            frontConstantOk: ok(1),
            distanceOk: ok(2),
            cumulativeOk: ok(3),
            cumStadiaWarning: cumWarning,
            sightOk: ok(4),
            sightHeightOk: ok(6),
            heightDifferenceOk: ok(5),
            electronic: isElectronic,
            minSightHeightMm: minSightHeightMm);
      });
    } finally {
      calloc.free(output);
      calloc.free(input);
    }
  }

  /// 水准路线平差（ABI v7 原生 Rust 实现，未加载时自动回退 Dart `levelingRoute`）。
  LevelingRouteResult adjustLevelingRoute(
      {required LevelingGrade grade,
      required double startHeightM,
      String startName = 'BM1',
      double? endHeightM,
      required List<LevelingRouteStation> stations,
      bool distributeByDistance = true,
      double? distanceClosureCoefficient}) {
    final adjust = _levelingRouteAdjust;
    if (adjust == null || _nativeAbiVersion < 7) {
      return levelingRoute(
          grade: grade,
          startHeightM: startHeightM,
          startName: startName,
          endHeightM: endHeightM,
          stations: stations,
          distributeByDistance: distributeByDistance,
          distanceClosureCoefficient: distanceClosureCoefficient);
    }
    final n = stations.length;
    final diffsPtr = n > 0 ? calloc<ffi.Double>(n) : ffi.nullptr;
    final distsPtr = n > 0 ? calloc<ffi.Double>(n) : ffi.nullptr;
    final corrPtr = n > 0 ? calloc<ffi.Double>(n) : ffi.nullptr;
    final cdiffPtr = n > 0 ? calloc<ffi.Double>(n) : ffi.nullptr;
    final heightsPtr = calloc<ffi.Double>(n + 1);
    try {
      if (n > 0) {
        final diffs = diffsPtr.asTypedList(n);
        final dists = distsPtr.asTypedList(n);
        for (var i = 0; i < n; i++) {
          diffs[i] = stations[i].meanDiffMm;
          dists[i] = stations[i].distanceM;
        }
      }
      final limitCoeff = distributeByDistance ? (distanceClosureCoefficient ?? grade.lengthCoefficient) : grade.stationCoefficient;
      final summary =
          adjust(diffsPtr, distsPtr, n, startHeightM, endHeightM != null ? 1 : 0, endHeightM ?? 0.0, distributeByDistance ? 1 : 0, limitCoeff, corrPtr, cdiffPtr, heightsPtr);
      final isClosed = endHeightM == null;
      return LevelingRouteResult(
          pointNames: [startName, for (final st in stations) st.pointName],
          sumDiffMm: summary.sumDiffMm,
          expectedDiffMm: summary.expectedDiffMm,
          misclosureMm: summary.misclosureMm,
          limitMm: summary.limitMm,
          ok: summary.ok != 0,
          totalDistanceM: summary.totalDistanceM,
          stationCount: n,
          correctionsMm: n > 0 ? List<double>.from(corrPtr.asTypedList(n)) : const <double>[],
          correctedDiffsMm: n > 0 ? List<double>.from(cdiffPtr.asTypedList(n)) : const <double>[],
          heightsM: List<double>.from(heightsPtr.asTypedList(n + 1)),
          distributionLabel: distributeByDistance ? '按距离' : '按站数',
          grade: grade,
          isClosed: isClosed,
          startHeightM: startHeightM,
          endHeightM: isClosed ? startHeightM : endHeightM);
    } finally {
      calloc.free(heightsPtr);
      if (n > 0) {
        calloc.free(cdiffPtr);
        calloc.free(corrPtr);
        calloc.free(distsPtr);
        calloc.free(diffsPtr);
      }
    }
  }

  /// 高斯-克吕格投影正算（单点，优先走 Rust ABI v7）。
  GaussPoint computeGaussForward({required double latDeg, required double lonDeg, int zoneWidth = 3, Ellipsoid ellipsoid = kCgcs2000, double falseEasting = 500000}) {
    final fn = _gaussForwardBatch;
    if (fn != null && _nativeAbiVersion >= 7) {
      final inPtr = calloc<ffi.Double>(2);
      final outPtr = calloc<ffi.Double>(4);
      try {
        inPtr[0] = latDeg;
        inPtr[1] = lonDeg;
        final code = fn(inPtr, outPtr, 1, zoneWidth, ellipsoid.a, ellipsoid.invF, falseEasting);
        if (code == 0) {
          return GaussPoint(outPtr[0], outPtr[1], outPtr[2].round(), outPtr[3]);
        }
      } finally {
        calloc.free(outPtr);
        calloc.free(inPtr);
      }
    }
    return gaussForward(latDeg: latDeg, lonDeg: lonDeg, zoneWidth: zoneWidth, ellipsoid: ellipsoid, falseEasting: falseEasting);
  }

  /// 批量高斯-克吕格投影正算（经纬度列表 → 平面坐标列表）。
  List<GaussPoint> computeGaussForwardBatch({required List<LatLon> points, int zoneWidth = 3, Ellipsoid ellipsoid = kCgcs2000, double falseEasting = 500000}) {
    if (points.isEmpty) return const <GaussPoint>[];
    final cacheKey = Object.hash(
        'gaussFwd', points.length, zoneWidth, ellipsoid.a, ellipsoid.invF, falseEasting, points.first.latDeg, points.first.lonDeg, points.last.latDeg, points.last.lonDeg);
    final cached = memoCache.get(cacheKey);
    if (cached is List<GaussPoint> && cached.length == points.length) {
      return cached;
    }
    final fn = _gaussForwardBatch;
    if (fn != null && _nativeAbiVersion >= 7) {
      final n = points.length;
      final inPtr = _inArena.reserve(n * 2);
      final outPtr = _outArena.reserve(n * 4);
      final inBuf = inPtr.asTypedList(n * 2);
      for (var i = 0; i < n; i++) {
        inBuf[i * 2] = points[i].latDeg;
        inBuf[i * 2 + 1] = points[i].lonDeg;
      }
      final code = fn(inPtr, outPtr, n, zoneWidth, ellipsoid.a, ellipsoid.invF, falseEasting);
      if (code == 0) {
        final outBuf = outPtr.asTypedList(n * 4);
        final res = List<GaussPoint>.generate(n, (i) => GaussPoint(outBuf[i * 4], outBuf[i * 4 + 1], outBuf[i * 4 + 2].round(), outBuf[i * 4 + 3]), growable: false);
        return memoCache.put(cacheKey, res) as List<GaussPoint>;
      }
    }
    final fallback = [for (final p in points) gaussForward(latDeg: p.latDeg, lonDeg: p.lonDeg, zoneWidth: zoneWidth, ellipsoid: ellipsoid, falseEasting: falseEasting)];
    return memoCache.put(cacheKey, fallback) as List<GaussPoint>;
  }

  /// ABI v9: 批量放样零拷贝直算（带 O(1) LRU 缓存）。
  List<BatchStakeoutItem> batchStakeoutBulk({required Point2 station, required Point2 backsight, required List<Point2> targets, bool useCache = true}) {
    if (targets.isEmpty) return const <BatchStakeoutItem>[];
    final cacheKey = Object.hash('bulkStake', station.x, station.y, backsight.x, backsight.y, targets.length, targets.first.x, targets.first.y, targets.last.x, targets.last.y);
    if (useCache) {
      final hit = memoCache.get(cacheKey);
      if (hit is List<BatchStakeoutItem> && hit.length == targets.length) {
        return hit;
      }
    }
    final fn = _batchStakeoutBulk;
    if (fn != null && _nativeAbiVersion >= 9) {
      final n = targets.length;
      final inPtr = _inArena.reserve(n * 2);
      final outPtr = _outArena.reserve(n * 3);
      final inBuf = inPtr.asTypedList(n * 2);
      for (var i = 0; i < n; i++) {
        inBuf[i * 2] = targets[i].x;
        inBuf[i * 2 + 1] = targets[i].y;
      }
      final written = fn(station.x, station.y, backsight.x, backsight.y, inPtr, outPtr, n);
      if (written == n) {
        final outBuf = outPtr.asTypedList(n * 3);
        final res = List<BatchStakeoutItem>.generate(
            n, (i) => BatchStakeoutItem(distance: outBuf[i * 3], targetAzimuthDeg: outBuf[i * 3 + 1], horizontalAngleDeg: outBuf[i * 3 + 2]),
            growable: false);
        if (useCache) memoCache.put(cacheKey, res);
        return res;
      }
    }
    final res = List<BatchStakeoutItem>.generate(targets.length, (i) {
      final s = stakeoutFromBacksight(station: station, backsight: backsight, target: targets[i]);
      return BatchStakeoutItem(distance: s.distance, targetAzimuthDeg: s.azimuthDeg, horizontalAngleDeg: s.horizontalAngleDeg);
    }, growable: false);
    if (useCache) memoCache.put(cacheKey, res);
    return res;
  }

  /// ABI v9: 水准超限粗差自动定位诊断（支持 Rust FFI + 纯 Dart 等价回退）。
  LevelingBlunderDiagnosis diagnoseLevelingBlunder(
      {required List<double> blackDiffsMm, required List<double> redDiffsMm, required List<double> kDiffsMm, required double misclosureMm}) {
    final n = math.min(blackDiffsMm.length, math.min(redDiffsMm.length, kDiffsMm.length));
    if (n == 0 || !misclosureMm.isFinite || misclosureMm.abs() < 1e-6) {
      return const LevelingBlunderDiagnosis(kind: 0, stationIndex: 0, estimatedBlunderMm: 0, confidence: 0);
    }
    final fn = _diagnoseLevelingBlunder;
    if (fn != null && _nativeAbiVersion >= 9) {
      final buf = _inArena.reserve(n * 3);
      final list = buf.asTypedList(n * 3);
      for (var i = 0; i < n; i++) {
        list[i] = blackDiffsMm[i];
        list[n + i] = redDiffsMm[i];
        list[2 * n + i] = kDiffsMm[i];
      }
      final raw = fn(buf, buf + n, buf + 2 * n, n, misclosureMm);
      return LevelingBlunderDiagnosis(kind: raw.kind, stationIndex: raw.stationIndex, estimatedBlunderMm: raw.estimatedBlunderMm, confidence: raw.confidence);
    }
    // Pure Dart parity fallback
    var bestIdx = 0;
    var bestScore = double.infinity;
    var bestHalf = 0.0;
    var maxDisc = 0.0;
    var maxDiscIdx = 0;
    var maxDiscSigned = 0.0;
    for (var i = 0; i < n; i++) {
      final disc = blackDiffsMm[i] - (redDiffsMm[i] - kDiffsMm[i]);
      if (disc.abs() > maxDisc) {
        maxDisc = disc.abs();
        maxDiscIdx = i;
        maxDiscSigned = disc;
      }
      final eb = (disc * 0.5 - misclosureMm).abs();
      final er = (-disc * 0.5 - misclosureMm).abs();
      final localErr = eb <= er ? eb : er;
      final est = eb <= er ? disc * 0.5 : -disc * 0.5;
      if (localErr < bestScore) {
        bestScore = localErr;
        bestIdx = i;
        bestHalf = est;
      }
    }
    if (maxDisc >= 2.0 && bestScore <= misclosureMm.abs() * 0.35 + 2.0) {
      return LevelingBlunderDiagnosis(kind: 1, stationIndex: bestIdx, estimatedBlunderMm: bestHalf, confidence: (1.0 - bestScore / (misclosureMm.abs() + 1.0)).clamp(0.45, 0.98));
    }
    if (maxDisc >= 3.0) {
      return LevelingBlunderDiagnosis(kind: 1, stationIndex: maxDiscIdx, estimatedBlunderMm: maxDiscSigned * 0.5, confidence: (maxDisc / (maxDisc + 5.0)).clamp(0.4, 0.85));
    }
    final means = [for (var i = 0; i < n; i++) (blackDiffsMm[i] + redDiffsMm[i] - kDiffsMm[i]) * 0.5];
    final avg = means.reduce((a, b) => a + b) / n;
    var outIdx = 0;
    var maxDev = -1.0;
    for (var i = 0; i < n; i++) {
      final dev = (means[i] - avg).abs();
      if (dev > maxDev) {
        maxDev = dev;
        outIdx = i;
      }
    }
    return LevelingBlunderDiagnosis(kind: 2, stationIndex: outIdx, estimatedBlunderMm: misclosureMm, confidence: 0.55);
  }

  /// ABI v9: 导线超限粗差自动定位诊断（支持 Rust FFI + 纯 Dart 等价回退）。
  TraverseBlunderDiagnosis diagnoseTraverseBlunder(TraverseResult result, {required bool leftAngles}) {
    final m = result.azimuthsDeg.length;
    final pts = result.points;
    if (m == 0 || pts.length < 2 || result.linearMisclosure < 1e-6) {
      return TraverseBlunderDiagnosis(kind: 0, index: 0, estimatedError: 0, residualM: result.linearMisclosure, confidence: 0);
    }
    final fn = _diagnoseTraverseBlunder;
    if (fn != null && _nativeAbiVersion >= 9) {
      final azPtr = _inArena.reserve(m);
      final azBuf = azPtr.asTypedList(m);
      for (var i = 0; i < m; i++) {
        azBuf[i] = result.azimuthsDeg[i];
      }
      final ptPtr = _outArena.reserve(pts.length * 2);
      final ptBuf = ptPtr.asTypedList(pts.length * 2);
      for (var i = 0; i < pts.length; i++) {
        ptBuf[i * 2] = pts[i].x;
        ptBuf[i * 2 + 1] = pts[i].y;
      }
      final raw = fn(azPtr, m, ptPtr, pts.length, result.fx, result.fy, result.angleMisclosureSec, leftAngles ? 1 : 0);
      return TraverseBlunderDiagnosis(kind: raw.kind, index: raw.index, estimatedError: raw.estimatedError, residualM: raw.residualM, confidence: raw.confidence);
    }
    // Pure Dart parity fallback
    var bestDistIdx = 0;
    var bestDistRes = double.infinity;
    var bestDistErr = 0.0;
    for (var k = 0; k < m; k++) {
      final a = degToRad(result.azimuthsDeg[k]);
      final ca = math.cos(a);
      final sa = math.sin(a);
      final par = result.fx * ca + result.fy * sa;
      final perp = (result.fx * sa - result.fy * ca).abs();
      if (perp < bestDistRes) {
        bestDistRes = perp;
        bestDistIdx = k;
        bestDistErr = par;
      }
    }
    var bestAngIdx = 0;
    var bestAngRes = double.infinity;
    if (result.angleMisclosureSec.abs() > 1e-3) {
      final end = pts.last;
      final sign = leftAngles ? 1.0 : -1.0;
      final dtheta = degToRad(sign * result.angleMisclosureSec / 3600.0);
      final ct = math.cos(dtheta);
      final st = math.sin(dtheta);
      for (var k = 1; k < pts.length && k <= m; k++) {
        final vx = end.x - pts[k].x;
        final vy = end.y - pts[k].y;
        final pfx = (vx * ct - vy * st) - vx;
        final pfy = (vx * st + vy * ct) - vy;
        final r = math.sqrt((result.fx - pfx) * (result.fx - pfx) + (result.fy - pfy) * (result.fy - pfy));
        if (r < bestAngRes) {
          bestAngRes = r;
          bestAngIdx = k - 1;
        }
      }
    }
    if (bestAngRes < bestDistRes && bestAngRes < result.linearMisclosure * 0.45) {
      return TraverseBlunderDiagnosis(
          kind: 2, index: bestAngIdx, estimatedError: result.angleMisclosureSec, residualM: bestAngRes, confidence: (1.0 - bestAngRes / result.linearMisclosure).clamp(0.45, 0.99));
    }
    return TraverseBlunderDiagnosis(
        kind: 1, index: bestDistIdx, estimatedError: bestDistErr, residualM: bestDistRes, confidence: (1.0 - bestDistRes / result.linearMisclosure).clamp(0.35, 0.99));
  }

  /// 高斯-克吕格投影反算（单点，优先走 Rust ABI v7）。
  LatLon computeGaussInverse({required double x, required double y, required double centralMeridianDeg, Ellipsoid ellipsoid = kCgcs2000, double falseEasting = 500000}) {
    final fn = _gaussInverseBatch;
    if (fn != null && _nativeAbiVersion >= 7) {
      final inPtr = calloc<ffi.Double>(2);
      final outPtr = calloc<ffi.Double>(2);
      try {
        inPtr[0] = x;
        inPtr[1] = y;
        final code = fn(inPtr, outPtr, 1, centralMeridianDeg, ellipsoid.a, ellipsoid.invF, falseEasting);
        if (code == 0) {
          return LatLon(outPtr[0], outPtr[1]);
        }
      } finally {
        calloc.free(outPtr);
        calloc.free(inPtr);
      }
    }
    return gaussInverse(x: x, y: y, centralMeridianDeg: centralMeridianDeg, ellipsoid: ellipsoid, falseEasting: falseEasting);
  }

  /// 大地坐标（B, L, H）→ 空间直角坐标（ECEF X, Y, Z）。
  Cartesian computeGeodeticToCartesian({required double latDeg, required double lonDeg, double heightM = 0, Ellipsoid ellipsoid = kCgcs2000}) {
    final fn = _blhToEcefBatch;
    if (fn != null && _nativeAbiVersion >= 7) {
      final inPtr = calloc<ffi.Double>(3);
      final outPtr = calloc<ffi.Double>(3);
      try {
        inPtr[0] = latDeg;
        inPtr[1] = lonDeg;
        inPtr[2] = heightM;
        final code = fn(inPtr, outPtr, 1, ellipsoid.a, ellipsoid.invF);
        if (code == 0) {
          return Cartesian(outPtr[0], outPtr[1], outPtr[2]);
        }
      } finally {
        calloc.free(outPtr);
        calloc.free(inPtr);
      }
    }
    return geodeticToCartesian(latDeg: latDeg, lonDeg: lonDeg, heightM: heightM, ellipsoid: ellipsoid);
  }

  /// 空间直角坐标（ECEF X, Y, Z）→ 大地坐标（B, L, H）。
  LatLonHeight computeCartesianToGeodetic({required double x, required double y, required double z, Ellipsoid ellipsoid = kCgcs2000}) {
    final fn = _ecefToBlhBatch;
    if (fn != null && _nativeAbiVersion >= 7) {
      final inPtr = calloc<ffi.Double>(3);
      final outPtr = calloc<ffi.Double>(3);
      try {
        inPtr[0] = x;
        inPtr[1] = y;
        inPtr[2] = z;
        final code = fn(inPtr, outPtr, 1, ellipsoid.a, ellipsoid.invF);
        if (code == 0) {
          return LatLonHeight(outPtr[0], outPtr[1], outPtr[2]);
        }
      } finally {
        calloc.free(outPtr);
        calloc.free(inPtr);
      }
    }
    return cartesianToGeodetic(x: x, y: y, z: z, ellipsoid: ellipsoid);
  }

  /// 批量七参数布尔莎变换（优先走 Rust ABI v7）。
  List<Cartesian> applyHelmert7Batch(List<Cartesian> points, Helmert7 transform) {
    if (points.isEmpty) return const <Cartesian>[];
    final fn = _helmert7ApplyBatch;
    if (fn != null && _nativeAbiVersion >= 7) {
      final n = points.length;
      final inPtr = calloc<ffi.Double>(n * 3);
      final outPtr = calloc<ffi.Double>(n * 3);
      final paramsPtr = calloc<ffi.Double>(7);
      try {
        final inBuf = inPtr.asTypedList(n * 3);
        for (var i = 0; i < n; i++) {
          inBuf[i * 3] = points[i].x;
          inBuf[i * 3 + 1] = points[i].y;
          inBuf[i * 3 + 2] = points[i].z;
        }
        paramsPtr.asTypedList(7).setAll(0, [transform.dx, transform.dy, transform.dz, transform.exArcSec, transform.eyArcSec, transform.ezArcSec, transform.scalePpm]);
        if (fn(inPtr, outPtr, n, paramsPtr) == 0) {
          final outBuf = outPtr.asTypedList(n * 3);
          return List<Cartesian>.generate(n, (i) => Cartesian(outBuf[i * 3], outBuf[i * 3 + 1], outBuf[i * 3 + 2]));
        }
      } finally {
        calloc.free(paramsPtr);
        calloc.free(outPtr);
        calloc.free(inPtr);
      }
    }
    return [for (final p in points) transform.apply(p)];
  }

  /// 批量平面四参数相似变换（优先走 Rust ABI v7）。
  List<Point2> applySimilarity2DBatch(List<Point2> points, Similarity2DResult transform) {
    if (points.isEmpty) return const <Point2>[];
    final fn = _similarity2DApplyBatch;
    if (fn != null && _nativeAbiVersion >= 7) {
      final n = points.length;
      final inPtr = calloc<ffi.Double>(n * 2);
      final outPtr = calloc<ffi.Double>(n * 2);
      try {
        final inBuf = inPtr.asTypedList(n * 2);
        for (var i = 0; i < n; i++) {
          inBuf[i * 2] = points[i].x;
          inBuf[i * 2 + 1] = points[i].y;
        }
        if (fn(inPtr, outPtr, n, transform.dx, transform.dy, transform.scale, transform.rotationRad) == 0) {
          final outBuf = outPtr.asTypedList(n * 2);
          return List<Point2>.generate(n, (i) => Point2(outBuf[i * 2], outBuf[i * 2 + 1]));
        }
      } finally {
        calloc.free(outPtr);
        calloc.free(inPtr);
      }
    }
    return [for (final p in points) transform.apply(p)];
  }

  /// 多边形面积、周长与形心（优先走 Rust ABI v7）。
  PolygonMetricsResult computePolygonMetrics(List<Point2> points) {
    final fn = _polygonMetrics;
    if (fn != null && _nativeAbiVersion >= 7 && points.isNotEmpty) {
      final n = points.length;
      final xyPtr = calloc<ffi.Double>(n * 2);
      try {
        final buf = xyPtr.asTypedList(n * 2);
        for (var i = 0; i < n; i++) {
          buf[i * 2] = points[i].x;
          buf[i * 2 + 1] = points[i].y;
        }
        final res = fn(xyPtr, n);
        return PolygonMetricsResult(signedArea: res.signedArea, area: res.area, perimeter: res.perimeter, centroid: Point2(res.centroidX, res.centroidY));
      } finally {
        calloc.free(xyPtr);
      }
    }
    final signed = polygonAreaSigned(points);
    return PolygonMetricsResult(signedArea: signed, area: signed.abs(), perimeter: polygonPerimeter(points), centroid: polygonCentroid(points));
  }

  /// 方格网法土方量计算（含跨零线细分，优先走 Rust ABI v7）。
  GridVolumeResult computeGridEarthwork({required double cellSize, required List<List<double>> heights}) {
    final rows = heights.length;
    final cols = rows == 0 ? 0 : heights.first.length;
    if (rows < 2 || cols < 2 || cellSize <= 0) {
      return GridVolumeResult(cut: 0, fill: 0, net: 0, cellSize: cellSize, cells: const []);
    }
    final fn = _gridEarthwork;
    if (fn != null && _nativeAbiVersion >= 7 && heights.every((r) => r.length == cols)) {
      final cellCount = (rows - 1) * (cols - 1);
      final hPtr = calloc<ffi.Double>(rows * cols);
      final cellsPtr = calloc<_GridCellVolumeNative>(cellCount);
      try {
        final hBuf = hPtr.asTypedList(rows * cols);
        for (var r = 0; r < rows; r++) {
          final row = heights[r];
          for (var c = 0; c < cols; c++) {
            hBuf[r * cols + c] = row[c];
          }
        }
        final summary = fn(hPtr, rows, cols, cellSize, cellsPtr);
        final cells = <GridCellVolume>[];
        var idx = 0;
        for (var r = 0; r < rows - 1; r++) {
          for (var c = 0; c < cols - 1; c++) {
            final cell = cellsPtr[idx++];
            cells.add(GridCellVolume(r, c, cell.cut, cell.fill, corners: [heights[r][c], heights[r][c + 1], heights[r + 1][c], heights[r + 1][c + 1]], split: cell.split != 0));
          }
        }
        return GridVolumeResult(cut: summary.cut, fill: summary.fill, net: summary.net, cellSize: cellSize, cells: cells, splitCellCount: summary.splitCellCount);
      } finally {
        calloc.free(cellsPtr);
        calloc.free(hPtr);
      }
    }
    return volumeByGrid(cellSize: cellSize, heights: heights);
  }

  // ═══════════════════ ABI v8 导线 / 交会 / 曲线 / 拟合 ═══════════════════

  /// 闭合/附合导线全流程平差（优先走 Rust ABI v8，未加载时自动回退 Dart `traverseAdjust`）。
  TraverseResult? computeTraverseAdjust(
      {required Point2 start,
      Point2? end,
      required double startAzimuthDeg,
      double? endAzimuthDeg,
      required List<double> anglesDeg,
      required List<double> distances,
      bool leftAngles = true,
      bool closed = false,
      AngleConvention? forcedConvention,
      double angleLimitCoefficient = 40,
      double relativeLimitDenominator = 4000,
      MisclosureDistribution distribution = MisclosureDistribution.byLength}) {
    final fn = _traverseAdjust;
    if (fn == null || _nativeAbiVersion < 8) {
      return traverseAdjust(
          start: start,
          end: end,
          startAzimuthDeg: startAzimuthDeg,
          endAzimuthDeg: endAzimuthDeg,
          anglesDeg: anglesDeg,
          distances: distances,
          leftAngles: leftAngles,
          closed: closed,
          forcedConvention: forcedConvention,
          angleLimitCoefficient: angleLimitCoefficient,
          relativeLimitDenominator: relativeLimitDenominator,
          distribution: distribution,
          adjustCoordinates: distributeLargeTraverse);
    }
    final n = anglesDeg.length;
    final m = distances.length;
    if (n < 1 || (closed ? m != n : m != n + 1)) return null;
    final anglesPtr = calloc<ffi.Double>(n);
    final distsPtr = calloc<ffi.Double>(m);
    final caPtr = calloc<ffi.Double>(n);
    final azPtr = calloc<ffi.Double>(m);
    final dxPtr = calloc<ffi.Double>(m);
    final dyPtr = calloc<ffi.Double>(m);
    final cdxPtr = calloc<ffi.Double>(m);
    final cdyPtr = calloc<ffi.Double>(m);
    final ptsPtr = calloc<ffi.Double>((m + 1) * 2);
    try {
      anglesPtr.asTypedList(n).setAll(0, anglesDeg);
      distsPtr.asTypedList(m).setAll(0, distances);
      final forcedCode = switch (forcedConvention) { null => 0, AngleConvention.interiorSum => 1, AngleConvention.exteriorSum => 2 };
      final summary = fn(
          start.x,
          start.y,
          end != null ? 1 : 0,
          end?.x ?? 0.0,
          end?.y ?? 0.0,
          startAzimuthDeg,
          endAzimuthDeg != null ? 1 : 0,
          endAzimuthDeg ?? 0.0,
          anglesPtr,
          n,
          distsPtr,
          m,
          leftAngles ? 1 : 0,
          closed ? 1 : 0,
          forcedCode,
          angleLimitCoefficient,
          relativeLimitDenominator,
          distribution == MisclosureDistribution.byCoordinateComponent ? 1 : 0,
          caPtr,
          azPtr,
          dxPtr,
          dyPtr,
          cdxPtr,
          cdyPtr,
          ptsPtr);
      if (summary.status != 0) return null;
      final ptsBuf = ptsPtr.asTypedList((m + 1) * 2);
      final points = List<Point2>.generate(m + 1, (i) => Point2(ptsBuf[i * 2], ptsBuf[i * 2 + 1]));
      final convention = switch (summary.angleConvention) { 1 => AngleConvention.interiorSum, 2 => AngleConvention.exteriorSum, _ => null };
      return TraverseResult(
          angleSum: summary.angleSum,
          expectedAngleSum: summary.expectedAngleSum,
          angleMisclosureSec: summary.angleMisclosureSec,
          angleLimitSec: summary.angleLimitSec,
          correctedAnglesDeg: List<double>.from(caPtr.asTypedList(n)),
          azimuthsDeg: List<double>.from(azPtr.asTypedList(m)),
          distances: List<double>.from(distances),
          points: points,
          dx: List<double>.from(dxPtr.asTypedList(m)),
          dy: List<double>.from(dyPtr.asTypedList(m)),
          closedDx: List<double>.from(cdxPtr.asTypedList(m)),
          closedDy: List<double>.from(cdyPtr.asTypedList(m)),
          fx: summary.fx,
          fy: summary.fy,
          linearMisclosure: summary.linearMisclosure,
          totalLength: summary.totalLength,
          relativeDenominator: summary.relativeDenominator,
          relativeLimitDenominator: summary.relativeLimitDenominator,
          isClosed: closed,
          distribution: distribution,
          angleConvention: convention);
    } finally {
      calloc.free(ptsPtr);
      calloc.free(cdyPtr);
      calloc.free(cdxPtr);
      calloc.free(dyPtr);
      calloc.free(dxPtr);
      calloc.free(azPtr);
      calloc.free(caPtr);
      calloc.free(distsPtr);
      calloc.free(anglesPtr);
    }
  }

  /// 三点测角后方交会（优先走 Rust ABI v8）。
  Point2? computeAngularResection({required Point2 a, required Point2 b, required Point2 c, required double abTurnDeg, required double bcTurnDeg}) {
    final fn = _angularResection;
    if (fn != null && _nativeAbiVersion >= 8) {
      final res = fn(a.x, a.y, b.x, b.y, c.x, c.y, abTurnDeg, bcTurnDeg);
      if (res.status != 0) return null;
      return Point2(res.x, res.y);
    }
    return angularResection(a: a, b: b, c: c, abTurnDeg: abTurnDeg, bcTurnDeg: bcTurnDeg);
  }

  /// 前方交会（优先走 Rust ABI v8）。
  ForwardIntersectionResult? computeForwardIntersection({required Point2 a, required Point2 b, required double alphaDeg, required double betaDeg}) {
    final fn = _forwardIntersection;
    if (fn != null && _nativeAbiVersion >= 8) {
      final res = fn(a.x, a.y, b.x, b.y, alphaDeg, betaDeg);
      if (res.status != 0) return null;
      return ForwardIntersectionResult(
          point: Point2(res.x, res.y), alphaDeg: alphaDeg, betaDeg: betaDeg, gammaDeg: res.gammaDeg, distanceAp: res.distanceAp, distanceBp: res.distanceBp);
    }
    return forwardIntersection(a: a, b: b, alphaDeg: alphaDeg, betaDeg: betaDeg);
  }

  /// 教材表格法前方交会（底层坐标与交会角走 Rust ABI v8 同源解）。
  ForwardIntersectionTable? computeForwardIntersectionTable({required Point2 a, required Point2 b, required double alphaDeg, required double betaDeg}) {
    final base = computeForwardIntersection(a: a, b: b, alphaDeg: alphaDeg, betaDeg: betaDeg);
    if (base == null) return null;
    final tanA = math.tan(degToRad(alphaDeg));
    final tanB = math.tan(degToRad(betaDeg));
    final denom = tanA + tanB;
    final prod = tanA * tanB;
    final xaMinusXb = a.x - b.x;
    final ybMinusYa = b.y - a.y;
    return ForwardIntersectionTable(
        xa: a.x,
        ya: a.y,
        xb: b.x,
        yb: b.y,
        xaMinusXb: xaMinusXb,
        ybMinusYa: ybMinusYa,
        tanAlpha: tanA,
        tanBeta: tanB,
        tanAlphaTanBeta: prod,
        tanAlphaPlusTanBeta: denom,
        xaTanAlpha: a.x * tanA,
        yaTanAlpha: a.y * tanA,
        xbTanBeta: b.x * tanB,
        ybTanBeta: b.y * tanB,
        ybMinusYaTanAlphaTanBeta: ybMinusYa * prod,
        xaMinusXbTanAlphaTanBeta: xaMinusXb * prod,
        xp: base.point.x,
        yp: base.point.y,
        point: base.point,
        alphaDeg: alphaDeg,
        betaDeg: betaDeg,
        gammaDeg: base.gammaDeg,
        distanceAp: base.distanceAp,
        distanceBp: base.distanceBp);
  }

  /// 距离交会（测边交会，优先走 Rust ABI v8）。
  DistanceIntersectionResult computeDistanceIntersection({required Point2 a, required Point2 b, required double distanceAp, required double distanceBp}) {
    final fn = _distanceIntersection;
    if (fn != null && _nativeAbiVersion >= 8) {
      final res = fn(a.x, a.y, b.x, b.y, distanceAp, distanceBp);
      return switch (res.status) {
        0 => DistanceIntersectionResult(solutions: res.solutionCount <= 1 ? [Point2(res.x1, res.y1)] : [Point2(res.x1, res.y1), Point2(res.x2, res.y2)]),
        -1 => const DistanceIntersectionResult(solutions: [], error: '两已知点重合', structuredError: SurveyStructuredError(SurveyErrorCode.intersectionPointsCoincident, '两已知点重合')),
        -2 =>
          const DistanceIntersectionResult(solutions: [], error: '距离必须大于 0', structuredError: SurveyStructuredError(SurveyErrorCode.intersectionDistanceNonPositive, '距离必须大于 0')),
        -3 => const DistanceIntersectionResult(
            solutions: [], error: '两圆不相交：d1 + d2 小于基线长', structuredError: SurveyStructuredError(SurveyErrorCode.intersectionCirclesNoOverlapSum, '两圆不相交：d1 + d2 小于基线长')),
        _ => const DistanceIntersectionResult(
            solutions: [], error: '两圆不相交：距离之差大于基线长', structuredError: SurveyStructuredError(SurveyErrorCode.intersectionCirclesNoOverlapDiff, '两圆不相交：距离之差大于基线长'))
      };
    }
    return distanceIntersection(a: a, b: b, distanceAp: distanceAp, distanceBp: distanceBp);
  }

  Never _throwCurveError(int status, {required double radius, double? alphaDeg, double? transitionLength}) {
    switch (status) {
      case -1:
        throw SurveyArgumentError.value(radius, 'radius', SurveyErrorCode.curveRadiusInvalid, '曲线半径必须是大于零的有限数');
      case -2:
        throw SurveyArgumentError.value(alphaDeg, 'alphaDeg', SurveyErrorCode.curveAngleInvalid, '曲线转角必须在 0° 与 180° 之间');
      case -3:
        throw SurveyArgumentError.value(transitionLength, 'transitionLength', SurveyErrorCode.curveTransitionInvalid, '缓和曲线长必须是非负有限数');
      default:
        throw SurveyArgumentError(SurveyErrorCode.curveValueNotFinite, '曲线参数或计算结果超出有限数值范围');
    }
  }

  /// 圆曲线要素（优先走 Rust ABI v8）。
  CircularCurveResult computeCircularCurve({required double alphaDeg, required double radius, double jdStation = 0}) {
    final fn = _circularCurve;
    if (fn != null && _nativeAbiVersion >= 8) {
      final res = fn(alphaDeg, radius, jdStation);
      if (res.status != 0) {
        _throwCurveError(res.status, radius: radius, alphaDeg: alphaDeg);
      }
      return CircularCurveResult(
          alphaDeg: alphaDeg,
          radius: radius,
          tangent: res.tangent,
          curveLength: res.curveLength,
          external: res.externalDist,
          chordLength: res.chordLength,
          midOrdinate: res.midOrdinate,
          tangentDefect: res.tangentDefect,
          jdStation: jdStation,
          zyStation: res.zyStation,
          qzStation: res.qzStation,
          yzStation: res.yzStation);
    }
    return circularCurve(alphaDeg: alphaDeg, radius: radius, jdStation: jdStation);
  }

  /// 圆曲线切线支距（优先走 Rust ABI v8）。
  CurveOffset computeCircularCurveOffset({required double radius, required double arcLength}) {
    final fn = _circularCurveOffset;
    if (fn != null && _nativeAbiVersion >= 8) {
      final res = fn(radius, arcLength);
      if (res.status != 0) {
        _throwCurveError(res.status, radius: radius);
      }
      return CurveOffset(arcLength, res.x, res.y);
    }
    return circularCurveOffset(radius: radius, arcLength: arcLength);
  }

  /// 带缓和曲线的基本型平曲线要素（优先走 Rust ABI v8）。
  ClothoidCurveResult computeClothoidCurve({required double alphaDeg, required double radius, required double transitionLength, double jdStation = 0}) {
    final fn = _clothoidCurve;
    if (fn != null && _nativeAbiVersion >= 8) {
      final res = fn(alphaDeg, radius, transitionLength, jdStation);
      if (res.status != 0) {
        _throwCurveError(res.status, radius: radius, alphaDeg: alphaDeg, transitionLength: transitionLength);
      }
      return ClothoidCurveResult(
          alphaDeg: alphaDeg,
          radius: radius,
          transitionLength: transitionLength,
          parameter: res.parameter,
          transitionAngleDeg: res.transitionAngleDeg,
          shiftP: res.shiftP,
          tangentOffsetM: res.tangentOffsetM,
          tangent: res.tangent,
          curveLength: res.curveLength,
          circularLength: res.circularLength,
          external: res.externalDist,
          tangentDefect: res.tangentDefect,
          jdStation: jdStation,
          zhStation: res.zhStation,
          hyStation: res.hyStation,
          qzStation: res.qzStation,
          yhStation: res.yhStation,
          hzStation: res.hzStation);
    }
    return clothoidCurve(alphaDeg: alphaDeg, radius: radius, transitionLength: transitionLength, jdStation: jdStation);
  }

  /// 缓和曲线段切线支距（优先走 Rust ABI v8）。
  CurveOffset computeClothoidOffset({required double radius, required double transitionLength, required double arcLength}) {
    final fn = _clothoidOffset;
    if (fn != null && _nativeAbiVersion >= 8) {
      final res = fn(radius, transitionLength, arcLength);
      if (res.status != 0) {
        _throwCurveError(res.status, radius: radius, transitionLength: transitionLength);
      }
      return CurveOffset(arcLength, res.x, res.y);
    }
    return clothoidOffset(radius: radius, transitionLength: transitionLength, arcLength: arcLength);
  }

  /// 竖曲线要素（优先走 Rust ABI v8）。
  VerticalCurveResult computeVerticalCurve({required double gradeIn, required double gradeOut, required double radius, double vpiStation = 0, double vpiElevation = 0}) {
    final fn = _verticalCurve;
    if (fn != null && _nativeAbiVersion >= 8) {
      final res = fn(gradeIn, gradeOut, radius, vpiStation, vpiElevation);
      return VerticalCurveResult(
          gradeIn: gradeIn,
          gradeOut: gradeOut,
          gradeChange: res.gradeChange,
          radius: radius,
          tangent: res.tangent,
          curveLength: res.curveLength,
          external: res.externalDist,
          isCrest: res.isCrest != 0,
          vpiStation: vpiStation,
          vpiElevation: vpiElevation,
          bvcStation: res.bvcStation,
          bvcElevation: res.bvcElevation,
          evcStation: res.evcStation,
          evcElevation: res.evcElevation);
    }
    return verticalCurve(gradeIn: gradeIn, gradeOut: gradeOut, radius: radius, vpiStation: vpiStation, vpiElevation: vpiElevation);
  }

  /// 竖曲线任一里程设计高程（优先走 Rust ABI v8）。
  double computeVerticalElevationAt({required VerticalCurveResult curve, required double station}) {
    final fn = _verticalElevationAt;
    if (fn != null && _nativeAbiVersion >= 8) {
      return fn(curve.gradeIn, curve.gradeOut, curve.gradeChange, curve.curveLength, curve.vpiStation, curve.vpiElevation, curve.bvcStation, curve.bvcElevation, curve.evcStation,
          station);
    }
    return verticalElevationAt(curve: curve, station: station);
  }

  /// 平面四参数相似变换最小二乘拟合（含各点残差与 RMS，优先走 Rust ABI v8）。
  Similarity2DFit? computeFitSimilarity2DWithResiduals({required List<Point2> from, required List<Point2> to, double? fixedScale}) {
    final fn = _fitSimilarity2D;
    if (fn == null || _nativeAbiVersion < 8) {
      if (fixedScale == null) {
        return fitSimilarity2DWithResiduals(from: from, to: to);
      }
      final t = fitSimilarity2D(from: from, to: to, fixedScale: fixedScale);
      if (t == null) return null;
      final residuals = <double>[];
      var sum = 0.0;
      for (var i = 0; i < from.length; i++) {
        final q = t.apply(from[i]);
        final ex = q.x - to[i].x;
        final ey = q.y - to[i].y;
        final r = math.sqrt(ex * ex + ey * ey);
        residuals.add(r);
        sum += r * r;
      }
      return Similarity2DFit(t, residuals, math.sqrt(sum / from.length), from.length);
    }
    if (from.length != to.length || from.length < 2) return null;
    final n = from.length;
    final fromPtr = calloc<ffi.Double>(n * 2);
    final toPtr = calloc<ffi.Double>(n * 2);
    final resPtr = calloc<ffi.Double>(n);
    try {
      final fBuf = fromPtr.asTypedList(n * 2);
      final tBuf = toPtr.asTypedList(n * 2);
      for (var i = 0; i < n; i++) {
        fBuf[i * 2] = from[i].x;
        fBuf[i * 2 + 1] = from[i].y;
        tBuf[i * 2] = to[i].x;
        tBuf[i * 2 + 1] = to[i].y;
      }
      final res = fn(fromPtr, toPtr, n, fixedScale != null ? 1 : 0, fixedScale ?? 0.0, resPtr);
      if (res.status != 0) return null;
      return Similarity2DFit(Similarity2DResult(res.dx, res.dy, res.scale, res.rotationRad), List<double>.from(resPtr.asTypedList(n)), res.rms, n);
    } finally {
      calloc.free(resPtr);
      calloc.free(toPtr);
      calloc.free(fromPtr);
    }
  }

  /// 七参数布尔莎最小二乘拟合（含各点残差与 RMS，优先走 Rust ABI v8）。
  Helmert7Fit? computeFitHelmert7({required List<Cartesian> from, required List<Cartesian> to}) {
    final fn = _fitHelmert7;
    if (fn == null || _nativeAbiVersion < 8) {
      return fitHelmert7(from: from, to: to);
    }
    if (from.length != to.length || from.length < 3) return null;
    final n = from.length;
    final fromPtr = calloc<ffi.Double>(n * 3);
    final toPtr = calloc<ffi.Double>(n * 3);
    final resPtr = calloc<ffi.Double>(n);
    try {
      final fBuf = fromPtr.asTypedList(n * 3);
      final tBuf = toPtr.asTypedList(n * 3);
      for (var i = 0; i < n; i++) {
        fBuf[i * 3] = from[i].x;
        fBuf[i * 3 + 1] = from[i].y;
        fBuf[i * 3 + 2] = from[i].z;
        tBuf[i * 3] = to[i].x;
        tBuf[i * 3 + 1] = to[i].y;
        tBuf[i * 3 + 2] = to[i].z;
      }
      final res = fn(fromPtr, toPtr, n, resPtr);
      if (res.status != 0) return null;
      return Helmert7Fit(Helmert7(res.dx, res.dy, res.dz, res.exArcSec, res.eyArcSec, res.ezArcSec, res.scalePpm), List<double>.from(resPtr.asTypedList(n)), res.rms, n);
    } finally {
      calloc.free(resPtr);
      calloc.free(toPtr);
      calloc.free(fromPtr);
    }
  }

  ComputeBackend get activeBackend => _backend;
  int get nativeAbiVersion => _nativeAbiVersion;
  bool get isNativeLoaded => _backend == ComputeBackend.rustFfi;

  String get backendLabel => isNativeLoaded ? 'Rust FFI v$_nativeAbiVersion' : 'SurveyCore (Dart)';

  void _probeNative() {
    try {
      final ffi.DynamicLibrary lib;
      if (Platform.isWindows) {
        final adjacent = File.fromUri(File(Platform.resolvedExecutable).absolute.uri.resolve('survey_rust_core.dll'));
        lib = ffi.DynamicLibrary.open(adjacent.existsSync() ? adjacent.path : 'survey_rust_core.dll');
      } else if (Platform.isAndroid || Platform.isLinux) {
        lib = ffi.DynamicLibrary.open('libsurvey_rust_core.so');
      } else if (Platform.isMacOS || Platform.isIOS) {
        lib = ffi.DynamicLibrary.process();
      } else {
        return;
      }
      _bindLibrary(lib);
    } catch (_) {
      _clearNativeBindings();
    }
  }

  void _bindLibrary(ffi.DynamicLibrary lib) {
    try {
      final fn = lib.lookupFunction<_AbiVersionNative, _AbiVersionDart>('survey_rust_abi_version');
      final ver = fn();
      if (ver >= 1) {
        _tin = lib.lookupFunction<_TinNative, _TinCall>('survey_tin_compute_volume');
        _nearest = lib.lookupFunction<_NearestNative, _NearestCall>('survey_spatial_nearest_2d');
        if (ver >= 2) {
          _parseDxf = lib.lookupFunction<_ParseDxfCall, _ParseDxfCall>('survey_dxf_parse_json');
          _freeDxf = lib.lookupFunction<ffi.Void Function(ffi.Pointer<Utf8>), void Function(ffi.Pointer<Utf8>)>('survey_string_free');
        }
        if (ver >= 4) {
          _distributeTraverse = lib.lookupFunction<_TraverseNative, _TraverseCall>('survey_traverse_distribute');
        }
        if (ver >= 5) {
          _levelingCheck = lib.lookupFunction<_LevelingNative, _LevelingCall>('survey_leveling_check');
        }
        if (ver >= 6) {
          _generateDxf = lib.lookupFunction<_ParseDxfCall, _ParseDxfCall>('survey_dxf_generate');
        }
        if (ver >= 7) {
          _levelingCheckV2 = lib.lookupFunction<_LevelingV2Native, _LevelingV2Call>('survey_leveling_check_v2');
          _levelingRouteAdjust = lib.lookupFunction<_LevelingRouteNative, _LevelingRouteCall>('survey_leveling_route_adjust');
          _gaussForwardBatch = lib.lookupFunction<_GaussForwardBatchNative, _GaussForwardBatchCall>('survey_gauss_forward_batch');
          _gaussInverseBatch = lib.lookupFunction<_GaussInverseBatchNative, _GaussInverseBatchCall>('survey_gauss_inverse_batch');
          _blhToEcefBatch = lib.lookupFunction<_GeodesyBatchNative, _GeodesyBatchCall>('survey_blh_to_ecef_batch');
          _ecefToBlhBatch = lib.lookupFunction<_GeodesyBatchNative, _GeodesyBatchCall>('survey_ecef_to_blh_batch');
          _helmert7ApplyBatch = lib.lookupFunction<_Helmert7BatchNative, _Helmert7BatchCall>('survey_helmert7_apply_batch');
          _similarity2DApplyBatch = lib.lookupFunction<_Similarity2DBatchNative, _Similarity2DBatchCall>('survey_similarity2d_apply_batch');
          _polygonMetrics = lib.lookupFunction<_PolygonMetricsNativeFn, _PolygonMetricsCall>('survey_polygon_metrics');
          _gridEarthwork = lib.lookupFunction<_GridEarthworkNative, _GridEarthworkCall>('survey_grid_earthwork');
        }
        if (ver >= 8) {
          _traverseAdjust = lib.lookupFunction<_TraverseAdjustNative, _TraverseAdjustCall>('survey_traverse_adjust');
          _angularResection = lib.lookupFunction<_AngularResectionNative, _AngularResectionCall>('survey_angular_resection');
          _forwardIntersection = lib.lookupFunction<_ForwardIntersectionNativeFn, _ForwardIntersectionCall>('survey_forward_intersection');
          _distanceIntersection = lib.lookupFunction<_DistanceIntersectionNativeFn, _DistanceIntersectionCall>('survey_distance_intersection');
          _circularCurve = lib.lookupFunction<_CircularCurveNativeFn, _CircularCurveCall>('survey_circular_curve');
          _circularCurveOffset = lib.lookupFunction<_CircularCurveOffsetNativeFn, _CircularCurveOffsetCall>('survey_circular_curve_offset');
          _clothoidCurve = lib.lookupFunction<_ClothoidCurveNativeFn, _ClothoidCurveCall>('survey_clothoid_curve');
          _clothoidOffset = lib.lookupFunction<_ClothoidOffsetNativeFn, _ClothoidOffsetCall>('survey_clothoid_offset');
          _verticalCurve = lib.lookupFunction<_VerticalCurveNativeFn, _VerticalCurveCall>('survey_vertical_curve');
          _verticalElevationAt = lib.lookupFunction<_VerticalElevationNativeFn, _VerticalElevationCall>('survey_vertical_elevation_at');
          _fitSimilarity2D = lib.lookupFunction<_FitSimilarity2DNativeFn, _FitSimilarity2DCall>('survey_fit_similarity2d');
          _fitHelmert7 = lib.lookupFunction<_FitHelmert7NativeFn, _FitHelmert7Call>('survey_fit_helmert7');
        }
        if (ver >= 9) {
          _batchStakeoutBulk = lib.lookupFunction<_BatchStakeoutNative, _BatchStakeoutCall>('survey_batch_stakeout_bulk');
          _diagnoseLevelingBlunder = lib.lookupFunction<_LevelingBlunderNativeFn, _LevelingBlunderCall>('survey_diagnose_leveling_blunder');
          _diagnoseTraverseBlunder = lib.lookupFunction<_TraverseBlunderNativeFn, _TraverseBlunderCall>('survey_diagnose_traverse_blunder');
        }
        _nativeAbiVersion = ver;
        _backend = ComputeBackend.rustFfi;
      }
    } catch (_) {
      _clearNativeBindings();
    }
  }

  void _clearNativeBindings() {
    _tin = null;
    _nearest = null;
    _parseDxf = null;
    _generateDxf = null;
    _freeDxf = null;
    _levelingCheck = null;
    _levelingCheckV2 = null;
    _levelingRouteAdjust = null;
    _distributeTraverse = null;
    _gaussForwardBatch = null;
    _gaussInverseBatch = null;
    _blhToEcefBatch = null;
    _ecefToBlhBatch = null;
    _helmert7ApplyBatch = null;
    _similarity2DApplyBatch = null;
    _polygonMetrics = null;
    _gridEarthwork = null;
    _traverseAdjust = null;
    _angularResection = null;
    _forwardIntersection = null;
    _distanceIntersection = null;
    _circularCurve = null;
    _circularCurveOffset = null;
    _clothoidCurve = null;
    _clothoidOffset = null;
    _verticalCurve = null;
    _verticalElevationAt = null;
    _fitSimilarity2D = null;
    _fitHelmert7 = null;
    _batchStakeoutBulk = null;
    _diagnoseLevelingBlunder = null;
    _diagnoseTraverseBlunder = null;
    _nativeAbiVersion = 0;
    _backend = ComputeBackend.dartFallback;
  }

  /// 解析 ASCII DXF `ENTITIES` 段中的 `POINT` / `LINE` / `LWPOLYLINE`。
  List<DxfEntityRecord> parseDxfEntities(String content) {
    final parse = _parseDxf;
    final free = _freeDxf;
    if (parse != null && free != null && !content.contains('\u0000')) {
      final source = content.toNativeUtf8();
      var result = ffi.nullptr.cast<Utf8>();
      try {
        result = parse(source);
        if (result != ffi.nullptr) {
          final rows = (jsonDecode(result.toDartString()) as List).cast<List>();
          return rows.map((row) {
            final layer = row[1] as String;
            double number(int i) => (row[i] as num).toDouble();
            return switch (row[0]) {
              'point' => DxfPointRecord(layer: layer, x: number(2), y: number(3), z: number(4)),
              'line' => DxfLineRecord(layer: layer, x1: number(2), y1: number(3), z1: number(4), x2: number(5), y2: number(6), z2: number(7)),
              'polyline' => DxfLwPolylineRecord(
                  layer: layer, closed: row[2] as bool, vertices: (row[3] as List).cast<List>().map((v) => ((v[0] as num).toDouble(), (v[1] as num).toDouble())).toList()),
              _ => throw const FormatException()
            };
          }).toList();
        }
      } on FormatException {
        // An older native parser can return an unrecognized payload.
      } on TypeError {
        // Invalid coordinates are handled by the caller after parsing.
      } finally {
        if (result != ffi.nullptr) free(result);
        malloc.free(source);
      }
    }

    final lines = content.split(RegExp(r'\r?\n'));
    var inEntities = false;
    String? currentType;
    var layer = '0';
    var x = 0.0, y = 0.0, z = 0.0;
    var x2 = 0.0, y2 = 0.0, z2 = 0.0;
    var closed = false;
    final vertices = <(double, double)>[];
    double? pendingVx;
    final out = <DxfEntityRecord>[];

    void flush() {
      switch (currentType) {
        case 'POINT':
          out.add(DxfPointRecord(layer: layer, x: x, y: y, z: z));
        case 'LINE':
          out.add(DxfLineRecord(layer: layer, x1: x, y1: y, z1: z, x2: x2, y2: y2, z2: z2));
        case 'LWPOLYLINE':
          out.add(DxfLwPolylineRecord(layer: layer, closed: closed, vertices: List<(double, double)>.from(vertices)));
      }
    }

    for (var i = 0; i + 1 < lines.length; i += 2) {
      final code = lines[i].trim();
      final val = lines[i + 1].trim();
      if (code == '2' && val == 'ENTITIES') {
        inEntities = true;
        continue;
      }
      if (!inEntities) continue;
      if (code == '0' && val == 'ENDSEC') {
        flush();
        break;
      }
      if (code == '0') {
        flush();
        currentType = val;
        layer = '0';
        x = y = z = x2 = y2 = z2 = 0.0;
        closed = false;
        vertices.clear();
        pendingVx = null;
        continue;
      }
      switch (code) {
        case '8':
          layer = val;
        case '10':
          final parsed = double.tryParse(val);
          if (parsed != null) {
            if (currentType == 'LWPOLYLINE') {
              pendingVx = parsed;
            } else {
              x = parsed;
            }
          }
        case '20':
          final parsed = double.tryParse(val);
          if (parsed != null) {
            if (currentType == 'LWPOLYLINE') {
              if (pendingVx != null) {
                vertices.add((pendingVx, parsed));
                pendingVx = null;
              }
            } else {
              y = parsed;
            }
          }
        case '30':
          z = double.tryParse(val) ?? z;
        case '11':
          x2 = double.tryParse(val) ?? x2;
        case '21':
          y2 = double.tryParse(val) ?? y2;
        case '31':
          z2 = double.tryParse(val) ?? z2;
        case '70':
          final flags = int.tryParse(val) ?? 0;
          closed = (flags & 1) != 0;
      }
    }
    return out;
  }

  /// 基于三角网（TIN）棱柱体法计算挖方、填方、净方量与平面投影面积。
  TinEarthworkResult computeTinVolume(List<TinPoint3D> points, List<(int, int, int)> triangles, double designZ) {
    final native = _tin;
    if (native != null && points.isNotEmpty && triangles.isNotEmpty) {
      final coordinates = calloc<ffi.Double>(points.length * 3);
      final indices = calloc<ffi.Uint32>(triangles.length * 3);
      try {
        for (var i = 0; i < points.length; i++) {
          final p = points[i];
          coordinates[i * 3] = p.x;
          coordinates[i * 3 + 1] = p.y;
          coordinates[i * 3 + 2] = p.z;
        }
        for (var i = 0; i < triangles.length; i++) {
          final (a, b, c) = triangles[i];
          indices[i * 3] = a < 0 || a >= points.length ? points.length : a;
          indices[i * 3 + 1] = b < 0 || b >= points.length ? points.length : b;
          indices[i * 3 + 2] = c < 0 || c >= points.length ? points.length : c;
        }
        final result = native(coordinates, points.length, indices, triangles.length, designZ);
        return TinEarthworkResult(cutVolume: result.cut, fillVolume: result.fill, netVolume: result.net, planArea: result.area);
      } finally {
        calloc.free(coordinates);
        calloc.free(indices);
      }
    }
    var cut = 0.0;
    var fill = 0.0;
    var areaSum = 0.0;

    for (final (i0, i1, i2) in triangles) {
      if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= points.length || i1 >= points.length || i2 >= points.length) {
        continue;
      }
      final p0 = points[i0];
      final p1 = points[i1];
      final p2 = points[i2];
      if (!p0.x.isFinite ||
          !p0.y.isFinite ||
          !p0.z.isFinite ||
          !p1.x.isFinite ||
          !p1.y.isFinite ||
          !p1.z.isFinite ||
          !p2.x.isFinite ||
          !p2.y.isFinite ||
          !p2.z.isFinite ||
          !designZ.isFinite) {
        continue;
      }
      final area = 0.5 * ((p1.x - p0.x) * (p2.y - p0.y) - (p2.x - p0.x) * (p1.y - p0.y)).abs();
      if (!area.isFinite || area <= 1e-12) continue;
      areaSum += area;
      final dzAvg = ((p0.z - designZ) + (p1.z - designZ) + (p2.z - designZ)) / 3.0;
      final vol = area * dzAvg;
      if (vol >= 0) {
        cut += vol;
      } else {
        fill += -vol;
      }
    }

    return TinEarthworkResult(cutVolume: cut, fillVolume: fill, netVolume: cut - fill, planArea: areaSum);
  }

  /// 平面海量测点最近邻索引查询。
  NearestPointMatch? findNearestPoint(List<(double x, double y)> points, double targetX, double targetY) {
    if (points.isEmpty) return null;
    final native = _nearest;
    if (native != null) {
      final xs = calloc<ffi.Double>(points.length);
      final ys = calloc<ffi.Double>(points.length);
      try {
        for (var i = 0; i < points.length; i++) {
          xs[i] = points[i].$1;
          ys[i] = points[i].$2;
        }
        final i = native(xs, ys, points.length, targetX, targetY);
        if (i >= 0 && i < points.length) {
          final dx = xs[i] - targetX;
          final dy = ys[i] - targetY;
          return NearestPointMatch(index: i, distance: math.sqrt(dx * dx + dy * dy));
        }
      } finally {
        calloc.free(xs);
        calloc.free(ys);
      }
    }
    var bestIdx = 0;
    var bestD2 = double.infinity;
    for (var i = 0; i < points.length; i++) {
      final dx = points[i].$1 - targetX;
      final dy = points[i].$2 - targetY;
      final d2 = dx * dx + dy * dy;
      if (d2 < bestD2) {
        bestD2 = d2;
        bestIdx = i;
      }
    }
    return NearestPointMatch(index: bestIdx, distance: math.sqrt(bestD2));
  }

  /// 生成分层 ASCII DXF 文本（优先调用 Rust `survey_dxf_generate`，不可用时回退纯 Dart）。
  ///
  /// 工程测量坐标约定：`x` 为北坐标（N）、`y` 为东坐标（E），写入 DXF 时自动交换为
  /// CAD 横轴东坐标（组码 10 = `y`）与纵轴北坐标（组码 20 = `x`）。
  String exportDxf({required List<DxfExportPoint> points, List<DxfExportPolyline> polylines = const []}) {
    final generate = _generateDxf;
    final free = _freeDxf;
    if (generate != null && free != null) {
      final payload = jsonEncode({
        'points': [
          for (final p in points)
            if (p.x.isFinite && p.y.isFinite) {'name': p.name, 'x': p.x, 'y': p.y, if (p.z != null && p.z!.isFinite) 'z': p.z, 'layer': p.layer}
        ],
        'polylines': [
          for (final pl in polylines)
            if (pl.vertices.isNotEmpty)
              {
                'vertices': [
                  for (final (vx, vy) in pl.vertices)
                    if (vx.isFinite && vy.isFinite) [vx, vy]
                ],
                'closed': pl.closed,
                'layer': pl.layer
              }
        ]
      });
      if (!payload.contains('\u0000')) {
        final source = payload.toNativeUtf8();
        var result = ffi.nullptr.cast<Utf8>();
        try {
          result = generate(source);
          if (result != ffi.nullptr) {
            return result.toDartString();
          }
        } finally {
          if (result != ffi.nullptr) free(result);
          malloc.free(source);
        }
      }
    }

    return _exportDxfFallback(points: points, polylines: polylines);
  }

  static String _exportDxfFallback({required List<DxfExportPoint> points, required List<DxfExportPolyline> polylines}) {
    final controlChars = RegExp(r'[\r\n\x00]');
    String singleLine(String value) => value.replaceAll(controlChars, '').trim();
    String layerName(String layer) {
      final name = singleLine(layer);
      return name.isEmpty ? '0' : name;
    }

    final layers = <String>{
      '0',
      'POINTS',
      'ELEVATIONS',
      'TRAVERSE',
      'LEVELING',
      'CURVES',
      for (final p in points) layerName(p.layer),
      for (final pl in polylines) layerName(pl.layer)
    };
    int layerColor(String layer) => switch (layer) { 'POINTS' => 7, 'ELEVATIONS' => 3, 'TRAVERSE' => 1, 'LEVELING' => 5, 'CURVES' => 4, _ => 7 };

    final sb = StringBuffer()
      ..write('0\nSECTION\n2\nHEADER\n9\n\$ACADVER\n1\nAC1014\n0\nENDSEC\n')
      ..write('0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n5\n2\n100\nAcDbSymbolTable\n70\n${layers.length}\n');
    for (final layer in layers) {
      sb.write('0\nLAYER\n100\nAcDbSymbolTableRecord\n100\nAcDbLayerTableRecord\n'
          '2\n$layer\n70\n0\n62\n${layerColor(layer)}\n6\nCONTINUOUS\n');
    }
    sb.write('0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n');

    for (final p in points) {
      if (!p.x.isFinite || !p.y.isFinite) continue;
      final z = (p.z != null && p.z!.isFinite) ? p.z! : 0.0;
      final layer = layerName(p.layer);
      sb.write('0\nPOINT\n100\nAcDbEntity\n8\n$layer\n100\nAcDbPoint\n10\n${p.y.toStringAsFixed(6)}\n'
          '20\n${p.x.toStringAsFixed(6)}\n30\n${z.toStringAsFixed(6)}\n');
      final name = singleLine(p.name);
      if (name.isNotEmpty) {
        sb.write('0\nTEXT\n100\nAcDbEntity\n8\n$layer\n100\nAcDbText\n10\n${(p.y + 0.5).toStringAsFixed(6)}\n'
            '20\n${(p.x + 0.5).toStringAsFixed(6)}\n30\n${z.toStringAsFixed(6)}\n'
            '40\n1.5\n1\n$name\n100\nAcDbText\n');
      }
      if (p.z != null && p.z!.isFinite) {
        sb.write('0\nTEXT\n100\nAcDbEntity\n8\nELEVATIONS\n100\nAcDbText\n10\n${(p.y + 0.5).toStringAsFixed(6)}\n'
            '20\n${(p.x - 1.2).toStringAsFixed(6)}\n30\n${z.toStringAsFixed(6)}\n'
            '40\n1.2\n1\n${z.toStringAsFixed(3)}\n100\nAcDbText\n');
      }
    }

    for (final pl in polylines) {
      final valid = [
        for (final (vx, vy) in pl.vertices)
          if (vx.isFinite && vy.isFinite) (vx, vy)
      ];
      if (valid.isEmpty) continue;
      final layer = layerName(pl.layer);
      final flag = pl.closed ? 1 : 0;
      sb.write('0\nLWPOLYLINE\n100\nAcDbEntity\n8\n$layer\n100\nAcDbPolyline\n90\n${valid.length}\n70\n$flag\n');
      for (final (vx, vy) in valid) {
        sb.write('10\n${vy.toStringAsFixed(6)}\n20\n${vx.toStringAsFixed(6)}\n');
      }
    }

    sb.write('0\nENDSEC\n0\nEOF\n');
    return sb.toString();
  }
}
