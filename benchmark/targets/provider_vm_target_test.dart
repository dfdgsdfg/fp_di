import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../view_model_harness.dart';

final class _SliceChangeNotifier extends ChangeNotifier {
  final List<int> _values = List<int>.filled(50, 0);
  int slice(int index) => _values[index];
  int get sum => _values.reduce((a, b) => a + b);

  void increment(int index) {
    _values[index]++;
    notifyListeners();
  }
}

final class _CommandChangeNotifier extends ChangeNotifier {
  int count = 0;
  bool isBusy = false;

  Future<void> runGated(Completer<void> gate) async {
    isBusy = true;
    notifyListeners();
    await gate.future;
    count++;
    isBusy = false;
    notifyListeners();
  }
}

final class _NotifyChangeNotifier extends ChangeNotifier {
  final _controller = StreamController<int>.broadcast();
  Stream<int> get notifications => _controller.stream;

  void send(int value) => _controller.add(value);

  @override
  void dispose() {
    unawaited(_controller.close());
    super.dispose();
  }
}

final class _StreamListenerWidget<T> extends StatefulWidget {
  const _StreamListenerWidget({
    required this.stream,
    required this.onData,
    required this.child,
  });

  final Stream<T> stream;
  final void Function(T value) onData;
  final Widget child;

  @override
  State<_StreamListenerWidget<T>> createState() =>
      _StreamListenerWidgetState<T>();
}

class _StreamListenerWidgetState<T> extends State<_StreamListenerWidget<T>> {
  StreamSubscription<T>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.stream.listen(widget.onData);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final class _QuadChangeNotifier extends ChangeNotifier {
  int a = 0;
  int b = 0;
  int c = 0;
  int d = 0;

  void step(int v) {
    a = v;
    b = v + 1;
    c = v + 2;
    d = v + 3;
    notifyListeners();
  }
}

final class _ScopeChangeNotifier extends ChangeNotifier {
  _ScopeChangeNotifier(this.onDisposed);
  final void Function() onDisposed;
  int value = 0;

  void setValue(int v) {
    value = v;
    notifyListeners();
  }

  @override
  void dispose() {
    onDisposed();
    super.dispose();
  }
}

/// [ViewModelBenchmarkAdapter] backed by `provider` (`ChangeNotifier` +
/// `Selector`).
final class ProviderVmBenchmarkAdapter implements ViewModelBenchmarkAdapter {
  /// Creates a [ProviderVmBenchmarkAdapter] bound to [tester].
  ProviderVmBenchmarkAdapter(this.tester, {String? version})
    : version =
          version ??
          readVmLockfileVersion(
            '${findVmWorkspaceRoot().path}/benchmark/.vm_runner/pubspec.lock',
            'provider',
          );

  /// Active Flutter widget tester.
  final WidgetTester tester;

  @override
  String get targetId => 'provider';

  @override
  String get displayName => 'provider';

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
      final vm = _SliceChangeNotifier();
      var rebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ChangeNotifierProvider<_SliceChangeNotifier>.value(
            value: vm,
            child: Column(
              children: List<Widget>.generate(50, (i) {
                return Selector<_SliceChangeNotifier, int>(
                  selector: (_, m) => m.slice(i),
                  builder: (_, value, _) {
                    rebuilds++;
                    return const SizedBox.shrink();
                  },
                );
              }),
            ),
          ),
        ),
      );
      return (vm: vm, getRebuilds: () => rebuilds, reset: () => rebuilds = 0);
    },
    warmup: (state) async {
      state.vm.increment(0);
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      final baseSum = state.vm.sum;
      for (var i = 0; i < ops; i++) {
        state.vm.increment(i % 50);
        await tester.pump();
      }
      if (state.vm.sum - baseSum != ops) {
        throw StateError('Unexpected slice sum delta');
      }
    },
    metrics: (state) => <String, Object?>{
      'count': state.getRebuilds(),
      'finalValue': ops,
    },
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.vm.dispose();
    },
  );

  BenchmarkCase _buildCommandStatusCycle(int ops) => BenchmarkCase.withSetup(
    name: 'commandStatusCycle',
    operations: ops,
    setup: () async {
      final vm = _CommandChangeNotifier();
      var busySeen = 0;
      var lastCount = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ChangeNotifierProvider<_CommandChangeNotifier>.value(
            value: vm,
            child: Column(
              children: <Widget>[
                Selector<_CommandChangeNotifier, bool>(
                  selector: (_, m) => m.isBusy,
                  builder: (_, busy, _) {
                    if (busy) busySeen++;
                    return const SizedBox.shrink();
                  },
                ),
                Selector<_CommandChangeNotifier, int>(
                  selector: (_, m) => m.count,
                  builder: (_, count, _) {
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
        vm: vm,
        getBusy: () => busySeen,
        getFinal: () => lastCount,
        reset: () => busySeen = 0,
      );
    },
    warmup: (state) async {
      final gate = Completer<void>();
      final f = state.vm.runGated(gate);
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
        final f = state.vm.runGated(gate);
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
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.vm.dispose();
    },
  );

  BenchmarkCase _buildNotificationDelivery(int ops) => BenchmarkCase.withSetup(
    name: 'notificationDelivery',
    operations: ops,
    setup: () async {
      final vm = _NotifyChangeNotifier();
      var count = 0;
      var checksum = 0;
      var last = 0;
      var childRebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ChangeNotifierProvider<_NotifyChangeNotifier>.value(
            value: vm,
            child: _StreamListenerWidget<int>(
              stream: vm.notifications,
              onData: (n) {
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
      state.vm.send(1);
      await Future<void>.value();
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        state.vm.send(i);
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
      state.vm.dispose();
    },
  );

  BenchmarkCase _buildMultiSliceBatchFrame(int ops) => BenchmarkCase.withSetup(
    name: 'multiSliceBatchFrame',
    operations: ops,
    setup: () async {
      final vm = _QuadChangeNotifier();
      var rebuilds = 0;
      var checksum = 0;
      var lastTotal = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ChangeNotifierProvider<_QuadChangeNotifier>.value(
            value: vm,
            child: Column(
              children: <Widget>[
                Selector<_QuadChangeNotifier, int>(
                  selector: (_, m) => m.a + m.b,
                  builder: (_, v, _) {
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                Selector<_QuadChangeNotifier, int>(
                  selector: (_, m) => m.c + m.d,
                  builder: (_, v, _) {
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                Selector<_QuadChangeNotifier, int>(
                  selector: (_, m) => m.a + m.c,
                  builder: (_, v, _) {
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                Selector<_QuadChangeNotifier, int>(
                  selector: (_, m) => m.a + m.b + m.c + m.d,
                  builder: (_, v, _) {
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
      state.vm.step(1);
      await tester.pump();
      state.vm.step(0);
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      for (var v = 1; v <= ops; v++) {
        state.vm.step(v);
        await tester.pump();
      }
    },
    metrics: (state) => state.getMetrics(),
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.vm.dispose();
    },
  );

  BenchmarkCase _buildScopeMountChurn(int ops) => BenchmarkCase.withSetup(
    name: 'scopeMountChurn',
    operations: ops,
    setup: () => _ScopeState(),
    warmup: (_) async {
      var disposes = 0;
      await tester.pumpWidget(
        ChangeNotifierProvider<_ScopeChangeNotifier>(
          key: const ValueKey<int>(-1),
          create: (_) => _ScopeChangeNotifier(() => disposes++),
          child: const SizedBox.shrink(),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        late _ScopeChangeNotifier current;
        var builtVal = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ChangeNotifierProvider<_ScopeChangeNotifier>(
              key: ValueKey<int>(i),
              create: (_) =>
                  current = _ScopeChangeNotifier(() => state.disposes++),
              child: Consumer<_ScopeChangeNotifier>(
                builder: (_, model, _) {
                  builtVal = model.value;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        current.setValue(1);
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
  testWidgets('provider ViewModel benchmark suite', (tester) async {
    final env = ViewModelBenchEnv.fromPlatform();
    await const ViewModelBenchmarkHarness().runAdapter(
      ProviderVmBenchmarkAdapter(tester),
      env: env,
    );
  });
}
