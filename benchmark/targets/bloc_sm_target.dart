import 'dart:async';
import 'dart:io';

import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../state_machine_harness.dart';

sealed class _BlocEv {
  const _BlocEv();
}

final class _SyncEv extends _BlocEv {
  const _SyncEv(this.value, [this.done]);
  final int value;
  final Completer<void>? done;
}

final class _SeqEv extends _BlocEv {
  const _SeqEv(this.version, [this.done]);
  final int version;
  final Completer<void>? done;
}

final class _RestartEv extends _BlocEv {
  const _RestartEv(this.burst, this.sub, this.done);
  final int burst;
  final int sub;
  final Completer<void> done;
}

final class _DropEv extends _BlocEv {
  const _DropEv(this.burst, this.sub, this.done);
  final int burst;
  final int sub;
  final Completer<void> done;
}

final class _SliceEv extends _BlocEv {
  const _SliceEv(this.value, {required this.updateA});
  final int value;
  final bool updateA;
}

final class _BenchBloc extends Bloc<_BlocEv, SmBenchState> {
  _BenchBloc() : super(const SmBenchState()) {
    on<_SyncEv>((event, emit) {
      emit(SmBenchState(a: event.value, version: event.value));
      event.done?.complete();
    });

    on<_SeqEv>((event, emit) async {
      await Future<void>.value();
      if (emit.isDone) {
        event.done?.complete();
        return;
      }
      emit(SmBenchState(a: state.a + 1, b: state.b, version: event.version));
      event.done?.complete();
    }, transformer: sequential());

    on<_RestartEv>((event, emit) async {
      try {
        await Future<void>.delayed(Duration.zero);
        if (emit.isDone) return;
        emit(
          SmBenchState(
            a: event.burst,
            b: event.sub,
            version: state.version + 1,
          ),
        );
      } finally {
        if (!event.done.isCompleted) event.done.complete();
      }
    }, transformer: restartable());

    on<_DropEv>((event, emit) async {
      try {
        await Future<void>.delayed(Duration.zero);
        if (emit.isDone) return;
        emit(
          SmBenchState(
            a: event.burst,
            b: event.sub,
            version: state.version + 1,
          ),
        );
      } finally {
        if (!event.done.isCompleted) event.done.complete();
      }
    }, transformer: droppable());

    on<_SliceEv>((event, emit) {
      if (event.updateA) {
        emit(
          SmBenchState(a: event.value, b: state.b, version: state.version + 1),
        );
      } else {
        emit(
          SmBenchState(a: state.a, b: event.value, version: state.version + 1),
        );
      }
    });
  }
}

final class _BlocCounter {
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

/// [StateMachineBenchmarkAdapter] backed by `bloc` and `bloc_concurrency`.
final class BlocSmBenchmarkAdapter implements StateMachineBenchmarkAdapter {
  /// Creates a [BlocSmBenchmarkAdapter].
  BlocSmBenchmarkAdapter({String? version})
    : version =
          version ??
          readSmLockfileVersion(
            '${findSmWorkspaceRoot().path}/benchmark/.sm_runner/pubspec.lock',
            'bloc',
          );

  @override
  String get targetId => 'bloc';

  @override
  String get displayName => 'bloc';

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
    setup: () => _BlocCounter(),
    warmup: (_) async {
      final bloc = _BenchBloc();
      final done = Completer<void>();
      bloc.add(_SyncEv(1, done));
      await done.future;
      await bloc.close();
    },
    body: (counter) async {
      final bloc = _BenchBloc();
      counter.reset();
      final sub = bloc.stream.listen((s) {
        counter.count++;
        counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
      });
      final done = Completer<void>();
      for (var i = 1; i <= ops; i++) {
        bloc.add(_SyncEv(i, i == ops ? done : null));
      }
      await done.future;
      counter.finalValue = bloc.state.a;
      await sub.cancel();
      await bloc.close();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildSequentialAsync(int ops) => BenchmarkCase.withSetup(
    name: 'sequentialAsync',
    operations: ops,
    setup: () => _BlocCounter(),
    warmup: (_) async {
      final bloc = _BenchBloc();
      final done = Completer<void>();
      bloc.add(_SeqEv(1, done));
      await done.future;
      await bloc.close();
    },
    body: (counter) async {
      final bloc = _BenchBloc();
      counter.reset();
      final sub = bloc.stream.listen((s) {
        counter.count++;
        counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
      });
      final done = Completer<void>();
      for (var i = 1; i <= ops; i++) {
        bloc.add(_SeqEv(i, i == ops ? done : null));
      }
      await done.future;
      counter.finalValue = bloc.state.a;
      await sub.cancel();
      await bloc.close();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildBurstCase(String name, int ops) {
    final isRestartable = name == 'restartableBurst';
    final expectedSub = isRestartable ? 4 : 1;
    return BenchmarkCase.withSetup(
      name: name,
      operations: ops,
      setup: () => _BlocCounter(),
      warmup: (_) async {
        final bloc = _BenchBloc();
        final c = Completer<void>();
        bloc.add(isRestartable ? _RestartEv(1, 1, c) : _DropEv(1, 1, c));
        await c.future;
        await bloc.close();
      },
      body: (counter) async {
        final bloc = _BenchBloc();
        counter.reset();
        final sub = bloc.stream.listen((s) {
          counter.count++;
          counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
          if (s.b != expectedSub) counter.staleEmits++;
        });
        for (var burst = 1; burst <= ops; burst++) {
          final c1 = Completer<void>();
          final c2 = Completer<void>();
          final c3 = Completer<void>();
          final c4 = Completer<void>();
          if (isRestartable) {
            bloc.add(_RestartEv(burst, 1, c1));
            bloc.add(_RestartEv(burst, 2, c2));
            bloc.add(_RestartEv(burst, 3, c3));
            bloc.add(_RestartEv(burst, 4, c4));
            await c4.future;
          } else {
            bloc.add(_DropEv(burst, 1, c1));
            bloc.add(_DropEv(burst, 2, c2));
            bloc.add(_DropEv(burst, 3, c3));
            bloc.add(_DropEv(burst, 4, c4));
            await c1.future;
          }
        }
        counter.finalValue = bloc.state.a;
        await sub.cancel();
        await bloc.close();
      },
      metrics: (counter) => counter.metrics,
    );
  }

  BenchmarkCase _buildSelectorFanOut32(int ops) => BenchmarkCase.withSetup(
    name: 'selectorFanOut32',
    operations: ops,
    setup: () => _BlocCounter(),
    warmup: (_) async {
      final bloc = _BenchBloc();
      bloc.add(const _SliceEv(1, updateA: true));
      await bloc.stream.first;
      await bloc.close();
    },
    body: (counter) async {
      final bloc = _BenchBloc();
      counter.reset();
      final subs = <StreamSubscription<Object?>>[];
      for (var k = 0; k < 16; k++) {
        final offset = k;
        var lastA = bloc.state.a + offset;
        subs.add(
          bloc.stream.map((s) => s.a + offset).listen((v) {
            if (v != lastA) {
              lastA = v;
              counter.count++;
              counter.checksum = (counter.checksum + v) & 0x3fffffff;
            }
          }),
        );
        var lastB = bloc.state.b + offset;
        subs.add(
          bloc.stream.map((s) => s.b + offset).listen((v) {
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
        bloc.stream.listen((s) {
          if (s.version == ops && !settled.isCompleted) settled.complete();
        }),
      );
      for (var i = 1; i <= ops; i++) {
        if (i.isOdd) {
          bloc.add(_SliceEv((i + 1) ~/ 2, updateA: true));
        } else {
          bloc.add(_SliceEv(i ~/ 2, updateA: false));
        }
      }
      await settled.future;
      final cur = bloc.state;
      counter.finalValue = cur.a + cur.b;
      for (final s in subs) {
        await s.cancel();
      }
      await bloc.close();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildLifecycleChurn(int ops) => BenchmarkCase.withSetup(
    name: 'lifecycleChurn',
    operations: ops,
    setup: () => _BlocCounter(),
    warmup: (_) async {
      final bloc = _BenchBloc();
      final done = Completer<void>();
      bloc.add(_SyncEv(1, done));
      await done.future;
      await bloc.close();
    },
    body: (counter) async {
      counter.reset();
      var totalFinal = 0;
      for (var i = 0; i < ops; i++) {
        final bloc = _BenchBloc();
        final done = Completer<void>();
        final sub = bloc.stream.listen((s) {
          counter.count++;
          counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
          if (s.version == 3 && !done.isCompleted) done.complete();
        });
        bloc.add(const _SyncEv(1));
        bloc.add(const _SyncEv(2));
        bloc.add(const _SyncEv(3));
        await done.future;
        totalFinal += bloc.state.a;
        await sub.cancel();
        await bloc.close();
      }
      counter.finalValue = totalFinal;
    },
    metrics: (counter) => counter.metrics,
  );
}

Future<void> main(List<String> args) async {
  exitCode = await runSingleSmTargetCli(
    BlocSmBenchmarkAdapter(),
    args,
    commandName: 'dart run benchmark/targets/bloc_sm_target.dart',
  );
}
