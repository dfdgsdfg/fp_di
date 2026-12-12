import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../view_model_harness.dart';

final class _SliceNotifier extends Notifier<List<int>> {
  @override
  List<int> build() => List<int>.filled(50, 0);

  void increment(int index) {
    final next = List<int>.of(state, growable: false);
    next[index]++;
    state = next;
  }
}

final _sliceProvider = NotifierProvider<_SliceNotifier, List<int>>(
  _SliceNotifier.new,
);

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

final class _CommandNotifier extends Notifier<_CommandState> {
  @override
  _CommandState build() => const _CommandState(count: 0, isBusy: false);

  Future<void> runGated(Completer<void> gate) async {
    state = _CommandState(count: state.count, isBusy: true);
    await gate.future;
    state = _CommandState(count: state.count + 1, isBusy: false);
  }
}

final _commandProvider = NotifierProvider<_CommandNotifier, _CommandState>(
  _CommandNotifier.new,
);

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

final class _NotifyNotifier extends Notifier<_NotifyState> {
  int _seq = 0;
  @override
  _NotifyState build() => const _NotifyState(0, 0);
  void send(int value) => state = _NotifyState(++_seq, value);
}

final _notifyProvider = NotifierProvider<_NotifyNotifier, _NotifyState>(
  _NotifyNotifier.new,
);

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

final class _QuadNotifier extends Notifier<_QuadState> {
  @override
  _QuadState build() => const _QuadState(0, 0, 0, 0);
  void step(int v) => state = _QuadState(v, v + 1, v + 2, v + 3);
}

final _quadProvider = NotifierProvider<_QuadNotifier, _QuadState>(
  _QuadNotifier.new,
);

final _onDisposeCallbackProvider = Provider<void Function()>((_) => () {});

final class _ScopeNotifier extends Notifier<int> {
  @override
  int build() {
    final cb = ref.read(_onDisposeCallbackProvider);
    ref.onDispose(cb);
    return 0;
  }

  void setValue(int v) => state = v;
}

final _scopeProvider = NotifierProvider.autoDispose<_ScopeNotifier, int>(
  _ScopeNotifier.new,
);

/// [ViewModelBenchmarkAdapter] backed by `flutter_riverpod`.
final class FlutterRiverpodVmBenchmarkAdapter
    implements ViewModelBenchmarkAdapter {
  /// Creates a [FlutterRiverpodVmBenchmarkAdapter] bound to [tester].
  FlutterRiverpodVmBenchmarkAdapter(this.tester, {String? version})
    : version =
          version ??
          readVmLockfileVersion(
            '${findVmWorkspaceRoot().path}/benchmark/.vm_runner/pubspec.lock',
            'flutter_riverpod',
          );

  /// Active Flutter widget tester.
  final WidgetTester tester;

  @override
  String get targetId => 'flutter_riverpod';

  @override
  String get displayName => 'flutter_riverpod';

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
      final container = ProviderContainer();
      var rebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: UncontrolledProviderScope(
            container: container,
            child: Column(
              children: List<Widget>.generate(50, (i) {
                return Consumer(
                  builder: (context, ref, child) {
                    ref.watch(_sliceProvider.select((list) => list[i]));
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
        container: container,
        getRebuilds: () => rebuilds,
        reset: () => rebuilds = 0,
      );
    },
    warmup: (state) async {
      state.container.read(_sliceProvider.notifier).increment(0);
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      final baseSum = state.container
          .read(_sliceProvider)
          .reduce((a, b) => a + b);
      final notifier = state.container.read(_sliceProvider.notifier);
      for (var i = 0; i < ops; i++) {
        notifier.increment(i % 50);
        await tester.pump();
      }
      final endSum = state.container
          .read(_sliceProvider)
          .reduce((a, b) => a + b);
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
      state.container.dispose();
    },
  );

  BenchmarkCase _buildCommandStatusCycle(int ops) => BenchmarkCase.withSetup(
    name: 'commandStatusCycle',
    operations: ops,
    setup: () async {
      final container = ProviderContainer();
      var busySeen = 0;
      var lastCount = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: UncontrolledProviderScope(
            container: container,
            child: Column(
              children: <Widget>[
                Consumer(
                  builder: (_, ref, _) {
                    final busy = ref.watch(
                      _commandProvider.select((s) => s.isBusy),
                    );
                    if (busy) busySeen++;
                    return const SizedBox.shrink();
                  },
                ),
                Consumer(
                  builder: (_, ref, _) {
                    lastCount = ref.watch(
                      _commandProvider.select((s) => s.count),
                    );
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ),
        ),
      );
      return (
        container: container,
        getBusy: () => busySeen,
        getFinal: () => lastCount,
        reset: () => busySeen = 0,
      );
    },
    warmup: (state) async {
      final gate = Completer<void>();
      final f = state.container.read(_commandProvider.notifier).runGated(gate);
      await tester.pump();
      gate.complete();
      await f;
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      final startCount = state.getFinal();
      final notifier = state.container.read(_commandProvider.notifier);
      for (var i = 0; i < ops; i++) {
        final gate = Completer<void>();
        final f = notifier.runGated(gate);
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
      state.container.dispose();
    },
  );

  BenchmarkCase _buildNotificationDelivery(int ops) => BenchmarkCase.withSetup(
    name: 'notificationDelivery',
    operations: ops,
    setup: () async {
      final container = ProviderContainer();
      var count = 0;
      var checksum = 0;
      var last = 0;
      var childRebuilds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: UncontrolledProviderScope(
            container: container,
            child: Consumer(
              builder: (_, ref, child) {
                ref.listen<_NotifyState>(_notifyProvider, (_, next) {
                  count++;
                  checksum = (checksum + next.payload) & 0x3fffffff;
                  last = next.payload;
                });
                return child!;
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
        container: container,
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
      state.container.read(_notifyProvider.notifier).send(1);
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      final notifier = state.container.read(_notifyProvider.notifier);
      for (var i = 1; i <= ops; i++) {
        notifier.send(i);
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
      state.container.dispose();
    },
  );

  BenchmarkCase _buildMultiSliceBatchFrame(int ops) => BenchmarkCase.withSetup(
    name: 'multiSliceBatchFrame',
    operations: ops,
    setup: () async {
      final container = ProviderContainer();
      var rebuilds = 0;
      var checksum = 0;
      var lastTotal = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: UncontrolledProviderScope(
            container: container,
            child: Column(
              children: <Widget>[
                Consumer(
                  builder: (_, ref, _) {
                    final v = ref.watch(_quadProvider.select((s) => s.a + s.b));
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                Consumer(
                  builder: (_, ref, _) {
                    final v = ref.watch(_quadProvider.select((s) => s.c + s.d));
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                Consumer(
                  builder: (_, ref, _) {
                    final v = ref.watch(_quadProvider.select((s) => s.a + s.c));
                    rebuilds++;
                    checksum = (checksum + v) & 0x3fffffff;
                    return const SizedBox.shrink();
                  },
                ),
                Consumer(
                  builder: (_, ref, _) {
                    final v = ref.watch(
                      _quadProvider.select((s) => s.a + s.b + s.c + s.d),
                    );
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
        container: container,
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
      final notifier = state.container.read(_quadProvider.notifier);
      notifier.step(1);
      await tester.pump();
      notifier.step(0);
      await tester.pump();
      state.reset();
    },
    body: (state) async {
      state.reset();
      final notifier = state.container.read(_quadProvider.notifier);
      for (var v = 1; v <= ops; v++) {
        notifier.step(v);
        await tester.pump();
      }
    },
    metrics: (state) => state.getMetrics(),
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.container.dispose();
    },
  );

  BenchmarkCase _buildScopeMountChurn(int ops) => BenchmarkCase.withSetup(
    name: 'scopeMountChurn',
    operations: ops,
    setup: () => _ScopeState(),
    warmup: (_) async {
      var disposes = 0;
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey<int>(-1),
          overrides: [
            _onDisposeCallbackProvider.overrideWithValue(() => disposes++),
          ],
          child: Consumer(
            builder: (_, ref, _) {
              ref.watch(_scopeProvider);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    body: (state) async {
      state.reset();
      for (var i = 1; i <= ops; i++) {
        late ProviderContainer captured;
        var builtVal = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ProviderScope(
              key: ValueKey<int>(i),
              overrides: [
                _onDisposeCallbackProvider.overrideWithValue(
                  () => state.disposes++,
                ),
              ],
              child: Consumer(
                builder: (context, ref, _) {
                  captured = ProviderScope.containerOf(context, listen: false);
                  builtVal = ref.watch(_scopeProvider);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        captured.read(_scopeProvider.notifier).setValue(1);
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
  testWidgets('flutter_riverpod ViewModel benchmark suite', (tester) async {
    final env = ViewModelBenchEnv.fromPlatform();
    await const ViewModelBenchmarkHarness().runAdapter(
      FlutterRiverpodVmBenchmarkAdapter(tester),
      env: env,
    );
  });
}
