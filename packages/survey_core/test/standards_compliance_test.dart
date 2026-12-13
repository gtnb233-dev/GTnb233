import 'dart:math' as math;

import 'package:survey_core/survey_core.dart';
import 'package:test/test.dart';

void main() {
  group('测绘国标合规校验 (CGCS2000/西安80/北京54 · GB 50026-2020 · GB/T 18314-2024 · GB/T 24356-2023)',
      () {
    test('西安80 (IAG-75) 与北京54 (Krassovsky 1940) 椭球常数严格区分且正反算可逆', () {
      expect(kXian80.name, 'IAG-75');
      expect(kXian80.a, 6378140.0);
      expect(kXian80.invF, 298.257);

      expect(kKrassovsky.name, 'Krassovsky 1940');
      expect(kKrassovsky.a, 6378245.0);
      expect(kKrassovsky.invF, 298.3);

      const lat = 27.7256; // 遵义
      const lon = 106.9274;
      final g80 = gaussForward(
        latDeg: lat,
        lonDeg: lon,
        ellipsoid: kXian80,
      );
      final g54 = gaussForward(
        latDeg: lat,
        lonDeg: lon,
        ellipsoid: kKrassovsky,
      );
      // 同一大地坐标在不同椭球下的高斯平面投影北坐标差数十米（两椭球长半轴差 105 m）
      expect((g80.x - g54.x).abs(), greaterThan(10.0));

      final inv80 = gaussInverse(
        x: g80.x,
        y: g80.y,
        centralMeridianDeg: g80.centralMeridianDeg,
        ellipsoid: kXian80,
      );
      expect(inv80.latDeg, closeTo(lat, 1e-8));
      expect(inv80.lonDeg, closeTo(lon, 1e-8));
    });

    test('TraverseGrade 与 GB 50026-2020 表 3.3.1 导线等级及相对闭合差成套限差一致', () {
      expect(TraverseGrade.fourth.angleLimitCoef, 5);
      expect(TraverseGrade.fourth.relativeLimitDenominator, 35000);

      expect(TraverseGrade.grade1.angleLimitCoef, 10);
      expect(TraverseGrade.grade1.relativeLimitDenominator, 15000);

      expect(TraverseGrade.grade2.angleLimitCoef, 16);
      expect(TraverseGrade.grade2.relativeLimitDenominator, 10000);

      expect(TraverseGrade.grade3.angleLimitCoef, 24);
      expect(TraverseGrade.grade3.relativeLimitDenominator, 5000);

      expect(TraverseGrade.mapping.angleLimitCoef, 40);
      expect(TraverseGrade.mapping.relativeLimitDenominator, 2000);

      // 严格递增放宽角度限差、递减放宽相对闭合差分母
      final grades = TraverseGrade.values;
      for (var i = 0; i + 1 < grades.length; i++) {
        expect(
          grades[i].angleLimitCoef,
          lessThan(grades[i + 1].angleLimitCoef),
        );
        expect(
          grades[i].relativeLimitDenominator,
          greaterThan(grades[i + 1].relativeLimitDenominator),
        );
      }
    });

    test(r'NMEA GGA 全面支持北斗 ($GBGGA/$BDGGA) 及多星座与解算质量判定', () {
      for (final talker in const ['GP', 'GN', 'GB', 'BD', 'GL', 'GA']) {
        final raw = buildSimulatedGpgga(
          latDeg: 27.7256,
          lonDeg: 106.9274,
          altitudeM: 850.25,
          satellites: 18,
          hdop: 0.7,
          fixQuality: 4,
          talker: talker,
        );
        expect(raw, startsWith('\$${talker}GGA,'));
        final parsed = parseGpgga(raw);
        expect(parsed, isNotNull, reason: 'Failed to parse $talker GGA');
        expect(parsed!.talkerId, talker);
        expect(parsed.latDeg, closeTo(27.7256, 1e-5));
        expect(parsed.lonDeg, closeTo(106.9274, 1e-5));
        expect(parsed.altitudeM, closeTo(850.25, 1e-2));
        expect(parsed.isRtkFixed, isTrue);
        expect(parsed.fixQualityLabel, 'RTK 固定解');

        // 破坏校验和必须拒绝
        final corrupted = '${raw.substring(0, raw.length - 2)}00';
        if (corrupted != raw) {
          expect(parseGpgga(corrupted), isNull);
        }
      }

      final single = parseGpgga(
        buildSimulatedGpgga(fixQuality: 1, hdop: 3.2, talker: 'GB'),
      )!;
      expect(single.isRtkFixed, isFalse);
      expect(single.fixQualityLabel, '单点定位');

      final floatFix = parseGpgga(
        buildSimulatedGpgga(fixQuality: 5, hdop: 1.1, talker: 'BD'),
      )!;
      expect(floatFix.isRtkFixed, isFalse);
      expect(floatFix.fixQualityLabel, 'RTK 浮点解');
    });

    test('GB/T 24356-2023 同精度双观测较差中误差 m=√([dd]/2n) 与 2m 粗差检核', () {
      final empty = precisionFromDoubleDifferences(const []);
      expect(empty.count, 0);
      expect(empty.rms, 0);
      expect(empty.ok, isTrue);

      // d = [2, -2, 2, -2] -> [dd] = 16, 2n = 8 -> m = √2 ≈ 1.41421356, 2m ≈ 2.8284
      final good = precisionFromDoubleDifferences(const [2.0, -2.0, 2.0, -2.0]);
      expect(good.count, 4);
      expect(good.rms, closeTo(math.sqrt(2.0), 1e-12));
      expect(good.limit2m, closeTo(2 * math.sqrt(2.0), 1e-12));
      expect(good.maxAbsDiff, 2.0);
      expect(good.outlierCount, 0);
      expect(good.ok, isTrue);

      // 混入 1 个明显粗差（远超 2m）
      final withOutlier = precisionFromDoubleDifferences(
        const [1.0, -1.0, 1.0, -1.0, 1.0, -1.0, 1.0, -1.0, 1.0, 20.0],
      );
      expect(withOutlier.outlierCount, 1);
      expect(withOutlier.ok, isFalse);
    });
  });
}
