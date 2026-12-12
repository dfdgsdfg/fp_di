import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../view_model_harness.dart';

final class _SliceCubit extends Cubit<List<int>> {
  _SliceCubit() : super(List<int>.filled(50, 0));

  void increment(int index) {
    final next = List<int>.of(state, growable: false);
    next[index]++;
    emit(next);
  }
}

final class _CommandState {
  const _CommandState({required this.count, required this.isBusy});
  final int count;
  final bool isBusy;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _CommandState && other.count == count && other.isBusy == isBusy;

  @override
  int get hashCode => Object.hash(count, isBusy);
}

final class _CommandCubit extends Cubit<_CommandState> {
  _CommandCubit() : super(const _CommandState(count: 0, isBusy: false));

  Future<void> runGated(Completer<void> gate) async {
    emit(_CommandState(count: state.count, isBusy: true));
    await gate.future;
    emit(_CommandState(count: state.count + 1, isBusy: false));
  }
}

final class _NotifyState {
  const _NotifyState(this.seq, this.payload);
  final int seq;
  final int payload;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _NotifyState && other.seq == seq && other.payload == payload;

  @override
  int get hashCode => Object.hash(seq, payload);
}

final class _NotifyCubit extends Cubit<_NotifyState> {
  _NotifyCubit() : super(const _NotifyState(0, 0));
  int _seq = 0;
  void send(int value) => emit(_NotifyState(++_seq, value));
}

final class _QuadState {
  const _QuadState(this.a, this.b, this.c, this.d);
  final int a;
  final int b;
  final int c;
  final int d;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _QuadState &&
          other.a == a &&
          other.b == b &&
          other.c == c &&
          other.d == d;

  @override
  int get hashCode => Object.hash(a, b, c, d);
}

final class _QuadCubit extends Cubit<_QuadState> {
  _QuadCubit() : super(const _QuadState(0, 0, 0, 0));
  void step(int v) => emit(_QuadState(v, v + 1, v + 2, v + 3));
}

final class _ScopeCubit extends Cubit<int> {
  _ScopeCubit(this.onDisposed) : super(0);
  final void Function() onDisposed;

  void setValue(int v) => emit(v);

  @override
  Future<void> close() {
    onDisposed();
    return super.close();
  }
}

/// [ViewModelBenchmarkAdapter] backed by `flutter_bloc`.
final class FlutterBlocVmBenchmarkAdapter implements ViewModelBenchmarkAdapter {
  /// Creates a [FlutterBlocVmBenchmarkAdapter] bound to [tester].
  FlutterBlocVmBenchmarkAdapter(this.tester, {String? version})
    : version =
          version ??
          readVmLockfileVersion(
            '${findVmWorkspaceRoot().path}/benchmark/.vm_runner/pubspec.lock',
            'flutter_bloc',
          );

  /// Active Flutter widget tester.
  final WidgetTester tester;

  @override
  String get targetId => 'flutter_bloc';

  @override
  String get displayName => 'flutter_bloc';

  @override
  final String version;

  @override
  List<BenchmarkCase> buildCases(ViewModelWorkloadConfig config) =>
      <BenchmarkCase>[
        _buildSliceRebuild50(config.opsFor('widgetSliceRebuild50')),
        _buildCommandStatusCycle(config.opsFor('commandStatusCycle')),
        _buildNotificationDelivery(config.opsFor('notificationDelivery')),
        _buildMultiSliceBatchFrame(config.opsFor('multiSliceBatchFrame')),
        _buildScopeMountChurn(config.opsFor('scopeMountChurn')),
      ];

  BenchmarkCase _buildSliceRebuild50(int ops) => BenchmarkCase.withSetup(
    name: 'widgetSliceRebuild50',
    operations: ops,
    setup: () async {
      final cubit = _SliceCubit();
      var rebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: BlocProvider<_SliceCubit>.value(
            value: cubit,
            child: Column(
              children: List<Widget>.generate(50, (i) {
                return BlocSelector<_SliceCubit, List<int>, int>(
                  selector: (list) => list[i],
                  builder: (context, value) {
                    rebuilds++;
                    return const SizedBox.shrink();
                  },
                );
              }),
            ),
          ),
        ),
      );
      return (
        cubit: cubit,
        getRebuilds: () => rebuilds,
        reset: () => rebuilds = 0,
      );
    },
    warmup: (state) async {
      state.cubit.increment(0);
      await Future<void>.value();
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      final baseSum = state.cubit.state.reduce((a, b) => a + b);
      for (var i = 0; i < ops; i++) {
        state.cubit.increment(i % 50);
        await Future<void>.value();
        await tester.pump();
      }
      final endSum = state.cubit.state.reduce((a, b) => a + b);
      if (endSum - baseSum != ops) {
        throw StateError('Unexpected slice sum delta');
      }
    },
    metrics: (state) => <String, Object?>{
      'count': state.getRebuilds(),
      'finalValue': ops,
    },
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await state.cubit.close();
    },
  );

  BenchmarkCase _buildCommandStatusCycle(int ops) => BenchmarkCase.withSetup(
    name: 'commandStatusCycle',
    operations: ops,
    setup: () async {
      final cubit = _CommandCubit();
      var busySeen = 0;
      var lastCount = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: BlocProvider<_CommandCubit>.value(
            value: cubit,
            child: Column(
              children: <Widget>[
                BlocSelector<_CommandCubit, _CommandState, bool>(
                  selector: (s) => s.isBusy,
                  builder: (_, busy) {
                    if (busy) busySeen++;
                    return const SizedBox.shrink();
                  },
                ),
                BlocSelector<_CommandCubit, _CommandState, int>(
                  selector: (s) => s.count,
                  builder: (_, count) {
                    lastCount = count;
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ),
        ),
      );
      return (
        cubit: cubit,
        getBusy: () => busySeen,
        getFinal: () => lastCount,
        reset: () => busySeen = 0,
      );
    },
    warmup: (state) async {
      final gate = Completer<void>();
      final f = state.cubit.runGated(gate);
      await Future<void>.value();
      await tester.pump();
      gate.complete();
      await f;
      await Future<void>.value();
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      final startCount = state.getFinal();
      for (var i = 0; i < ops; i++) {
        final gate = Completer<void>();
        final f = state.cubit.runGated(gate);
        await Future<void>.value();
        await tester.pump();
        gate.complete();
        await f;
        await Future<void>.value();
        await tester.pump();
      }
      if (state.getFinal() - startCount != ops) {
        throw StateError('Command count delta mismatch');
      }
    },
    metrics: (state) => <String, Object?>{
      'count': state.getBusy(),
      'finalValue': ops,
    },
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await state.cubit.close();
    },
  );

  BenchmarkCase _buildNotificationDelivery(int ops) => BenchmarkCase.withSetup(
    name: 'notificationDelivery',
    operations: ops,
    setup: () async {
      final cubit = _NotifyCubit();
      var count = 0;
      var checksum = 0;
      var last = 0;
      var childRebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: BlocProvider<_NotifyCubit>.value(
            value: cubit,
            child: BlocListener<_NotifyCubit, _NotifyState>(
              listenWhen: (prev, next) => prev.seq != next.seq,
              listener: (_, state) {
                count++;
                checksum = (checksum + state.payload) & 0x3fffffff;
                last = state.payload;
              },
              child: Builder(
                builder: (_) {
                  childRebuilds++;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );
      return (
        cubit: cubit,
        getCount: () => count,
        getChecksum: () => checksum,
        getLast: () => last,
        getRebuilds: () => childRebuilds,
        reset: () {
          count = 0;
          checksum = 0;
          last = 0;
          childRebuilds = 0;
        },
      );
    },
    warmup: (state) async {
      state.cubit.send(1);
      await Future<void>.value();
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        state.cubit.send(i);
        await Future<void>.value();
        await tester.pump();
      }
    },
    metrics: (state) => <String, Object?>{
      'count': state.getCount(),
      'checksum': state.getChecksum(),
      'finalValue': state.getLast(),
      'widgetRebuilds': state.getRebuilds(),
    },
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await state.cubit.close();
    },
  );

  BenchmarkCase _buildMultiSliceBatchFrame(int ops) => BenchmarkCase.withSetup(
    name: 'multiSliceBatchFrame',
    operations: ops,
    setup: () async {
      final cubit = _QuadCubit();
      var rebuilds = 0;
      var checksum = 0;
      var lastTotal = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: BlocProvider<_QuadCubit>.value(
            value: cubit,
            child: Column(
              children: <Widget>[
                BlocSelector<_QuadCubit, _QuadState, int>(
                  selector: (s) => s.a + s.b,
                  builder: (_, v) {
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                BlocSelector<_QuadCubit, _QuadState, int>(
                  selector: (s) => s.c + s.d,
                  builder: (_, v) {
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                BlocSelector<_QuadCubit, _QuadState, int>(
                  selector: (s) => s.a + s.c,
                  builder: (_, v) {
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                BlocSelector<_QuadCubit, _QuadState, int>(
                  selector: (s) => s.a + s.b + s.c + s.d,
                  builder: (_, v) {
                    rebuilds++;
                    lastTotal = v;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ),
        ),
      );
      return (
        cubit: cubit,
        getMetrics: () => <String, Object?>{
          'count': rebuilds,
          'checksum': checksum,
          'finalValue': lastTotal,
        },
        reset: () {
          rebuilds = 0;
          checksum = 0;
          lastTotal = 0;
        },
      );
    },
    warmup: (state) async {
      state.cubit.step(1);
      await Future<void>.value();
      await tester.pump();
      state.cubit.step(0);
      await Future<void>.value();
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      for (var v = 1; v <= ops; v++) {
        state.cubit.step(v);
        await Future<void>.value();
        await tester.pump();
      }
    },
    metrics: (state) => state.getMetrics(),
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await state.cubit.close();
    },
  );

  BenchmarkCase _buildScopeMountChurn(int ops) => BenchmarkCase.withSetup(
    name: 'scopeMountChurn',
    operations: ops,
    setup: () => _ScopeState(),
    warmup: (_) async {
      var disposes = 0;
      await tester.pumpWidget(
        BlocProvider<_ScopeCubit>(
          key: const ValueKey<int>(-1),
          create: (_) => _ScopeCubit(() => disposes++),
          child: const SizedBox.shrink(),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        late _ScopeCubit current;
        var builtVal = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: BlocProvider<_ScopeCubit>(
              key: ValueKey<int>(i),
              create: (_) => current = _ScopeCubit(() => state.disposes++),
              child: BlocBuilder<_ScopeCubit, int>(
                builder: (_, val) {
                  builtVal = val;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        current.setValue(1);
        await Future<void>.value();
        await tester.pump();
        state.finalSum += builtVal;
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    metrics: (state) => <String, Object?>{
      'count': state.disposes,
      'finalValue': state.finalSum,
    },
  );
}

final class _ScopeState {
  int disposes = 0;
  int finalSum = 0;
  void reset() {
    disposes = 0;
    finalSum = 0;
  }
}

void main() {
  testWidgets('flutter_bloc ViewModel benchmark suite', (tester) async {
    final env = ViewModelBenchEnv.fromPlatform();
    await const ViewModelBenchmarkHarness().runAdapter(
      FlutterBlocVmBenchmarkAdapter(tester),
      env: env,
    );
  });
}
