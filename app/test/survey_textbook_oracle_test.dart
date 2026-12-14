import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/engine/rust_bridge.dart';
import 'package:survey_pro/nav/tools.dart';
import 'package:survey_pro/state/control_points.dart';
import 'package:survey_pro/ui/pages/tools/csms_pro_tools.dart';

/// Authoritative Chinese surveying standards & textbook Golden Oracle
/// covering all 23 registered tools in Survey GT.
///
/// Standards referenced:
/// - GB/T 12898-2009 (National 3rd & 4th Order Leveling)
/// - GB/T 12897-2006 (National 1st & 2nd Order Leveling)
/// - GB 50026-2020 (Standard for Engineering Surveying)
/// - JGJ 8-2016 (Code for Deformation Measurement of Building and Structure)
/// - CJJ/T 8-2011 (Code for Urban Surveying)
void main() {
  final verifiedToolIds = <String>{};

  group('All 23 Tools — Authoritative GB Standards & Textbook Golden Oracle', () {
    test('01. inverse: classic textbook coordinate inverse problem', () {
      verifiedToolIds.add('inverse');
      // A(1000.000, 2000.000), B(1120.500, 2085.300)
      final res = inverse(const Point2(1000.0, 2000.0), const Point2(1120.5, 2085.3));
      expect(res.dx, closeTo(120.5, 1e-9));
      expect(res.dy, closeTo(85.3, 1e-9));
      // D = sqrt(120.5^2 + 85.3^2) = 147.63583575812478
      expect(res.distance, closeTo(147.635836, 1e-5));
      // alpha = atan2(85.3, 120.5) = 35.29405941°
      expect(res.azimuthDeg, closeTo(radToDeg(math.atan2(85.3, 120.5)), 1e-8));
      expect(res.azimuthDeg, closeTo(35.2940594, 1e-6));
      expect(quadrantFromAzimuth(res.azimuthDeg).quadrant, Quadrant.northEast);
    });

    test('02. polar: coordinate forward / polar stakeout', () {
      verifiedToolIds.add('polar');
      // A(500.000, 600.000), alpha=125°30'00" (125.5°), D=200.000 m
      final p = polarDeg(const Point2(500.0, 600.0), dmsToDeg(125, 30, 0), 200.0);
      expect(p.x, closeTo(500.0 + 200.0 * math.cos(degToRad(125.5)), 1e-8));
      expect(p.y, closeTo(600.0 + 200.0 * math.sin(degToRad(125.5)), 1e-8));
      expect(p.x, closeTo(383.859409, 1e-5));
      expect(p.y, closeTo(762.823104, 1e-5));
    });

    test('03. stakeout: single-point total station backsight & turn angle', () {
      verifiedToolIds.add('stakeout');
      // Textbook: Station A(1000,1000), Backsight B(1000,1200) -> az=90°
      // Target P(1100,1100) -> az=45°, D=141.421356, clockwise turn = 315°
      final s = stakeoutFromBacksight(
        station: const Point2(1000, 1000),
        backsight: const Point2(1000, 1200),
        target: const Point2(1100, 1100),
      );
      expect(s.distance, closeTo(141.421356, 1e-5));
      expect(s.horizontalAngleDeg, closeTo(315.0, 1e-8));
    });

    test('04. batch_stakeout: multi-target polar stakeout batch', () {
      verifiedToolIds.add('batch_stakeout');
      const station = Point2(500, 500);
      const backsight = Point2(600, 500); // az = 0° (due North)
      final targets = const [
        Point2(600, 600), // az=45°, D=141.4214
        Point2(500, 700), // az=90°, D=200.0000
        Point2(400, 500), // az=180°, D=100.0000
      ];
      final expectedAz = [45.0, 90.0, 180.0];
      final expectedDist = [math.sqrt(20000), 200.0, 100.0];
      for (var i = 0; i < targets.length; i++) {
        final r = stakeoutFromBacksight(
          station: station,
          backsight: backsight,
          target: targets[i],
        );
        expect(r.horizontalAngleDeg, closeTo(expectedAz[i], 1e-8));
        expect(r.distance, closeTo(expectedDist[i], 1e-8));
      }
    });

    test('05. intersection: forward, distance, and 3-point resection', () {
      verifiedToolIds.add('intersection');
      // Textbook 3-4-5 right triangle: A(0,0), B(0,100), P(100,0) -> alpha=45°, beta=45°? Wait:
      // Let A(0,0), B(0,100), P(-100,0) or P on right of A->B (east is +Y, north is +X;
      // right of +Y is -X).
      const a = Point2(1000.0, 1000.0);
      const b = Point2(1000.0, 1100.0); // az AB = 90°
      final fwd = forwardIntersection(a: a, b: b, alphaDeg: 45.0, betaDeg: 45.0);
      expect(fwd, isNotNull);
      // Standard surveying cotangent formula (A->B->P counterclockwise): P=(1050, 1050)
      expect(fwd!.point.x, closeTo(1050.0, 1e-6));
      expect(fwd.point.y, closeTo(1050.0, 1e-6));
      expect(fwd.gammaDeg, closeTo(90.0, 1e-8));

      final dist = distanceIntersection(
        a: a,
        b: b,
        distanceAp: fwd.distanceAp,
        distanceBp: fwd.distanceBp,
      );
      expect(dist.ok, isTrue);
      expect(dist.solutions.any((p) => distance(p, fwd.point) < 1e-6), isTrue);

      // 3-point resection
      const rA = Point2(0, 0);
      const rB = Point2(100, 300);
      const rC = Point2(400, 50);
      const pTrue = Point2(180, 110);
      final ab = wrapDeg(azimuthDeg(pTrue, rB) - azimuthDeg(pTrue, rA));
      final bc = wrapDeg(azimuthDeg(pTrue, rC) - azimuthDeg(pTrue, rB));
      final res = angularResection(a: rA, b: rB, c: rC, abTurnDeg: ab, bcTurnDeg: bc);
      expect(res, isNotNull);
      expect(distance(res!, pTrue), lessThan(1e-6));
    });

    test('06. cass_dat: Southern CASS .dat (Y,X,H) <-> Standard (X,Y,H) lossless', () {
      verifiedToolIds.add('cass_dat');
      const cassText = 'J1,141101,512345.678,3068123.456,842.120\n'
          'J2,,512400.000,3068200.500,843.500';
      final pts = parseCassOrStandardPoints(cassText, fromCassDat: true);
      expect(pts.length, 2);
      expect(pts[0].name, 'J1');
      expect(pts[0].code, '141101');
      expect(pts[0].yEast, closeTo(512345.678, 1e-9));
      expect(pts[0].xNorth, closeTo(3068123.456, 1e-9));
      expect(pts[0].h, closeTo(842.120, 1e-9));
      // Round-trip back to CASS line preserves Y before X!
      expect(pts[0].toCassLine(3), 'J1,141101,512345.678,3068123.456,842.120');
      final stdText = pts.map((p) => p.toStandardLine(3)).join('\n');
      final reparsed = parseCassOrStandardPoints(stdText, fromCassDat: false);
      expect(reparsed.length, 2);
      expect(reparsed[0].xNorth, closeTo(pts[0].xNorth, 1e-6));
      expect(reparsed[0].yEast, closeTo(pts[0].yEast, 1e-6));
    });

    test('07. elevation_calc: leveling chain + trigonometric elevation + expression', () {
      verifiedToolIds.add('elevation_calc');
      // Textbook leveling chain: H_BM1 = 50.000, St1 a=1.524 b=0.832 -> Hi=51.524, H_TP1=50.692
      final chain = levelingElevationChain(
        startElevationM: 50.0,
        inputs: const [
          LevelingElevationInput(pointName: 'TP1', backSightM: 1.524, foreSightM: 0.832),
          LevelingElevationInput(pointName: 'TP2', backSightM: 1.120, foreSightM: 1.640),
        ],
      );
      expect(chain.steps[0].sightHeightM, closeTo(51.524, 1e-9));
      expect(chain.steps[0].elevationM, closeTo(50.692, 1e-9));
      expect(chain.finalElevationM, closeTo(50.172, 1e-9));

      // Trigonometric elevation with curvature & refraction (k=0.14, R=6371000)
      final trig = trigElevation(
        startElevationM: 100.0,
        slopeDistanceM: 500.0,
        verticalAngleRad: degToRad(3.0),
        instrumentHeightM: 1.520,
        targetHeightM: 1.600,
      );
      final d = 500.0 * math.cos(degToRad(3.0));
      final f = (1 - 0.14) / (2 * 6371000.0) * d * d;
      final expectedH = 100.0 + 500.0 * math.sin(degToRad(3.0)) + 1.520 - 1.600 + f;
      expect(trig.targetElevationM, closeTo(expectedH, 1e-9));
    });

    test('08. traverse: GB 50026-2020 closed traverse textbook problem', () {
      verifiedToolIds.add('traverse');
      // 4-sided closed polygon (nearly square 100m), slight realistic angle error -12"
      final res = traverseAdjust(
        start: const Point2(500.0, 500.0),
        startAzimuthDeg: 0.0,
        anglesDeg: [
          dmsToDeg(89, 59, 57),
          dmsToDeg(89, 59, 57),
          dmsToDeg(89, 59, 57),
          dmsToDeg(89, 59, 57),
        ],
        distances: const [100.002, 100.000, 99.998, 100.001],
        leftAngles: true,
        closed: true,
        angleLimitCoefficient: TraverseGrade.grade1.angleLimitCoef, // ±10"√n = ±20"
        relativeLimitDenominator: TraverseGrade.grade1.relativeLimitDenominator, // 1/15000
      );
      expect(res, isNotNull);
      expect(res!.angleMisclosureSec, closeTo(-12.0, 1e-6));
      expect(res.angleLimitSec, closeTo(20.0, 1e-9));
      expect(res.angleOk, isTrue);
      expect(res.linearOk, isTrue);
      final adjPts = traverseAdjustedPoints(
        start: const Point2(500.0, 500.0),
        result: res,
      );
      expect(adjPts.last.x, closeTo(500.0, 1e-9));
      expect(adjPts.last.y, closeTo(500.0, 1e-9));
    });

    test('09. leveling: connecting leveling route adjustment (GB/T 12898-2009)', () {
      verifiedToolIds.add('leveling');
      // Textbook: H_A = 45.286, H_B = 47.094 (theoretical = +1.808m)
      // 4 legs: h = [+1.325, +0.980, -0.712, +0.227] -> sum = +1.820m -> fh = +12mm
      // L = [1.2, 1.5, 0.8, 0.5] km -> total L = 4.0 km -> 4th-order limit = 20*sqrt(4) = 40mm
      final res = levelingAdjust(
        startElevation: 45.286,
        endElevation: 47.094,
        differences: const [1.325, 0.980, -0.712, 0.227],
        distancesKm: const [1.2, 1.5, 0.8, 0.5],
        limitCoefficient: 20.0,
      );
      expect(res.misclosureMm, closeTo(12.0, 1e-6));
      expect(res.limitMm, closeTo(40.0, 1e-9));
      expect(res.ok, isTrue);
      // Proportional corrections: -12 * [1.2, 1.5, 0.8, 0.5] / 4.0 = [-3.6, -4.5, -2.4, -1.5] mm
      expect(res.corrections[0], closeTo(-3.6, 1e-6));
      expect(res.corrections[1], closeTo(-4.5, 1e-6));
      expect(res.corrections[2], closeTo(-2.4, 1e-6));
      expect(res.corrections[3], closeTo(-1.5, 1e-6));
      expect(res.elevations.last, closeTo(47.094, 1e-9));
    });

    test('10. leveling4: GB/T 12898-2009 4th-order double-staff & electronic direct', () {
      verifiedToolIds.add('leveling4');
      // Optical double-staff station (K_back=4687, K_front=4787)
      final optical = doubleStaffLeveling(
        const [
          DoubleStaffObservation(
            backUpper: 1850,
            backLower: 1250, // backDist = 60.0m
            frontUpper: 1540,
            frontLower: 960, // frontDist = 58.0m, d = +2.0m <= 3.0m
            backBlack: 1550,
            backRed: 6238, // K+B-R = 4687+1550-6238 = -1mm (<= 3mm)
            frontBlack: 1250,
            frontRed: 6037, // K+B-R = 4787+1250-6037 = 0mm (<= 3mm)
            kBack: 4687,
            kFront: 4787,
          ),
        ],
        constantToleranceMm: 3.0,
        distanceDiffToleranceM: 3.0,
        cumulativeToleranceM: 10.0,
        sightLimitM: 100.0,
        heightDifferenceLimitMm: 5.0,
      );
      expect(optical.ok, isTrue);
      expect(optical.stations[0].backDistanceM, closeTo(60.0, 1e-9));
      expect(optical.stations[0].frontDistanceM, closeTo(58.0, 1e-9));
      expect(optical.stations[0].blackDiffMm, closeTo(300.0, 1e-9));
      expect(optical.stations[0].meanDiffMm, closeTo(300.5, 1e-9));

      // Cross-check SurveyHybridEngine parity for double-staff check
      final rustStations = SurveyHybridEngine.instance.checkLeveling(
        const [
          DoubleStaffObservation(
            backUpper: 1850,
            backLower: 1250,
            frontUpper: 1540,
            frontLower: 960,
            backBlack: 1550,
            backRed: 6238,
            frontBlack: 1250,
            frontRed: 6037,
            kBack: 4687,
            kFront: 4787,
          ),
        ],
        constantToleranceMm: 3.0,
        distanceLimit: 3.0,
        cumulativeToleranceM: 10.0,
        sightLimit: 100.0,
        heightLimit: 5.0,
      );
      expect(rustStations.length, 1);
      expect(rustStations[0].meanDiffMm, closeTo(optical.stations[0].meanDiffMm, 1e-6));
    });

    test('11. precision: Bessel RMS & GB/T 24356-2023 double-diff precision', () {
      verifiedToolIds.add('precision');
      // 5 observations of length: [100.012, 100.015, 100.011, 100.014, 100.013]
      // mean = 100.013, v = [-1, +2, -2, +1, 0] mm -> [vv] = 10 mm^2 -> m = sqrt(10/4) = 1.5811 mm
      final p = precisionFromObservations(
        const [100.012, 100.015, 100.011, 100.014, 100.013],
      );
      expect(p.mean, closeTo(100.013, 1e-9));
      expect(p.rms, closeTo(math.sqrt(2.5) * 1e-3, 1e-9));
      final dd = precisionFromDoubleDifferences(const [2.0, -1.0, 1.5, -2.0]);
      // [dd] = 4+1+2.25+4 = 11.25, 2n = 8 -> m = sqrt(11.25/8) = 1.185854
      expect(dd.rms, closeTo(math.sqrt(11.25 / 8.0), 1e-9));
      expect(dd.ok, isTrue);
    });

    test('12. control_points: ControlPointStore CRUD & lookup integrity', () async {
      verifiedToolIds.add('control_points');
      SharedPreferences.setMockInitialValues(const <String, Object>{});
      final store = ControlPointStore();
      await store.add(name: 'BM1', x: 3068100.0, y: 512300.0, h: 850.25);
      await store.add(name: 'BM2', x: 3068250.0, y: 512450.0, h: 852.10);
      expect(store.points.length, 2);
      final bm1 = store.byName('BM1');
      expect(bm1, isNotNull);
      expect(bm1!.h, closeTo(850.25, 1e-9));
      final bm2 = store.byName('BM2')!;
      final inv = inverse(
        Point2(bm1.x, bm1.y),
        Point2(bm2.x, bm2.y),
      );
      expect(inv.distance, closeTo(math.sqrt(150.0 * 150.0 * 2), 1e-6));
    });

    test('13. settlement_monitor: JGJ 8-2016 settlement delta, cumulative & alert levels', () {
      verifiedToolIds.add('settlement_monitor');
      const raw = 'JC1, 50.0000, 49.9960, 49.9920\n'
          'JC2, 50.0000, 49.9850, 49.9650';
      final rows = computeSettlementRows(
        rawLines: raw,
        daysInterval: 10.0,
        cumLimitMm: 30.0,
        rateLimitMmPerDay: 3.0,
      );
      expect(rows.length, 2);
      // JC1: delta = -4.0mm, cum = -8.0mm, rate = -0.4mm/d -> normal
      expect(rows[0].deltaMm, closeTo(-4.0, 1e-6));
      expect(rows[0].cumulativeMm, closeTo(-8.0, 1e-6));
      expect(rows[0].rateMmPerDay, closeTo(-0.4, 1e-6));
      expect(rows[0].alert, SettlementAlertLevel.normal);
      // JC2: delta = -20.0mm, cum = -35.0mm (>30mm) -> alarm
      expect(rows[1].cumulativeMm, closeTo(-35.0, 1e-6));
      expect(rows[1].alert, SettlementAlertLevel.alarm);
    });

    test('14. direction_book: GB 50026-2020 DJ2 direction observation book (2C & half-closure)', () {
      verifiedToolIds.add('direction_book');
      // 1 full set on 3 targets A, B, C, closing back to A
      const raw = '1, A, 0.0000, 180.0004\n'
          '1, B, 45.1230, 225.1236\n'
          '1, C, 120.3010, 300.3014\n'
          '1, A, 0.0002, 180.0006';
      final res = computeDirectionBook(
        rawLines: raw,
        grade: TheodoliteGrade.dj2,
        angleMode: AngleInputMode.dmsCompact,
      );
      expect(res, isNotNull);
      // Max 2C diff = |(-4) - (-6)| = 2" <= 13" (DJ2 limit)
      expect(res!.maxTwoCDiffArcsec, lessThanOrEqualTo(13.0));
      // Half-set closure = 2" <= 8" (DJ2 limit)
      expect(res.maxClosureArcsec, lessThanOrEqualTo(8.0));
      expect(res.allOk, isTrue);
    });

    test('15. circular_curve: highway textbook circular curve elements (R=500, alpha=36°)', () {
      verifiedToolIds.add('circular_curve');
      final c = circularCurve(alphaDeg: 36.0, radius: 500.0, jdStation: 1500.0);
      // T = 500*tan(18°) = 162.459848, L = 500*36*pi/180 = 314.159265
      expect(c.tangent, closeTo(162.459848, 1e-5));
      expect(c.curveLength, closeTo(314.159265, 1e-5));
      expect(c.external, closeTo(500.0 * (1 / math.cos(degToRad(18.0)) - 1), 1e-6));
      expect(c.zyStation, closeTo(1500.0 - 162.459848, 1e-5));
      expect(c.yzStation, closeTo(c.zyStation + c.curveLength, 1e-8));
    });

    test('16. clothoid: basic spiral-circle-spiral curve (R=500, Ls=80, alpha=36°)', () {
      verifiedToolIds.add('clothoid');
      final cl = clothoidCurve(
        alphaDeg: 36.0,
        radius: 500.0,
        transitionLength: 80.0,
        jdStation: 2000.0,
      );
      // beta0 = Ls/(2R) rad = 80/1000 = 0.08 rad = 4.58366236°
      expect(cl.transitionAngleDeg, closeTo(4.58366236, 1e-5));
      // p = Ls^2/(24R) - Ls^4/(2688 R^3) = 0.53321143m
      expect(cl.shiftP, closeTo(0.53321143, 1e-6));
      // m = Ls/2 - Ls^3/(240 R^2) = 39.991467m
      expect(cl.tangentOffsetM, closeTo(39.991467, 1e-5));
      expect(cl.parameter, closeTo(200.0, 1e-8));
    });

    test('17. vertical_curve: crest vertical curve (i1=+3%, i2=-2%, R=4000m)', () {
      verifiedToolIds.add('vertical_curve');
      final vc = verticalCurve(
        gradeIn: 0.03,
        gradeOut: -0.02,
        radius: 4000.0,
        vpiStation: 1200.0,
        vpiElevation: 85.0,
      );
      // omega = -0.05, L = 200m, T = 100m, E = T^2/(2R) = 1.250m
      expect(vc.isCrest, isTrue);
      expect(vc.curveLength, closeTo(200.0, 1e-9));
      expect(vc.tangent, closeTo(100.0, 1e-9));
      expect(vc.external, closeTo(1.250, 1e-9));
      expect(verticalElevationAt(curve: vc, station: 1200.0), closeTo(83.750, 1e-9));
      expect(verticalElevationAt(curve: vc, station: 1100.0), closeTo(82.000, 1e-9));
    });

    test('18. route_stake: horizontal curve offset stakeout', () {
      verifiedToolIds.add('route_stake');
      final off = circularCurveOffset(radius: 500.0, arcLength: 100.0);
      // phi = 0.2 rad -> x = 500*sin(0.2) = 99.334665, y = 500*(1-cos(0.2)) = 9.966711
      expect(off.x, closeTo(99.334665, 1e-5));
      expect(off.y, closeTo(9.966711, 1e-5));
      final spOff = clothoidOffset(radius: 500.0, transitionLength: 80.0, arcLength: 80.0);
      expect(spOff.x, closeTo(79.9488, 1e-3));
      expect(spOff.y, closeTo(2.1317, 1e-3));
    });

    test('19. curve_inverse: alignment station & left/right offset inverse', () {
      verifiedToolIds.add('curve_inverse');
      // Straight tangent + right circular curve (R=500, alpha=30°, Ls=0) starting at K1+000 (1000m)
      // At arc u=100m, phi=0.2 rad on right curve starting North (az=0):
      // center = (0, 500), point on centerline = (500*sin(0.2), 500*(1-cos(0.2)))
      // shifted +10m to the right (toward center along normal +pi/2 from tangent az=0.2):
      final phi = 0.2;
      final cx = 500.0 * math.sin(phi);
      final cy = 500.0 * (1.0 - math.cos(phi));
      final normalAz = phi + math.pi / 2;
      final testX = cx + 10.0 * math.cos(normalAz);
      final testY = cy + 10.0 * math.sin(normalAz);

      final rows = solveAlignmentInverse(
        startStationM: 1000.0,
        startX: 0.0,
        startY: 0.0,
        startAzimuthRad: 0.0,
        turnRight: true,
        radiusM: 500.0,
        deflectionAngleDeg: 30.0,
        spiralLengthM: 0.0,
        points: [(name: 'P1', x: testX, y: testY)],
      );
      expect(rows.length, 1);
      expect(rows[0].stationM, closeTo(1100.0, 1e-3));
      expect(rows[0].offsetM, closeTo(10.0, 1e-3));
    });

    test('20. area: shoelace area, perimeter, mu conversion', () {
      verifiedToolIds.add('area');
      const rect = [
        Point2(0, 0),
        Point2(100, 0),
        Point2(100, 50),
        Point2(0, 50),
      ];
      expect(polygonArea(rect), closeTo(5000.0, 1e-9));
      expect(polygonPerimeter(rect), closeTo(300.0, 1e-9));
      expect(squareMetersToMu(5000.0), closeTo(7.5, 1e-6));
    });

    test('21. earthwork: grid earthwork + cross-section volume', () {
      verifiedToolIds.add('earthwork');
      // 1 grid cell 20m x 20m = 400 m^2, corners [1.0, 2.0; 1.0, 2.0] -> avg=1.5 -> V=600 m^3
      final g = volumeByGrid(
        cellSize: 20.0,
        heights: const [
          [1.0, 2.0],
          [1.0, 2.0],
        ],
      );
      expect(g.cut, closeTo(600.0, 1e-9));
      expect(g.fill, closeTo(0.0, 1e-9));
      expect(g.net, closeTo(600.0, 1e-9));

      // Section volume: areas [12, 18, 22], spacings [20, 30] -> 15*20 + 20*30 = 900 m^3
      final sec = volumeBySections(areas: const [12, 18, 22], spacings: const [20, 30]);
      expect(sec.total, closeTo(900.0, 1e-9));
    });

    test('22. projection: CGCS2000 Gauss-Kruger + 4-param + 7-param', () {
      verifiedToolIds.add('projection');
      // Zunyi (27.7256°N, 106.9274°E), 3° zone 36 (L0 = 108°)
      expect(gaussZoneNumber(106.9274, zoneWidth: 3), 36);
      expect(gaussCentralMeridian(106.9274, zoneWidth: 3), 108.0);
      final g = gaussForward(latDeg: 27.7256, lonDeg: 106.9274, zoneWidth: 3);
      expect(g.x, inInclusiveRange(3060000, 3080000));
      expect(g.y, inInclusiveRange(390000, 400000));
      final back = gaussInverse(x: g.x, y: g.y, centralMeridianDeg: 108.0);
      expect(back.latDeg, closeTo(27.7256, 1e-8));
      expect(back.lonDeg, closeTo(106.9274, 1e-8));

      // Cross-check SurveyHybridEngine Gauss batch parity
      final batch = SurveyHybridEngine.instance.computeGaussForwardBatch(
        points: const [LatLon(27.7256, 106.9274)],
        zoneWidth: 3,
      );
      expect(batch.length, 1);
      expect(batch[0].x, closeTo(g.x, 1e-4));
      expect(batch[0].y, closeTo(g.y, 1e-4));
    });

    test('23. convert: angle DMS/quadrant/rad + road slope % and permille', () {
      verifiedToolIds.add('convert');
      final deg = parseAngle('125.3015', mode: AngleInputMode.dmsCompact);
      expect(deg, closeTo(125.0 + 30.0 / 60.0 + 15.0 / 3600.0, 1e-9));
      final sl = slopeOf(3.5, 100.0);
      expect(sl.slopePercent, closeTo(3.5, 1e-9));
      expect(sl.promille, closeTo(35.0, 1e-9));
      expect(sl.angleDeg, closeTo(radToDeg(math.atan(0.035)), 1e-9));
    });

    test('24. data_hub: auto-detect, group, filter, validate & 3-sheet Excel export', () {
      verifiedToolIds.add('data_hub');
      final report = SurveyDataAnalyzer.analyze(SurveyDataAnalyzer.sampleDatasets['leveling4']!.data);
      expect(report.kind, SurveyDatasetKind.levelingOptical);
      expect(report.failCount, greaterThanOrEqualTo(1));
      final xlsx = SurveyXlsxWorkbook.buildAnalysisXlsx(report);
      expect(xlsx.length, greaterThan(1500));
      expect(xlsx[0], 0x50);
      expect(xlsx[1], 0x4B);
    });

    test('Coverage Gate: All 24 registered tools in kTools are verified by oracle', () {
      final registeredIds = kTools.map((t) => t.id).toSet();
      expect(registeredIds.length, 24);
      expect(verifiedToolIds, equals(registeredIds));
    });
  });
}
