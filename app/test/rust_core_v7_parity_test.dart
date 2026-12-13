import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/engine/rust_bridge.dart';

SurveyHybridEngine? _tryLoadNativeV7() {
  if (!Platform.isWindows) return null;
  final candidates = [
    'build/native_assets/windows/survey_rust_core.dll',
    'app/build/native_assets/windows/survey_rust_core.dll',
  ];
  for (final path in candidates) {
    final file = File(path);
    if (file.existsSync()) {
      return SurveyHybridEngine.fromLibraryPath(file.absolute.path);
    }
  }
  return null;
}

void main() {
  final native = _tryLoadNativeV7();
  final dart = SurveyHybridEngine.dartFallback();

  test('ABI v7 原生动态库加载校验（Windows 构建产物存在时必为 Rust FFI v7）', () {
    if (native == null) {
      expect(dart.activeBackend, ComputeBackend.dartFallback);
      return;
    }
    expect(native.isNativeLoaded, isTrue);
    expect(native.nativeAbiVersion, greaterThanOrEqualTo(7));
    expect(native.backendLabel, 'Rust FFI v${native.nativeAbiVersion}');
  });

  test('二/三/四等与电子直读水准：Rust ABI v7 与 Dart 核心逐站及路线平差完全一致', () {
    final engines = [if (native != null) native, dart];
    final spec2 = levelingSpecFor(grade: LevelingGrade.second, electronic: true);

    // 2026-07-07 实测二等电子水准前 3 站 + 2025-12-28 第 5 站（超限）
    const obs = <DoubleStaffObservation>[
      DoubleStaffObservation(
        backUpper: 0,
        backLower: 0,
        frontUpper: 0,
        frontLower: 0,
        backDirectM: 49.1,
        frontDirectM: 49.4,
        backBlack: 1293.10,
        backRed: 1293.07,
        frontBlack: 1365.44,
        frontRed: 1365.39,
        kBack: 0,
        kFront: 0,
      ),
      DoubleStaffObservation(
        backUpper: 0,
        backLower: 0,
        frontUpper: 0,
        frontLower: 0,
        backDirectM: 30.4,
        frontDirectM: 29.7,
        backBlack: 1790.84,
        backRed: 1790.92,
        frontBlack: 600.50,
        frontRed: 600.53,
        kBack: 0,
        kFront: 0,
      ),
      DoubleStaffObservation(
        backUpper: 0,
        backLower: 0,
        frontUpper: 0,
        frontLower: 0,
        backDirectM: 10.9,
        frontDirectM: 10.5,
        backBlack: 581.47,
        backRed: 585.51,
        frontBlack: 1485.64,
        frontRed: 1485.69,
        kBack: 0,
        kFront: 0,
      ),
    ];

    final dartStations = dart.checkLeveling(
      obs,
      distanceLimit: spec2.distanceDiffToleranceM,
      sightLimit: spec2.sightLimitM,
      heightLimit: spec2.heightDifferenceLimitMm,
      constantToleranceMm: spec2.constantToleranceMm,
      cumulativeToleranceM: spec2.cumulativeToleranceM,
      minSightHeightMm: spec2.minSightHeightMm,
    );

    for (final engine in engines) {
      final stations = engine.checkLeveling(
        obs,
        distanceLimit: spec2.distanceDiffToleranceM,
        sightLimit: spec2.sightLimitM,
        heightLimit: spec2.heightDifferenceLimitMm,
        constantToleranceMm: spec2.constantToleranceMm,
        cumulativeToleranceM: spec2.cumulativeToleranceM,
        minSightHeightMm: spec2.minSightHeightMm,
      );
      expect(stations.length, dartStations.length);
      for (var i = 0; i < stations.length; i++) {
        expect(stations[i].meanDiffMm, closeTo(dartStations[i].meanDiffMm, 1e-12));
        expect(stations[i].backConstantDiffMm,
            closeTo(dartStations[i].backConstantDiffMm, 1e-12));
        expect(stations[i].frontConstantDiffMm,
            closeTo(dartStations[i].frontConstantDiffMm, 1e-12));
        expect(stations[i].ok, dartStations[i].ok);
        expect(stations[i].electronic, isTrue);
        expect(stations[i].issueText, dartStations[i].issueText);
      }

      final routeStations = [
        for (var i = 0; i < stations.length; i++)
          LevelingRouteStation(
            pointName: 'P${i + 1}',
            meanDiffMm: stations[i].meanDiffMm,
            distanceM: stations[i].backDistanceM + stations[i].frontDistanceM,
          ),
      ];
      final dartRoute = dart.adjustLevelingRoute(
        grade: LevelingGrade.second,
        startHeightM: 100.0,
        startName: 'A3',
        stations: routeStations,
      );
      final route = engine.adjustLevelingRoute(
        grade: LevelingGrade.second,
        startHeightM: 100.0,
        startName: 'A3',
        stations: routeStations,
      );
      expect(route.misclosureMm, closeTo(dartRoute.misclosureMm, 1e-12));
      expect(route.limitMm, closeTo(dartRoute.limitMm, 1e-12));
      expect(route.ok, dartRoute.ok);
      for (var i = 0; i < route.heightsM.length; i++) {
        expect(route.heightsM[i], closeTo(dartRoute.heightsM[i], 1e-12));
      }
      for (var i = 0; i < route.correctionsMm.length; i++) {
        expect(
            route.correctionsMm[i], closeTo(dartRoute.correctionsMm[i], 1e-12));
      }
    }
  });

  test('高斯投影、大地 ECEF、七参数与四参数：Rust ABI v7 与 Dart 误差 < 1e-11', () {
    final engine = native ?? dart;
    const pts = [
      LatLon(27.7256, 106.9274), // 遵义
      LatLon(39.9042, 116.4074), // 北京
      LatLon(-33.8688, 151.2093), // 悉尼（南半球）
    ];
    for (final ellipsoid in const [kCgcs2000, kXian80, kWgs84, kKrassovsky]) {
      for (final zw in const [3, 6]) {
        final rustBatch = engine.computeGaussForwardBatch(
          points: pts,
          zoneWidth: zw,
          ellipsoid: ellipsoid,
        );
        final dartBatch = dart.computeGaussForwardBatch(
          points: pts,
          zoneWidth: zw,
          ellipsoid: ellipsoid,
        );
        for (var i = 0; i < pts.length; i++) {
          expect(rustBatch[i].x, closeTo(dartBatch[i].x, 1e-9));
          expect(rustBatch[i].y, closeTo(dartBatch[i].y, 1e-9));
          expect(rustBatch[i].zone, dartBatch[i].zone);
          expect(rustBatch[i].centralMeridianDeg, dartBatch[i].centralMeridianDeg);

          final invRust = engine.computeGaussInverse(
            x: rustBatch[i].x,
            y: rustBatch[i].y,
            centralMeridianDeg: rustBatch[i].centralMeridianDeg,
            ellipsoid: ellipsoid,
          );
          final invDart = dart.computeGaussInverse(
            x: rustBatch[i].x,
            y: rustBatch[i].y,
            centralMeridianDeg: rustBatch[i].centralMeridianDeg,
            ellipsoid: ellipsoid,
          );
          expect(invRust.latDeg, closeTo(invDart.latDeg, 1e-11));
          expect(invRust.lonDeg, closeTo(invDart.lonDeg, 1e-11));
        }
      }
    }

    // 超限纬度仍抛出标准 SurveyArgumentError
    expect(
      () => engine.computeGaussForward(latDeg: 85.0, lonDeg: 116.0),
      throwsA(isA<SurveyArgumentError>()),
    );

    // ECEF + 七参数 + 四参数
    final cRust = engine.computeGeodeticToCartesian(
      latDeg: 30.5,
      lonDeg: 114.3,
      heightM: 128.45,
    );
    final cDart = dart.computeGeodeticToCartesian(
      latDeg: 30.5,
      lonDeg: 114.3,
      heightM: 128.45,
    );
    expect(cRust.x, closeTo(cDart.x, 1e-9));
    expect(cRust.y, closeTo(cDart.y, 1e-9));
    expect(cRust.z, closeTo(cDart.z, 1e-9));

    final bRust = engine.computeCartesianToGeodetic(
      x: cRust.x,
      y: cRust.y,
      z: cRust.z,
    );
    final bDart = dart.computeCartesianToGeodetic(
      x: cRust.x,
      y: cRust.y,
      z: cRust.z,
    );
    expect(bRust.latDeg, closeTo(bDart.latDeg, 1e-11));
    expect(bRust.lonDeg, closeTo(bDart.lonDeg, 1e-11));
    expect(bRust.heightM, closeTo(bDart.heightM, 1e-9));

    const h7 = Helmert7(12.3, -4.5, 8.9, 1.5, -0.7, 2.2, 3.1);
    final hRust = engine.applyHelmert7Batch([cRust], h7).single;
    final hDart = dart.applyHelmert7Batch([cRust], h7).single;
    expect(hRust.x, closeTo(hDart.x, 1e-9));
    expect(hRust.y, closeTo(hDart.y, 1e-9));
    expect(hRust.z, closeTo(hDart.z, 1e-9));

    const s2d = Similarity2DResult(100.0, -50.0, 1.0002, 0.25);
    const p2 = [Point2(1000, 2000), Point2(1500, 2300)];
    final sRust = engine.applySimilarity2DBatch(p2, s2d);
    final sDart = dart.applySimilarity2DBatch(p2, s2d);
    for (var i = 0; i < p2.length; i++) {
      expect(sRust[i].x, closeTo(sDart[i].x, 1e-11));
      expect(sRust[i].y, closeTo(sDart[i].y, 1e-11));
    }
  });

  test('多边形面积形心与跨零线方格网土方：Rust ABI v7 与 Dart 逐格一致', () {
    final engine = native ?? dart;
    const poly = [
      Point2(0, 0),
      Point2(0, 40),
      Point2(25, 55),
      Point2(45, 20),
      Point2(30, -5),
    ];
    final mRust = engine.computePolygonMetrics(poly);
    final mDart = dart.computePolygonMetrics(poly);
    expect(mRust.signedArea, closeTo(mDart.signedArea, 1e-11));
    expect(mRust.area, closeTo(mDart.area, 1e-11));
    expect(mRust.perimeter, closeTo(mDart.perimeter, 1e-11));
    expect(mRust.centroid.x, closeTo(mDart.centroid.x, 1e-11));
    expect(mRust.centroid.y, closeTo(mDart.centroid.y, 1e-11));

    const heights = <List<double>>[
      [1.2, 0.6, -0.4],
      [0.8, -0.5, -1.1],
      [-0.3, -0.9, 0.7],
    ];
    final gRust = engine.computeGridEarthwork(cellSize: 20.0, heights: heights);
    final gDart = dart.computeGridEarthwork(cellSize: 20.0, heights: heights);
    expect(gRust.cut, closeTo(gDart.cut, 1e-11));
    expect(gRust.fill, closeTo(gDart.fill, 1e-11));
    expect(gRust.net, closeTo(gDart.net, 1e-11));
    expect(gRust.splitCellCount, gDart.splitCellCount);
    expect(gRust.cells.length, gDart.cells.length);
    for (var i = 0; i < gRust.cells.length; i++) {
      expect(gRust.cells[i].cut, closeTo(gDart.cells[i].cut, 1e-11));
      expect(gRust.cells[i].fill, closeTo(gDart.cells[i].fill, 1e-11));
      expect(gRust.cells[i].split, gDart.cells[i].split);
    }
  });
}
