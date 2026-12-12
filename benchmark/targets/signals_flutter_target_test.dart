import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../listenable_harness.dart';

/// Canonical [ListenableBenchmarkAdapter] for `signals_flutter`.
final class SignalsFlutterBenchmarkAdapter
    implements ListenableBenchmarkAdapter {
  /// Creates a [SignalsFlutterBenchmarkAdapter] bound to [tester].
  SignalsFlutterBenchmarkAdapter(this.tester, {String? version})
    : version =
          version ??
          readListenablePubspecVersion(
            '${findListenableWorkspaceRoot().path}'
            '/benchmark/signal/packages/signals_flutter/pubspec.yaml',
          );

  /// Active Flutter widget tester for widget rebuild workloads.
  final WidgetTester tester;

  @override
  String get targetId => 'signals_flutter';

  @override
  String get displayName => 'signals_flutter';

  @override
  final String version;

  @override
  List<BenchmarkCase> buildCases(ListenableWorkloadConfig config) =>
      <BenchmarkCase>[
        _buildReadAttached(config.opsFor('readAttached')),
        _buildReadDetached(config.opsFor('readDetached')),
        _buildSingleMapPropagate(config.opsFor('singleMapPropagate')),
        _buildDeepChain10(config.opsFor('deepChain10')),
        _buildDiamondGlitch(config.opsFor('diamondGlitch')),
        _buildWideFanOut100(config.opsFor('wideFanOut100')),
        _buildWidgetRowSlice100(config.opsFor('widgetRowSlice100')),
        _buildWidgetBatchMultiWrite(config.opsFor('widgetBatchMultiWrite')),
        _buildSelectiveInactiveWrite(config.opsFor('selectiveInactiveWrite')),
        _buildWidgetSelectiveSwitch(config.opsFor('widgetSelectiveSwitch')),
      ];

  BenchmarkCase _buildReadAttached(int ops) => BenchmarkCase.withSetup(
    name: 'readAttached',
    operations: ops,
    setup: () {
      final src = signal<int>(41);
      final derived = computed<int>(() => (src.value + 1) & 0x3fffffff);
      var notifications = 0;
      void onChange() => notifications++;
      derived.addListener(onChange);
      return _SignalsFlutterReadState(
        src: src,
        derived: derived,
        onChange: onChange,
        getNotifications: () => notifications,
        resetNotifications: () => notifications = 0,
      );
    },
    warmup: (state) {
      var acc = 0;
      for (var i = 0; i < ops; i++) {
        acc = (acc + state.derived.value) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    body: (state) {
      state.resetNotifications();
      var acc = 0;
      final derived = state.derived;
      for (var i = 0; i < ops; i++) {
        acc = (acc + derived.value) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    metrics: (state) => <String, Object?>{
      'checksum': state.checksum,
      'finalValue': state.derived.value,
      'count': state.getNotifications(),
    },
    teardown: (state) {
      final onChange = state.onChange;
      if (onChange != null) {
        state.derived.removeListener(onChange);
      }
      state.derived.dispose();
      state.src.dispose();
    },
  );

  BenchmarkCase _buildReadDetached(int ops) => BenchmarkCase.withSetup(
    name: 'readDetached',
    operations: ops,
    setup: () {
      final src = signal<int>(41);
      final derived = computed<int>(() => (src.value + 1) & 0x3fffffff);
      return _SignalsFlutterReadState(
        src: src,
        derived: derived,
        getNotifications: () => 0,
        resetNotifications: () {},
      );
    },
    warmup: (state) {
      var acc = 0;
      for (var i = 0; i < ops; i++) {
        acc = (acc + state.derived.value) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    body: (state) {
      var acc = 0;
      final derived = state.derived;
      for (var i = 0; i < ops; i++) {
        acc = (acc + derived.value) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    metrics: (state) => <String, Object?>{
      'checksum': state.checksum,
      'finalValue': state.derived.value,
      'count': 0,
    },
    teardown: (state) {
      state.derived.dispose();
      state.src.dispose();
    },
  );

  BenchmarkCase _buildSingleMapPropagate(int ops) => BenchmarkCase.withSetup(
    name: 'singleMapPropagate',
    operations: ops,
    setup: () {
      final src = signal<int>(0);
      final derived = computed<int>(() => (src.value * 3 + 1) & 0x3fffffff);
      return _SignalsFlutterSingleState(src, <FlutterComputed<int>>[derived]);
    },
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.value = i;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.value = i;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildDeepChain10(int ops) => BenchmarkCase.withSetup(
    name: 'deepChain10',
    operations: ops,
    setup: () {
      final src = signal<int>(0);
      final nodes = <FlutterComputed<int>>[];
      FlutterReadonlySignal<int> cur = src;
      for (var stage = 0; stage < 10; stage++) {
        final prev = cur;
        final next = computed<int>(() => (prev.value + 1) & 0x3fffffff);
        nodes.add(next);
        cur = next;
      }
      return _SignalsFlutterSingleState(src, nodes);
    },
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.value = i;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.value = i;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildDiamondGlitch(int ops) => BenchmarkCase.withSetup(
    name: 'diamondGlitch',
    operations: ops,
    setup: () => _SignalsFlutterDiamondState(signal<int>(0)),
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.currentInput = i;
        state.src.value = i;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        state.currentInput = i;
        src.value = i;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildWideFanOut100(int ops) => BenchmarkCase.withSetup(
    name: 'wideFanOut100',
    operations: ops,
    setup: () => _SignalsFlutterFanOutState(signal<int>(0), 100),
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.value = i;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.value = i;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildWidgetRowSlice100(int ops) => BenchmarkCase.withSetup(
    name: 'widgetRowSlice100',
    operations: ops,
    setup: () async {
      final rows = signal<List<int>>(
        List<int>.generate(100, (i) => i, growable: false),
      );
      final slices = <FlutterComputed<int>>[
        for (var i = 0; i < 100; i++) computed<int>(() => rows.value[i]),
      ];
      final state = _SignalsFlutterWidgetRowsState(rows, slices);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SingleChildScrollView(
            child: Column(
              children: <Widget>[
                for (var i = 0; i < 100; i++)
                  ValueListenableBuilder<int>(
                    valueListenable: slices[i],
                    builder: (_, val, _) {
                      state.rebuilds++;
                      return Text('$val');
                    },
                  ),
              ],
            ),
          ),
        ),
      );
      return state;
    },
    warmup: (state) async {
      for (var f = 0; f < ops; f++) {
        state.stepFrame();
        await tester.pump();
      }
    },
    body: (state) async {
      state.beginSample();
      for (var f = 0; f < ops; f++) {
        state.stepFrame();
        await tester.pump();
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      for (final slice in state.slices) {
        slice.dispose();
      }
      state.rows.dispose();
    },
  );

  BenchmarkCase _buildWidgetBatchMultiWrite(int ops) => BenchmarkCase.withSetup(
    name: 'widgetBatchMultiWrite',
    operations: ops,
    setup: () async {
      final state = _SignalsFlutterWidgetBatchState();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<int>(
            valueListenable: state.sink,
            builder: (_, val, _) {
              state.rebuilds++;
              state.lastBuilt = val;
              return Text('$val');
            },
          ),
        ),
      );
      return state;
    },
    warmup: (state) async {
      for (var f = 0; f < ops; f++) {
        state.stepBatch();
        await tester.pump();
      }
    },
    body: (state) async {
      state.beginSample();
      for (var f = 0; f < ops; f++) {
        state.stepBatch();
        await tester.pump();
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    },
  );

  BenchmarkCase _buildSelectiveInactiveWrite(int ops) =>
      BenchmarkCase.withSetup(
        name: 'selectiveInactiveWrite',
        operations: ops,
        setup: () => _SignalsFlutterSelectiveInactiveState(),
        warmup: (state) {
          for (var i = 1; i <= ops; i++) {
            state.inactive.value = i;
          }
        },
        body: (state) {
          state.resetCounters();
          final inactive = state.inactive;
          for (var i = 1; i <= ops; i++) {
            inactive.value = i;
          }
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.dispose(),
      );

  BenchmarkCase _buildWidgetSelectiveSwitch(int ops) => BenchmarkCase.withSetup(
    name: 'widgetSelectiveSwitch',
    operations: ops,
    setup: () async {
      final state = _SignalsFlutterWidgetSelectiveState();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<int>(
            valueListenable: state.sink,
            builder: (_, val, _) {
              state.rebuilds++;
              state.lastBuilt = val;
              return Text('$val');
            },
          ),
        ),
      );
      return state;
    },
    warmup: (state) async {
      for (var f = 0; f < ops; f++) {
        state.stepBatch();
        await tester.pump();
      }
    },
    body: (state) async {
      state.beginSample();
      for (var f = 0; f < ops; f++) {
        state.stepBatch();
        await tester.pump();
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) async {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    },
  );
}

final class _SignalsFlutterReadState {
  _SignalsFlutterReadState({
    required this.src,
    required this.derived,
    required this.getNotifications,
    required this.resetNotifications,
    this.onChange,
  });

  final FlutterSignal<int> src;
  final FlutterComputed<int> derived;
  final VoidCallback? onChange;
  final int Function() getNotifications;
  final void Function() resetNotifications;
  int checksum = 0;
}

final class _SignalsFlutterSingleState {
  _SignalsFlutterSingleState(this.src, this.nodes) : sink = nodes.last {
    _listener = () {
      final v = sink.value;
      checksum = (checksum + v) & 0x3fffffff;
      notifications++;
      finalValue = v;
    };
    sink.addListener(_listener);
  }

  final FlutterSignal<int> src;
  final List<FlutterComputed<int>> nodes;
  final FlutterComputed<int> sink;
  late final VoidCallback _listener;
  int checksum = 0;
  int notifications = 0;
  int finalValue = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'finalValue': finalValue,
    'count': notifications,
  };

  void dispose() {
    sink.removeListener(_listener);
    for (final node in nodes.reversed) {
      node.dispose();
    }
    src.dispose();
  }
}

final class _SignalsFlutterDiamondState {
  _SignalsFlutterDiamondState(this.src) {
    left = computed<int>(() => (src.value * 2) & 0x3fffffff);
    right = computed<int>(() => (src.value * 3) & 0x3fffffff);
    sink = computed<int>(() => (left.value + right.value) & 0x3fffffff);
    _listener = () {
      final v = sink.value;
      final expectedNow = (currentInput * 5) & 0x3fffffff;
      if (v != expectedNow) glitches++;
      checksum = (checksum + v) & 0x3fffffff;
      notifications++;
      finalValue = v;
    };
    sink.addListener(_listener);
  }

  final FlutterSignal<int> src;
  late final FlutterComputed<int> left;
  late final FlutterComputed<int> right;
  late final FlutterComputed<int> sink;
  late final VoidCallback _listener;
  int currentInput = 0;
  int checksum = 0;
  int notifications = 0;
  int glitches = 0;
  int finalValue = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
    glitches = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'finalValue': finalValue,
    'count': notifications,
    'glitches': glitches,
  };

  void dispose() {
    sink.removeListener(_listener);
    sink.dispose();
    right.dispose();
    left.dispose();
    src.dispose();
  }
}

final class _SignalsFlutterFanOutState {
  _SignalsFlutterFanOutState(this.src, int fanOut) {
    for (var k = 0; k < fanOut; k++) {
      final node = computed<int>(() => (src.value + k) & 0x3fffffff);
      void listener() {
        final v = node.value;
        checksum = (checksum + v) & 0x3fffffff;
        notifications++;
        finalValue = v;
      }

      node.addListener(listener);
      _nodes.add(node);
      _listeners.add(listener);
    }
  }

  final FlutterSignal<int> src;
  final List<FlutterComputed<int>> _nodes = <FlutterComputed<int>>[];
  final List<VoidCallback> _listeners = <VoidCallback>[];
  int checksum = 0;
  int notifications = 0;
  int finalValue = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'finalValue': _nodes.last.value,
    'count': notifications,
  };

  void dispose() {
    for (var i = 0; i < _nodes.length; i++) {
      _nodes[i].removeListener(_listeners[i]);
      _nodes[i].dispose();
    }
    src.dispose();
  }
}

final class _SignalsFlutterWidgetRowsState {
  _SignalsFlutterWidgetRowsState(this.rows, this.slices);

  final FlutterSignal<List<int>> rows;
  final List<FlutterComputed<int>> slices;
  int cursor = 0;
  int startSum = 0;
  int rebuilds = 0;

  static int _sum(List<int> list) {
    var acc = 0;
    for (var i = 0; i < list.length; i++) {
      acc += list[i];
    }
    return acc;
  }

  void beginSample() {
    startSum = _sum(rows.value);
    rebuilds = 0;
  }

  void stepFrame() {
    final next = List<int>.of(rows.value, growable: false);
    final idx = cursor % 100;
    cursor++;
    next[idx]++;
    rows.value = next;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'finalValue': _sum(rows.value) - startSum,
    'count': rebuilds,
    'rebuilds': rebuilds,
  };
}

final class _SignalsFlutterWidgetBatchState {
  _SignalsFlutterWidgetBatchState() {
    left = computed<int>(() => (a.value + b.value) & 0x3fffffff);
    right = computed<int>(() => (c.value + d.value) & 0x3fffffff);
    sink = computed<int>(() {
      recomputes++;
      return (left.value * 3 + right.value) & 0x3fffffff;
    });
  }

  final FlutterSignal<int> a = signal<int>(0);
  final FlutterSignal<int> b = signal<int>(0);
  final FlutterSignal<int> c = signal<int>(0);
  final FlutterSignal<int> d = signal<int>(0);
  late final FlutterComputed<int> left;
  late final FlutterComputed<int> right;
  late final FlutterComputed<int> sink;
  int step = 0;
  int rebuilds = 0;
  int recomputes = 0;
  int lastBuilt = 0;

  void beginSample() {
    rebuilds = 0;
    recomputes = 0;
  }

  void stepBatch() {
    final v = ++step;
    batch(() {
      a.value = v;
      b.value = v + 1;
      c.value = v + 2;
      d.value = v + 3;
    });
  }

  Map<String, Object?> get metrics {
    final expected = (8 * step + 8) & 0x3fffffff;
    return <String, Object?>{
      'finalValue': lastBuilt,
      'finalValueMatches': lastBuilt == expected,
      'count': rebuilds,
      'rebuilds': rebuilds,
      'recomputes': recomputes,
    };
  }

  void dispose() {
    sink.dispose();
    right.dispose();
    left.dispose();
    a.dispose();
    b.dispose();
    c.dispose();
    d.dispose();
  }
}

final class _SignalsFlutterSelectiveInactiveState {
  _SignalsFlutterSelectiveInactiveState() {
    FlutterComputed<int> prev = computed<int>(() {
      inactiveEvals++;
      return (inactive.value + 1) & 0x3fffffff;
    });
    _chain.add(prev);
    for (var s = 1; s < 5; s++) {
      final parent = prev;
      prev = computed<int>(() {
        inactiveEvals++;
        return (parent.value + 1) & 0x3fffffff;
      });
      _chain.add(prev);
    }
    final m5 = prev;
    sink = computed<int>(() => cond.value ? active.value : m5.value);
    finalValue = sink.value;
    _listener = () {
      final v = sink.value;
      count++;
      finalValue = v;
    };
    sink.addListener(_listener);
  }

  final FlutterSignal<bool> cond = signal<bool>(true);
  final FlutterSignal<int> active = signal<int>(10);
  final FlutterSignal<int> inactive = signal<int>(0);
  final List<FlutterComputed<int>> _chain = <FlutterComputed<int>>[];
  late final FlutterComputed<int> sink;
  late final VoidCallback _listener;
  int count = 0;
  int inactiveEvals = 0;
  int finalValue = 0;

  void resetCounters() {
    count = 0;
    inactiveEvals = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'finalValue': finalValue,
    'count': count,
    'inactiveEvals': inactiveEvals,
  };

  void dispose() {
    sink.removeListener(_listener);
    sink.dispose();
    for (final c in _chain.reversed) {
      c.dispose();
    }
    cond.dispose();
    active.dispose();
    inactive.dispose();
  }
}

final class _SignalsFlutterWidgetSelectiveState {
  _SignalsFlutterWidgetSelectiveState() {
    sharedDerived = computed<int>(() => (shared.value + 1) & 0x3fffffff);
    leftBranch = computed<int>(() {
      branchEvals++;
      return (sharedDerived.value * 2 + leftSrc.value) & 0x3fffffff;
    });
    rightBranch = computed<int>(() {
      branchEvals++;
      return (sharedDerived.value * 3 + rightSrc.value) & 0x3fffffff;
    });
    sink = computed<int>(
      () => cond.value ? leftBranch.value : rightBranch.value,
    );
  }

  final FlutterSignal<bool> cond = signal<bool>(true);
  final FlutterSignal<int> shared = signal<int>(0);
  final FlutterSignal<int> leftSrc = signal<int>(0);
  final FlutterSignal<int> rightSrc = signal<int>(0);
  late final FlutterComputed<int> sharedDerived;
  late final FlutterComputed<int> leftBranch;
  late final FlutterComputed<int> rightBranch;
  late final FlutterComputed<int> sink;
  int step = 0;
  int rebuilds = 0;
  int branchEvals = 0;
  int lastBuilt = 0;

  void beginSample() {
    rebuilds = 0;
    branchEvals = 0;
  }

  void stepBatch() {
    final v = ++step;
    batch(() {
      cond.value = (v & 1) == 0;
      shared.value = v;
      leftSrc.value = v;
      rightSrc.value = v;
    });
  }

  Map<String, Object?> get metrics {
    final expected = (step & 1) == 0
        ? ((3 * step + 2) & 0x3fffffff)
        : ((4 * step + 3) & 0x3fffffff);
    return <String, Object?>{
      'finalValue': lastBuilt,
      'finalValueMatches': lastBuilt == expected,
      'count': rebuilds,
      'rebuilds': rebuilds,
      'branchEvals': branchEvals,
    };
  }

  void dispose() {
    sink.dispose();
    rightBranch.dispose();
    leftBranch.dispose();
    sharedDerived.dispose();
    cond.dispose();
    shared.dispose();
    leftSrc.dispose();
    rightSrc.dispose();
  }
}

void main() {
  testWidgets('signals_flutter benchmark suite', (tester) async {
    final env = ListenableBenchEnv.fromPlatform();
    await const ListenableBenchmarkHarness().runAdapter(
      SignalsFlutterBenchmarkAdapter(tester),
      env: env,
    );
  });
}
