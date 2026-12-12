import 'dart:async';
import 'dart:io';

import 'package:bloc/bloc.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../state_machine_harness.dart';

final class _BenchCubit extends Cubit<SmBenchState> {
  _BenchCubit() : super(const SmBenchState());

  Future<void> _seqTail = Future<void>.value();
  int _restartGen = 0;
  bool _dropBusy = false;

  void dispatchSync(int value) {
    emit(SmBenchState(a: value, version: value));
  }

  Future<void> enqueueSequential(int version) {
    final next = _seqTail.then((_) async {
      await Future<void>.value();
      if (isClosed) return;
      emit(SmBenchState(a: state.a + 1, b: state.b, version: version));
    });
    _seqTail = next;
    return next;
  }

  Future<void> runRestartable(int burst, int sub) async {
    final gen = ++_restartGen;
    await Future<void>.delayed(Duration.zero);
    if (isClosed || gen != _restartGen) return;
    emit(SmBenchState(a: burst, b: sub, version: state.version + 1));
  }

  Future<void> runDroppable(int burst, int sub) async {
    if (_dropBusy) return;
    _dropBusy = true;
    try {
      await Future<void>.delayed(Duration.zero);
      if (isClosed) return;
      emit(SmBenchState(a: burst, b: sub, version: state.version + 1));
    } finally {
      _dropBusy = false;
    }
  }

  void updateSlice(int value, {required bool updateA}) {
    if (updateA) {
      emit(SmBenchState(a: value, b: state.b, version: state.version + 1));
    } else {
      emit(SmBenchState(a: state.a, b: value, version: state.version + 1));
    }
  }
}

final class _CubitCounter {
  int count = 0;
  int checksum = 0;
  int finalValue = 0;
  int staleEmits = 0;

  void reset() {
    count = 0;
    checksum = 0;
    finalValue = 0;
    staleEmits = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'count': count,
    'checksum': checksum,
    'finalValue': finalValue,
    'staleEmits': staleEmits,
  };
}

/// [StateMachineBenchmarkAdapter] backed by `Cubit` (`package:bloc`).
final class CubitSmBenchmarkAdapter implements StateMachineBenchmarkAdapter {
  /// Creates a [CubitSmBenchmarkAdapter].
  CubitSmBenchmarkAdapter({String? version})
    : version =
          version ??
          readSmLockfileVersion(
            '${findSmWorkspaceRoot().path}/benchmark/.sm_runner/pubspec.lock',
            'bloc',
          );

  @override
  String get targetId => 'cubit';

  @override
  String get displayName => 'cubit';

  @override
  final String version;

  @override
  List<BenchmarkCase> buildCases(StateMachineWorkloadConfig config) =>
      <BenchmarkCase>[
        _buildSyncDispatch(config.opsFor('syncDispatch')),
        _buildSequentialAsync(config.opsFor('sequentialAsync')),
        _buildBurstCase('restartableBurst', config.opsFor('restartableBurst')),
        _buildBurstCase('droppableBurst', config.opsFor('droppableBurst')),
        _buildSelectorFanOut32(config.opsFor('selectorFanOut32')),
        _buildLifecycleChurn(config.opsFor('lifecycleChurn')),
      ];

  BenchmarkCase _buildSyncDispatch(int ops) => BenchmarkCase.withSetup(
    name: 'syncDispatch',
    operations: ops,
    setup: () => _CubitCounter(),
    warmup: (_) async {
      final cubit = _BenchCubit();
      cubit.dispatchSync(1);
      await Future<void>.value();
      await cubit.close();
    },
    body: (counter) async {
      final cubit = _BenchCubit();
      counter.reset();
      final done = Completer<void>();
      final sub = cubit.stream.listen((s) {
        counter.count++;
        counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
        if (s.version == ops && !done.isCompleted) done.complete();
      });
      for (var i = 1; i <= ops; i++) {
        cubit.dispatchSync(i);
      }
      await done.future;
      counter.finalValue = cubit.state.a;
      await sub.cancel();
      await cubit.close();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildSequentialAsync(int ops) => BenchmarkCase.withSetup(
    name: 'sequentialAsync',
    operations: ops,
    setup: () => _CubitCounter(),
    warmup: (_) async {
      final cubit = _BenchCubit();
      await cubit.enqueueSequential(1);
      await cubit.close();
    },
    body: (counter) async {
      final cubit = _BenchCubit();
      counter.reset();
      final done = Completer<void>();
      final sub = cubit.stream.listen((s) {
        counter.count++;
        counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
        if (s.version == ops && !done.isCompleted) done.complete();
      });
      for (var i = 1; i <= ops; i++) {
        unawaited(cubit.enqueueSequential(i));
      }
      await done.future;
      counter.finalValue = cubit.state.a;
      await sub.cancel();
      await cubit.close();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildBurstCase(String name, int ops) {
    final isRestartable = name == 'restartableBurst';
    final expectedSub = isRestartable ? 4 : 1;
    return BenchmarkCase.withSetup(
      name: name,
      operations: ops,
      setup: () => _CubitCounter(),
      warmup: (_) async {
        final cubit = _BenchCubit();
        await cubit.runRestartable(1, 1);
        await cubit.close();
      },
      body: (counter) async {
        final cubit = _BenchCubit();
        counter.reset();
        final sub = cubit.stream.listen((s) {
          counter.count++;
          counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
          if (s.b != expectedSub) counter.staleEmits++;
        });
        for (var burst = 1; burst <= ops; burst++) {
          if (isRestartable) {
            final f1 = cubit.runRestartable(burst, 1);
            final f2 = cubit.runRestartable(burst, 2);
            final f3 = cubit.runRestartable(burst, 3);
            final f4 = cubit.runRestartable(burst, 4);
            await Future.wait(<Future<void>>[f1, f2, f3, f4]);
          } else {
            final f1 = cubit.runDroppable(burst, 1);
            final f2 = cubit.runDroppable(burst, 2);
            final f3 = cubit.runDroppable(burst, 3);
            final f4 = cubit.runDroppable(burst, 4);
            await Future.wait(<Future<void>>[f1, f2, f3, f4]);
          }
          await Future<void>.value();
        }
        counter.finalValue = cubit.state.a;
        await sub.cancel();
        await cubit.close();
      },
      metrics: (counter) => counter.metrics,
    );
  }

  BenchmarkCase _buildSelectorFanOut32(int ops) => BenchmarkCase.withSetup(
    name: 'selectorFanOut32',
    operations: ops,
    setup: () => _CubitCounter(),
    warmup: (_) async {
      final cubit = _BenchCubit();
      cubit.updateSlice(1, updateA: true);
      await Future<void>.value();
      await cubit.close();
    },
    body: (counter) async {
      final cubit = _BenchCubit();
      counter.reset();
      final subs = <StreamSubscription<Object?>>[];
      for (var k = 0; k < 16; k++) {
        final offset = k;
        var lastA = cubit.state.a + offset;
        subs.add(
          cubit.stream.map((s) => s.a + offset).listen((v) {
            if (v != lastA) {
              lastA = v;
              counter.count++;
              counter.checksum = (counter.checksum + v) & 0x3fffffff;
            }
          }),
        );
        var lastB = cubit.state.b + offset;
        subs.add(
          cubit.stream.map((s) => s.b + offset).listen((v) {
            if (v != lastB) {
              lastB = v;
              counter.count++;
              counter.checksum = (counter.checksum + v) & 0x3fffffff;
            }
          }),
        );
      }
      final settled = Completer<void>();
      subs.add(
        cubit.stream.listen((s) {
          if (s.version == ops && !settled.isCompleted) settled.complete();
        }),
      );
      for (var i = 1; i <= ops; i++) {
        if (i.isOdd) {
          cubit.updateSlice((i + 1) ~/ 2, updateA: true);
        } else {
          cubit.updateSlice(i ~/ 2, updateA: false);
        }
      }
      await settled.future;
      final cur = cubit.state;
      counter.finalValue = cur.a + cur.b;
      for (final s in subs) {
        await s.cancel();
      }
      await cubit.close();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildLifecycleChurn(int ops) => BenchmarkCase.withSetup(
    name: 'lifecycleChurn',
    operations: ops,
    setup: () => _CubitCounter(),
    warmup: (_) async {
      final cubit = _BenchCubit();
      cubit.dispatchSync(1);
      await Future<void>.value();
      await cubit.close();
    },
    body: (counter) async {
      counter.reset();
      var totalFinal = 0;
      for (var i = 0; i < ops; i++) {
        final cubit = _BenchCubit();
        final done = Completer<void>();
        final sub = cubit.stream.listen((s) {
          counter.count++;
          counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
          if (s.version == 3 && !done.isCompleted) done.complete();
        });
        cubit.dispatchSync(1);
        cubit.dispatchSync(2);
        cubit.dispatchSync(3);
        await done.future;
        totalFinal += cubit.state.a;
        await sub.cancel();
        await cubit.close();
      }
      counter.finalValue = totalFinal;
    },
    metrics: (counter) => counter.metrics,
  );
}

Future<void> main(List<String> args) async {
  exitCode = await runSingleSmTargetCli(
    CubitSmBenchmarkAdapter(),
    args,
    commandName: 'dart run benchmark/targets/cubit_sm_target.dart',
  );
}
