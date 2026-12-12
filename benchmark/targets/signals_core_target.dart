import 'dart:io';

import 'package:signals_core/signals_core.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../signal_harness.dart';

/// Canonical [SignalBenchmarkAdapter] implementation for `signals_core`.
final class SignalsCoreBenchmarkAdapter implements SignalBenchmarkAdapter {
  /// Creates a [SignalsCoreBenchmarkAdapter].
  SignalsCoreBenchmarkAdapter({String? version})
    : version =
          version ??
          readPubspecVersion(
            '${findWorkspaceRoot().path}'
            '/benchmark/signal/packages/signals_core/pubspec.yaml',
          );

  @override
  String get targetId => 'signals_core';

  @override
  String get displayName => 'signals_core (preact)';

  @override
  final String version;

  @override
  List<BenchmarkCase> buildCases(
    SignalWorkloadConfig config,
  ) => <BenchmarkCase>[
    _buildReadAttached(config.opsFor('readAttached')),
    _buildReadDetached(config.opsFor('readDetached')),
    _buildSingleSourcePropagate(config.opsFor('singleSourcePropagate')),
    _buildDeepChain10(config.opsFor('deepChain10')),
    _buildDiamondGlitchFree(config.opsFor('diamondGlitchFree')),
    _buildDiamondDagBatch(config.opsFor('diamondDagBatch'), config.batchPool),
    _buildWideFanOut100(config.opsFor('wideFanOut100')),
    _buildNoopWriteElision(config.opsFor('noopWriteElision')),
    _buildSelectiveInactiveWrite(config.opsFor('selectiveInactiveWrite')),
    _buildSelectiveBranchSwitch(config.opsFor('selectiveBranchSwitch')),
  ];

  BenchmarkCase _buildReadAttached(int ops) => BenchmarkCase.withSetup(
    name: 'readAttached',
    operations: ops,
    setup: () {
      final src = signal<int>(41);
      final derived = computed<int>(() => (src.value + 1) & 0x3fffffff);
      final cleanup = effect(() {
        final _ = derived.value;
      });
      return _SignalsReadState(src: src, derived: derived, cleanup: cleanup);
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
      'notifications': 0,
    },
    teardown: (state) {
      state.cleanup?.call();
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
      return _SignalsReadState(src: src, derived: derived);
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
      'notifications': 0,
    },
    teardown: (state) {
      state.derived.dispose();
      state.src.dispose();
    },
  );

  BenchmarkCase _buildSingleSourcePropagate(int ops) => BenchmarkCase.withSetup(
    name: 'singleSourcePropagate',
    operations: ops,
    setup: () {
      final src = signal<int>(0);
      final derived = computed<int>(() => (src.value * 3 + 1) & 0x3fffffff);
      return _SignalsSingleState(src: src, nodes: <Computed<int>>[derived]);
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
      final nodes = <Computed<int>>[];
      ReadonlySignal<int> cur = src;
      for (var stage = 0; stage < 10; stage++) {
        final prev = cur;
        final next = computed<int>(() => (prev.value + 1) & 0x3fffffff);
        nodes.add(next);
        cur = next;
      }
      return _SignalsSingleState(src: src, nodes: nodes);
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

  BenchmarkCase _buildDiamondGlitchFree(int ops) => BenchmarkCase.withSetup(
    name: 'diamondGlitchFree',
    operations: ops,
    setup: () {
      final src = signal<int>(0);
      final left = computed<int>(() => (src.value * 2) & 0x3fffffff);
      final right = computed<int>(() => (src.value * 3) & 0x3fffffff);
      final sum = computed<int>(() => (left.value + right.value) & 0x3fffffff);
      return _SignalsSingleState(
        src: src,
        nodes: <Computed<int>>[left, right, sum],
      );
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

  BenchmarkCase _buildDiamondDagBatch(int ops, List<List<int>> pool) =>
      BenchmarkCase.withSetup(
        name: 'diamondDagBatch',
        operations: ops,
        setup: () {
          final init = pool[255];
          final roots = [for (var r = 0; r < 4; r++) signal<int>(init[r])];
          final nodes = <Computed<int>>[
            for (final r in roots)
              computed<int>(() => (r.value + 1) & 0x3fffffff),
          ];
          for (var i = 0; i < 12; i++) {
            final left = nodes[i % nodes.length];
            final right = nodes[(i + 2) % nodes.length];
            nodes.add(
              computed<int>(() => (left.value * 3 + right.value) & 0x3fffffff),
            );
          }
          return _SignalsDagState(roots: roots, nodes: nodes);
        },
        warmup: (state) {
          for (var i = 0; i < 256; i++) {
            final row = pool[i];
            batch(() {
              for (var r = 0; r < 4; r++) {
                state.roots[r].value = row[r];
              }
            });
          }
        },
        body: (state) {
          state.resetCounters();
          final roots = state.roots;
          for (var i = 0; i < ops; i++) {
            final row = pool[i & 255];
            batch(() {
              for (var r = 0; r < 4; r++) {
                roots[r].value = row[r];
              }
            });
          }
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.dispose(),
      );

  BenchmarkCase _buildWideFanOut100(int ops) => BenchmarkCase.withSetup(
    name: 'wideFanOut100',
    operations: ops,
    setup: () => _SignalsFanOutState(signal<int>(0), 100),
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

  BenchmarkCase _buildNoopWriteElision(int ops) => BenchmarkCase.withSetup(
    name: 'noopWriteElision',
    operations: ops,
    setup: () {
      final src = signal<int>(42);
      final derived = computed<int>(() => (src.value + 1) & 0x3fffffff);
      return _SignalsSingleState(src: src, nodes: <Computed<int>>[derived]);
    },
    warmup: (state) {
      for (var i = 0; i < ops; i++) {
        state.src.value = 42;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 0; i < ops; i++) {
        src.value = 42;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildSelectiveInactiveWrite(int ops) =>
      BenchmarkCase.withSetup(
        name: 'selectiveInactiveWrite',
        operations: ops,
        setup: () => _SignalsSelectiveInactiveState(),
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

  BenchmarkCase _buildSelectiveBranchSwitch(int ops) => BenchmarkCase.withSetup(
    name: 'selectiveBranchSwitch',
    operations: ops,
    setup: () => _SignalsSelectiveSwitchState(),
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.step(i);
      }
    },
    body: (state) {
      state.resetCounters();
      for (var i = 1; i <= ops; i++) {
        state.step(i);
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );
}

final class _SignalsReadState {
  _SignalsReadState({required this.src, required this.derived, this.cleanup});

  final Signal<int> src;
  final Computed<int> derived;
  final EffectCleanup? cleanup;
  int checksum = 0;
}

final class _SignalsSingleState {
  _SignalsSingleState({required this.src, required this.nodes}) {
    final sink = nodes.last;
    _cleanup = effect(() {
      checksum = (checksum + sink.value) & 0x3fffffff;
      notifications++;
    });
  }

  final Signal<int> src;
  final List<Computed<int>> nodes;
  late final EffectCleanup _cleanup;
  int checksum = 0;
  int notifications = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };

  void dispose() {
    _cleanup();
    for (final n in nodes.reversed) {
      n.dispose();
    }
    src.dispose();
  }
}

final class _SignalsDagState {
  _SignalsDagState({required this.roots, required this.nodes}) {
    final sink = nodes.last;
    _cleanup = effect(() {
      checksum = (checksum + sink.value) & 0x3fffffff;
      notifications++;
    });
  }

  final List<Signal<int>> roots;
  final List<Computed<int>> nodes;
  late final EffectCleanup _cleanup;
  int checksum = 0;
  int notifications = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };

  void dispose() {
    _cleanup();
    for (final n in nodes.reversed) {
      n.dispose();
    }
    for (final r in roots) {
      r.dispose();
    }
  }
}

final class _SignalsFanOutState {
  _SignalsFanOutState(this.src, int fanOut) {
    for (var k = 0; k < fanOut; k++) {
      final node = computed<int>(() => (src.value + k) & 0x3fffffff);
      final cleanup = effect(() {
        checksum = (checksum + node.value) & 0x3fffffff;
        notifications++;
      });
      _nodes.add(node);
      _cleanups.add(cleanup);
    }
  }

  final Signal<int> src;
  final List<Computed<int>> _nodes = <Computed<int>>[];
  final List<EffectCleanup> _cleanups = <EffectCleanup>[];
  int checksum = 0;
  int notifications = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };

  void dispose() {
    for (final cleanup in _cleanups) {
      cleanup();
    }
    for (final node in _nodes) {
      node.dispose();
    }
    src.dispose();
  }
}

final class _SignalsSelectiveInactiveState {
  _SignalsSelectiveInactiveState() {
    Computed<int> prev = computed<int>(() {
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
    _cleanup = effect(() {
      checksum = (checksum + sink.value) & 0x3fffffff;
      notifications++;
    });
  }

  final Signal<bool> cond = signal<bool>(true);
  final Signal<int> active = signal<int>(10);
  final Signal<int> inactive = signal<int>(0);
  final List<Computed<int>> _chain = <Computed<int>>[];
  late final Computed<int> sink;
  late final EffectCleanup _cleanup;
  int checksum = 0;
  int notifications = 0;
  int inactiveEvals = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
    inactiveEvals = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
    'inactiveEvals': inactiveEvals,
  };

  void dispose() {
    _cleanup();
    sink.dispose();
    for (final c in _chain.reversed) {
      c.dispose();
    }
    cond.dispose();
    active.dispose();
    inactive.dispose();
  }
}

final class _SignalsSelectiveSwitchState {
  _SignalsSelectiveSwitchState() {
    sharedDerived = computed<int>(() => (shared.value + 1) & 0x3fffffff);
    leftBranch = computed<int>(
      () => (sharedDerived.value * 2 + leftSrc.value) & 0x3fffffff,
    );
    rightBranch = computed<int>(
      () => (sharedDerived.value * 3 + rightSrc.value) & 0x3fffffff,
    );
    sink = computed<int>(
      () => cond.value ? leftBranch.value : rightBranch.value,
    );
    _cleanup = effect(() {
      checksum = (checksum + sink.value) & 0x3fffffff;
      notifications++;
    });
  }

  final Signal<bool> cond = signal<bool>(true);
  final Signal<int> shared = signal<int>(0);
  final Signal<int> leftSrc = signal<int>(1);
  final Signal<int> rightSrc = signal<int>(2);
  late final Computed<int> sharedDerived;
  late final Computed<int> leftBranch;
  late final Computed<int> rightBranch;
  late final Computed<int> sink;
  late final EffectCleanup _cleanup;
  int checksum = 0;
  int notifications = 0;

  void step(int i) {
    final nextCond = (i & 1) == 0;
    batch(() {
      cond.value = nextCond;
      shared.value = i;
      if (nextCond) {
        leftSrc.value = i;
      } else {
        rightSrc.value = i;
      }
    });
  }

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };

  void dispose() {
    _cleanup();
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

/// Runs the normalized `signals_core` benchmark suite directly.
Future<void> main(List<String> args) async {
  exitCode = await runSingleTargetCli(
    SignalsCoreBenchmarkAdapter(),
    args,
    commandName: 'dart run ../targets/signals_core_target.dart',
  );
}
