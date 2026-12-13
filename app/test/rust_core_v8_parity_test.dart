import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/engine/rust_bridge.dart';

SurveyHybridEngine? _tryLoadNativeV8() {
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
  final native = _tryLoadNativeV8();
  final dart = SurveyHybridEngine.dartFallback();

  test('ABI v8 原生动态库加载校验（Windows 构建产物存在时必为 Rust FFI v8）', () {
    if (native == null) {
      expect(dart.activeBackend, ComputeBackend.dartFallback);
      return;
    }
    expect(native.isNativeLoaded, isTrue);
    expect(native.nativeAbiVersion, greaterThanOrEqualTo(8));
    expect(native.backendLabel, 'Rust FFI v${native.nativeAbiVersion}');
  });

  test('导线全流程平差（闭合左/右角/强制外角、附合、边长与分量比例）：Rust ABI v8 与 Dart 完全一致', () {
    final engine = native ?? dart;

    void verifyCase({
      required Point2 start,
      Point2? end,
      required double startAz,
      double? endAz,
      required List<double> angles,
      required List<double> dists,
      required bool left,
      required bool closed,
      AngleConvention? forced,
      required MisclosureDistribution dist,
    }) {
      final rRust = engine.computeTraverseAdjust(
        start: start,
        end: end,
        startAzimuthDeg: startAz,
        endAzimuthDeg: endAz,
        anglesDeg: angles,
        distances: dists,
        leftAngles: left,
        closed: closed,
        forcedConvention: forced,
        distribution: dist,
      );
      final rDart = dart.computeTraverseAdjust(
        start: start,
        end: end,
        startAzimuthDeg: startAz,
        endAzimuthDeg: endAz,
        anglesDeg: angles,
        distances: dists,
        leftAngles: left,
        closed: closed,
        forcedConvention: forced,
        distribution: dist,
      );
      if (rDart == null) {
        expect(rRust, isNull);
        return;
      }
      expect(rRust, isNotNull);
      expect(rRust!.angleConvention, rDart.angleConvention);
      expect(rRust.angleSum, closeTo(rDart.angleSum, 1e-12));
      expect(rRust.expectedAngleSum, closeTo(rDart.expectedAngleSum, 1e-12));
      expect(rRust.angleMisclosureSec, closeTo(rDart.angleMisclosureSec, 1e-10));
      expect(rRust.angleLimitSec, closeTo(rDart.angleLimitSec, 1e-12));
      expect(rRust.fx, closeTo(rDart.fx, 1e-11));
      expect(rRust.fy, closeTo(rDart.fy, 1e-11));
      expect(rRust.linearMisclosure, closeTo(rDart.linearMisclosure, 1e-11));
      expect(rRust.totalLength, closeTo(rDart.totalLength, 1e-12));
      if (rDart.relativeDenominator.isInfinite) {
        expect(rRust.relativeDenominator.isInfinite, isTrue);
      } else {
        expect(rRust.relativeDenominator,
            closeTo(rDart.relativeDenominator, 1e-7));
      }
      for (var i = 0; i < rDart.correctedAnglesDeg.length; i++) {
        expect(rRust.correctedAnglesDeg[i],
            closeTo(rDart.correctedAnglesDeg[i], 1e-12));
      }
      for (var i = 0; i < rDart.azimuthsDeg.length; i++) {
        expect(rRust.azimuthsDeg[i], closeTo(rDart.azimuthsDeg[i], 1e-12));
        expect(rRust.dx[i], closeTo(rDart.dx[i], 1e-11));
        expect(rRust.dy[i], closeTo(rDart.dy[i], 1e-11));
        expect(rRust.closedDx[i], closeTo(rDart.closedDx[i], 1e-11));
        expect(rRust.closedDy[i], closeTo(rDart.closedDy[i], 1e-11));
      }
      for (var i = 0; i < rDart.points.length; i++) {
        expect(rRust.points[i].x, closeTo(rDart.points[i].x, 1e-11));
        expect(rRust.points[i].y, closeTo(rDart.points[i].y, 1e-11));
      }
    }

    // 1. 闭合导线（左角 + 边长比例）
    verifyCase(
      start: const Point2(1000.0, 2000.0),
      startAz: 35.25,
      angles: const [90.005, 89.998, 90.002, 89.991],
      dists: const [120.5, 135.2, 119.8, 135.4],
      left: true,
      closed: true,
      dist: MisclosureDistribution.byLength,
    );

    // 2. 闭合导线（顺时针右角自动判内角和 + 分量比例）
    verifyCase(
      start: const Point2(500.0, 500.0),
      startAz: 120.0,
      angles: const [108.01, 107.99, 108.005, 107.995, 107.99],
      dists: const [80.0, 95.0, 110.0, 88.0, 92.0],
      left: false,
      closed: true,
      dist: MisclosureDistribution.byCoordinateComponent,
    );

    // 3. 闭合导线（强制外角和）
    verifyCase(
      start: const Point2(0.0, 0.0),
      startAz: 15.0,
      angles: const [270.0, 270.0, 270.0, 270.0],
      dists: const [100.0, 100.0, 100.0, 100.0],
      left: false,
      closed: true,
      forced: AngleConvention.exteriorSum,
      dist: MisclosureDistribution.byLength,
    );

    // 4. 附合导线（左角 + 边长比例 / 右角 + 分量比例）
    verifyCase(
      start: const Point2(100.0, 200.0),
      end: const Point2(420.5, 385.2),
      startAz: 25.5,
      endAz: 72.3,
      angles: const [195.2, 168.4, 203.1],
      dists: const [115.0, 130.5, 128.0, 110.2],
      left: true,
      closed: false,
      dist: MisclosureDistribution.byLength,
    );
    verifyCase(
      start: const Point2(100.0, 200.0),
      end: const Point2(420.5, 385.2),
      startAz: 25.5,
      endAz: 72.3,
      angles: const [164.8, 191.6, 156.9],
      dists: const [115.0, 130.5, 128.0, 110.2],
      left: false,
      closed: false,
      dist: MisclosureDistribution.byCoordinateComponent,
    );

    // 5. 非法输入返回 null
    verifyCase(
      start: const Point2(0, 0),
      startAz: 0,
      angles: const [90, 90],
      dists: const [100, -5],
      left: true,
      closed: true,
      dist: MisclosureDistribution.byLength,
    );
  });

  test('三类交会（后方交会、前方交会表格、距离交会及错误码）：Rust ABI v8 与 Dart 完全一致', () {
    final engine = native ?? dart;

    // 1. 后方交会（大坐标高斯坐标 + 危险圆拒判）
    const a = Point2(3071100.0, 502000.0);
    const b = Point2(3071280.0, 502190.0);
    const c = Point2(3071050.0, 502260.0);
    const trueP = Point2(3071010.0, 502115.0);
    final abTurn = wrapDeg(azimuthDeg(trueP, b) - azimuthDeg(trueP, a));
    final bcTurn = wrapDeg(azimuthDeg(trueP, c) - azimuthDeg(trueP, b));
    final resRust = engine.computeAngularResection(
      a: a,
      b: b,
      c: c,
      abTurnDeg: abTurn,
      bcTurnDeg: bcTurn,
    );
    final resDart = dart.computeAngularResection(
      a: a,
      b: b,
      c: c,
      abTurnDeg: abTurn,
      bcTurnDeg: bcTurn,
    );
    expect(resRust, isNotNull);
    expect(resDart, isNotNull);
    expect(resRust!.x, closeTo(resDart!.x, 1e-9));
    expect(resRust.y, closeTo(resDart.y, 1e-9));
    expect(resRust.x, closeTo(trueP.x, 1e-9));
    expect(resRust.y, closeTo(trueP.y, 1e-9));

    // 危险圆
    expect(
      engine.computeAngularResection(
        a: const Point2(100, 0),
        b: const Point2(0, 100),
        c: const Point2(-100, 0),
        abTurnDeg: 45,
        bcTurnDeg: 45,
      ),
      isNull,
    );

    // 2. 前方交会与表格法
    final fwdRust = engine.computeForwardIntersectionTable(
      a: const Point2(1250.4, 3420.8),
      b: const Point2(1380.9, 3610.2),
      alphaDeg: 52.35,
      betaDeg: 64.80,
    );
    final fwdDart = dart.computeForwardIntersectionTable(
      a: const Point2(1250.4, 3420.8),
      b: const Point2(1380.9, 3610.2),
      alphaDeg: 52.35,
      betaDeg: 64.80,
    );
    expect(fwdRust, isNotNull);
    expect(fwdRust!.xp, closeTo(fwdDart!.xp, 1e-11));
    expect(fwdRust.yp, closeTo(fwdDart.yp, 1e-11));
    expect(fwdRust.gammaDeg, closeTo(fwdDart.gammaDeg, 1e-12));
    expect(fwdRust.distanceAp, closeTo(fwdDart.distanceAp, 1e-11));
    expect(fwdRust.distanceBp, closeTo(fwdDart.distanceBp, 1e-11));
    expect(
      engine.computeForwardIntersection(
        a: const Point2(0, 0),
        b: const Point2(0, 100),
        alphaDeg: 89.8,
        betaDeg: 89.8,
      ),
      isNull,
    );

    // 3. 距离交会（双解、单解切点及 4 类结构化错误）
    final d2Rust = engine.computeDistanceIntersection(
      a: const Point2(10, 20),
      b: const Point2(110, 20),
      distanceAp: 60,
      distanceBp: 80,
    );
    final d2Dart = dart.computeDistanceIntersection(
      a: const Point2(10, 20),
      b: const Point2(110, 20),
      distanceAp: 60,
      distanceBp: 80,
    );
    expect(d2Rust.solutions.length, 2);
    for (var i = 0; i < 2; i++) {
      expect(d2Rust.solutions[i].x, closeTo(d2Dart.solutions[i].x, 1e-11));
      expect(d2Rust.solutions[i].y, closeTo(d2Dart.solutions[i].y, 1e-11));
    }

    final d1Rust = engine.computeDistanceIntersection(
      a: const Point2(0, 0),
      b: const Point2(100, 0),
      distanceAp: 40,
      distanceBp: 60,
    );
    expect(d1Rust.solutions.length, 1);
    expect(d1Rust.solutions.single.x, closeTo(40, 1e-12));

    expect(
      engine
          .computeDistanceIntersection(
            a: const Point2(0, 0),
            b: const Point2(0, 0),
            distanceAp: 10,
            distanceBp: 10,
          )
          .structuredError
          ?.code,
      SurveyErrorCode.intersectionPointsCoincident,
    );
    expect(
      engine
          .computeDistanceIntersection(
            a: const Point2(0, 0),
            b: const Point2(10, 0),
            distanceAp: 0,
            distanceBp: 10,
          )
          .structuredError
          ?.code,
      SurveyErrorCode.intersectionDistanceNonPositive,
    );
    expect(
      engine
          .computeDistanceIntersection(
            a: const Point2(0, 0),
            b: const Point2(100, 0),
            distanceAp: 30,
            distanceBp: 40,
          )
          .structuredError
          ?.code,
      SurveyErrorCode.intersectionCirclesNoOverlapSum,
    );
    expect(
      engine
          .computeDistanceIntersection(
            a: const Point2(0, 0),
            b: const Point2(100, 0),
            distanceAp: 150,
            distanceBp: 20,
          )
          .structuredError
          ?.code,
      SurveyErrorCode.intersectionCirclesNoOverlapDiff,
    );
  });

  test('平曲线与竖曲线要素及支距：Rust ABI v8 与 Dart 完全一致且异常口径一致', () {
    final engine = native ?? dart;

    final ccRust = engine.computeCircularCurve(
      alphaDeg: 42.75,
      radius: 350.0,
      jdStation: 1520.4,
    );
    final ccDart = dart.computeCircularCurve(
      alphaDeg: 42.75,
      radius: 350.0,
      jdStation: 1520.4,
    );
    expect(ccRust.tangent, closeTo(ccDart.tangent, 1e-12));
    expect(ccRust.curveLength, closeTo(ccDart.curveLength, 1e-12));
    expect(ccRust.external, closeTo(ccDart.external, 1e-12));
    expect(ccRust.chordLength, closeTo(ccDart.chordLength, 1e-12));
    expect(ccRust.midOrdinate, closeTo(ccDart.midOrdinate, 1e-12));
    expect(ccRust.tangentDefect, closeTo(ccDart.tangentDefect, 1e-12));
    expect(ccRust.zyStation, closeTo(ccDart.zyStation, 1e-12));
    expect(ccRust.qzStation, closeTo(ccDart.qzStation, 1e-12));
    expect(ccRust.yzStation, closeTo(ccDart.yzStation, 1e-12));

    final coRust =
        engine.computeCircularCurveOffset(radius: 350.0, arcLength: 120.5);
    final coDart =
        dart.computeCircularCurveOffset(radius: 350.0, arcLength: 120.5);
    expect(coRust.x, closeTo(coDart.x, 1e-12));
    expect(coRust.y, closeTo(coDart.y, 1e-12));

    final clRust = engine.computeClothoidCurve(
      alphaDeg: 38.2,
      radius: 400.0,
      transitionLength: 80.0,
      jdStation: 2345.6,
    );
    final clDart = dart.computeClothoidCurve(
      alphaDeg: 38.2,
      radius: 400.0,
      transitionLength: 80.0,
      jdStation: 2345.6,
    );
    expect(clRust.parameter, closeTo(clDart.parameter, 1e-12));
    expect(clRust.transitionAngleDeg, closeTo(clDart.transitionAngleDeg, 1e-12));
    expect(clRust.shiftP, closeTo(clDart.shiftP, 1e-12));
    expect(clRust.tangentOffsetM, closeTo(clDart.tangentOffsetM, 1e-12));
    expect(clRust.tangent, closeTo(clDart.tangent, 1e-12));
    expect(clRust.curveLength, closeTo(clDart.curveLength, 1e-12));
    expect(clRust.circularLength, closeTo(clDart.circularLength, 1e-12));
    expect(clRust.external, closeTo(clDart.external, 1e-12));
    expect(clRust.tangentDefect, closeTo(clDart.tangentDefect, 1e-12));
    expect(clRust.zhStation, closeTo(clDart.zhStation, 1e-12));
    expect(clRust.hyStation, closeTo(clDart.hyStation, 1e-12));
    expect(clRust.qzStation, closeTo(clDart.qzStation, 1e-12));
    expect(clRust.yhStation, closeTo(clDart.yhStation, 1e-12));
    expect(clRust.hzStation, closeTo(clDart.hzStation, 1e-12));

    for (final ls in const [80.0, 0.0]) {
      final offRust = engine.computeClothoidOffset(
        radius: 400.0,
        transitionLength: ls,
        arcLength: 55.0,
      );
      final offDart = dart.computeClothoidOffset(
        radius: 400.0,
        transitionLength: ls,
        arcLength: 55.0,
      );
      expect(offRust.x, closeTo(offDart.x, 1e-12));
      expect(offRust.y, closeTo(offDart.y, 1e-12));
    }

    // 异常口径一致
    expect(
      () => engine.computeCircularCurve(alphaDeg: 30, radius: -10),
      throwsA(
        isA<SurveyArgumentError>()
            .having((e) => e.code, 'code', SurveyErrorCode.curveRadiusInvalid),
      ),
    );
    expect(
      () => engine.computeCircularCurve(alphaDeg: 180, radius: 100),
      throwsA(
        isA<SurveyArgumentError>()
            .having((e) => e.code, 'code', SurveyErrorCode.curveAngleInvalid),
      ),
    );
    expect(
      () => engine.computeClothoidCurve(
        alphaDeg: 30,
        radius: 100,
        transitionLength: -5,
      ),
      throwsA(
        isA<SurveyArgumentError>().having(
          (e) => e.code,
          'code',
          SurveyErrorCode.curveTransitionInvalid,
        ),
      ),
    );

    // 竖曲线（凸形、凹形与零变坡）
    for (final (g1, g2) in const [(0.032, -0.025), (-0.018, 0.024), (0.02, 0.02)]) {
      final vcRust = engine.computeVerticalCurve(
        gradeIn: g1,
        gradeOut: g2,
        radius: 6000.0,
        vpiStation: 1200.0,
        vpiElevation: 88.5,
      );
      final vcDart = dart.computeVerticalCurve(
        gradeIn: g1,
        gradeOut: g2,
        radius: 6000.0,
        vpiStation: 1200.0,
        vpiElevation: 88.5,
      );
      expect(vcRust.isCrest, vcDart.isCrest);
      expect(vcRust.curveLength, closeTo(vcDart.curveLength, 1e-12));
      expect(vcRust.external, closeTo(vcDart.external, 1e-12));
      expect(vcRust.bvcStation, closeTo(vcDart.bvcStation, 1e-12));
      expect(vcRust.evcElevation, closeTo(vcDart.evcElevation, 1e-12));
      for (final s in const [900.0, 1150.0, 1200.0, 1260.0, 1600.0]) {
        expect(
          engine.computeVerticalElevationAt(curve: vcRust, station: s),
          closeTo(
              dart.computeVerticalElevationAt(curve: vcDart, station: s), 1e-12),
        );
      }
    }
  });

  test('平面四参数与空间七参数最小二乘拟合：Rust ABI v8 与 Dart 完全一致', () {
    final engine = native ?? dart;

    // 1. 平面四参数（自由尺度 + 固定尺度 + 共线退化）
    const from2 = [
      Point2(100.0, 200.0),
      Point2(420.0, 180.0),
      Point2(450.0, 510.0),
      Point2(120.0, 490.0),
    ];
    const to2 = [
      Point2(115.23, 192.41),
      Point2(436.18, 178.92),
      Point2(459.44, 509.75),
      Point2(128.61, 483.18),
    ];
    for (final fixedScale in <double?>[null, 1.0]) {
      final fRust = engine.computeFitSimilarity2DWithResiduals(
        from: from2,
        to: to2,
        fixedScale: fixedScale,
      );
      final fDart = dart.computeFitSimilarity2DWithResiduals(
        from: from2,
        to: to2,
        fixedScale: fixedScale,
      );
      expect(fRust, isNotNull);
      expect(fDart, isNotNull);
      expect(fRust!.transform.dx, closeTo(fDart!.transform.dx, 1e-11));
      expect(fRust.transform.dy, closeTo(fDart.transform.dy, 1e-11));
      expect(fRust.transform.scale, closeTo(fDart.transform.scale, 1e-12));
      expect(fRust.transform.rotationRad,
          closeTo(fDart.transform.rotationRad, 1e-12));
      expect(fRust.rms, closeTo(fDart.rms, 1e-11));
      for (var i = 0; i < from2.length; i++) {
        expect(fRust.residuals[i], closeTo(fDart.residuals[i], 1e-11));
      }
    }
    // 3 点共线退化返回 null
    expect(
      engine.computeFitSimilarity2DWithResiduals(
        from: const [Point2(0, 0), Point2(50, 50), Point2(100, 100)],
        to: const [Point2(1, 2), Point2(51, 52), Point2(101, 102)],
      ),
      isNull,
    );

    // 2. 七参数布尔莎最小二乘拟合（含轻微观测噪声 + 奇异退化）
    const from3 = [
      Cartesian(-2177000.0, 4388000.0, 4070000.0),
      Cartesian(-2075000.0, 4490000.0, 4020000.0),
      Cartesian(-2120000.0, 4340000.0, 4172000.0),
      Cartesian(-2240000.0, 4430000.0, 4095000.0),
    ];
    const hTrue = Helmert7(12.34, -5.67, 8.91, 1.25, -0.75, 2.1, 4.5);
    final to3 = [
      for (var i = 0; i < from3.length; i++)
        () {
          final p = hTrue.apply(from3[i]);
          return Cartesian(p.x + (i - 1.5) * 0.002, p.y - i * 0.001, p.z + 0.001);
        }(),
    ];
    final hRust = engine.computeFitHelmert7(from: from3, to: to3);
    final hDart = dart.computeFitHelmert7(from: from3, to: to3);
    expect(hRust, isNotNull);
    expect(hDart, isNotNull);
    expect(hRust!.transform.dx, closeTo(hDart!.transform.dx, 1e-9));
    expect(hRust.transform.dy, closeTo(hDart.transform.dy, 1e-9));
    expect(hRust.transform.dz, closeTo(hDart.transform.dz, 1e-9));
    expect(hRust.transform.exArcSec, closeTo(hDart.transform.exArcSec, 1e-10));
    expect(hRust.transform.eyArcSec, closeTo(hDart.transform.eyArcSec, 1e-10));
    expect(hRust.transform.ezArcSec, closeTo(hDart.transform.ezArcSec, 1e-10));
    expect(hRust.transform.scalePpm, closeTo(hDart.transform.scalePpm, 1e-10));
    expect(hRust.rms, closeTo(hDart.rms, 1e-11));
    for (var i = 0; i < from3.length; i++) {
      expect(hRust.residuals[i], closeTo(hDart.residuals[i], 1e-11));
    }

    // 共线奇异构形返回 null
    expect(
      engine.computeFitHelmert7(
        from: const [
          Cartesian(0, 0, 0),
          Cartesian(100, 100, 100),
          Cartesian(200, 200, 200),
        ],
        to: const [
          Cartesian(1, 1, 1),
          Cartesian(101, 101, 101),
          Cartesian(201, 201, 201),
        ],
      ),
      isNull,
    );
  });
}
