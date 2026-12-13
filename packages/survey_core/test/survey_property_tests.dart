import 'dart:math' as math;

import 'package:survey_core/survey_core.dart';
import 'package:test/test.dart';

/// Zero-dependency deterministic pseudo-random generator (Mulberry32)
/// so every property test run is 100% reproducible and prints its exact seed on failure.
class _SeededRng {
  _SeededRng(this.seed) : _state = seed & 0xffffffff;

  final int seed;
  int _state;

  int nextUint32() {
    _state = (_state + 0x6D2B79F5) & 0xffffffff;
    var t = _state;
    t = (((t ^ (t >> 15)) * (t | 1)) & 0xffffffff);
    t = (t ^ ((t + (((t ^ (t >> 7)) * (t | 61)) & 0xffffffff)) & 0xffffffff)) &
        0xffffffff;
    return (t ^ (t >> 14)) & 0xffffffff;
  }

  double nextDouble() => nextUint32() / 4294967296.0;

  double range(double min, double max) => min + nextDouble() * (max - min);

  int nextInt(int min, int maxInclusive) =>
      min + (nextUint32() % (maxInclusive - min + 1));

  bool nextBool() => (nextUint32() & 1) == 1;
}

double _angularDiffDeg(double a, double b) {
  final d = (wrapDeg(a) - wrapDeg(b)).abs();
  return d > 180.0 ? 360.0 - d : d;
}

void main() {
  const kCases = 220;

  group('Property-Based Tests (220+ seeded randomized cases per invariant)', () {
    test('P1. Coordinate inverse <-> polarDeg exact invertibility', () {
      final rng = _SeededRng(20260101);
      for (var i = 0; i < kCases; i++) {
        final origin = Point2(rng.range(-5e5, 5e5), rng.range(-5e5, 5e5));
        final az = rng.range(0, 360);
        final dist = rng.range(0.05, 50000);
        final target = polarDeg(origin, az, dist);
        final inv = inverse(origin, target);
        expect(inv.distance, closeTo(dist, 1e-8), reason: 'case $i');
        expect(_angularDiffDeg(inv.azimuthDeg, az), lessThan(1e-8),
            reason: 'case $i');
        expect(inv.dx, closeTo(target.x - origin.x, 1e-8));
        expect(inv.dy, closeTo(target.y - origin.y, 1e-8));
      }
    });

    test('P2. Stakeout backsight angle and distance match inverse', () {
      final rng = _SeededRng(20260102);
      for (var i = 0; i < kCases; i++) {
        final station = Point2(rng.range(-1e4, 1e4), rng.range(-1e4, 1e4));
        final back =
            polarDeg(station, rng.range(0, 360), rng.range(5.0, 2000.0));
        final target =
            polarDeg(station, rng.range(0, 360), rng.range(5.0, 2000.0));
        final res = stakeoutFromBacksight(
          station: station,
          backsight: back,
          target: target,
        );
        final invBack = inverse(station, back);
        final invTarget = inverse(station, target);
        expect(res.distance, closeTo(invTarget.distance, 1e-8),
            reason: 'case $i');
        final expectedTurn = wrapDeg(invTarget.azimuthDeg - invBack.azimuthDeg);
        expect(_angularDiffDeg(res.horizontalAngleDeg, expectedTurn),
            lessThan(1e-8),
            reason: 'case $i');
      }
    });

    test('P3. DMS <-> decimal degrees & quadrant <-> azimuth lossless roundtrip',
        () {
      final rng = _SeededRng(20260103);
      for (var i = 0; i < kCases; i++) {
        final deg = rng.range(-359.999, 359.999);
        final dms = degToDms(deg, secDigits: 4);
        final back = dmsToDeg(dms.degree.abs(), dms.minute, dms.second) *
            (dms.isNegative ? -1.0 : 1.0);
        expect(back, closeTo(deg, 1e-6), reason: 'case $i deg=$deg');

        final az = rng.range(0, 360);
        final qb = quadrantFromAzimuth(az);
        final azBack = azimuthFromQuadrant(qb.quadrant, qb.rDeg);
        expect(_angularDiffDeg(azBack, az), lessThan(1e-9),
            reason: 'case $i az=$az');
      }
    });

    test(
        'P4. Historical Bug Regression: Electronic direct-read leveling never triggers optical red/black or stadia false failures',
        () {
      final rng = _SeededRng(20260104);
      final grades = [
        LevelingGrade.second,
        LevelingGrade.third,
        LevelingGrade.fourth,
      ];
      for (var i = 0; i < kCases; i++) {
        final grade = grades[i % grades.length];
        final spec = levelingSpecFor(grade: grade, electronic: true);
        final stations = rng.nextInt(2, 12);
        var cumD = 0.0;
        final obs = <DoubleStaffObservation>[];
        for (var s = 0; s < stations; s++) {
          final maxSight = math.min(spec.sightLimitM - 2.0, 48.0);
          final backDist = rng.range(10.0, maxSight);
          // Keep station diff and cumulative diff strictly inside tolerance.
          final minDelta = math.max(
            -spec.distanceDiffToleranceM * 0.6,
            -spec.cumulativeToleranceM * 0.6 - cumD,
          );
          final maxDelta = math.min(
            spec.distanceDiffToleranceM * 0.6,
            spec.cumulativeToleranceM * 0.6 - cumD,
          );
          final delta = minDelta < maxDelta ? rng.range(minDelta, maxDelta) : 0.0;
          final frontDist = (backDist - delta).clamp(5.0, maxSight);
          cumD += (backDist - frontDist);

          final back1 = rng.range(spec.minSightHeightMm + 150, 2600);
          final front1 = rng.range(spec.minSightHeightMm + 150, 2600);
          final dBack = rng.range(
              -spec.constantToleranceMm * 0.4, spec.constantToleranceMm * 0.4);
          final dFront = rng.range(
              -spec.constantToleranceMm * 0.4, spec.constantToleranceMm * 0.4);
          obs.add(DoubleStaffObservation(
            backUpper: 0,
            backLower: 0,
            frontUpper: 0,
            frontLower: 0,
            backBlack: back1,
            backRed: back1 + dBack,
            frontBlack: front1,
            frontRed: front1 + dFront,
            backDirectM: backDist,
            frontDirectM: frontDist,
            kBack: 0,
            kFront: 0,
          ));
        }

        final res = doubleStaffLeveling(
          obs,
          constantToleranceMm: spec.constantToleranceMm,
          distanceDiffToleranceM: spec.distanceDiffToleranceM,
          cumulativeToleranceM: spec.cumulativeToleranceM,
          sightLimitM: spec.sightLimitM,
          minSightHeightMm: spec.minSightHeightMm,
          heightDifferenceLimitMm: spec.heightDifferenceLimitMm,
        );
        expect(res.ok, isTrue,
            reason:
                'case $i grade=${grade.name} issues=${res.issues.join("; ")}');
        for (final st in res.stations) {
          expect(st.electronic, isTrue);
          expect(st.sightHeightOk, isTrue);
          expect(st.backConstantOk, isTrue);
          expect(st.frontConstantOk, isTrue);
          expect(st.heightDifferenceOk, isTrue);
        }
      }
    });

    test('P5. Leveling route & levelingAdjust conservation invariants', () {
      final rng = _SeededRng(20260105);
      for (var i = 0; i < kCases; i++) {
        final n = rng.nextInt(2, 20);
        final startH = rng.range(10.0, 2500.0);
        final closed = rng.nextBool();
        final diffs = List<double>.generate(n, (_) => rng.range(-5.0, 5.0));
        final distsKm = List<double>.generate(n, (_) => rng.range(0.05, 1.5));
        final endH = closed
            ? startH
            : startH + diffs.fold<double>(0, (a, b) => a + b) + rng.range(-0.02, 0.02);

        final adj = levelingAdjust(
          startElevation: startH,
          endElevation: endH,
          differences: diffs,
          distancesKm: distsKm,
          limitCoefficient: 20.0,
          byStation: rng.nextBool(),
        );
        final sumV = adj.corrections.fold<double>(0, (a, b) => a + b);
        final sumH = adj.adjustedDifferences.fold<double>(0, (a, b) => a + b);
        expect(sumV, closeTo(-adj.misclosureMm, 1e-8), reason: 'case $i');
        expect(sumH, closeTo(endH - startH, 1e-9), reason: 'case $i');
        expect(adj.elevations.first, closeTo(startH, 1e-12));
        expect(adj.elevations.last, closeTo(endH, 1e-12));
        expect(adj.ok, adj.misclosureMm.abs() <= adj.limitMm);

        final route = levelingRoute(
          grade: LevelingGrade.values[i % LevelingGrade.values.length],
          startHeightM: startH,
          endHeightM: closed ? null : endH,
          distributeByDistance: rng.nextBool(),
          stations: [
            for (var s = 0; s < n; s++)
              LevelingRouteStation(
                pointName: 'TP${s + 1}',
                meanDiffMm: diffs[s] * 1000.0,
                distanceM: distsKm[s] * 1000.0,
              ),
          ],
        );
        final routeSumV = route.correctionsMm.fold<double>(0, (a, b) => a + b);
        expect(routeSumV, closeTo(-route.misclosureMm, 1e-7), reason: 'case $i');
        expect(route.heightsM.first, closeTo(startH, 1e-12));
        expect(route.heightsM.last, closeTo(closed ? startH : endH, 1e-9));
      }
    });

    test('P6. Elevation chain & trigElevation physical equivalence', () {
      final rng = _SeededRng(20260106);
      for (var i = 0; i < kCases; i++) {
        final startH = rng.range(50.0, 1500.0);
        final n = rng.nextInt(1, 15);
        final inputs = <LevelingElevationInput>[];
        var expectedDiff = 0.0;
        for (var s = 0; s < n; s++) {
          final a = rng.range(0.3, 2.8);
          final b = rng.range(0.3, 2.8);
          expectedDiff += a - b;
          inputs.add(LevelingElevationInput(
            pointName: 'TP${s + 1}',
            backSightM: a,
            foreSightM: b,
          ));
        }
        final chain =
            levelingElevationChain(startElevationM: startH, inputs: inputs);
        expect(chain.totalDiffM, closeTo(expectedDiff, 1e-10));
        expect(chain.finalElevationM, closeTo(startH + expectedDiff, 1e-10));

        // Trig elevation: vertical angle vs zenith angle & slope vs horizontal dist.
        final sDist = rng.range(20.0, 2000.0);
        final alphaDeg = rng.range(-30.0, 30.0);
        final alphaRad = degToRad(alphaDeg);
        final zenithRad = math.pi / 2 - alphaRad;
        final ih = rng.range(1.2, 1.8);
        final th = rng.range(1.0, 2.5);
        final t1 = trigElevation(
          startElevationM: startH,
          slopeDistanceM: sDist,
          verticalAngleRad: alphaRad,
          instrumentHeightM: ih,
          targetHeightM: th,
        );
        final t2 = trigElevation(
          startElevationM: startH,
          horizontalDistanceM: sDist * math.cos(alphaRad),
          zenithAngleRad: zenithRad,
          instrumentHeightM: ih,
          targetHeightM: th,
        );
        expect(t1.targetElevationM, closeTo(t2.targetElevationM, 1e-9),
            reason: 'case $i');
        expect(t1.curvatureRefractionM, closeTo(t2.curvatureRefractionM, 1e-9));
      }
    });

    test('P7. Traverse adjustment closed & connecting conservation invariants',
        () {
      final rng = _SeededRng(20260107);
      for (var i = 0; i < kCases; i++) {
        final closed = rng.nextBool();
        final left = rng.nextBool();
        final n = rng.nextInt(3, 8);
        // Generate a clean convex-ish polygon or connecting traverse with small realistic noise.
        final start = Point2(rng.range(1000, 5000), rng.range(1000, 5000));
        final verts = <Point2>[start];
        final radius = rng.range(80.0, 400.0);
        final center = Point2(start.x - radius, start.y);
        for (var k = 1; k < n; k++) {
          final theta = 2 * math.pi * k / n;
          final r = radius * rng.range(0.85, 1.15);
          verts.add(Point2(
            center.x + r * math.cos(theta),
            center.y + r * math.sin(theta),
          ));
        }

        if (closed) {
          final distances = <double>[];
          final azs = <double>[];
          for (var k = 0; k < n; k++) {
            final a = verts[k];
            final b = verts[(k + 1) % n];
            final inv = inverse(a, b);
            distances.add(inv.distance + rng.range(-0.005, 0.005));
            azs.add(inv.azimuthDeg);
          }
          final angles = <double>[];
          for (var k = 0; k < n; k++) {
            final prevAz = azs[k];
            final nextAz = azs[(k + 1) % n];
            final beta = left
                ? wrapDeg(nextAz - prevAz - 180.0)
                : wrapDeg(prevAz - nextAz + 180.0);
            angles.add(beta + rng.range(-0.001, 0.001));
          }
          final res = traverseAdjust(
            start: start,
            startAzimuthDeg: azs.first,
            anglesDeg: angles,
            distances: distances,
            leftAngles: left,
            closed: true,
            distribution: i.isEven
                ? MisclosureDistribution.byLength
                : MisclosureDistribution.byCoordinateComponent,
          );
          expect(res, isNotNull, reason: 'closed case $i');
          final sumDx = res!.closedDx.fold<double>(0, (a, b) => a + b);
          final sumDy = res.closedDy.fold<double>(0, (a, b) => a + b);
          expect(sumDx, closeTo(0.0, 1e-8), reason: 'closed sumDx case $i');
          expect(sumDy, closeTo(0.0, 1e-8), reason: 'closed sumDy case $i');
          final adjPts = traverseAdjustedPoints(start: start, result: res);
          expect(adjPts.first.x, closeTo(start.x, 1e-9));
          expect(adjPts.last.x, closeTo(start.x, 1e-8));
          expect(adjPts.last.y, closeTo(start.y, 1e-8));
        } else {
          // Connecting traverse: m = n + 1 edges.
          final extraEnd = polarDeg(verts.last, rng.range(0, 360), rng.range(80, 300));
          final chainPts = [...verts, extraEnd];
          final m = chainPts.length - 1; // n edges? wait verts has n points -> n+1 points = n edges.
          // We want m = n + 1 edges, so add one more point.
          final finalEnd =
              polarDeg(extraEnd, rng.range(0, 360), rng.range(80, 300));
          chainPts.add(finalEnd);
          final edges = chainPts.length - 1; // n + 1
          final azs = <double>[];
          final distances = <double>[];
          for (var k = 0; k < edges; k++) {
            final inv = inverse(chainPts[k], chainPts[k + 1]);
            azs.add(inv.azimuthDeg);
            distances.add(inv.distance + rng.range(-0.005, 0.005));
          }
          final angles = <double>[];
          for (var k = 0; k < edges - 1; k++) {
            final beta = left
                ? wrapDeg(azs[k + 1] - azs[k] - 180.0)
                : wrapDeg(azs[k] - azs[k + 1] + 180.0);
            angles.add(beta + rng.range(-0.001, 0.001));
          }
          final res = traverseAdjust(
            start: start,
            end: finalEnd,
            startAzimuthDeg: azs.first,
            endAzimuthDeg: azs.last,
            anglesDeg: angles,
            distances: distances,
            leftAngles: left,
            closed: false,
            distribution: i.isEven
                ? MisclosureDistribution.byLength
                : MisclosureDistribution.byCoordinateComponent,
          );
          expect(res, isNotNull, reason: 'connecting case $i');
          final sumDx = res!.closedDx.fold<double>(0, (a, b) => a + b);
          final sumDy = res.closedDy.fold<double>(0, (a, b) => a + b);
          expect(sumDx, closeTo(finalEnd.x - start.x, 1e-8), reason: 'case $i');
          expect(sumDy, closeTo(finalEnd.y - start.y, 1e-8), reason: 'case $i');
          final adjPts = traverseAdjustedPoints(start: start, result: res);
          expect(adjPts.last.x, closeTo(finalEnd.x, 1e-8));
          expect(adjPts.last.y, closeTo(finalEnd.y, 1e-8));
        }
      }
    });

    test('P8. Intersections (forward, distance, resection) recover true point',
        () {
      final rng = _SeededRng(20260108);
      for (var i = 0; i < kCases; i++) {
        // Place A and B, and place P strictly on the left of A->B (CCW A->B->P, Chinese surveying forward intersection convention).
        final a = Point2(rng.range(-5000, 5000), rng.range(-5000, 5000));
        final baseAz = rng.range(0, 360);
        final baseDist = rng.range(50.0, 1500.0);
        final b = polarDeg(a, baseAz, baseDist);
        final alpha = rng.range(25.0, 75.0);
        final beta = rng.range(25.0, 75.0);
        final gamma = 180.0 - alpha - beta;
        final ap = baseDist * math.sin(degToRad(beta)) / math.sin(degToRad(gamma));
        final pTrue = polarDeg(a, baseAz - alpha, ap);

        final fwd = forwardIntersection(
          a: a,
          b: b,
          alphaDeg: alpha,
          betaDeg: beta,
        );
        expect(fwd, isNotNull, reason: 'fwd case $i');
        expect(distance(fwd!.point, pTrue), lessThan(1e-6), reason: 'fwd case $i');

        // Distance intersection recovers pTrue among its 2 solutions.
        final dRes = distanceIntersection(
          a: a,
          b: b,
          distanceAp: distance(a, pTrue),
          distanceBp: distance(b, pTrue),
        );
        expect(dRes.ok, isTrue, reason: 'dist case $i');
        final minErr = dRes.solutions
            .map((s) => distance(s, pTrue))
            .reduce(math.min);
        expect(minErr, lessThan(1e-6), reason: 'dist case $i');

        // Angular resection: place A, B, C at well-separated azimuths around P avoiding danger circle.
        final pCenter = Point2(rng.range(-2000, 2000), rng.range(-2000, 2000));
        final az1 = rng.range(0, 90);
        final az2 = az1 + rng.range(35, 85);
        final az3 = az2 + rng.range(35, 85);
        final rA = Point2(
          pCenter.x + rng.range(120, 400) * math.cos(degToRad(az1)),
          pCenter.y + rng.range(120, 400) * math.sin(degToRad(az1)),
        );
        final rB = Point2(
          pCenter.x + rng.range(450, 750) * math.cos(degToRad(az2)),
          pCenter.y + rng.range(450, 750) * math.sin(degToRad(az2)),
        );
        final rC = Point2(
          pCenter.x + rng.range(120, 400) * math.cos(degToRad(az3)),
          pCenter.y + rng.range(120, 400) * math.sin(degToRad(az3)),
        );
        final abTurn = wrapDeg(azimuthDeg(pCenter, rB) - azimuthDeg(pCenter, rA));
        final bcTurn = wrapDeg(azimuthDeg(pCenter, rC) - azimuthDeg(pCenter, rB));
        final resP = angularResection(
          a: rA,
          b: rB,
          c: rC,
          abTurnDeg: abTurn,
          bcTurnDeg: bcTurn,
        );
        if (resP != null) {
          expect(distance(resP, pCenter), lessThan(1e-4),
              reason: 'resection case $i');
        }
      }

      // Degenerate inputs must return null / error, never NaN.
      expect(
        forwardIntersection(
          a: const Point2(0, 0),
          b: const Point2(0, 0),
          alphaDeg: 45,
          betaDeg: 45,
        ),
        isNull,
      );
      expect(
        angularResection(
          a: const Point2(0, 0),
          b: const Point2(100, 0),
          c: const Point2(200, 0),
          abTurnDeg: 0,
          bcTurnDeg: 0,
        ),
        isNull,
      );
    });

    test('P9. Gauss-Kruger forward <-> inverse & ECEF/Helmert7/Similarity2D',
        () {
      final rng = _SeededRng(20260109);
      const ellipsoids = [kCgcs2000, kWgs84, kXian80, kKrassovsky];
      for (var i = 0; i < kCases; i++) {
        final ell = ellipsoids[i % ellipsoids.length];
        final lat = rng.range(15.0, 55.0);
        final lon = rng.range(75.0, 135.0);
        final zoneWidth = i.isEven ? 3 : 6;
        final fwd = gaussForward(
          latDeg: lat,
          lonDeg: lon,
          zoneWidth: zoneWidth,
          ellipsoid: ell,
        );
        final inv = gaussInverse(
          x: fwd.x,
          y: fwd.y,
          centralMeridianDeg: fwd.centralMeridianDeg,
          ellipsoid: ell,
        );
        expect(inv.latDeg, closeTo(lat, 1e-7), reason: 'gauss lat case $i');
        expect(inv.lonDeg, closeTo(lon, 1e-7), reason: 'gauss lon case $i');

        // Geodetic <-> ECEF roundtrip
        final h = rng.range(-100.0, 4500.0);
        final ecef = geodeticToCartesian(
          latDeg: lat,
          lonDeg: lon,
          heightM: h,
          ellipsoid: ell,
        );
        final geoBack = cartesianToGeodetic(
          x: ecef.x,
          y: ecef.y,
          z: ecef.z,
          ellipsoid: ell,
        );
        expect(geoBack.latDeg, closeTo(lat, 1e-8));
        expect(geoBack.lonDeg, closeTo(lon, 1e-8));
        expect(geoBack.heightM, closeTo(h, 1e-4));
      }

      // Similarity2D & Helmert7 exact parameter recovery
      for (var i = 0; i < 60; i++) {
        final trueSim = Similarity2DResult(
          rng.range(-1000, 1000),
          rng.range(-1000, 1000),
          rng.range(0.999, 1.001),
          degToRad(rng.range(-15, 15)),
        );
        final src2d = [
          Point2(rng.range(0, 500), rng.range(0, 500)),
          Point2(rng.range(600, 1200), rng.range(0, 500)),
          Point2(rng.range(200, 800), rng.range(600, 1200)),
          Point2(rng.range(900, 1500), rng.range(700, 1300)),
        ];
        final dst2d = src2d.map(trueSim.apply).toList();
        final fit2d = fitSimilarity2DWithResiduals(from: src2d, to: dst2d);
        expect(fit2d, isNotNull);
        expect(fit2d!.rms, lessThan(1e-7), reason: 'sim2d case $i');

        final trueH7 = Helmert7(
          rng.range(-50, 50),
          rng.range(-50, 50),
          rng.range(-50, 50),
          rng.range(-5, 5),
          rng.range(-5, 5),
          rng.range(-5, 5),
          rng.range(-20, 20),
        );
        final src3d = [
          const Cartesian(-2170000, 4390000, 4070000),
          const Cartesian(-2165000, 4396000, 4065000),
          const Cartesian(-2176000, 4385000, 4074000),
          const Cartesian(-2168000, 4392000, 4079000),
        ];
        final dst3d = src3d.map(trueH7.apply).toList();
        final fit7 = fitHelmert7(from: src3d, to: dst3d);
        expect(fit7, isNotNull);
        expect(fit7!.rms, lessThan(1e-5), reason: 'helmert7 case $i');
      }
    });

    test(
        'P10. Curves (circular, clothoid, vertical) invariants & Historical Bug 73aaee9 boundary guards',
        () {
      final rng = _SeededRng(20260110);
      for (var i = 0; i < kCases; i++) {
        final r = rng.range(50.0, 5000.0);
        final alpha = rng.range(2.0, 160.0);
        final jd = rng.range(1000.0, 50000.0);

        final cc = circularCurve(alphaDeg: alpha, radius: r, jdStation: jd);
        expect(cc.tangent, greaterThan(0));
        expect(cc.curveLength, greaterThan(0));
        expect(cc.tangentDefect, closeTo(2 * cc.tangent - cc.curveLength, 1e-9));
        expect(cc.zyStation + cc.curveLength, closeTo(cc.yzStation, 1e-9));
        expect(cc.qzStation, closeTo(cc.zyStation + cc.curveLength / 2, 1e-9));

        final lsMax = math.min(r * degToRad(alpha) * 0.45, 200.0);
        final ls = rng.range(0.0, lsMax);
        final cl = clothoidCurve(
          alphaDeg: alpha,
          radius: r,
          transitionLength: ls,
          jdStation: jd,
        );
        expect(cl.zhStation + cl.curveLength, closeTo(cl.hzStation, 1e-9));
        expect(cl.hyStation - cl.zhStation, closeTo(ls, 1e-9));
        expect(cl.hzStation - cl.yhStation, closeTo(ls, 1e-9));
        if (ls == 0) {
          expect(cl.tangent, closeTo(cc.tangent, 1e-9));
          expect(cl.curveLength, closeTo(cc.curveLength, 1e-9));
        }

        final gIn = rng.range(-0.06, 0.06);
        var gOut = rng.range(-0.06, 0.06);
        if ((gOut - gIn).abs() < 0.005) gOut = gIn + 0.02;
        final rv = rng.range(500.0, 15000.0);
        final vpiSta = rng.range(1000.0, 10000.0);
        final vpiEl = rng.range(10.0, 500.0);
        final vc = verticalCurve(
          gradeIn: gIn,
          gradeOut: gOut,
          radius: rv,
          vpiStation: vpiSta,
          vpiElevation: vpiEl,
        );
        expect(
          verticalElevationAt(curve: vc, station: vc.bvcStation),
          closeTo(vc.bvcElevation, 1e-9),
        );
        expect(
          verticalElevationAt(curve: vc, station: vc.evcStation),
          closeTo(vc.evcElevation, 1e-9),
        );
        final midEl = verticalElevationAt(curve: vc, station: vc.vpiStation);
        final expectedMid = vc.isCrest ? vpiEl - vc.external : vpiEl + vc.external;
        expect(midEl, closeTo(expectedMid, 1e-9), reason: 'vertical mid case $i');
      }

      // Historical Bug 73aaee9: boundary 0°/180°/<=0 radius throws structured error, never NaN/crash.
      expect(
        () => circularCurve(alphaDeg: 0, radius: 100),
        throwsA(isA<SurveyArgumentError>()),
      );
      expect(
        () => circularCurve(alphaDeg: 180, radius: 100),
        throwsA(isA<SurveyArgumentError>()),
      );
      expect(
        () => circularCurve(alphaDeg: 30, radius: 0),
        throwsA(isA<SurveyArgumentError>()),
      );
      expect(
        () => clothoidCurve(alphaDeg: 30, radius: 100, transitionLength: -10),
        throwsA(isA<SurveyArgumentError>()),
      );
    });

    test('P11. Polygon area Euclidean invariance & Grid earthwork shift law',
        () {
      final rng = _SeededRng(20260111);
      for (var i = 0; i < kCases; i++) {
        final verts = rng.nextInt(3, 10);
        final base = <Point2>[];
        for (var k = 0; k < verts; k++) {
          final theta = 2 * math.pi * k / verts;
          final rad = rng.range(10.0, 300.0);
          base.add(Point2(rad * math.cos(theta), rad * math.sin(theta)));
        }
        final area0 = polygonArea(base);
        final dx = rng.range(-50000, 50000);
        final dy = rng.range(-50000, 50000);
        final rot = rng.range(0, 2 * math.pi);
        final c = math.cos(rot);
        final s = math.sin(rot);
        final transformed = [
          for (final p in base)
            Point2(dx + c * p.x - s * p.y, dy + s * p.x + c * p.y),
        ];
        expect(polygonArea(transformed), closeTo(area0, 1e-6),
            reason: 'area invariance case $i');

        // Grid earthwork: uniform elevation shift ΔH on an all-positive grid increases net volume by Area * ΔH.
        final rows = rng.nextInt(2, 6);
        final cols = rng.nextInt(2, 6);
        final cellSize = rng.range(5.0, 25.0);
        final baseGrid = List<List<double>>.generate(
          rows,
          (_) => List<double>.generate(cols, (_) => rng.range(0.5, 4.0)),
        );
        final shift = rng.range(0.2, 3.0);
        final liftedGrid = [
          for (final row in baseGrid) [for (final h in row) h + shift],
        ];
        final v0 = volumeByGrid(cellSize: cellSize, heights: baseGrid);
        final v1 = volumeByGrid(cellSize: cellSize, heights: liftedGrid);
        final totalArea = (rows - 1) * (cols - 1) * cellSize * cellSize;
        expect(v1.net - v0.net, closeTo(totalArea * shift, 1e-6),
            reason: 'grid shift case $i');
      }
    });

    test(
        'P12. Historical Bug 73aaee9: NMEA GGA roundtrip & malformed input fuzzing',
        () {
      final rng = _SeededRng(20260112);
      const talkers = ['GP', 'GN', 'GB', 'BD', 'GL', 'GA'];
      for (var i = 0; i < kCases; i++) {
        final lat = rng.range(-80.0, 80.0);
        final lon = rng.range(-179.0, 179.0);
        final alt = rng.range(-50.0, 4500.0);
        final raw = buildSimulatedGpgga(
          latDeg: lat,
          lonDeg: lon,
          altitudeM: alt,
          satellites: rng.nextInt(4, 24),
          hdop: rng.range(0.5, 4.0),
          fixQuality: rng.nextInt(1, 5),
          talker: talkers[i % talkers.length],
        );
        final parsed = parseGpgga(raw);
        expect(parsed, isNotNull, reason: 'nmea case $i raw=$raw');
        expect(parsed!.latDeg, closeTo(lat, 1e-4));
        expect(parsed.lonDeg, closeTo(lon, 1e-4));
        expect(parsed.altitudeM, closeTo(alt, 1e-2));
      }

      // Fuzz malformed / truncated / garbage strings -> must NEVER throw.
      const malformed = [
        '',
        '   ',
        r'$GPGGA',
        r'$GPGGA,,,,*00',
        r'$GNGGA,123519,abc,N,def,E,1,08,0.9,545.4,M,46.9,M,,*47',
        r'$BDGGA,invalid*ZZ',
        'not a sentence at all',
        r'$GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,46.9,M,,*FF',
      ];
      for (final bad in malformed) {
        expect(() => parseGpgga(bad), returnsNormally);
        expect(parseGpgga(bad), isNull);
      }
    });

    test('P13. ExpressionEvaluator, Precision & Slope algebraic invariants',
        () {
      final rng = _SeededRng(20260113);
      for (var i = 0; i < kCases; i++) {
        final theta = rng.range(1.0, 359.0);
        final trigId = ExpressionEvaluator.evaluate(
          'sin($theta)^2 + cos($theta)^2',
        );
        expect(trigId, closeTo(1.0, 1e-9), reason: 'trig identity case $i');

        final dh = rng.range(-50.0, 50.0);
        final hd = rng.range(1.0, 1000.0);
        final sl = slopeOf(dh, hd);
        expect(sl.slopePercent, closeTo(100.0 * dh / hd, 1e-9));
        expect(sl.promille, closeTo(1000.0 * dh / hd, 1e-9));

        final base = rng.range(100.0, 900.0);
        final vals =
            List<double>.generate(8, (_) => base + rng.range(-0.02, 0.02));
        final shift = rng.range(-500.0, 500.0);
        final p1 = precisionFromObservations(vals);
        final p2 = precisionFromObservations(vals.map((v) => v + shift).toList());
        expect(p1.rms, closeTo(p2.rms, 1e-9));
        expect(p1.maxResidual, closeTo(p2.maxResidual, 1e-9));
      }
    });
  });
}
