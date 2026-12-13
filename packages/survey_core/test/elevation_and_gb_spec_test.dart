import 'dart:math' as math;

import 'package:survey_core/survey_core.dart';
import 'package:test/test.dart';

void main() {
  group('GB/T 12898—2009 levelingSpecFor (表 6 / 表 7 / 表 9)', () {
    test('三等水准：DS3/DS1、中丝/光学测微、平原/山地全部限差严格对齐', () {
      final thirdDs3MiddlePlain = levelingSpecFor(
        grade: LevelingGrade.third,
        instrument: LevelingInstrumentClass.ds3,
        readingMethod: LevelingReadingMethod.middleWire,
        mountain: false,
      );
      expect(thirdDs3MiddlePlain.sightLimitM, 75.0);
      expect(thirdDs3MiddlePlain.distanceDiffToleranceM, 2.0);
      expect(thirdDs3MiddlePlain.cumulativeToleranceM, 5.0);
      expect(thirdDs3MiddlePlain.constantToleranceMm, 2.0);
      expect(thirdDs3MiddlePlain.heightDifferenceLimitMm, 3.0);
      expect(thirdDs3MiddlePlain.closureLengthCoefficient, 12.0);
      expect(thirdDs3MiddlePlain.closureStationCoefficient, 4.0);

      final thirdDs1MicroMountain = levelingSpecFor(
        grade: LevelingGrade.third,
        instrument: LevelingInstrumentClass.ds1OrDs05,
        readingMethod: LevelingReadingMethod.opticalMicrometer,
        mountain: true,
      );
      expect(thirdDs1MicroMountain.sightLimitM, 100.0);
      expect(thirdDs1MicroMountain.distanceDiffToleranceM, 2.0);
      expect(thirdDs1MicroMountain.cumulativeToleranceM, 5.0);
      expect(thirdDs1MicroMountain.constantToleranceMm, 1.0);
      expect(thirdDs1MicroMountain.heightDifferenceLimitMm, 1.5);
      expect(thirdDs1MicroMountain.closureLengthCoefficient, 15.0);
      expect(thirdDs1MicroMountain.closureStationCoefficient, 4.0);
    });

    test('四等水准：DS3/DS1、默认 5m 与严格 3m、平原/山地限差严格对齐', () {
      final fourthDefault = levelingSpecFor(
        grade: LevelingGrade.fourth,
        instrument: LevelingInstrumentClass.ds3,
        mountain: false,
      );
      expect(fourthDefault.sightLimitM, 100.0);
      expect(fourthDefault.distanceDiffToleranceM, 5.0);
      expect(fourthDefault.cumulativeToleranceM, 10.0);
      expect(fourthDefault.constantToleranceMm, 3.0);
      expect(fourthDefault.heightDifferenceLimitMm, 5.0);
      expect(fourthDefault.closureLengthCoefficient, 20.0);
      expect(fourthDefault.closureStationCoefficient, 6.0);

      final fourthStrictDs1Mountain = levelingSpecFor(
        grade: LevelingGrade.fourth,
        instrument: LevelingInstrumentClass.ds1OrDs05,
        mountain: true,
        fourthDistanceDiffLimitM: 3.0,
      );
      expect(fourthStrictDs1Mountain.sightLimitM, 150.0);
      expect(fourthStrictDs1Mountain.distanceDiffToleranceM, 3.0);
      expect(fourthStrictDs1Mountain.cumulativeToleranceM, 10.0);
      expect(fourthStrictDs1Mountain.constantToleranceMm, 3.0);
      expect(fourthStrictDs1Mountain.heightDifferenceLimitMm, 5.0);
      expect(fourthStrictDs1Mountain.closureLengthCoefficient, 25.0);
      expect(fourthStrictDs1Mountain.closureStationCoefficient, 6.0);
    });

    test('doubleStaffLeveling 使用三等限差时准确检出 2.0 mm / 5.0 m / 75 m 超限', () {
      final spec = levelingSpecFor(
        grade: LevelingGrade.third,
        instrument: LevelingInstrumentClass.ds3,
        readingMethod: LevelingReadingMethod.middleWire,
      );
      // 1) |K+黑-红| = 2.5 mm：四等合格，但三等超限（≤2.0 mm）
      const obsConstFail = DoubleStaffObservation(
        backUpper: 1500,
        backLower: 1000,
        frontUpper: 1500,
        frontLower: 1000,
        backBlack: 1250,
        backRed: 5934.5, // 4687 + 1250 - 5934.5 = 2.5 mm
        frontBlack: 1250,
        frontRed: 6037,
        kBack: 4687,
        kFront: 4787,
      );
      final thirdRes = doubleStaffLeveling(
        const [obsConstFail],
        distanceDiffToleranceM: spec.distanceDiffToleranceM,
        cumulativeToleranceM: spec.cumulativeToleranceM,
        constantToleranceMm: spec.constantToleranceMm,
        sightLimitM: spec.sightLimitM,
        heightDifferenceLimitMm: spec.heightDifferenceLimitMm,
      );
      expect(thirdRes.stations.single.backConstantOk, isFalse);
      expect(thirdRes.stations.single.ok, isFalse);

      final fourthRes = doubleStaffLeveling(const [obsConstFail]);
      expect(fourthRes.stations.single.backConstantOk, isTrue);
      expect(fourthRes.stations.single.ok, isTrue);

      // 2) 连续 3 站每站视距差 +2.0 m → Σd = 6.0 m：单站合格，三等累计超限（≤5.0 m）
      const obsCum = DoubleStaffObservation(
        backUpper: 1510,
        backLower: 1000, // 51 m
        frontUpper: 1490,
        frontLower: 1000, // 49 m -> d = +2.0 m
        backBlack: 1250,
        backRed: 5937,
        frontBlack: 1250,
        frontRed: 6037,
        kBack: 4687,
        kFront: 4787,
      );
      final cumRes = doubleStaffLeveling(
        const [obsCum, obsCum, obsCum],
        distanceDiffToleranceM: spec.distanceDiffToleranceM,
        cumulativeToleranceM: spec.cumulativeToleranceM,
        constantToleranceMm: spec.constantToleranceMm,
        sightLimitM: spec.sightLimitM,
        heightDifferenceLimitMm: spec.heightDifferenceLimitMm,
      );
      expect(cumRes.stations[0].ok, isTrue);
      expect(cumRes.stations[1].ok, isTrue);
      expect(cumRes.stations[1].cumulativeWarning, isTrue); // 4.0 >= 5.0 * 0.7
      expect(cumRes.stations[2].cumulativeOk, isFalse); // 6.0 > 5.0
      expect(cumRes.stations[2].ok, isFalse);
    });

    test('二等水准（GB/T 12897—2006）：光学与电子水准仪限差及电子报错文案对齐', () {
      final secondElectronic = levelingSpecFor(
        grade: LevelingGrade.second,
        electronic: true,
      );
      expect(secondElectronic.sightLimitM, 50.0);
      expect(secondElectronic.distanceDiffToleranceM, 1.5);
      expect(secondElectronic.cumulativeToleranceM, 6.0);
      expect(secondElectronic.constantToleranceMm, 0.4);
      expect(secondElectronic.heightDifferenceLimitMm, 0.6);
      expect(secondElectronic.closureLengthCoefficient, 4.0);
      expect(secondElectronic.minSightHeightMm, 300.0);

      final secondOptical = levelingSpecFor(
        grade: LevelingGrade.second,
        electronic: false,
      );
      expect(secondOptical.sightLimitM, 50.0);
      expect(secondOptical.distanceDiffToleranceM, 1.0);
      expect(secondOptical.cumulativeToleranceM, 3.0);
      expect(secondOptical.constantToleranceMm, 0.4);
      expect(secondOptical.heightDifferenceLimitMm, 0.6);
      expect(secondOptical.closureLengthCoefficient, 4.0);
      expect(secondOptical.minSightHeightMm, 300.0);

      // 真实二等电子水准测站（2026-07-07 第 1 站）：K=0 合格，且视线高 1.29 m > 0.3 m
      const okElectronicObs = DoubleStaffObservation(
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
      );
      // 真实异常站（2025-12-28 第 5 站）：后尺两次读数差 -4.04 mm、高差之差 -3.99 mm 超限
      const badElectronicObs = DoubleStaffObservation(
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
      );
      final res = doubleStaffLeveling(
        const [okElectronicObs, badElectronicObs],
        constantToleranceMm: secondElectronic.constantToleranceMm,
        distanceDiffToleranceM: secondElectronic.distanceDiffToleranceM,
        cumulativeToleranceM: secondElectronic.cumulativeToleranceM,
        sightLimitM: secondElectronic.sightLimitM,
        minSightHeightMm: secondElectronic.minSightHeightMm,
        heightDifferenceLimitMm: secondElectronic.heightDifferenceLimitMm,
      );
      expect(res.stations[0].electronic, isTrue);
      expect(res.stations[0].ok, isTrue);
      expect(res.stations[0].meanDiffMm, closeTo(-72.33, 1e-6));

      expect(res.stations[1].electronic, isTrue);
      expect(res.stations[1].ok, isFalse);
      expect(res.stations[1].issueText, contains('后尺两次读数之差超限'));
      expect(res.stations[1].issueText, contains('两次观测高差之差超限'));
      expect(res.stations[1].issueText, isNot(contains('K+黑−红')));
      expect(
        res.stations[1].structuredIssues.map((e) => e.code),
        containsAll([
          SurveyErrorCode.levelingBackElectronicDiffExceeded,
          SurveyErrorCode.levelingElectronicHeightDiffExceeded,
        ]),
      );

      // 二等闭合差限差 ±4√L
      expect(
        levelingMisclosureLimitMm(grade: LevelingGrade.second, lengthKm: 1.4722),
        closeTo(4.0 * math.sqrt(1.4722), 1e-9),
      );
    });
  });

  group('levelingElevationChain 水准高程连续推算', () {
    test('支持后视/前视读数与直接高差混合连续推算', () {
      final result = levelingElevationChain(
        startElevationM: 50.000,
        inputs: const [
          LevelingElevationInput(
            pointName: 'TP1',
            backSightM: 1.542,
            foreSightM: 1.128,
          ),
          LevelingElevationInput(
            pointName: 'TP2',
            directDiffM: -0.314,
          ),
          LevelingElevationInput(
            pointName: 'B',
            backSightM: 1.800,
            foreSightM: 1.200,
          ),
        ],
      );
      expect(result.steps.length, 3);
      expect(result.steps[0].sightHeightM, closeTo(51.542, 1e-9));
      expect(result.steps[0].heightDiffM, closeTo(0.414, 1e-9));
      expect(result.steps[0].elevationM, closeTo(50.414, 1e-9));

      expect(result.steps[1].sightHeightM, isNull);
      expect(result.steps[1].heightDiffM, closeTo(-0.314, 1e-9));
      expect(result.steps[1].elevationM, closeTo(50.100, 1e-9));

      expect(result.steps[2].sightHeightM, closeTo(51.900, 1e-9));
      expect(result.steps[2].heightDiffM, closeTo(0.600, 1e-9));
      expect(result.steps[2].elevationM, closeTo(50.700, 1e-9));
      expect(result.totalDiffM, closeTo(0.700, 1e-9));
      expect(result.finalElevationM, closeTo(50.700, 1e-9));
    });

    test('空输入返回起点高程，非法参数抛出 ArgumentError', () {
      final empty = levelingElevationChain(
        startElevationM: 12.345,
        inputs: const [],
      );
      expect(empty.steps, isEmpty);
      expect(empty.totalDiffM, 0.0);
      expect(empty.finalElevationM, 12.345);

      expect(
        () => levelingElevationChain(
          startElevationM: double.nan,
          inputs: const [],
        ),
        throwsArgumentError,
      );
      expect(
        () => levelingElevationChain(
          startElevationM: 10,
          inputs: const [LevelingElevationInput(pointName: 'P1')],
        ),
        throwsArgumentError,
      );
    });
  });

  group('trigElevation 三角高程计算', () {
    test('平距 D + 竖直角 α + 球气差改正与关闭球气差精确一致', () {
      const d = 500.0;
      const alphaRad = 5.0 * math.pi / 180.0;
      final withCr = trigElevation(
        startElevationM: 100.000,
        horizontalDistanceM: d,
        verticalAngleRad: alphaRad,
        instrumentHeightM: 1.520,
        targetHeightM: 1.600,
        applyCurvatureRefraction: true,
      );
      final expectedRaw = d * math.tan(alphaRad);
      final expectedCr = (1.0 - 0.14) / (2.0 * 6371000.0) * d * d;
      expect(withCr.horizontalDistanceM, closeTo(d, 1e-9));
      expect(withCr.rawDiffM, closeTo(expectedRaw, 1e-9));
      expect(withCr.curvatureRefractionM, closeTo(expectedCr, 1e-12));
      expect(
        withCr.heightDiffM,
        closeTo(expectedRaw + 1.520 - 1.600 + expectedCr, 1e-9),
      );
      expect(
        withCr.targetElevationM,
        closeTo(100.000 + withCr.heightDiffM, 1e-9),
      );

      final withoutCr = trigElevation(
        startElevationM: 100.000,
        horizontalDistanceM: d,
        verticalAngleRad: alphaRad,
        instrumentHeightM: 1.520,
        targetHeightM: 1.600,
        applyCurvatureRefraction: false,
      );
      expect(withoutCr.curvatureRefractionM, 0.0);
      expect(
        withCr.targetElevationM - withoutCr.targetElevationM,
        closeTo(expectedCr, 1e-12),
      );
    });

    test('斜距 S + 天顶距 Z 等价于平距 D + 竖直角 α', () {
      const s = 400.0;
      const zenithRad = 84.0 * math.pi / 180.0; // α = 6°
      final fromSlopeZenith = trigElevation(
        startElevationM: 50.0,
        slopeDistanceM: s,
        zenithAngleRad: zenithRad,
        instrumentHeightM: 1.45,
        targetHeightM: 1.30,
      );
      final fromHorizVert = trigElevation(
        startElevationM: 50.0,
        horizontalDistanceM: s * math.cos(6.0 * math.pi / 180.0),
        verticalAngleRad: 6.0 * math.pi / 180.0,
        instrumentHeightM: 1.45,
        targetHeightM: 1.30,
      );
      expect(
        fromSlopeZenith.targetElevationM,
        closeTo(fromHorizVert.targetElevationM, 1e-9),
      );
      expect(
        fromSlopeZenith.curvatureRefractionM,
        closeTo(fromHorizVert.curvatureRefractionM, 1e-12),
      );
    });

    test('边界与非法输入拒绝（负距、地球半径<=0、平距时竖直角±90°）', () {
      expect(
        () => trigElevation(
          startElevationM: 10,
          horizontalDistanceM: -5,
          verticalAngleRad: 0.1,
        ),
        throwsArgumentError,
      );
      expect(
        () => trigElevation(
          startElevationM: 10,
          horizontalDistanceM: 100,
          verticalAngleRad: math.pi / 2,
        ),
        throwsArgumentError,
      );
      expect(
        () => trigElevation(
          startElevationM: 10,
          slopeDistanceM: 100,
          verticalAngleRad: 0.1,
          earthRadiusM: 0,
        ),
        throwsArgumentError,
      );
    });
  });
}
