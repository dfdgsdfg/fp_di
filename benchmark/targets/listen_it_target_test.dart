import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:listen_it/listen_it.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../listenable_harness.dart';

/// Canonical [ListenableBenchmarkAdapter] for `listen_it`.
final class ListenItBenchmarkAdapter implements ListenableBenchmarkAdapter {
  /// Creates a [ListenItBenchmarkAdapter] bound to [tester].
  ListenItBenchmarkAdapter(this.tester, {String? version})
    : version =
          version ??
          readListenablePubspecVersion(
            '${findListenableWorkspaceRoot().path}'
            '/benchmark/listen_it/pubspec.yaml',
          );

  /// Active Flutter widget tester for widget rebuild workloads.
  final WidgetTester tester;

  @override
  String get targetId => 'listen_it';

  @override
  String get displayName => 'listen_it';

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
      final src = ValueNotifier<int>(41);
      final derived = src.map<int>((x) => (x + 1) & 0x3fffffff);
      var notifications = 0;
      void onChange() => notifications++;
      derived.addListener(onChange);
      return _ListenItReadState(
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
      state.src.dispose();
    },
  );

  BenchmarkCase _buildReadDetached(int ops) => BenchmarkCase.withSetup(
    name: 'readDetached',
    operations: ops,
    setup: () {
      final src = ValueNotifier<int>(41);
      final derived = src.map<int>((x) => (x + 1) & 0x3fffffff, lazy: true);
      return _ListenItReadState(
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
      state.src.dispose();
    },
  );

  BenchmarkCase _buildSingleMapPropagate(int ops) => BenchmarkCase.withSetup(
    name: 'singleMapPropagate',
    operations: ops,
    setup: () => _ListenItSingleState(ValueNotifier<int>(0), (s) {
      return s.map<int>((x) => (x * 3 + 1) & 0x3fffffff);
    }),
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
    setup: () => _ListenItSingleState(ValueNotifier<int>(0), (s) {
      ValueListenable<int> cur = s;
      for (var stage = 0; stage < 10; stage++) {
        cur = cur.map<int>((x) => (x + 1) & 0x3fffffff);
      }
      return cur;
    }),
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
    setup: () => _ListenItDiamondState(ValueNotifier<int>(0)),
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
    setup: () => _ListenItFanOutState(ValueNotifier<int>(0), 100),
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
      final rows = ValueNotifier<List<int>>(
        List<int>.generate(100, (i) => i, growable: false),
      );
      final slices = <ValueListenable<int>>[
        for (var i = 0; i < 100; i++)
          rows.select<int>((list) => list[i], lazy: true),
      ];
      final state = _ListenItWidgetRowsState(rows, slices);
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
      state.rows.dispose();
    },
  );

  BenchmarkCase _buildWidgetBatchMultiWrite(int ops) => BenchmarkCase.withSetup(
    name: 'widgetBatchMultiWrite',
    operations: ops,
    setup: () async {
      final state = _ListenItWidgetBatchState();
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
        state.stepSequential();
        await tester.pump();
      }
    },
    body: (state) async {
      state.beginSample();
      for (var f = 0; f < ops; f++) {
        state.stepSequential();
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
        setup: () => _ListenItSelectiveInactiveState(),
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
      final state = _ListenItWidgetSelectiveState();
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
        state.stepSequential();
        await tester.pump();
      }
    },
    body: (state) async {
      state.beginSample();
      for (var f = 0; f < ops; f++) {
        state.stepSequential();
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

final class _ListenItReadState {
  _ListenItReadState({
    required this.src,
    required this.derived,
    required this.getNotifications,
    required this.resetNotifications,
    this.onChange,
  });

  final ValueNotifier<int> src;
  final ValueListenable<int> derived;
  final VoidCallback? onChange;
  final int Function() getNotifications;
  final void Function() resetNotifications;
  int checksum = 0;
}

final class _ListenItSingleState {
  _ListenItSingleState(
    this.src,
    ValueListenable<int> Function(ValueNotifier<int>) build,
  ) : sink = build(src) {
    _listener = () {
      final v = sink.value;
      checksum = (checksum + v) & 0x3fffffff;
      notifications++;
      finalValue = v;
    };
    sink.addListener(_listener);
  }

  final ValueNotifier<int> src;
  final ValueListenable<int> sink;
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
    src.dispose();
  }
}

final class _ListenItDiamondState {
  _ListenItDiamondState(this.src) {
    final left = src.map<int>((x) => (x * 2) & 0x3fffffff);
    final right = src.map<int>((x) => (x * 3) & 0x3fffffff);
    sink = left.combineLatest<int, int>(right, (a, b) => (a + b) & 0x3fffffff);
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

  final ValueNotifier<int> src;
  late final ValueListenable<int> sink;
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
    src.dispose();
  }
}

final class _ListenItFanOutState {
  _ListenItFanOutState(this.src, int fanOut) {
    for (var k = 0; k < fanOut; k++) {
      final node = src.map<int>((x) => (x + k) & 0x3fffffff);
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

  final ValueNotifier<int> src;
  final List<ValueListenable<int>> _nodes = <ValueListenable<int>>[];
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
    }
    src.dispose();
  }
}

final class _ListenItWidgetRowsState {
  _ListenItWidgetRowsState(this.rows, this.slices);

  final ValueNotifier<List<int>> rows;
  final List<ValueListenable<int>> slices;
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

final class _ListenItWidgetBatchState {
  _ListenItWidgetBatchState() {
    final left = a.combineLatest<int, int>(b, (x, y) => (x + y) & 0x3fffffff);
    final right = c.combineLatest<int, int>(d, (x, y) => (x + y) & 0x3fffffff);
    sink = left.combineLatest<int, int>(right, (l, r) {
      recomputes++;
      return (l * 3 + r) & 0x3fffffff;
    });
  }

  final ValueNotifier<int> a = ValueNotifier<int>(0);
  final ValueNotifier<int> b = ValueNotifier<int>(0);
  final ValueNotifier<int> c = ValueNotifier<int>(0);
  final ValueNotifier<int> d = ValueNotifier<int>(0);
  late final ValueListenable<int> sink;
  int step = 0;
  int rebuilds = 0;
  int recomputes = 0;
  int lastBuilt = 0;

  void beginSample() {
    rebuilds = 0;
    recomputes = 0;
  }

  void stepSequential() {
    final v = ++step;
    a.value = v;
    b.value = v + 1;
    c.value = v + 2;
    d.value = v + 3;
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
    a.dispose();
    b.dispose();
    c.dispose();
    d.dispose();
  }
}

final class _ListenItSelectiveInactiveState {
  _ListenItSelectiveInactiveState() {
    ValueListenable<int> cur = inactive;
    for (var s = 0; s < 5; s++) {
      cur = cur.map<int>((x) {
        inactiveEvals++;
        return (x + 1) & 0x3fffffff;
      });
    }
    sink = cond.combineLatest3<int, int, int>(
      active,
      cur,
      (c, a, b) => c ? a : b,
    );
    finalValue = sink.value;
    _listener = () {
      final v = sink.value;
      count++;
      finalValue = v;
    };
    sink.addListener(_listener);
  }

  final ValueNotifier<bool> cond = ValueNotifier<bool>(true);
  final ValueNotifier<int> active = ValueNotifier<int>(10);
  final ValueNotifier<int> inactive = ValueNotifier<int>(0);
  late final ValueListenable<int> sink;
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
    cond.dispose();
    active.dispose();
    inactive.dispose();
  }
}

final class _ListenItWidgetSelectiveState {
  _ListenItWidgetSelectiveState() {
    final sharedDerived = shared.map<int>((x) => (x + 1) & 0x3fffffff);
    final leftBranch = sharedDerived.combineLatest<int, int>(leftSrc, (s, l) {
      branchEvals++;
      return (s * 2 + l) & 0x3fffffff;
    });
    final rightBranch = sharedDerived.combineLatest<int, int>(rightSrc, (s, r) {
      branchEvals++;
      return (s * 3 + r) & 0x3fffffff;
    });
    sink = cond.combineLatest3<int, int, int>(
      leftBranch,
      rightBranch,
      (c, l, r) => c ? l : r,
    );
  }

  final ValueNotifier<bool> cond = ValueNotifier<bool>(true);
  final ValueNotifier<int> shared = ValueNotifier<int>(0);
  final ValueNotifier<int> leftSrc = ValueNotifier<int>(0);
  final ValueNotifier<int> rightSrc = ValueNotifier<int>(0);
  late final ValueListenable<int> sink;
  int step = 0;
  int rebuilds = 0;
  int branchEvals = 0;
  int lastBuilt = 0;

  void beginSample() {
    rebuilds = 0;
    branchEvals = 0;
  }

  void stepSequential() {
    final v = ++step;
    cond.value = (v & 1) == 0;
    shared.value = v;
    leftSrc.value = v;
    rightSrc.value = v;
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
    cond.dispose();
    shared.dispose();
    leftSrc.dispose();
    rightSrc.dispose();
  }
}

void main() {
  testWidgets('listen_it benchmark suite', (tester) async {
    final env = ListenableBenchEnv.fromPlatform();
    await const ListenableBenchmarkHarness().runAdapter(
      ListenItBenchmarkAdapter(tester),
      env: env,
    );
  });
}
