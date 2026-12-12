import 'dart:async';
import 'dart:io';

import 'package:riverpod/riverpod.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../state_machine_harness.dart';

final class _BenchNotifier extends Notifier<SmBenchState> {
  Future<void> _seqTail = Future<void>.value();
  int _restartGen = 0;
  bool _dropBusy = false;
  bool _disposed = false;

  @override
  SmBenchState build() {
    ref.onDispose(() => _disposed = true);
    return const SmBenchState();
  }

  void dispatchSync(int value) {
    state = SmBenchState(a: value, version: value);
  }

  Future<void> enqueueSequential(int version) {
    final next = _seqTail.then((_) async {
      await Future<void>.value();
      if (_disposed) return;
      state = SmBenchState(a: state.a + 1, b: state.b, version: version);
    });
    _seqTail = next;
    return next;
  }

  Future<void> runRestartable(int burst, int sub) async {
    final gen = ++_restartGen;
    await Future<void>.delayed(Duration.zero);
    if (_disposed || gen != _restartGen) return;
    state = SmBenchState(a: burst, b: sub, version: state.version + 1);
  }

  Future<void> runDroppable(int burst, int sub) async {
    if (_dropBusy) return;
    _dropBusy = true;
    try {
      await Future<void>.delayed(Duration.zero);
      if (_disposed) return;
      state = SmBenchState(a: burst, b: sub, version: state.version + 1);
    } finally {
      _dropBusy = false;
    }
  }

  void updateSlice(int value, {required bool updateA}) {
    if (updateA) {
      state = SmBenchState(a: value, b: state.b, version: state.version + 1);
    } else {
      state = SmBenchState(a: state.a, b: value, version: state.version + 1);
    }
  }
}

final _benchProvider = NotifierProvider<_BenchNotifier, SmBenchState>(
  _BenchNotifier.new,
);

final class _RiverpodCounter {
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

/// [StateMachineBenchmarkAdapter] backed by `riverpod` [NotifierProvider].
final class RiverpodSmBenchmarkAdapter implements StateMachineBenchmarkAdapter {
  /// Creates a [RiverpodSmBenchmarkAdapter].
  RiverpodSmBenchmarkAdapter({String? version})
    : version =
          version ??
          readSmLockfileVersion(
            '${findSmWorkspaceRoot().path}/benchmark/.sm_runner/pubspec.lock',
            'riverpod',
          );

  @override
  String get targetId => 'riverpod';

  @override
  String get displayName => 'riverpod';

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
    setup: () => _RiverpodCounter(),
    warmup: (_) {
      final c = ProviderContainer();
      c.read(_benchProvider.notifier).dispatchSync(1);
      c.dispose();
    },
    body: (counter) {
      final c = ProviderContainer();
      counter.reset();
      final sub = c.listen<SmBenchState>(_benchProvider, (_, next) {
        counter.count++;
        counter.checksum = (counter.checksum + next.a) & 0x3fffffff;
      });
      final notifier = c.read(_benchProvider.notifier);
      for (var i = 1; i <= ops; i++) {
        notifier.dispatchSync(i);
      }
      counter.finalValue = c.read(_benchProvider).a;
      sub.close();
      c.dispose();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildSequentialAsync(int ops) => BenchmarkCase.withSetup(
    name: 'sequentialAsync',
    operations: ops,
    setup: () => _RiverpodCounter(),
    warmup: (_) async {
      final c = ProviderContainer();
      await c.read(_benchProvider.notifier).enqueueSequential(1);
      c.dispose();
    },
    body: (counter) async {
      final c = ProviderContainer();
      counter.reset();
      final sub = c.listen<SmBenchState>(_benchProvider, (_, next) {
        counter.count++;
        counter.checksum = (counter.checksum + next.a) & 0x3fffffff;
      });
      final notifier = c.read(_benchProvider.notifier);
      late Future<void> last;
      for (var i = 1; i <= ops; i++) {
        last = notifier.enqueueSequential(i);
      }
      await last;
      counter.finalValue = c.read(_benchProvider).a;
      sub.close();
      c.dispose();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildBurstCase(String name, int ops) {
    final isRestartable = name == 'restartableBurst';
    final expectedSub = isRestartable ? 4 : 1;
    return BenchmarkCase.withSetup(
      name: name,
      operations: ops,
      setup: () => _RiverpodCounter(),
      warmup: (_) async {
        final c = ProviderContainer();
        await c.read(_benchProvider.notifier).runRestartable(1, 1);
        c.dispose();
      },
      body: (counter) async {
        final c = ProviderContainer();
        counter.reset();
        final sub = c.listen<SmBenchState>(_benchProvider, (_, next) {
          counter.count++;
          counter.checksum = (counter.checksum + next.a) & 0x3fffffff;
          if (next.b != expectedSub) counter.staleEmits++;
        });
        final notifier = c.read(_benchProvider.notifier);
        for (var burst = 1; burst <= ops; burst++) {
          if (isRestartable) {
            final f1 = notifier.runRestartable(burst, 1);
            final f2 = notifier.runRestartable(burst, 2);
            final f3 = notifier.runRestartable(burst, 3);
            final f4 = notifier.runRestartable(burst, 4);
            await Future.wait(<Future<void>>[f1, f2, f3, f4]);
          } else {
            final f1 = notifier.runDroppable(burst, 1);
            final f2 = notifier.runDroppable(burst, 2);
            final f3 = notifier.runDroppable(burst, 3);
            final f4 = notifier.runDroppable(burst, 4);
            await Future.wait(<Future<void>>[f1, f2, f3, f4]);
          }
        }
        counter.finalValue = c.read(_benchProvider).a;
        sub.close();
        c.dispose();
      },
      metrics: (counter) => counter.metrics,
    );
  }

  BenchmarkCase _buildSelectorFanOut32(int ops) => BenchmarkCase.withSetup(
    name: 'selectorFanOut32',
    operations: ops,
    setup: () => _RiverpodCounter(),
    warmup: (_) {
      final c = ProviderContainer();
      c.read(_benchProvider.notifier).updateSlice(1, updateA: true);
      c.dispose();
    },
    body: (counter) {
      final c = ProviderContainer();
      counter.reset();
      final subs = <ProviderSubscription<int>>[];
      for (var k = 0; k < 16; k++) {
        final offset = k;
        subs.add(
          c.listen<int>(_benchProvider.select((s) => s.a + offset), (_, v) {
            counter.count++;
            counter.checksum = (counter.checksum + v) & 0x3fffffff;
          }),
        );
        subs.add(
          c.listen<int>(_benchProvider.select((s) => s.b + offset), (_, v) {
            counter.count++;
            counter.checksum = (counter.checksum + v) & 0x3fffffff;
          }),
        );
      }
      final notifier = c.read(_benchProvider.notifier);
      for (var i = 1; i <= ops; i++) {
        if (i.isOdd) {
          notifier.updateSlice((i + 1) ~/ 2, updateA: true);
        } else {
          notifier.updateSlice(i ~/ 2, updateA: false);
        }
      }
      final cur = c.read(_benchProvider);
      counter.finalValue = cur.a + cur.b;
      for (final s in subs) {
        s.close();
      }
      c.dispose();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildLifecycleChurn(int ops) => BenchmarkCase.withSetup(
    name: 'lifecycleChurn',
    operations: ops,
    setup: () => _RiverpodCounter(),
    warmup: (_) {
      final c = ProviderContainer();
      c.read(_benchProvider.notifier).dispatchSync(1);
      c.dispose();
    },
    body: (counter) {
      counter.reset();
      var totalFinal = 0;
      for (var i = 0; i < ops; i++) {
        final c = ProviderContainer();
        final sub = c.listen<SmBenchState>(_benchProvider, (_, next) {
          counter.count++;
          counter.checksum = (counter.checksum + next.a) & 0x3fffffff;
        });
        c.read(_benchProvider.notifier)
          ..dispatchSync(1)
          ..dispatchSync(2)
          ..dispatchSync(3);
        totalFinal += c.read(_benchProvider).a;
        sub.close();
        c.dispose();
      }
      counter.finalValue = totalFinal;
    },
    metrics: (counter) => counter.metrics,
  );
}

Future<void> main(List<String> args) async {
  exitCode = await runSingleSmTargetCli(
    RiverpodSmBenchmarkAdapter(),
    args,
    commandName: 'dart run benchmark/targets/riverpod_sm_target.dart',
  );
}
