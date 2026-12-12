import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../listenable_harness.dart';

/// Canonical [ListenableBenchmarkAdapter] for workspace `fp_listenable`.
final class FpListenableBenchmarkAdapter implements ListenableBenchmarkAdapter {
  /// Creates an [FpListenableBenchmarkAdapter] bound to [tester].
  FpListenableBenchmarkAdapter(this.tester, {String? version})
    : version =
          version ??
          readListenablePubspecVersion(
            '${findListenableWorkspaceRoot().path}'
            '/packages/fp_listenable/pubspec.yaml',
          );

  /// Active Flutter widget tester for widget rebuild workloads.
  final WidgetTester tester;

  @override
  String get targetId => 'fp_listenable';

  @override
  String get displayName => 'fp_listenable';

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
      final src = BatchValueNotifier<int>(41);
      final derived = src.map<int>((x) => (x + 1) & 0x3fffffff);
      var notifications = 0;
      void onChange() => notifications++;
      derived.addListener(onChange);
      return _FpReadState(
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
      final src = BatchValueNotifier<int>(41);
      final derived = src.map<int>((x) => (x + 1) & 0x3fffffff);
      return _FpReadState(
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
    setup: () => _FpSingleState(BatchValueNotifier<int>(0), (s) {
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
    setup: () => _FpSingleState(BatchValueNotifier<int>(0), (s) {
      SignalValueListenable<int> cur = s.readOnly;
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
    setup: () => _FpDiamondState(BatchValueNotifier<int>(0)),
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
    setup: () => _FpFanOutState(BatchValueNotifier<int>(0), 100),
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
      final state = _FpWidgetRowsState(
        BatchValueNotifier<List<int>>(
          List<int>.generate(100, (i) => i, growable: false),
        ),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SingleChildScrollView(
            child: Column(
              children: <Widget>[
                for (var i = 0; i < 100; i++)
                  ValueListenableSelector<List<int>, int>(
                    valueListenable: state.rows,
                    selector: (rows) => rows[i],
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
      final state = _FpWidgetBatchState();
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
        setup: () => _FpSelectiveInactiveState(),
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
      final state = _FpWidgetSelectiveState();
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

final class _FpReadState {
  _FpReadState({
    required this.src,
    required this.derived,
    required this.getNotifications,
    required this.resetNotifications,
    this.onChange,
  });

  final BatchValueNotifier<int> src;
  final SignalValueListenable<int> derived;
  final VoidCallback? onChange;
  final int Function() getNotifications;
  final void Function() resetNotifications;
  int checksum = 0;
}

final class _FpSingleState {
  _FpSingleState(
    this.src,
    SignalValueListenable<int> Function(BatchValueNotifier<int>) build,
  ) : sink = build(src) {
    _listener = () {
      final v = sink.value;
      checksum = (checksum + v) & 0x3fffffff;
      notifications++;
      finalValue = v;
    };
    sink.addListener(_listener);
  }

  final BatchValueNotifier<int> src;
  final SignalValueListenable<int> sink;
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

final class _FpDiamondState {
  _FpDiamondState(this.src) {
    final left = src.map<int>((x) => (x * 2) & 0x3fffffff);
    final right = src.map<int>((x) => (x * 3) & 0x3fffffff);
    sink = (left, right).zip.mapN<int>((a, b) => (a + b) & 0x3fffffff);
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

  final BatchValueNotifier<int> src;
  late final SignalValueListenable<int> sink;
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

final class _FpFanOutState {
  _FpFanOutState(this.src, int fanOut) {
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

  final BatchValueNotifier<int> src;
  final List<SignalValueListenable<int>> _nodes =
      <SignalValueListenable<int>>[];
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

final class _FpWidgetRowsState {
  _FpWidgetRowsState(this.rows);

  final BatchValueNotifier<List<int>> rows;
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

final class _FpWidgetBatchState {
  _FpWidgetBatchState() {
    final left = (a, b).zip.mapN<int>((x, y) => (x + y) & 0x3fffffff);
    final right = (c, d).zip.mapN<int>((x, y) => (x + y) & 0x3fffffff);
    sink = (left, right).zip.mapN<int>((l, r) {
      recomputes++;
      return (l * 3 + r) & 0x3fffffff;
    });
  }

  final BatchValueNotifier<int> a = BatchValueNotifier<int>(0);
  final BatchValueNotifier<int> b = BatchValueNotifier<int>(0);
  final BatchValueNotifier<int> c = BatchValueNotifier<int>(0);
  final BatchValueNotifier<int> d = BatchValueNotifier<int>(0);
  late final SignalValueListenable<int> sink;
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
    ListenableBatch.run(() {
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
    a.dispose();
    b.dispose();
    c.dispose();
    d.dispose();
  }
}

final class _FpSelectiveInactiveState {
  _FpSelectiveInactiveState() {
    SignalValueListenable<int> cur = inactive;
    for (var s = 0; s < 5; s++) {
      cur = cur.map<int>((x) {
        inactiveEvals++;
        return (x + 1) & 0x3fffffff;
      });
    }
    sink = cond.choose(onTrue: active, onFalse: cur);
    finalValue = sink.value;
    _listener = () {
      final v = sink.value;
      count++;
      finalValue = v;
    };
    sink.addListener(_listener);
  }

  final BatchValueNotifier<bool> cond = BatchValueNotifier<bool>(true);
  final BatchValueNotifier<int> active = BatchValueNotifier<int>(10);
  final BatchValueNotifier<int> inactive = BatchValueNotifier<int>(0);
  late final SignalValueListenable<int> sink;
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

final class _FpWidgetSelectiveState {
  _FpWidgetSelectiveState() {
    final sharedDerived = shared.map<int>((x) => (x + 1) & 0x3fffffff);
    final leftBranch = (sharedDerived, leftSrc).zip.mapN<int>((s, l) {
      branchEvals++;
      return (s * 2 + l) & 0x3fffffff;
    });
    final rightBranch = (sharedDerived, rightSrc).zip.mapN<int>((s, r) {
      branchEvals++;
      return (s * 3 + r) & 0x3fffffff;
    });
    sink = cond.choose(onTrue: leftBranch, onFalse: rightBranch);
  }

  final BatchValueNotifier<bool> cond = BatchValueNotifier<bool>(true);
  final BatchValueNotifier<int> shared = BatchValueNotifier<int>(0);
  final BatchValueNotifier<int> leftSrc = BatchValueNotifier<int>(0);
  final BatchValueNotifier<int> rightSrc = BatchValueNotifier<int>(0);
  late final SignalValueListenable<int> sink;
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
    ListenableBatch.run(() {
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
    cond.dispose();
    shared.dispose();
    leftSrc.dispose();
    rightSrc.dispose();
  }
}

void main() {
  testWidgets('fp_listenable benchmark suite', (tester) async {
    final env = ListenableBenchEnv.fromPlatform();
    await const ListenableBenchmarkHarness().runAdapter(
      FpListenableBenchmarkAdapter(tester),
      env: env,
    );
  });
}
