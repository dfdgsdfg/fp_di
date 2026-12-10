import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:temporal_prop/src/parallel/isolate_pool.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

TemporalModel<int> _cleanModel(String name, int limit) => TemporalModel<int>(
  name: name,
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'inc',
      guard: (s) => s < limit,
      step: (s) => s + 1,
    ),
  ],
  invariants: [TemporalProperty.invariant('withinLimit', (s) => s <= limit)],
);

TemporalModel<int> _buggyModel(String name, int bugAt) => TemporalModel<int>(
  name: name,
  initialStates: const [0],
  actions: [
    ModelAction.deterministic(
      name: 'inc',
      guard: (s) => s <= bugAt,
      step: (s) => s + 1,
    ),
  ],
  invariants: [TemporalProperty.invariant('belowBug', (s) => s < bugAt)],
);

TemporalModel<int> _cleanModel0() => _cleanModel('clean_0', 5);
TemporalModel<int> _cleanModel1() => _cleanModel('clean_1', 12);
TemporalModel<int> _cleanModel2() => _cleanModel('clean_2', 20);
TemporalModel<int> _buggyModelA() => _buggyModel('buggy_A', 4);

TemporalModel<int> _throwingBuilder() {
  throw StateError('worker build boom');
}

TemporalModel<int> _slowCleanBuilder() {
  sleep(const Duration(milliseconds: 60));
  return _cleanModel('slow_clean', 2);
}

TemporalModel<int> _exitingBuilder() {
  Isolate.exit();
}

String get _h7MarkerPath =>
    '${Directory.systemTemp.path}/temporal_prop_h7_$pid.marker';

TemporalModel<int> _h7MarkerBuilder() {
  sleep(const Duration(milliseconds: 40));
  File(_h7MarkerPath).writeAsStringSync('executed');
  return _cleanModel('h7_marker', 2);
}

Future<void> _poolEntry(
  Object? raw,
  void Function(Object? message) post,
) async {
  final msg = (raw! as Map).cast<String, Object?>();
  final mode = msg['mode']! as String;
  final worker = msg['worker']! as int;
  if (mode == 'h6_cancel') {
    if (worker == 0) {
      post(const <String, Object?>{'kind': 'fail'});
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
    File('${msg['dir']}/cancelled_$worker.marker').writeAsStringSync('leaked');
    post(const <String, Object?>{'kind': 'done'});
    return;
  }
  if (mode == 'h8_linger') {
    Timer(const Duration(milliseconds: 80), () {
      File('${msg['dir']}/linger_$worker.marker').writeAsStringSync('lingered');
    });
    post(const <String, Object?>{'kind': 'done'});
    return;
  }
}

void main() {
  group('TP-PAR Portfolio Parallel ModelChecker', () {
    test('V-T-TP-PAR-004 verifyAllParallel preserves input order and '
        'verifyUntilFailureParallel fails fast or returns null', () async {
      const checker = ModelChecker(maxStates: 5000, maxDepth: 100);
      final buildersWithBug = <TemporalModel<int> Function()>[
        _cleanModel0,
        _buggyModelA,
        _cleanModel1,
        _cleanModel2,
      ];

      final parallelResults = await checker.verifyAllParallel<int>(
        buildersWithBug,
        workers: 3,
      );
      expect(parallelResults.length, 4);
      for (var i = 0; i < buildersWithBug.length; i++) {
        final seq = checker.verify(buildersWithBug[i]());
        expect(parallelResults[i].modelName, seq.modelName);
        expect(parallelResults[i].passed, seq.passed);
        expect(parallelResults[i].violatedProperty, seq.violatedProperty);
        expect(parallelResults[i].statesExplored, seq.statesExplored);
        expect(
          parallelResults[i].counterexample.map((s) => s.state).toList(),
          seq.counterexample.map((s) => s.state).toList(),
        );
      }

      final firstFail = await checker.verifyUntilFailureParallel<int>(
        buildersWithBug,
        workers: 3,
      );
      expect(firstFail, isNotNull);
      expect(firstFail!.passed, isFalse);
      expect(firstFail.modelName, 'buggy_A');
      expect(firstFail.violatedProperty, 'belowBug');

      final allPass = await checker.verifyUntilFailureParallel<int>([
        _cleanModel0,
        _cleanModel1,
        _cleanModel2,
      ], workers: 3);
      expect(allPass, isNull);
    });

    test(
      'Astra H4 & H5: early worker error and silent Isolate.exit are caught',
      () async {
        const checker = ModelChecker(maxStates: 100, maxDepth: 10);
        await expectLater(
          checker.verifyAllParallel<int>([
            _throwingBuilder,
            for (var i = 0; i < 12; i++) _slowCleanBuilder,
          ], workers: 6),
          throwsA(isA<ParallelIsolateError>()),
        );

        await expectLater(
          checker.verifyAllParallel<int>([
            _exitingBuilder,
            _cleanModel0,
          ], workers: 2),
          throwsA(isA<ParallelIsolateError>()),
        );
      },
    );

    test(
      'Astra H6, H7 & H8: cancelled and completed workers exit promptly',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('iso_pool_w2_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        // H6: Worker 0 fails fast and cancels siblings during spawn.
        await runParallelIsolates(
          workerCount: 8,
          buildPayload: (i) => <String, Object?>{
            'mode': 'h6_cancel',
            'worker': i,
            'dir': tempDir.path,
          },
          entryPoint: _poolEntry,
          onMessage: (workerIndex, rawMsg, handles) {
            final msg = (rawMsg! as Map).cast<String, Object?>();
            if (msg['kind'] == 'fail') {
              handles[workerIndex].markDone();
              for (final h in handles) {
                if (h.workerIndex != workerIndex) h.cancel();
              }
              return;
            }
            handles[workerIndex].markDone();
          },
        );
        await Future<void>.delayed(const Duration(milliseconds: 70));
        expect(
          tempDir.listSync().where((e) => e.path.contains('cancelled_')),
          isEmpty,
        );

        // H8: Lingering timer inside completed worker does not fire post-batch.
        await runParallelIsolates(
          workerCount: 2,
          buildPayload: (i) => <String, Object?>{
            'mode': 'h8_linger',
            'worker': i,
            'dir': tempDir.path,
          },
          entryPoint: _poolEntry,
          onMessage: (workerIndex, rawMsg, handles) {
            handles[workerIndex].markDone();
          },
        );
        await Future<void>.delayed(const Duration(milliseconds: 140));
        expect(
          tempDir.listSync().where((e) => e.path.contains('linger_')),
          isEmpty,
        );

        // H7: verifyUntilFailureParallel winner shard skips trailing builders.
        final h7File = File(_h7MarkerPath);
        if (h7File.existsSync()) h7File.deleteSync();
        addTearDown(() {
          if (h7File.existsSync()) h7File.deleteSync();
        });
        const checker = ModelChecker(maxStates: 100, maxDepth: 10);
        final res = await checker.verifyUntilFailureParallel<int>([
          _buggyModelA,
          _h7MarkerBuilder,
          _cleanModel0,
          _cleanModel1,
        ], workers: 2);
        expect(res, isNotNull);
        expect(res!.passed, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(h7File.existsSync(), isFalse);
      },
    );
  });
}
