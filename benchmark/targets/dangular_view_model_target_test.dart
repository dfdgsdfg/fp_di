import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../view_model_harness.dart';

final class _SliceIncEv {
  const _SliceIncEv(this.index);
  final int index;
}

final class _SliceIncCmd extends Command<List<int>, _SliceIncEv> {
  @override
  void execute(CommandContext<List<int>, _SliceIncEv> context) {
    final next = List<int>.of(context.currentState, growable: false);
    next[context.event.index]++;
    context.emit(next);
  }
}

final class _SliceVm extends CommandViewModel<List<int>, int, _SliceIncEv> {
  _SliceVm() : super(initialState: List<int>.filled(50, 0)) {
    on(_SliceIncCmd());
  }
}

final class _GateEv {
  const _GateEv(this.gate);
  final Completer<void> gate;
}

final class _GateCmd extends ViewCommand<int, int, _GateEv> {
  @override
  CommandPolicy get policy => CommandPolicy.sequential();

  @override
  Future<void> execute(ViewCommandContext<int, int, _GateEv> context) async {
    context.emitTransition(TransitionStatus.busy);
    await context.event.gate.future;
    context.emit(context.currentState + 1);
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _CommandVm extends CommandViewModel<int, int, _GateEv> {
  _CommandVm() : super(initialState: 0) {
    on(_GateCmd());
  }
}

final class _NotifyEv {
  const _NotifyEv(this.value);
  final int value;
}

final class _NotifyCmd extends ViewCommand<int, int, _NotifyEv> {
  @override
  void execute(ViewCommandContext<int, int, _NotifyEv> context) {
    context.emitNotification(context.event.value);
  }
}

final class _NotifyVm extends CommandViewModel<int, int, _NotifyEv> {
  _NotifyVm() : super(initialState: 0) {
    on(_NotifyCmd());
  }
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

final class _QuadEv {
  const _QuadEv(this.step);
  final int step;
}

final class _QuadCmd extends Command<_QuadState, _QuadEv> {
  @override
  void execute(CommandContext<_QuadState, _QuadEv> context) {
    final v = context.event.step;
    context.emit(_QuadState(v, v + 1, v + 2, v + 3));
  }
}

final class _QuadVm extends CommandViewModel<_QuadState, int, _QuadEv> {
  _QuadVm() : super(initialState: const _QuadState(0, 0, 0, 0)) {
    on(_QuadCmd());
  }
}

final class _ScopeEv {
  const _ScopeEv(this.value);
  final int value;
}

final class _ScopeCmd extends Command<int, _ScopeEv> {
  @override
  void execute(CommandContext<int, _ScopeEv> context) {
    context.emit(context.event.value);
  }
}

final class _ScopeVm extends CommandViewModel<int, int, _ScopeEv> {
  _ScopeVm(this.onDisposed) : super(initialState: 0) {
    on(_ScopeCmd());
  }
  final void Function() onDisposed;

  @override
  void onDispose() => onDisposed();
}

/// Canonical [ViewModelBenchmarkAdapter] for workspace `dangular_view_model`.
final class DangularViewModelBenchmarkAdapter
    implements ViewModelBenchmarkAdapter {
  /// Creates a [DangularViewModelBenchmarkAdapter] bound to [tester].
  DangularViewModelBenchmarkAdapter(this.tester, {String? version})
    : version =
          version ??
          readVmPubspecVersion(
            '${findVmWorkspaceRoot().path}/packages/dangular_view_model/pubspec.yaml',
          );

  /// Active Flutter widget tester.
  final WidgetTester tester;

  @override
  String get targetId => 'dangular_view_model';

  @override
  String get displayName => 'dangular_view_model';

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

  BenchmarkCase _buildSliceRebuild50(int ops) {
    final selectors = <StateSelector<List<int>?, int>>[
      for (var i = 0; i < 50; i++)
        StateSelector<List<int>?, int>((sig) => sig.map((list) => list![i])),
    ];
    return BenchmarkCase.withSetup(
      name: 'widgetSliceRebuild50',
      operations: ops,
      setup: () async {
        final vm = _SliceVm();
        var rebuilds = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ViewModelScope<_SliceVm>(
              create: (_) => vm,
              child: Builder(
                builder: (context) {
                  final model = ViewModelScope.of<_SliceVm>(context);
                  return Column(
                    children: List<Widget>.generate(50, (i) {
                      final slice = model.state.selectListenable(selectors[i]);
                      return ValueListenableSelector<int, int>(
                        valueListenable: slice,
                        selector: (v) => v,
                        builder: (context, value, child) {
                          rebuilds++;
                          return const SizedBox.shrink();
                        },
                      );
                    }),
                  );
                },
              ),
            ),
          ),
        );
        return (
          vm: vm,
          getRebuilds: () => rebuilds,
          resetRebuilds: () => rebuilds = 0,
        );
      },
      warmup: (state) async {
        state.vm.add(const _SliceIncEv(0));
        await tester.pump();
        state.resetRebuilds();
      },
      body: (state) async {
        state.resetRebuilds();
        final baseSum = state.vm.state.value.reduce((a, b) => a + b);
        for (var i = 0; i < ops; i++) {
          state.vm.add(_SliceIncEv(i % 50));
          await tester.pump();
        }
        final endSum = state.vm.state.value.reduce((a, b) => a + b);
        if (endSum - baseSum != ops) {
          throw StateError('Unexpected slice sum delta');
        }
      },
      metrics: (state) => <String, Object?>{
        'count': state.getRebuilds(),
        'finalValue': ops,
      },
      teardown: (_) => tester.pumpWidget(const SizedBox.shrink()),
    );
  }

  BenchmarkCase _buildCommandStatusCycle(int ops) {
    final busySel = StateSelector<TransitionStatus, bool>(
      (sig) => sig.map((t) => t.isBusy),
    );
    return BenchmarkCase.withSetup(
      name: 'commandStatusCycle',
      operations: ops,
      setup: () async {
        final vm = _CommandVm();
        var busySeen = 0;
        var lastCount = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ViewModelScope<_CommandVm>(
              create: (_) => vm,
              child: Builder(
                builder: (context) {
                  final model = ViewModelScope.of<_CommandVm>(context);
                  return Column(
                    children: <Widget>[
                      ValueListenableSelector<bool, bool>(
                        valueListenable: model.transition
                            .selectSeededListenable(busySel),
                        selector: (b) => b,
                        builder: (context, busy, child) {
                          if (busy) busySeen++;
                          return const SizedBox.shrink();
                        },
                      ),
                      ValueListenableSelector<int?, int>(
                        valueListenable: model.state.listenable,
                        selector: (v) => v ?? 0,
                        builder: (context, count, child) {
                          lastCount = count;
                          return const SizedBox.shrink();
                        },
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        return (
          vm: vm,
          getBusy: () => busySeen,
          getFinal: () => lastCount,
          reset: () => busySeen = 0,
        );
      },
      warmup: (state) async {
        final gate = Completer<void>();
        final f = state.vm.addCompletable(_GateEv(gate));
        await tester.pump();
        gate.complete();
        await f;
        await tester.pump();
        state.reset();
      },
      body: (state) async {
        state.reset();
        final startCount = state.getFinal();
        for (var i = 0; i < ops; i++) {
          final gate = Completer<void>();
          final f = state.vm.addCompletable(_GateEv(gate));
          await tester.pump();
          gate.complete();
          await f;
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
      teardown: (_) => tester.pumpWidget(const SizedBox.shrink()),
    );
  }

  BenchmarkCase _buildNotificationDelivery(int ops) => BenchmarkCase.withSetup(
    name: 'notificationDelivery',
    operations: ops,
    setup: () async {
      final vm = _NotifyVm();
      var count = 0;
      var checksum = 0;
      var last = 0;
      var childRebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ViewModelScope<_NotifyVm>(
            create: (_) => vm,
            child: Builder(
              builder: (context) {
                final model = ViewModelScope.of<_NotifyVm>(context);
                return ViewModelNotificationListener<int>(
                  viewModel: model,
                  onNotification: (_, n) {
                    count++;
                    checksum = (checksum + n) & 0x3fffffff;
                    last = n;
                  },
                  child: Builder(
                    builder: (_) {
                      childRebuilds++;
                      return const SizedBox.shrink();
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );
      return (
        vm: vm,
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
      state.vm.add(const _NotifyEv(1));
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        state.vm.add(_NotifyEv(i));
        await tester.pump();
      }
    },
    metrics: (state) => <String, Object?>{
      'count': state.getCount(),
      'checksum': state.getChecksum(),
      'finalValue': state.getLast(),
      'widgetRebuilds': state.getRebuilds(),
    },
    teardown: (_) => tester.pumpWidget(const SizedBox.shrink()),
  );

  BenchmarkCase _buildMultiSliceBatchFrame(int ops) {
    final selAb = StateSelector<_QuadState?, int>(
      (sig) => sig.map((s) => s!.a + s.b),
    );
    final selCd = StateSelector<_QuadState?, int>(
      (sig) => sig.map((s) => s!.c + s.d),
    );
    final selAc = StateSelector<_QuadState?, int>(
      (sig) => sig.map((s) => s!.a + s.c),
    );
    final selAll = StateSelector<_QuadState?, int>(
      (sig) => sig.map((s) => s!.a + s.b + s.c + s.d),
    );
    return BenchmarkCase.withSetup(
      name: 'multiSliceBatchFrame',
      operations: ops,
      setup: () async {
        final vm = _QuadVm();
        var rebuilds = 0;
        var checksum = 0;
        var lastTotal = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ViewModelScope<_QuadVm>(
              create: (_) => vm,
              child: Builder(
                builder: (context) {
                  final model = ViewModelScope.of<_QuadVm>(context);
                  return Column(
                    children: <Widget>[
                      ValueListenableSelector<int, int>(
                        valueListenable: model.state.selectListenable(selAb),
                        selector: (v) => v,
                        builder: (_, v, _) {
                          rebuilds++;
                          checksum = (checksum + v) & 0x3fffffff;
                          return const SizedBox.shrink();
                        },
                      ),
                      ValueListenableSelector<int, int>(
                        valueListenable: model.state.selectListenable(selCd),
                        selector: (v) => v,
                        builder: (_, v, _) {
                          rebuilds++;
                          checksum = (checksum + v) & 0x3fffffff;
                          return const SizedBox.shrink();
                        },
                      ),
                      ValueListenableSelector<int, int>(
                        valueListenable: model.state.selectListenable(selAc),
                        selector: (v) => v,
                        builder: (_, v, _) {
                          rebuilds++;
                          checksum = (checksum + v) & 0x3fffffff;
                          return const SizedBox.shrink();
                        },
                      ),
                      ValueListenableSelector<int, int>(
                        valueListenable: model.state.selectListenable(selAll),
                        selector: (v) => v,
                        builder: (_, v, _) {
                          rebuilds++;
                          lastTotal = v;
                          checksum = (checksum + v) & 0x3fffffff;
                          return const SizedBox.shrink();
                        },
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        return (
          vm: vm,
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
        state.vm.add(const _QuadEv(1));
        await tester.pump();
        state.vm.add(const _QuadEv(0));
        await tester.pump();
        state.reset();
      },
      body: (state) async {
        state.reset();
        for (var v = 1; v <= ops; v++) {
          state.vm.add(_QuadEv(v));
          await tester.pump();
        }
      },
      metrics: (state) => state.getMetrics(),
      teardown: (_) => tester.pumpWidget(const SizedBox.shrink()),
    );
  }

  BenchmarkCase _buildScopeMountChurn(int ops) => BenchmarkCase.withSetup(
    name: 'scopeMountChurn',
    operations: ops,
    setup: () => _ScopeState(),
    warmup: (_) async {
      var disposed = 0;
      await tester.pumpWidget(
        ViewModelScope<_ScopeVm>(
          key: const ValueKey<int>(-1),
          create: (_) => _ScopeVm(() => disposed++),
          child: const SizedBox.shrink(),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        late _ScopeVm current;
        var builtVal = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ViewModelScope<_ScopeVm>(
              key: ValueKey<int>(i),
              create: (_) => current = _ScopeVm(() => state.disposes++),
              child: Builder(
                builder: (context) {
                  final model = ViewModelScope.of<_ScopeVm>(context);
                  return ValueListenableSelector<int?, int>(
                    valueListenable: model.state.listenable,
                    selector: (v) => v ?? 0,
                    builder: (_, val, _) {
                      builtVal = val;
                      return const SizedBox.shrink();
                    },
                  );
                },
              ),
            ),
          ),
        );
        current.add(const _ScopeEv(1));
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
  testWidgets('dangular_view_model benchmark suite', (tester) async {
    final env = ViewModelBenchEnv.fromPlatform();
    await const ViewModelBenchmarkHarness().runAdapter(
      DangularViewModelBenchmarkAdapter(tester),
      env: env,
    );
  });
}
