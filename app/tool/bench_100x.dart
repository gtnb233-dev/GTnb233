// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:survey_core/survey_core.dart';
import 'package:survey_pro/engine/rust_bridge.dart';

void main() {
  test('Survey GT 100x Rust Arena + LRU Benchmark', () {
  final dllPath =
      r'D:\Work\survey_build\survey-pro-open-source\app\build\native_assets\windows\survey_rust_core.dll';
  final engine = File(dllPath).existsSync()
      // ignore: invalid_use_of_visible_for_testing_member
      ? SurveyHybridEngine.fromLibraryPath(dllPath)
      : SurveyHybridEngine.instance;

  print('=== Survey GT Real Performance Benchmark ===');
  print('Active backend: ${engine.backendLabel} (native=${engine.isNativeLoaded})');
  print('');

  // 1. 10,000-point Bulk Polar Stakeout
  const nStake = 10000;
  const station = Point2(3068000.0, 512000.0);
  const backsight = Point2(3068500.0, 512200.0);
  final targets = List<Point2>.generate(
    nStake,
    (i) => Point2(
      station.x + 20.0 + (i % 200) * 1.5,
      station.y + 10.0 + (i ~/ 200) * 2.0,
    ),
    growable: false,
  );

  // Warmup
  for (var i = 0; i < 100; i++) {
    stakeoutFromBacksight(station: station, backsight: backsight, target: targets[i]);
  }
  engine.batchStakeoutBulk(
    station: station,
    backsight: backsight,
    targets: targets,
    useCache: false,
  );

  const iters = 25;
  final swDartStake = Stopwatch()..start();
  double sink = 0;
  for (var r = 0; r < iters; r++) {
    for (var i = 0; i < nStake; i++) {
      final s = stakeoutFromBacksight(
        station: station,
        backsight: backsight,
        target: targets[i],
      );
      sink += s.distance;
    }
  }
  swDartStake.stop();
  final dartStakeMs = swDartStake.elapsedMicroseconds / 1000.0 / iters;

  final swRustStake = Stopwatch()..start();
  for (var r = 0; r < iters; r++) {
    final res = engine.batchStakeoutBulk(
      station: station,
      backsight: backsight,
      targets: targets,
      useCache: false,
    );
    sink += res.first.distance;
  }
  swRustStake.stop();
  final rustStakeMs = swRustStake.elapsedMicroseconds / 1000.0 / iters;

  // Prime LRU cache once, then measure 1000 cache hits
  engine.batchStakeoutBulk(
    station: station,
    backsight: backsight,
    targets: targets,
    useCache: true,
  );
  const cacheIters = 1000;
  final swCacheStake = Stopwatch()..start();
  for (var r = 0; r < cacheIters; r++) {
    final res = engine.batchStakeoutBulk(
      station: station,
      backsight: backsight,
      targets: targets,
      useCache: true,
    );
    sink += res.first.distance;
  }
  swCacheStake.stop();
  final cacheStakeUs = swCacheStake.elapsedMicroseconds / cacheIters;

  print('[1] Batch Stakeout (10,000 targets):');
  print('    Pure Dart loop         : ${dartStakeMs.toStringAsFixed(3)} ms');
  print('    Rust FFI Arena bulk    : ${rustStakeMs.toStringAsFixed(3)} ms  (${(dartStakeMs / rustStakeMs).toStringAsFixed(1)}x)');
  print('    LRU ComputeMemoCache   : ${(cacheStakeUs / 1000.0).toStringAsFixed(5)} ms  (${((dartStakeMs * 1000.0) / math.max(0.001, cacheStakeUs)).toStringAsFixed(0)}x)');
  print('');

  // 2. 10,000-point Gauss-Kruger Forward Projection
  const nGauss = 10000;
  final latLons = List<LatLon>.generate(
    nGauss,
    (i) => LatLon(27.5 + (i % 100) * 0.005, 106.5 + (i ~/ 100) * 0.005),
    growable: false,
  );

  final swDartGauss = Stopwatch()..start();
  for (var r = 0; r < 10; r++) {
    for (var i = 0; i < nGauss; i++) {
      final g = gaussForward(latDeg: latLons[i].latDeg, lonDeg: latLons[i].lonDeg);
      sink += g.x;
    }
  }
  swDartGauss.stop();
  final dartGaussMs = swDartGauss.elapsedMicroseconds / 1000.0 / 10;

  engine.memoCache.clear();
  final swRustGauss = Stopwatch()..start();
  for (var r = 0; r < 10; r++) {
    engine.memoCache.clear();
    final g = engine.computeGaussForwardBatch(points: latLons);
    sink += g.first.x;
  }
  swRustGauss.stop();
  final rustGaussMs = swRustGauss.elapsedMicroseconds / 1000.0 / 10;

  final swCacheGauss = Stopwatch()..start();
  for (var r = 0; r < cacheIters; r++) {
    final g = engine.computeGaussForwardBatch(points: latLons);
    sink += g.first.x;
  }
  swCacheGauss.stop();
  final cacheGaussUs = swCacheGauss.elapsedMicroseconds / cacheIters;

  print('[2] Gauss-Kruger Forward (10,000 points):');
  print('    Pure Dart loop         : ${dartGaussMs.toStringAsFixed(3)} ms');
  print('    Rust FFI Arena bulk    : ${rustGaussMs.toStringAsFixed(3)} ms  (${(dartGaussMs / rustGaussMs).toStringAsFixed(1)}x)');
  print('    LRU ComputeMemoCache   : ${(cacheGaussUs / 1000.0).toStringAsFixed(5)} ms  (${((dartGaussMs * 1000.0) / math.max(0.001, cacheGaussUs)).toStringAsFixed(0)}x)');
  print('');

  // 3. 100-station Blunder Diagnosis
  final black = List<double>.generate(100, (i) => i == 42 ? 264.0 : 300.0);
  final red = List<double>.filled(100, 400.0);
  final kd = List<double>.filled(100, 100.0);
  final swBlunder = Stopwatch()..start();
  for (var r = 0; r < 1000; r++) {
    final b = engine.diagnoseLevelingBlunder(
      blackDiffsMm: black,
      redDiffsMm: red,
      kDiffsMm: kd,
      misclosureMm: -18.0,
    );
    sink += b.stationIndex;
  }
  swBlunder.stop();
  print('[3] Leveling Blunder Diagnosis (100 stations): ${(swBlunder.elapsedMicroseconds / 1000.0).toStringAsFixed(2)} us/call');
  if (sink == -1.0) print(sink);
  expect(engine.isNativeLoaded, isTrue);
  expect(engine.nativeAbiVersion, greaterThanOrEqualTo(9));
  });
}
